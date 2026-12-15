import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'setting_graph_node.dart';

/// 卡片在低缩放下的草图：只保留底色、标题与正文条块，由画布一次性批量绘制。
///
/// 「适应画布」这类缩放下不再为每张卡片构建完整控件树（Markdown、大纲预览、
/// 滚动条、图片），因此绘制与布局成本与卡片数量基本无关。
NodeSketch settingGraphNodeSketch(
  GraphNode node,
  Size size,
  ColorScheme colorScheme,
) {
  final SettingGraphNodeType type = SettingGraphNodeType.fromValue(node.type);
  final Color? customColor = settingGraphNodeCardColor(node);
  final Color fill =
      customColor ?? settingGraphNodeDefaultCardColor(type, colorScheme);
  final Color accent = settingGraphCardAccent(type, customColor);
  final SettingGraphCardStyle cardStyle = settingGraphNodeCardStyle(node);
  final bool chromeHidden = settingGraphNodeChromeHidden(node);
  final bool minimal = cardStyle == SettingGraphCardStyle.minimal;
  final bool showChrome = !chromeHidden && !minimal;
  final bool showTitle = !chromeHidden;
  // 高度放不下分隔线时只画标题栏
  final bool compact =
      showChrome &&
      size.height <=
          settingGraphCardHeaderHeight + settingGraphCardDividerHeight;

  final List<SketchPart> parts = <SketchPart>[];
  const double pad = 12;
  final double footerHeight =
      showChrome &&
          !compact &&
          size.height >=
              settingGraphCardHeaderHeight + settingGraphCardFooterHeight &&
          _sourceLabelOf(node).isNotEmpty
      ? settingGraphCardFooterHeight
      : 0;

  final double bodyTop;
  if (compact) {
    _addHeader(parts, node, accent, colorScheme, size);
    bodyTop = settingGraphCardHeaderHeight;
  } else if (showChrome) {
    _addHeader(parts, node, accent, colorScheme, size);
    parts.add(
      SketchBar(
        Rect.fromLTWH(0, settingGraphCardHeaderHeight, size.width, 1),
        colorScheme.onSurface.withValues(alpha: 0.08),
      ),
    );
    bodyTop = settingGraphCardHeaderHeight + settingGraphCardDividerHeight;
  } else if (minimal && showTitle) {
    _addMinimalTitle(parts, node, colorScheme, size);
    bodyTop = 52;
  } else {
    bodyTop = 0;
  }

  final Rect body = Rect.fromLTRB(
    pad,
    bodyTop + 8,
    size.width - pad,
    size.height - footerHeight - 10,
  );
  if (body.width > 0 && body.height > 0) {
    _addBody(parts, node, type, accent, colorScheme, body);
  }
  if (footerHeight > 0) {
    _addFooter(parts, node, colorScheme, size, footerHeight);
  }

  return NodeSketch(
    fill: fill,
    radius: BorderRadius.circular(12),
    border: type == SettingGraphNodeType.text
        ? accent.withValues(alpha: 0.28)
        : colorScheme.outlineVariant.withValues(alpha: 0.65),
    parts: parts,
  );
}

/// 标题栏：图标块、标题与类型标签
void _addHeader(
  List<SketchPart> parts,
  GraphNode node,
  Color accent,
  ColorScheme colorScheme,
  Size size,
) {
  const double pad = 12;
  const double height = settingGraphCardHeaderHeight;
  parts.add(
    SketchBox(
      Rect.fromLTWH(pad, (height - 26) / 2, 26, 26),
      accent.withValues(alpha: 0.12),
      radius: BorderRadius.circular(7),
    ),
  );
  const double chipWidth = 30;
  final double titleLeft = pad + 26 + 9;
  final double titleRight = size.width - pad - chipWidth - 6;
  if (titleRight > titleLeft) {
    parts.add(
      SketchLabel(
        Rect.fromLTRB(titleLeft, 0, titleRight, height),
        settingGraphNodeTitle(node),
        _titleStyle(colorScheme),
        maxLines: 1,
      ),
    );
  }
  parts.add(
    SketchBox(
      Rect.fromLTWH(
        size.width - pad - chipWidth,
        (height - 16) / 2,
        chipWidth,
        16,
      ),
      accent.withValues(alpha: 0.1),
      radius: BorderRadius.circular(5),
    ),
  );
}

