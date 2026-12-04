import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/pages/workspace/editor/utils/outline_text_style.dart';
import 'setting_graph_outline_data.dart';

/// 引入内容时卡片自适应的宽高上限，超出部分由内容区滚动展示
const double settingGraphAutoMaxWidth = 420;
const double settingGraphAutoMaxHeight = 640;

const double _minWidth = 220;
const double _minHeight = 140;

/// 标题栏、来源栏与内容区合计占用的高度
const double _cardChromeHeight = 96;

/// 内容区左右内边距合计
const double _bodyHorizontalPadding = 24;

// 以下排版参数与 SettingGraphOutlinePreview 保持一致
const double _previewFontSize = 12.5;
const double _previewLineHeight = 1.5;
const double _previewIndent = 14;
const double _previewRowGap = 5;

/// 折叠图标 18 加间距 6
const double _previewTextLeft = 24;
const double _noteFontSize = 11.5;
const double _noteLineHeight = 1.45;
const int _noteMaxLines = 4;
const double _attachmentGap = 5;
const double _imageMaxWidth = 150;
const double _imageMaxHeight = 110;

/// 纯文本卡片的自适应尺寸：宽度取最长行，高度按最终宽度换行后计算
Size settingGraphAutoSizeForText(TextStyle style, String content) {
  final String text = content.trim();
  if (text.isEmpty) return const Size(_minWidth, _minHeight);

  double widest = 0;
  for (final String line in text.split('\n')) {
    if (line.isEmpty) continue;
    widest = math.max(widest, _measure(line, style).width);
  }

  final double width = (widest + _bodyHorizontalPadding)
      .clamp(_minWidth, settingGraphAutoMaxWidth)
      .toDouble();
  final double textHeight = _measure(
    text,
    style,
    maxWidth: width - _bodyHorizontalPadding,
  ).height;
  return Size(
    width,
    (textHeight + _cardChromeHeight)
        .clamp(_minHeight, settingGraphAutoMaxHeight)
        .toDouble(),
  );
}

/// 大纲预览卡片的自适应尺寸，根节点自身内容仅在 [showSelfContent] 时计入
Size settingGraphAutoSizeForOutline(
  SettingGraphOutlineNode node, {
  required bool showSelfContent,
}) {
  final double width = (_intrinsicWidth(node, showSelfContent) +
          _bodyHorizontalPadding)
      .clamp(_minWidth, settingGraphAutoMaxWidth)
      .toDouble();
  final double textWidth = width - _bodyHorizontalPadding;
  double contentHeight = showSelfContent
      ? _attachmentsHeight(node, textWidth)
      : 0;
  contentHeight += _nodesHeight(node.children, 0, textWidth);
  return Size(
    width,
    (contentHeight + _cardChromeHeight)
        .clamp(_minHeight, settingGraphAutoMaxHeight)
        .toDouble(),
  );
}

Size _measure(String text, TextStyle style, {double? maxWidth}) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout(maxWidth: maxWidth ?? double.infinity);
  final Size size = painter.size;
  painter.dispose();
  return size;
}

TextStyle _outlineStyle(int headingLevel) => TextStyle(
  fontSize: _previewFontSize + outlineHeadingFontOffset(headingLevel),
  height: _previewLineHeight,
);

const TextStyle _noteStyle = TextStyle(
  fontSize: _noteFontSize,
  height: _noteLineHeight,
);

TextStyle _cellStyle(int headingLevel) => TextStyle(
  fontSize: _noteFontSize + outlineHeadingFontOffset(headingLevel),
  height: 1.35,
);

/// 内容区的理想宽度：取所有文本与附加内容中最宽的一项
double _intrinsicWidth(SettingGraphOutlineNode root, bool showSelfContent) {
  double widest = showSelfContent ? _attachmentsWidth(root) : 0;

  void visit(List<SettingGraphOutlineNode> nodes, int depth) {
    for (final node in nodes) {
      final double indent = depth * _previewIndent + _previewTextLeft;
      if (node.text.isNotEmpty) {
        widest = math.max(
          widest,
          indent + _measure(node.text, _outlineStyle(node.headingLevel)).width,
        );
      }
      widest = math.max(widest, indent + _attachmentsWidth(node));
      visit(node.children, depth + 1);
    }
  }

  visit(root.children, 0);
  return widest;
}

double _nodesHeight(
  List<SettingGraphOutlineNode> nodes,
  int depth,
  double maxWidth,
) {
  double height = 0;
  for (final node in nodes) {
    height += _nodeHeight(node, depth, maxWidth);
  }
  return height;
}

double _nodeHeight(
  SettingGraphOutlineNode node,
  int depth,
  double maxWidth,
) {
  final double textWidth = math.max(
    1,
    maxWidth - depth * _previewIndent - _previewTextLeft,
  );
  final TextStyle style = _outlineStyle(node.headingLevel);
  final double handleHeight = style.fontSize! * _previewLineHeight;
  final double textHeight = node.text.isEmpty
      ? 0
      : _measure(node.text, style, maxWidth: textWidth).height;
  final double attachments = _attachmentsHeight(node, textWidth);
  final double columnHeight =
      textHeight +
      (attachments > 0
          ? (node.text.isEmpty ? 0 : _attachmentGap) + attachments
          : 0);

  return math.max(handleHeight, columnHeight) +
      _previewRowGap +
      _nodesHeight(node.children, depth + 1, maxWidth);
}

double _attachmentsWidth(SettingGraphOutlineNode node) {
  double widest = 0;
  if (node.imagePath.isNotEmpty) widest = _imageMaxWidth;
  if (node.note.isNotEmpty) {
    widest = math.max(widest, _measure(node.note, _noteStyle).width);
  }
  if (node.table != null) {
    widest = math.max(widest, _tableWidth(node.table!));
  }
  return widest;
}

double _attachmentsHeight(SettingGraphOutlineNode node, double maxWidth) {
  double height = 0;
  if (node.imagePath.isNotEmpty) height += _imageMaxHeight + _attachmentGap;
  if (node.note.isNotEmpty) {
    final double noteHeight = _measure(
      node.note,
      _noteStyle,
      maxWidth: maxWidth,
    ).height;
    height +=
        math.min(noteHeight, _noteFontSize * _noteLineHeight * _noteMaxLines) +
        4;
  }
  if (node.table != null) height += _tableHeight(node.table!, maxWidth);
  return height;
}

/// 表格列宽固定时取总和，否则按每列最小可读宽度估算
double _tableWidth(OutlineTableData table) {
  if (table.columnWidths.length == table.columnCount) {
    return table.columnWidths.fold(0.0, (sum, width) => sum + width);
  }
  return table.columnCount * 60.0;
}

double _tableHeight(OutlineTableData table, double maxWidth) {
  if (table.rowCount == 0 || table.columnCount == 0) return 0;
  final double cellWidth = math.max(24, maxWidth / table.columnCount - 10);

  double height = 0;
  for (final List<OutlineTableCell> row in table.rows) {
    double rowHeight = 0;
    for (final OutlineTableCell cell in row) {
      rowHeight = math.max(
        rowHeight,
        _measure(cell.text, _cellStyle(cell.headingLevel), maxWidth: cellWidth)
            .height,
      );
    }
    height += rowHeight + 6;
  }
  return height;
}
