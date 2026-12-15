import 'dart:math' as math;
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/text_style_range.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_palette.dart';
import 'package:quick_write/shared/markdown/markdown_parser.dart';

/// 设定图谱节点类型
enum SettingGraphNodeType {
  setting('setting', '设定', MaterialIcons.account_tree),
  outline('outline', '节点', MaterialIcons.polyline),
  chapter('chapter', '正文', Icons.article_outlined),
  text('text', '文本', Icons.notes_rounded),
  image('image', '图片', Icons.image_outlined);

  const SettingGraphNodeType(this.value, this.label, this.icon);

  /// 写入图谱文件的稳定类型标识
  final String value;

  /// 界面显示的类别名称
  final String label;

  final IconData icon;

  /// 由图谱节点解析回类型，未知类型按文本处理
  static SettingGraphNodeType fromValue(String? value) {
    for (final type in values) {
      if (type.value == value) return type;
    }
    return text;
  }
}

/// 节点统一使用的输入端口 ID
const String settingGraphInputPort = 'in';

/// 节点统一使用的输出端口 ID
const String settingGraphOutputPort = 'out';

/// 节点统一端口：左右各一个，任意节点之间都可建立关联
const List<NodePort> settingGraphPorts = [
  NodePort.input(id: settingGraphInputPort),
  NodePort.output(id: settingGraphOutputPort),
];

/// 卡片默认宽高
const double settingGraphDefaultWidth = 268;
const double settingGraphDefaultHeight = 180;

/// 图谱文字使用独立的图谱字体设置，字号即卡片正文字号，其余文字按比例派生
String get settingGraphFontFamily =>
    SettingsService.instance.settingGraphFontFamily;

double get settingGraphFontScale =>
    SettingsService.instance.settingGraphFontSize /
    SettingsService.instance.defaultSettingGraphFontSize;

double settingGraphFontSize(double base) => base * settingGraphFontScale;

TextStyle settingGraphTextStyle(TextStyle base, {double? fontSize}) =>
    base.copyWith(
      fontFamily: settingGraphFontFamily,
      fontSize: settingGraphFontSize(fontSize ?? base.fontSize ?? 13),
    );

/// 卡片标题栏、分隔线与来源栏的固定高度
const double settingGraphCardHeaderHeight = 46;
const double settingGraphCardDividerHeight = 1;
const double settingGraphCardFooterHeight = 30;

/// 卡片允许的最大高度
const double settingGraphNodeMaxHeight = 900;

/// 图片卡片高度：固定栏高加上按图片比例换算的图片区高度
double settingGraphImageCardHeight({
  required double width,
  required double aspectRatio,
  required bool hasSource,
  bool hasChrome = true,
}) {
  final double chrome = hasChrome
      ? settingGraphCardHeaderHeight +
            settingGraphCardDividerHeight +
            (hasSource ? settingGraphCardFooterHeight : 0)
      : 0;
  return chrome + width / aspectRatio;
}

/// 图片节点按图片比例推导的高度，缺少比例时为 null
double? settingGraphImageDerivedHeight(GraphNode node, double width) {
  if (settingGraphNodeCollapsed(node)) return settingGraphCardHeaderHeight;
  final double? ratio = settingGraphNodeImageAspectRatio(node);
  if (ratio == null || ratio <= 0) return null;
  return math.min(
    settingGraphImageCardHeight(
      width: width,
      aspectRatio: ratio,
      hasSource: settingGraphNodeSourceLabel(node).isNotEmpty,
      hasChrome: !settingGraphNodeChromeHidden(node),
    ),
    settingGraphNodeMaxHeight,
  );
}

/// 节点高度：折叠动画中保留逐帧高度，折叠时固定为标题栏高度，
/// 图片卡片按图片比例推导
double? settingGraphResolvedHeight(GraphNode node, double width) {
  if (node.fieldOr(settingGraphCollapseAnimatingKey, false)) {
    return node.height;
  }
  if (settingGraphNodeCollapsed(node)) return settingGraphCardHeaderHeight;
  if (SettingGraphNodeType.fromValue(node.type) == SettingGraphNodeType.image) {
    return settingGraphImageDerivedHeight(node, width) ?? node.height;
  }
  return node.height;
}

