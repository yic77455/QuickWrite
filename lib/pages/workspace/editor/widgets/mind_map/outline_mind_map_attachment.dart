import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_keyword.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import '../outline_color_palette.dart';

/// 导图节点附加内容的尺寸基准
///
/// 关键词标签、图片、备注与表格与大纲节点一样内嵌在卡片里，
/// 这里只保留布局所需的宽度基准与关键词样式。
class MindMapAttachmentMetrics {
  MindMapAttachmentMetrics._();

  /// 含关键词或附加内容的卡片最小宽度
  static const double minNodeWidth = 260;

  /// 关键词标签字号
  static const double chipFontSize = 9;

  /// 单行最多展示的关键词数量
  static const int maxKeywords = 4;
}

/// 节点是否含有需要展示的附加内容
bool mindMapNodeHasAttachment(OutlineNode? node) {
  if (node == null) return false;
  return node.note.isNotEmpty || node.imageFileName.isNotEmpty || node.table != null;
}

/// 节点是否需要在卡片底部展示附加区域（关键词或图片/备注/表格）
bool mindMapNodeHasExtra(OutlineNode? node) {
  if (node == null) return false;
  return node.keywords.isNotEmpty || mindMapNodeHasAttachment(node);
}

/// 附加内容的初始高度估算
///
/// 卡片实际高度由附加内容控件布局后回传，这里只用于首帧定位，
/// 避免首次渲染时所有带附加内容的节点高度为零。
double mindMapAttachmentEstimate(OutlineNode? node) {
  if (!mindMapNodeHasExtra(node)) return 0;

  double height = 0;
  if (node!.keywords.isNotEmpty) height += 21;
  if (mindMapNodeHasAttachment(node)) {
    height += 6;
    if (node.imageFileName.isNotEmpty) height += 110;
    if (node.note.isNotEmpty) height += 24;
    final table = node.table;
    if (table != null) height += table.rowCount * 36.0 + 28;
  }
  return height;
}

/// 含附加内容节点的最小宽度
double mindMapAttachmentMinWidth(OutlineNode? node) =>
    mindMapNodeHasExtra(node) ? MindMapAttachmentMetrics.minNodeWidth : 0;

/// 附加内容希望占据的横向宽度
///
/// 卡片宽度据此与文本宽度取较大值，使备注、表格等内容在到达节点上限前不被省略。
double mindMapExtraDesiredWidth(OutlineNode? node) {
  if (node == null) return 0;

  double width = 0;
  if (node.keywords.isNotEmpty) width = math.max(width, _keywordChipsWidth(node.keywords));
  if (node.note.isNotEmpty) width = math.max(width, _noteWidth(node.note));
  if (node.imageFileName.isNotEmpty) width = math.max(width, _imageDesiredWidth);
  final OutlineTableData? table = node.table;
  if (table != null) width = math.max(width, _tableDesiredWidth(table));
  return width;
}

/// 关键词标签组在单行排列时的宽度
double _keywordChipsWidth(List<OutlineKeyword> keywords) {
  final List<OutlineKeyword> visible =
      keywords.take(MindMapAttachmentMetrics.maxKeywords).toList();
  final TextStyle style = TextStyle(
    fontFamily: SettingsService.instance.outlineFontFamily,
    fontSize: MindMapAttachmentMetrics.chipFontSize,
    fontWeight: FontWeight.w500,
  );
  double width = 0;
  for (int i = 0; i < visible.length; i++) {
    if (i > 0) width += 4;
    // 文字宽度 + 水平内边距与描边
    width += _measureTextWidth(visible[i].keyword, style) + 12;
  }
  final int hidden = keywords.length - visible.length;
  if (hidden > 0) width += 4 + _measureTextWidth('+$hidden', style);
  return width;
}

/// 图片缩略图希望占据的宽度
const double _imageDesiredWidth = 204;

/// 备注首行的自然宽度
double _noteWidth(String note) {
  final TextStyle style = TextStyle(
    fontFamily: SettingsService.instance.outlineFontFamily,
    fontSize: (SettingsService.instance.outlineFontSize - 4).clamp(8.0, 72.0).toDouble(),
    height: 1.45,
  );
  return _measureTextWidth(_collapsedNoteText(note), style);
}

