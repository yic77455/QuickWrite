import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_mind_map_theme.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import '../../utils/outline_text_style.dart';

/// 导图深度对应的字号缩放：标题与一级保持原样，二级及更深统一缩小
double mindMapDepthFontScale(int depth) => depth >= 2 ? 0.8 : 1.0;

/// 根主题卡片颜色，按文件独立配置；未传主题配置时才回退到全局设置
Color? mindMapRootColor({OutlineMindMapTheme? theme}) {
  final String? hex = theme != null
      ? theme.rootColorHex
      : SettingsService.instance.mindMapRootColorHex;
  return hex == null ? null : ColorUtils.tryParseHex(hex);
}

/// 思维导图节点基础文字样式
///
/// 字号取大纲编辑器设置，标题级别在基础字号上叠加偏移；
/// 节点文字颜色优先使用节点自身的颜色。
TextStyle mindMapNodeTextStyle({
  required ColorScheme colorScheme,
  OutlineNode? node,
  bool isTitle = false,
  Color? textColor,
  int depth = 0,
  OutlineMindMapTheme? theme,
}) {
  final settings = SettingsService.instance;
  final Color? rootColor = isTitle ? mindMapRootColor(theme: theme) : null;
  final int level = node?.headingLevel ?? 0;
  double fontSize = isTitle
      ? settings.outlineFontSize + kOutlineTitleFontOffset
      : outlineHeadingFontSize(settings.outlineFontSize, level);
  // 二级及更深主题统一缩小字号，保持标题与一级主题原大小
  if (!isTitle && depth >= 2) {
    fontSize = math.max(10.0, fontSize * mindMapDepthFontScale(depth));
  }
  return TextStyle(
    inherit: false,
    fontFamily: settings.outlineFontFamily,
    fontSize: fontSize,
    fontWeight: isTitle ? FontWeight.w600 : FontWeight.w400,
    height: 1.4,
    // 行高余量上下均分，避免字形在行框内偏下
    leadingDistribution: TextLeadingDistribution.even,
    // inherit:false 的 TextStyle 必须带基线，否则 TextField 断言失败
    textBaseline: TextBaseline.alphabetic,
    color: isTitle
        ? (rootColor != null
            ? (ThemeData.estimateBrightnessForColor(rootColor) == Brightness.dark
                ? Colors.white
                : Colors.black87)
            : colorScheme.onInverseSurface)
        : (textColor ?? node?.foregroundColor ?? colorScheme.onSurface),
  );
}

/// 构建节点富文本
///
/// 按 [OutlineNode.styleRanges] 叠加加粗、斜体、下划线、删除线、
/// 字体颜色、字底颜色与关联文本样式。
TextSpan buildMindMapNodeTextSpan({
  required OutlineNode? node,
  required String text,
  required TextStyle baseStyle,
  required Color linkColor,
}) {
  if (node == null || node.styleRanges.isEmpty) {
    return TextSpan(text: text, style: baseStyle);
  }

  final List<TextSpan>? children = buildTextSpanFromRanges(
    text: text,
    baseStyle: baseStyle,
    ranges: node.styleRanges,
    resolveStyle: (base, flags) => defaultStyleResolver(base, flags, linkColor: linkColor),
  );
  if (children == null) return TextSpan(text: text, style: baseStyle);
  return TextSpan(style: baseStyle, children: children);
}

/// 在节点富文本上叠加查找匹配底色
///
/// [matches] 与 [currentMatchIndex] 使用节点本地偏移量，由编辑器按节点拆分后下发；
/// 非编辑态节点没有输入框的匹配绘制器，需要在这里直接着色。
TextSpan highlightMindMapFindMatches({
  required TextSpan base,
  required List<TextSelection> matches,
  required int currentMatchIndex,
  required Color matchColor,
  required Color currentMatchColor,
}) {
  if (matches.isEmpty) return base;

  // 富文本按样式分段，拍平为纯文本段后再按匹配边界重新切分
  final List<TextSpan> leaves = [];
  void collect(TextSpan span) {
    final String? text = span.text;
    if (text != null && text.isNotEmpty) {
      leaves.add(TextSpan(text: text, style: span.style));
    }
    for (final InlineSpan child in span.children ?? const <InlineSpan>[]) {
      if (child is TextSpan) collect(child);
    }
  }

  collect(base);
  if (leaves.isEmpty) return base;
  return TextSpan(
    style: base.style,
    children: FindMatchHighlighter.apply(
      spans: leaves,
      matches: matches,
      currentMatchIndex: currentMatchIndex,
      matchColor: matchColor,
      currentMatchColor: currentMatchColor,
    ),
  );
}