/// 节点定义：开启右下角拖拽缩放，图片卡片的高度跟随图片比例
final NodeDefinitionRegistry settingGraphDefinitions = NodeDefinitionRegistry([
  for (final type in SettingGraphNodeType.values)
    NodeDefinition(
      type: type.value,
      defaultWidth: settingGraphDefaultWidth,
      resizable: true,
      minWidth: 220,
      maxWidth: 760,
      maxHeight: settingGraphNodeMaxHeight,
      resolveHeight: (context) =>
          settingGraphResolvedHeight(context.node, context.node.width),
      heightForWidth: type == SettingGraphNodeType.image
          ? settingGraphImageDerivedHeight
          : null,
    ),
]);

/// 创建图谱节点
///
/// [content] 存完整文本，卡片只展示预览；[imageFileName] 为图谱同目录 image 文件夹下的文件名。
GraphNode createSettingGraphNode({
  required String id,
  required SettingGraphNodeType type,
  required Offset position,
  required String title,
  String content = '',
  String sourceId = '',
  String sourceLabel = '',
  String sourceNodeId = '',
  String sourceNodePath = '',
  int sourceParagraphIndex = -1,
  int sourceParagraphCount = 0,
  String imageFileName = '',
  double? imageAspectRatio,
  double? width,
  double? height,
}) {
  return GraphNode(
    id: id,
    type: type.value,
    position: position,
    width: width ?? settingGraphDefaultWidth,
    height:
        height ??
        (type == SettingGraphNodeType.image ? 220 : settingGraphDefaultHeight),
    ports: settingGraphPorts,
    data: <String, Object?>{
      'title': title,
      'content': content,
      'sourceId': sourceId,
      'sourceLabel': sourceLabel,
      'sourceNodeId': sourceNodeId,
      'sourceNodePath': sourceNodePath,
      if (sourceParagraphIndex >= 0)
        'sourceParagraphIndex': sourceParagraphIndex,
      if (sourceParagraphCount > 0)
        'sourceParagraphCount': sourceParagraphCount,
      'imageFileName': imageFileName,
      if (imageAspectRatio != null && imageAspectRatio > 0)
        'imageAspectRatio': imageAspectRatio,
    },
  );
}

/// 节点标题
String settingGraphNodeTitle(GraphNode node) => node.fieldOr('title', '未命名');

/// 节点正文
String settingGraphNodeContent(GraphNode node) {
  final String? markdown = node.field<String>('contentMarkdown');
  if (markdown != null) return settingGraphMarkdownToPlainText(markdown);
  return node.fieldOr('content', '');
}

/// 文本卡片的 Markdown 原文，老节点按样式区间转换
String settingGraphNodeContentMarkdown(GraphNode node) {
  final String? markdown = node.field<String>('contentMarkdown');
  if (markdown != null) return markdown;
  return _legacyContentToMarkdown(node);
}

/// 写入 Markdown 原文并清理旧样式字段
GraphNode settingGraphNodeWithMarkdownContent(
  GraphNode node,
  String markdown,
  String plainText,
) {
  final Map<String, Object?> data = Map<String, Object?>.of(node.data)
    ..remove('contentStyleRanges')
    ..remove('contentHeadingLevel');
  data['content'] = plainText;
  data['contentMarkdown'] = markdown;
  return node.copyWith(data: data);
}

/// 转义会被 Markdown 解释为语法的字符
String settingGraphEscapeMarkdown(String text) {
  final StringBuffer buffer = StringBuffer();
  bool lineStart = true;
  for (int i = 0; i < text.length; i++) {
    final String char = text[i];
    if (char == '\n' || char == '\r') {
      lineStart = true;
      buffer.write(char);
      continue;
    }
    if (char == '\\' ||
        char == '*' ||
        char == '_' ||
        char == '~' ||
        char == '`' ||
        char == '=' ||
        char == '<' ||
        char == '>' ||
        char == '[' ||
        char == ']' ||
        (lineStart && char == '#')) {
      buffer.write('\\');
    }
    buffer.write(char);
    lineStart = false;
  }
  return buffer.toString();
}