/// 极简风格：没有图标与标签，只在顶部放一行大标题
void _addMinimalTitle(
  List<SketchPart> parts,
  GraphNode node,
  ColorScheme colorScheme,
  Size size,
) {
  const double pad = 12;
  parts.add(
    SketchLabel(
      Rect.fromLTRB(pad, 12, size.width - pad, 12 + 30),
      settingGraphNodeTitle(node),
      _minimalTitleStyle(colorScheme),
      maxLines: 1,
    ),
  );
}

/// 内容区：图片占位、正文文字或若干条占位块
void _addBody(
  List<SketchPart> parts,
  GraphNode node,
  SettingGraphNodeType type,
  Color accent,
  ColorScheme colorScheme,
  Rect body,
) {
  if (type == SettingGraphNodeType.image) {
    parts.add(
      SketchBox(
        body,
        accent.withValues(alpha: 0.1),
        radius: BorderRadius.circular(8),
      ),
    );
    return;
  }

  final String content = _sketchContent(node);
  if (content.isNotEmpty) {
    parts.add(
      SketchText(body, content, _bodyStyle(colorScheme), maxLines: null),
    );
    return;
  }

  // 无正文（如引用大纲的卡片）时用占位条示意
  final Color barColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.2);
  final double lineHeight = settingGraphFontSize(12) * 1.55;
  const List<double> widths = <double>[1, 0.94, 0.86, 0.6];
  for (int i = 0; i < widths.length; i++) {
    final double top = body.top + i * lineHeight;
    if (top + lineHeight > body.bottom) break;
    parts.add(
      SketchBar(
        Rect.fromLTWH(body.left, top + 3, body.width * widths[i], 7),
        barColor,
      ),
    );
  }
}

/// 底部来源栏
void _addFooter(
  List<SketchPart> parts,
  GraphNode node,
  ColorScheme colorScheme,
  Size size,
  double footerHeight,
) {
  final Rect rect = Rect.fromLTWH(
    0,
    size.height - footerHeight,
    size.width,
    footerHeight,
  );
  parts.add(SketchBox(rect, colorScheme.onSurface.withValues(alpha: 0.03)));
  parts.add(
    SketchText(
      Rect.fromLTRB(
        rect.left + 12,
        rect.top + 9,
        rect.right - 12,
        rect.bottom - 9,
      ),
      _sourceLabelOf(node),
      _footerStyle(colorScheme),
      maxLines: 1,
    ),
  );
}

String _sourceLabelOf(GraphNode node) =>
    settingGraphNodeSourceLabel(node).trim();

/// 草图只画得下前若干行，截断长正文以限制布局开销
String _sketchContent(GraphNode node) {
  final String content = settingGraphNodeContent(node).trim();
  return content.length > 600 ? content.substring(0, 600) : content;
}

TextStyle _titleStyle(ColorScheme colorScheme) => settingGraphTextStyle(
  TextStyle(fontWeight: FontWeight.w600, color: colorScheme.onSurface),
  fontSize: 14,
);

TextStyle _minimalTitleStyle(ColorScheme colorScheme) => settingGraphTextStyle(
  TextStyle(
    fontWeight: FontWeight.w700,
    height: 1.25,
    color: colorScheme.onSurface,
  ),
  fontSize: 22,
);

TextStyle _bodyStyle(ColorScheme colorScheme) => settingGraphTextStyle(
  TextStyle(color: colorScheme.onSurfaceVariant, height: 1.55),
  fontSize: 12,
);

TextStyle _footerStyle(ColorScheme colorScheme) => settingGraphTextStyle(
  TextStyle(color: colorScheme.onSurfaceVariant),
  fontSize: 11,
);