/// 表格完整展示所需的宽度
///
/// 按列内容估算列宽（与表格自动测量一致的下限 96、上限 280），
/// 并预留边框、拖拽手柄与「+」按钮的空间。
double _tableDesiredWidth(OutlineTableData table) {
  if (table.rows.isEmpty) return 0;
  final double baseFontSize =
      ((SettingsService.instance.outlineFontSize - 4) + 1).clamp(10.0, 40.0).toDouble();
  const double cellPadding = 26;
  const double minColumnWidth = 96;
  const double maxColumnWidth = 280;

  final int columnCount = table.columnCount;
  double total = 0;
  for (int column = 0; column < columnCount; column++) {
    final bool fixed = table.columnWidths.length == columnCount;
    if (fixed) {
      total += table.columnWidths[column].clamp(minColumnWidth, 640).toDouble();
      continue;
    }
    double textWidth = 0;
    for (final row in table.rows) {
      if (column >= row.length) continue;
      final OutlineTableCell cell = row[column];
      final int level = cell.headingLevel;
      final TextStyle style = defaultStyleResolver(
        TextStyle(
          fontFamily: SettingsService.instance.outlineFontFamily,
          fontSize: baseFontSize + (level == 0 ? 0 : (4 - level) * 2),
        ),
        cell.flags,
      );
      textWidth = math.max(textWidth, _measureTextWidth(cell.text, style));
    }
    total += (textWidth + cellPadding).clamp(minColumnWidth, maxColumnWidth).toDouble();
  }
  // 表格边框、左侧拖拽手柄与右侧「+」按钮
  return total + 2 + 8 + 28;
}

/// 测量单行文本的宽度
double _measureTextWidth(String text, TextStyle style) {
  if (text.isEmpty) return 0;
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
    maxLines: 1,
  )..layout();
  final double width = painter.width;
  painter.dispose();
  return width;
}

/// 收起状态下的备注文字（首行加省略号）
String _collapsedNoteText(String note) {
  final int lineBreakIndex = note.indexOf('\n');
  return lineBreakIndex < 0 ? note : '${note.substring(0, lineBreakIndex)}…';
}

/// 导图节点关键词标签组
///
/// 点击任意标签打开节点的关键词卡片，与大纲编辑器共用同一入口。
class MindMapKeywordChips extends StatelessWidget {
  final OutlineNode node;
  final ColorScheme colorScheme;

  /// 点击标签（打开关键词卡片）
  final VoidCallback? onTap;

  const MindMapKeywordChips({
    super.key,
    required this.node,
    required this.colorScheme,
    this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final List<OutlineKeyword> visible =
        node.keywords.take(MindMapAttachmentMetrics.maxKeywords).toList();
    final int hidden = node.keywords.length - visible.length;

    return Wrap(
      spacing: 4,
      runSpacing: 2,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        for (final keyword in visible) _buildChip(keyword),
        if (hidden > 0)
          Text(
            '+$hidden',
            style: TextStyle(
              fontSize: MindMapAttachmentMetrics.chipFontSize,
              height: 1.1,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
          ),
      ],
    );
  }

  /// 单个关键词标签
  Widget _buildChip(OutlineKeyword keyword) {
    final bool isDark = colorScheme.brightness == Brightness.dark;
    final Color accent = OutlineColorPalette.readableTextColor(keyword.color, colorScheme.brightness);

    return Tooltip(
      message: keyword.keyword,
      waitDuration: const Duration(milliseconds: 400),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: MouseRegion(
          cursor: onTap == null ? MouseCursor.defer : SystemMouseCursors.click,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 5),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: isDark ? 0.18 : 0.10),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: accent.withValues(alpha: 0.24)),
            ),
            child: Text(
              keyword.keyword,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontFamily: SettingsService.instance.outlineFontFamily,
                fontSize: MindMapAttachmentMetrics.chipFontSize,
                height: 1.1,
                fontWeight: FontWeight.w500,
                color: accent,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