/// 取 Markdown 的纯文本投影，供搜索与来源定位使用
String settingGraphMarkdownToPlainText(String markdown) {
  if (markdown.trim().isEmpty) return '';
  final nodes = parseQwMarkdown(markdown);
  final StringBuffer buffer = StringBuffer();
  for (final node in nodes) {
    if (buffer.isNotEmpty) buffer.write('\n');
    buffer.write(restoreMarkdownFullWidthSpaces(node.textContent));
  }
  return buffer.toString();
}

String _legacyContentToMarkdown(GraphNode node) {
  final String text = settingGraphNodeContent(node);
  if (text.isEmpty) return '';
  final List<TextStyleRange> ranges = settingGraphNodeContentStyleRanges(node);
  final int headingLevel = settingGraphNodeContentHeadingLevel(node);
  final String body = _legacyMarkdownBody(text, ranges);
  if (headingLevel <= 0) return body;
  final String prefix = '${'#' * headingLevel.clamp(1, 6)} ';
  return '$prefix$body';
}

String _legacyMarkdownBody(String text, List<TextStyleRange> ranges) {
  final List<TextStyleRange> sorted = List<TextStyleRange>.from(ranges)
    ..sort((a, b) => a.start.compareTo(b.start));
  final StringBuffer buffer = StringBuffer();
  int cursor = 0;
  for (final TextStyleRange range in sorted) {
    final int start = range.start.clamp(0, text.length);
    final int end = range.end.clamp(0, text.length);
    if (start < cursor || start >= end || range.flags.isEmpty) continue;
    buffer.write(settingGraphEscapeMarkdown(text.substring(cursor, start)));
    buffer.write(
      _legacyMarkdownSegment(text.substring(start, end), range.flags),
    );
    cursor = end;
  }
  buffer.write(settingGraphEscapeMarkdown(text.substring(cursor)));
  return buffer.toString();
}

String _legacyMarkdownSegment(String text, TextStyleFlags flags) {
  String segment = settingGraphEscapeMarkdown(text);
  if (flags.bold) segment = '**$segment**';
  if (flags.italic) segment = '*$segment*';
  if (flags.strikethrough) segment = '~~$segment~~';
  if (flags.underline) segment = '<u>$segment</u>';
  final List<String> styles = <String>[
    if (flags.backgroundColor != null)
      'background-color:${ColorUtils.toHex(flags.backgroundColor!)}',
    if (flags.foregroundColor != null)
      'color:${ColorUtils.toHex(flags.foregroundColor!)}',
  ];
  if (styles.isNotEmpty) {
    segment = '<span style="${styles.join(';')}">$segment</span>';
  }
  return segment;
}

/// 来源文件 UUID
String settingGraphNodeSourceId(GraphNode node) => node.fieldOr('sourceId', '');

/// 来源大纲节点的稳定 ID
String settingGraphNodeSourceNodeId(GraphNode node) =>
    node.fieldOr('sourceNodeId', '');

/// 来源大纲节点的层级路径（老文件使用）
String settingGraphNodeSourceNodePath(GraphNode node) =>
    node.fieldOr('sourceNodePath', '');

/// 来源正文段落序号，-1 表示引用整个文件
int settingGraphNodeSourceParagraphIndex(GraphNode node) =>
    node.fieldOr('sourceParagraphIndex', -1);

/// 来源正文段落总数
int settingGraphNodeSourceParagraphCount(GraphNode node) =>
    node.fieldOr('sourceParagraphCount', 0);

/// 图片来源文件名
String settingGraphNodeImageFileName(GraphNode node) =>
    node.fieldOr('imageFileName', '');

/// 图片宽高比，未知时为 null
double? settingGraphNodeImageAspectRatio(GraphNode node) =>
    node.field<double>('imageAspectRatio');

