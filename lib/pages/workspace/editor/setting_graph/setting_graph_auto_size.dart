import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/pages/workspace/editor/utils/outline_text_style.dart';
import 'setting_graph_node.dart';
import 'setting_graph_outline_data.dart';

/// 引入内容时卡片自适应的宽高上限，超出部分由内容区滚动展示
const double settingGraphAutoMaxWidth = 420;
const double settingGraphAutoMaxHeight = 640;

const double _minHeight = 140;

/// 标题栏、分隔线与来源栏合计占用的高度
const double _cardChromeHeight =
    settingGraphCardHeaderHeight +
    settingGraphCardDividerHeight +
    settingGraphCardFooterHeight;

/// 内容区左右内边距合计
const double _bodyHorizontalPadding = 24;

/// 正文与大纲内容区的上下内边距
const double _textBodyPadding = 18;
const double _outlineBodyPadding = 16;

/// 卡片需要的高度超过约两个默认卡片高度时开始加宽
const double _widenHeight = settingGraphDefaultHeight * 2;

/// 每次加宽的步长
const double _widthStep = 40;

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
const double _imageMaxHeight = 110;

/// 纯文本卡片的自适应尺寸
Size settingGraphAutoSizeForText(TextStyle style, String content) {
  final String text = content.trim();
  if (text.isEmpty) return const Size(settingGraphDefaultWidth, _minHeight);

  return _fitSize(
    bodyPadding: _textBodyPadding,
    contentHeightAt: (width) => _measure(
      text,
      style,
      maxWidth: width - _bodyHorizontalPadding,
    ).height,
  );
}

/// 大纲预览卡片的自适应尺寸，根节点自身内容仅在 [showSelfContent] 时计入
Size settingGraphAutoSizeForOutline(
  SettingGraphOutlineNode node, {
  required bool showSelfContent,
}) {
  return _fitSize(
    bodyPadding: _outlineBodyPadding,
    contentHeightAt: (width) {
      final double textWidth = width - _bodyHorizontalPadding;
      double height = showSelfContent
          ? _attachmentsHeight(node, textWidth)
          : 0;
      return height + _nodesHeight(node.children, 0, textWidth);
    },
  );
}

/// 从默认宽度开始逐级加宽，直到所需高度落回阈值内或达到宽度上限
Size _fitSize({
  required double bodyPadding,
  required double Function(double width) contentHeightAt,
}) {
  double width = settingGraphDefaultWidth;
  double contentHeight = contentHeightAt(width);
  double totalHeight = contentHeight + _cardChromeHeight + bodyPadding;

  while (width < settingGraphAutoMaxWidth && totalHeight > _widenHeight) {
    width = math.min(width + _widthStep, settingGraphAutoMaxWidth);
    contentHeight = contentHeightAt(width);
    totalHeight = contentHeight + _cardChromeHeight + bodyPadding;
  }

  return Size(
    width,
    totalHeight.clamp(_minHeight, settingGraphAutoMaxHeight).toDouble(),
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

TextStyle _outlineStyle(int headingLevel) => settingGraphTextStyle(
  TextStyle(height: _previewLineHeight),
  fontSize: _previewFontSize + outlineHeadingFontOffset(headingLevel),
);

TextStyle get _noteStyle => settingGraphTextStyle(
  const TextStyle(height: _noteLineHeight),
  fontSize: _noteFontSize,
);

TextStyle _cellStyle(int headingLevel) => settingGraphTextStyle(
  const TextStyle(height: 1.35),
  fontSize: _noteFontSize + outlineHeadingFontOffset(headingLevel),
);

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
        math.min(noteHeight, _noteStyle.fontSize! * _noteLineHeight * _noteMaxLines) +
        4;
  }
  if (node.table != null) height += _tableHeight(node.table!, maxWidth);
  return height;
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
