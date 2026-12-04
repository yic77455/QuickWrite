/// 大纲编辑器数据模型
///
/// 定义大纲树节点及其扁平化表示，供大纲编辑器及撤销管理器共同使用。
library;

import 'dart:ui' show Color;
import 'package:quick_write/core/models/outline_keyword.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/core/utils/text_style_range.dart';

/// 大纲节点数据模型
///
/// 表示大纲树中的一个节点，可包含子节点形成层级结构
class OutlineNode {
  /// 节点唯一标识
  final String id;

  /// 节点文本内容
  String text;

  /// 子节点列表
  List<OutlineNode> children;

  /// 是否展开（显示子节点）
  bool isExpanded;

  /// 标题级别（0=正文, 1=H1, 2=H2, 3=H3）
  ///
  /// 只影响节点文字的字号，不表示树层级；树层级由缩进决定。
  /// 序列化为 markdown 时转换为行首 `#` 前缀。
  int headingLevel;

  /// 文字样式区间列表
  ///
  /// 记录节点文本中各段的样式标记（加粗/斜体/下划线/删除线）。
  /// 未被任何区间覆盖的文本使用默认样式。
  /// 序列化为 markdown 时转换为内联标记（`**`、`*`、`~~`、`<u>`）。
  List<TextStyleRange> styleRanges;

  /// 文字颜色（null 表示使用默认颜色）
  Color? foregroundColor;

  /// 节点绑定的关键词列表
  ///
  /// 一个节点可绑定多个关键词，关键词在整本书内唯一；
  /// 持久化到设定项文件旁的合并伴生 `.json`，不写入大纲 Markdown。
  List<OutlineKeyword> keywords;

  /// 节点备注文本
  ///
  /// 备注与图片共同构成节点的附加备注区，独立于节点正文；
  /// 持久化到设定项文件旁的合并伴生 `.json`，不写入大纲 Markdown。
  String note;

  /// 节点附加图片的文件名（不含路径）
  ///
  /// 图片文件存放在设定项文件所在目录的 image 文件夹下，
  /// 完整路径由设定项文件路径与文件名拼接得到；空字符串表示没有图片。
  String imageFileName;

  /// 图片缩略图的显示宽度（逻辑像素）
  ///
  /// 0 表示按原始比例自适应（默认最大 200×200）；大于 0 时按该宽度等比缩放，
  /// 实际展示仍受节点可用宽度限制。
  double imageWidth;

  /// 节点附加表格（null 表示没有表格）
  ///
  /// 表格显示在备注下方，与图片、备注同属节点的附加备注区；
  /// 持久化到设定项文件旁的合并伴生 `.json`，不写入大纲 Markdown。
  OutlineTableData? table;

  OutlineNode({
    required this.id,
    this.text = '',
    List<OutlineNode>? children,
    this.isExpanded = true,
    this.headingLevel = 0,
    List<TextStyleRange>? styleRanges,
    this.foregroundColor,
    List<OutlineKeyword>? keywords,
    this.note = '',
    this.imageFileName = '',
    this.imageWidth = 0,
    this.table,
  })  : children = children ?? [],
        styleRanges = styleRanges ?? [],
        keywords = keywords ?? [];

  /// 深拷贝节点（包括所有子孙节点）
  ///
  /// 用于撤销/恢复快照：快照需要保存独立的树副本，
  /// 避免后续修改影响到已保存的快照状态。
  /// 节点 ID 保持不变，以便恢复时能对应到原有的控制器和焦点节点。
  OutlineNode clone() {
    return OutlineNode(
      id: id,
      text: text,
      isExpanded: isExpanded,
      headingLevel: headingLevel,
      // 深拷贝样式区间列表，避免快照与原节点共享引用
      styleRanges: styleRanges.map((r) => r.copyWith()).toList(),
      foregroundColor: foregroundColor,
      // 关键词为不可变对象，复制列表即可使快照与原节点互不影响
      keywords: List<OutlineKeyword>.of(keywords),
      // 备注、图片文件名与表格均为可变内容，快照需要独立的副本
      note: note,
      imageFileName: imageFileName,
      imageWidth: imageWidth,
      table: table?.clone(),
      children: children.map((c) => c.clone()).toList(),
    );
  }

  /// 查找指定文本位置所在的关联文本范围
  ///
  /// 同一关联标识可能被其他样式拆分为多个区间，此处合并为完整范围；
  /// 位置不在任何关联文本内时返回 null。
  ({String linkId, int start, int end})? linkSpanAt(int offset) {
    if (offset < 0 || offset >= text.length) return null;

    String? linkId;
    for (final range in styleRanges) {
      final String? id = range.flags.linkId;
      if (id != null && offset >= range.start && offset < range.end) {
        linkId = id;
        break;
      }
    }
    if (linkId == null) return null;

    int start = text.length;
    int end = 0;
    for (final range in styleRanges) {
      if (range.flags.linkId != linkId) continue;
      if (range.start < start) start = range.start;
      if (range.end > end) end = range.end;
    }
    return (linkId: linkId, start: start, end: end);
  }
}

/// 扁平化的大纲节点（用于渲染）
///
/// 将树形结构展开为一维列表时，记录每个节点的深度和父节点
class FlatNode {
  /// 节点数据
  final OutlineNode node;

  /// 缩进深度（0为根节点）
  final int depth;

  /// 父节点（根节点为null）
  final OutlineNode? parent;

  FlatNode({required this.node, required this.depth, this.parent});
}