/// 来源说明（如「大纲 · 主角」）
String settingGraphNodeSourceLabel(GraphNode node) =>
    node.fieldOr('sourceLabel', '');

/// 卡片是否已锁定
bool settingGraphNodeLocked(GraphNode node) => node.fieldOr('locked', false);

/// 设置卡片锁定状态
GraphNode settingGraphNodeWithLocked(GraphNode node, bool locked) {
  final Map<String, Object?> data = Map<String, Object?>.of(node.data);
  if (locked) {
    data['locked'] = true;
  } else {
    data.remove('locked');
  }
  return node.copyWith(data: data, draggable: !locked, selectable: !locked);
}

/// 折叠过渡中的临时标记：解析高度时保留逐帧高度
const String settingGraphCollapseAnimatingKey = 'collapseAnimating';

/// 卡片是否已折叠，折叠时只保留标题栏
bool settingGraphNodeCollapsed(GraphNode node) =>
    node.fieldOr('collapsed', false);

/// 折叠或展开卡片，[expandedHeight] 为收起前的高度
GraphNode settingGraphNodeWithCollapsed(
  GraphNode node,
  bool collapsed, {
  double? expandedHeight,
}) {
  if (collapsed == settingGraphNodeCollapsed(node)) return node;

  final Map<String, Object?> data = Map<String, Object?>.of(node.data);
  if (collapsed) {
    data['collapsed'] = true;
    data['collapsedHeight'] =
        expandedHeight ?? node.height ?? settingGraphDefaultHeight;
    return node
        .copyWith(data: data)
        .withMinHeight(null)
        .withHeight(settingGraphCardHeaderHeight);
  }

  final double restoredHeight =
      node.field<double>('collapsedHeight') ?? settingGraphDefaultHeight;
  data
    ..remove('collapsed')
    ..remove('collapsedHeight');
  return node
      .copyWith(data: data)
      .withMinHeight(null)
      .withHeight(restoredHeight);
}

/// 卡片是否隐藏了标题栏与底部来源栏
bool settingGraphNodeChromeHidden(GraphNode node) =>
    node.fieldOr('chromeHidden', false);

/// 设置卡片标题栏与底部来源栏的显隐
///
/// 隐藏标题栏后无法折叠，隐藏时同时展开卡片。
GraphNode settingGraphNodeWithChromeHidden(GraphNode node, bool hidden) {
  final Map<String, Object?> data = Map<String, Object?>.of(node.data);
  if (hidden) {
    data['chromeHidden'] = true;
  } else {
    data.remove('chromeHidden');
  }
  final GraphNode next = node.copyWith(data: data);
  return hidden ? settingGraphNodeWithCollapsed(next, false) : next;
}

/// 卡片风格
enum SettingGraphCardStyle {
  /// 分隔线两端渐隐，默认风格
  fadeDivider('fadeDivider', '默认'),

  /// 不绘制分隔线，仅靠留白分区
  noDivider('noDivider', '无分隔线'),

  /// 隐藏标题栏与来源栏，标题作为大标题置于内容顶部
  minimal('minimal', '极简');

  const SettingGraphCardStyle(this.value, this.label);

  /// 持久化取值
  final String value;

  /// 菜单显示名
  final String label;

  static SettingGraphCardStyle fromValue(String? value) => values.firstWhere(
    (style) => style.value == value,
    orElse: () => fadeDivider,
  );
}

/// 卡片风格，未设置时为两端渐隐风格
SettingGraphCardStyle settingGraphNodeCardStyle(GraphNode node) =>
    SettingGraphCardStyle.fromValue(node.field<String>('cardStyle'));

/// 设置卡片风格，默认风格不写入节点数据
///
/// 极简风格没有标题栏，切换时展开卡片。
GraphNode settingGraphNodeWithCardStyle(
  GraphNode node,
  SettingGraphCardStyle style,
) {
  final Map<String, Object?> data = Map<String, Object?>.of(node.data);
  if (style == SettingGraphCardStyle.fadeDivider) {
    data.remove('cardStyle');
  } else {
    data['cardStyle'] = style.value;
  }
  final GraphNode next = node.copyWith(data: data);
  return style == SettingGraphCardStyle.minimal
      ? settingGraphNodeWithCollapsed(next, false)
      : next;
}

/// 各类型卡片的强调色
Color settingGraphNodeAccent(SettingGraphNodeType type) => switch (type) {
  SettingGraphNodeType.setting => const Color(0xFF5B8DEF),
  SettingGraphNodeType.outline => const Color(0xFF2FAE7A),
  SettingGraphNodeType.chapter => const Color(0xFFE08A3C),
  SettingGraphNodeType.text => const Color(0xFF8A7BEF),
  SettingGraphNodeType.image => const Color(0xFFD264A8),
};

/// 卡片默认底色：未自定义颜色时按类型轻微着色
Color settingGraphNodeDefaultCardColor(
  SettingGraphNodeType type,
  ColorScheme colorScheme,
) {
  final Color accent = settingGraphNodeAccent(type);
  final double alpha = switch (type) {
    SettingGraphNodeType.text => 0.1,
    SettingGraphNodeType.setting ||
    SettingGraphNodeType.outline ||
    SettingGraphNodeType.chapter => 0.035,
    SettingGraphNodeType.image => 0,
  };
  return Color.alphaBlend(accent.withValues(alpha: alpha), colorScheme.surface);
}

/// 卡片强调色与底色的最低对比度
const double _cardAccentContrast = 4;

/// 卡片强调色：保留底色色相，向对比度更高的方向调整明暗，保证图标与标签清晰
Color settingGraphCardAccent(SettingGraphNodeType type, Color? customColor) {
  if (customColor == null) return settingGraphNodeAccent(type);
  final HSLColor hsl = HSLColor.fromColor(customColor);
  final double cardLuminance = customColor.computeLuminance();
  final bool lighten = cardLuminance < 0.18;
  final double saturation = hsl.saturation < 0.1
      ? hsl.saturation
      : (hsl.saturation * 1.5 + 0.25).clamp(0.3, 0.85).toDouble();
  final double target = lighten
      ? (cardLuminance + 0.05) * _cardAccentContrast - 0.05
      : (cardLuminance + 0.05) / _cardAccentContrast - 0.05;
  double low = lighten ? hsl.lightness : 0.15;
  double high = lighten ? 0.9 : hsl.lightness;
  for (int i = 0; i < 12; i++) {
    final double mid = (low + high) / 2;
    final double luminance = hsl
        .withSaturation(saturation)
        .withLightness(mid)
        .toColor()
        .computeLuminance();
    if (luminance < target) {
      low = mid;
    } else {
      high = mid;
    }
  }
  return hsl
      .withSaturation(saturation)
      .withLightness((low + high) / 2)
      .toColor();
}

/// 卡片预设底色：低饱和浅色，适合作为背景承载正文
const List<({Color color, String name})> settingGraphCardColorPresets = [
  (color: Color(0xFFE9E5E0), name: '暖灰'),
  (color: Color(0xFFF1E9C9), name: '奶黄'),
  (color: Color(0xFFE9D2C3), name: '陶土'),
  (color: Color(0xFFF0D5DA), name: '藕粉'),
  (color: Color(0xFFD9E6D5), name: '浅绿'),
  (color: Color(0xFFD2E8E3), name: '薄荷'),
  (color: Color(0xFFD5E0F0), name: '雾蓝'),
  (color: Color(0xFFE3DBF3), name: '藕荷'),
];

/// 连线预设颜色：使用高对比前景色，保证在画布背景上可见
final List<({Color color, String name})> settingGraphConnectionColorPresets = [
  for (final swatch in OutlineColorPalette.colors)
    (color: swatch.foreground, name: swatch.name),
];

/// 编组颜色名，与 NodeGroup.palette 同序
const List<String> settingGraphGroupColorNames = [
  '蓝色',
  '青色',
  '绿色',
  '琥珀色',
  '砖红色',
  '紫色',
];

/// 添加锚点时可选的边
const List<({String label, PortSide side, IconData icon})>
settingGraphPortSideOptions = [
  (label: '上方', side: PortSide.top, icon: MaterialIcons.swipe_up_alt),
  (label: '下方', side: PortSide.bottom, icon: MaterialIcons.swipe_down_alt),
  (label: '左侧', side: PortSide.left, icon: MaterialIcons.swipe_left_alt),
  (label: '右侧', side: PortSide.right, icon: MaterialIcons.swipe_right_alt),
];

/// 卡片最低透明度
const double settingGraphNodeMinOpacity = 0.2;

/// 卡片自定义底色，null 表示使用类型默认色
Color? settingGraphNodeCardColor(GraphNode node) {
  final String? hex = node.field<String>('cardColor');
  return hex == null ? null : ColorUtils.tryParseHex(hex);
}

/// 卡片右下角缩放手柄的配色，与卡片强调色一致
Color settingGraphNodeResizeGripColor(GraphNode node) => settingGraphCardAccent(
  SettingGraphNodeType.fromValue(node.type),
  settingGraphNodeCardColor(node),
);

/// 设置卡片自定义底色，null 表示恢复默认色
GraphNode settingGraphNodeWithCardColor(GraphNode node, Color? color) {
  final Map<String, Object?> data = Map<String, Object?>.of(node.data);
  if (color == null) {
    data.remove('cardColor');
  } else {
    data['cardColor'] = ColorUtils.toHex(color);
  }
  return node.copyWith(data: data);
}

/// 卡片透明度，默认完全不透明
double settingGraphNodeOpacity(GraphNode node) =>
    (node.field<double>('cardOpacity') ?? 1)
        .clamp(settingGraphNodeMinOpacity, 1.0)
        .toDouble();

/// 设置卡片透明度
GraphNode settingGraphNodeWithOpacity(GraphNode node, double opacity) => node
    .withData({'cardOpacity': opacity.clamp(settingGraphNodeMinOpacity, 1.0)});

/// 文本卡片的标题级别（0=正文）
int settingGraphNodeContentHeadingLevel(GraphNode node) =>
    node.fieldOr('contentHeadingLevel', 0);

/// 文本卡片的文字样式区间
List<TextStyleRange> settingGraphNodeContentStyleRanges(GraphNode node) {
  final Object? raw = node.data['contentStyleRanges'];
  if (raw is! List) return const [];
  final List<TextStyleRange> ranges = [];
  for (final Object? item in raw) {
    if (item is! Map) continue;
    final int start = _intField(item['start']);
    final int end = _intField(item['end']);
    if (start >= end) continue;
    final String? foreground = item['foregroundColor'] as String?;
    final String? background = item['backgroundColor'] as String?;
    ranges.add(
      TextStyleRange(
        start: start,
        end: end,
        flags: TextStyleFlags(
          bold: item['bold'] == true,
          italic: item['italic'] == true,
          underline: item['underline'] == true,
          strikethrough: item['strikethrough'] == true,
          foregroundColor: foreground == null
              ? null
              : ColorUtils.tryParseHex(foreground),
          backgroundColor: background == null
              ? null
              : ColorUtils.tryParseHex(background),
        ),
      ),
    );
  }
  return ranges;
}

/// 文字样式区间转为图谱数据
List<Map<String, Object?>> settingGraphContentStyleRangesToJson(
  List<TextStyleRange> ranges,
) {
  return [
    for (final TextStyleRange range in ranges)
      if (range.start < range.end && !range.flags.isEmpty)
        <String, Object?>{
          'start': range.start,
          'end': range.end,
          if (range.flags.bold) 'bold': true,
          if (range.flags.italic) 'italic': true,
          if (range.flags.underline) 'underline': true,
          if (range.flags.strikethrough) 'strikethrough': true,
          if (range.flags.foregroundColor != null)
            'foregroundColor': ColorUtils.toHex(range.flags.foregroundColor!),
          if (range.flags.backgroundColor != null)
            'backgroundColor': ColorUtils.toHex(range.flags.backgroundColor!),
        },
  ];
}

int _intField(Object? value) => value is num ? value.toInt() : 0;
