import 'package:flutter/material.dart';
import 'markdown_source.dart';

/// 通用 Markdown 渲染样式
class QwMarkdownStyle {
  const QwMarkdownStyle({
    required this.paragraph,
    required this.h1,
    required this.h2,
    required this.h3,
    required this.h4,
    required this.h5,
    required this.h6,
    required this.emphasis,
    required this.strong,
    required this.codeSpan,
    required this.codeBlock,
    required this.blockquote,
    required this.tableHead,
    required this.tableBody,
    required this.link,
    required this.bullet,
    required this.highlightColor,
    required this.kbd,
    required this.subscript,
    required this.superscript,
    required this.mathInline,
    required this.mathBlock,
    this.blockSpacing = 6,
    this.listIndent = 16,
    this.paragraphPadding = EdgeInsets.zero,
    this.headingPadding = const EdgeInsets.only(top: 2, bottom: 4),
    this.codeBlockPadding = const EdgeInsets.symmetric(
      horizontal: 10,
      vertical: 8,
    ),
    this.codeBlockDecoration,
    this.blockquotePadding = const EdgeInsets.only(left: 10),
    this.blockquoteDecoration,
    this.tableBorder,
    this.tableCellPadding = const EdgeInsets.symmetric(
      horizontal: 6,
      vertical: 4,
    ),
    this.horizontalRuleColor,
    this.horizontalRuleThickness = 1,
    this.horizontalRulePadding = const EdgeInsets.symmetric(vertical: 8),
    this.softBreakAsNewline = false,
  });

  factory QwMarkdownStyle.fromTheme(ThemeData theme) {
    final ColorScheme scheme = theme.colorScheme;
    final TextStyle body = (theme.textTheme.bodyMedium ?? const TextStyle())
        .copyWith(height: 1.5);
    return QwMarkdownStyle(
      paragraph: body,
      h1: body.copyWith(
        fontSize: 20,
        fontWeight: FontWeight.w700,
        height: 1.35,
      ),
      h2: body.copyWith(fontSize: 17, fontWeight: FontWeight.w700, height: 1.4),
      h3: body.copyWith(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        height: 1.45,
      ),
      h4: body.copyWith(fontSize: 14, fontWeight: FontWeight.w600, height: 1.5),
      h5: body.copyWith(fontSize: 14, fontWeight: FontWeight.w600, height: 1.5),
      h6: body.copyWith(fontSize: 14, fontWeight: FontWeight.w600, height: 1.5),
      emphasis: body.copyWith(fontStyle: FontStyle.italic),
      strong: body.copyWith(fontWeight: FontWeight.w700),
      codeSpan: body.copyWith(
        fontFamily: 'monospace',
        fontSize: 13,
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
      ),
      codeBlock: body.copyWith(
        fontFamily: 'monospace',
        fontSize: 13,
        height: 1.45,
      ),
      blockquote: body.copyWith(color: scheme.onSurfaceVariant),
      tableHead: body.copyWith(fontWeight: FontWeight.w600),
      tableBody: body,
      link: body.copyWith(color: scheme.primary),
      bullet: body.copyWith(color: scheme.onSurfaceVariant),
      highlightColor: Colors.amber.withValues(alpha: 0.45),
      kbd: body.copyWith(
        fontFamily: 'monospace',
        fontSize: 11,
        fontWeight: FontWeight.w600,
        color: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.8),
      ),
      subscript: body.copyWith(fontSize: 11),
      superscript: body.copyWith(fontSize: 11),
      mathInline: body.copyWith(
        fontFamily: 'serif',
        fontStyle: FontStyle.italic,
        fontSize: 14,
      ),
      mathBlock: body.copyWith(
        fontFamily: 'serif',
        fontStyle: FontStyle.italic,
        fontSize: 16,
        height: 1.5,
      ),
      codeBlockDecoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: scheme.primary.withValues(alpha: 0.75),
            width: 2,
          ),
        ),
      ),
      tableBorder: TableBorder.all(color: scheme.outlineVariant, width: 0.5),
      horizontalRuleColor: scheme.outlineVariant.withValues(alpha: 0.6),
    );
  }

  final TextStyle paragraph;
  final TextStyle h1;
  final TextStyle h2;
  final TextStyle h3;
  final TextStyle h4;
  final TextStyle h5;
  final TextStyle h6;
  final TextStyle emphasis;
  final TextStyle strong;
  final TextStyle codeSpan;
  final TextStyle codeBlock;
  final TextStyle blockquote;
  final TextStyle tableHead;
  final TextStyle tableBody;
  final TextStyle link;
  final TextStyle bullet;
  final Color highlightColor;
  final TextStyle kbd;
  final TextStyle subscript;
  final TextStyle superscript;
  final TextStyle mathInline;
  final TextStyle mathBlock;

  final double blockSpacing;
  final double listIndent;
  final EdgeInsets paragraphPadding;
  final EdgeInsets headingPadding;
  final EdgeInsets codeBlockPadding;
  final BoxDecoration? codeBlockDecoration;
  final EdgeInsets blockquotePadding;
  final BoxDecoration? blockquoteDecoration;
  final TableBorder? tableBorder;
  final EdgeInsets tableCellPadding;
  final Color? horizontalRuleColor;
  final double horizontalRuleThickness;
  final EdgeInsets horizontalRulePadding;

  /// 段落内单个换行是否渲染为换行，默认折叠为空格
  final bool softBreakAsNewline;

  TextStyle headingStyle(int level) {
    return switch (level) {
      1 => h1,
      2 => h2,
      3 => h3,
      4 => h4,
      5 => h5,
      _ => h6,
    };
  }

  /// 把行内标记叠加到基础样式上
  TextStyle composeInline(TextStyle base, MarkdownInlineStyle flags) {
    TextStyle style = base;
    if (flags.bold) style = style.merge(strong);
    if (flags.italic) style = style.merge(emphasis);
    if (flags.code) style = style.merge(codeSpan);
    if (flags.kbd) style = style.merge(kbd);
    if (flags.subscript) style = style.merge(subscript);
    if (flags.superscript) style = style.merge(superscript);
    if (flags.math) style = style.merge(mathInline);
    if (flags.linkHref != null) style = style.merge(link);

    final String? color = flags.colorHex;
    if (color != null) style = style.copyWith(color: _parseHex(color));
    final String? background = flags.backgroundHex;
    if (background != null) {
      style = style.copyWith(backgroundColor: _parseHex(background));
    }
    if (flags.highlight) {
      style = style.copyWith(backgroundColor: highlightColor);
    }

    final List<TextDecoration> decorations = <TextDecoration>[];
    if (flags.strike) decorations.add(TextDecoration.lineThrough);
    if (flags.underline || flags.linkHref != null) {
      decorations.add(TextDecoration.underline);
    }
    if (decorations.isNotEmpty) {
      style = style.copyWith(decoration: TextDecoration.combine(decorations));
    }
    return style;
  }

  QwMarkdownStyle copyWith({
    TextStyle? paragraph,
    TextStyle? h1,
    TextStyle? h2,
    TextStyle? h3,
    TextStyle? h4,
    TextStyle? h5,
    TextStyle? h6,
    TextStyle? emphasis,
    TextStyle? strong,
    TextStyle? codeSpan,
    TextStyle? codeBlock,
    TextStyle? blockquote,
    TextStyle? tableHead,
    TextStyle? tableBody,
    TextStyle? link,
    TextStyle? bullet,
    Color? highlightColor,
    TextStyle? kbd,
    TextStyle? subscript,
    TextStyle? superscript,
    TextStyle? mathInline,
    TextStyle? mathBlock,
    double? blockSpacing,
    double? listIndent,
    EdgeInsets? paragraphPadding,
    EdgeInsets? headingPadding,
    EdgeInsets? codeBlockPadding,
    BoxDecoration? codeBlockDecoration,
    EdgeInsets? blockquotePadding,
    BoxDecoration? blockquoteDecoration,
    TableBorder? tableBorder,
    EdgeInsets? tableCellPadding,
    Color? horizontalRuleColor,
    double? horizontalRuleThickness,
    EdgeInsets? horizontalRulePadding,
    bool? softBreakAsNewline,
  }) {
    return QwMarkdownStyle(
      paragraph: paragraph ?? this.paragraph,
      h1: h1 ?? this.h1,
      h2: h2 ?? this.h2,
      h3: h3 ?? this.h3,
      h4: h4 ?? this.h4,
      h5: h5 ?? this.h5,
      h6: h6 ?? this.h6,
      emphasis: emphasis ?? this.emphasis,
      strong: strong ?? this.strong,
      codeSpan: codeSpan ?? this.codeSpan,
      codeBlock: codeBlock ?? this.codeBlock,
      blockquote: blockquote ?? this.blockquote,
      tableHead: tableHead ?? this.tableHead,
      tableBody: tableBody ?? this.tableBody,
      link: link ?? this.link,
      bullet: bullet ?? this.bullet,
      highlightColor: highlightColor ?? this.highlightColor,
      kbd: kbd ?? this.kbd,
      subscript: subscript ?? this.subscript,
      superscript: superscript ?? this.superscript,
      mathInline: mathInline ?? this.mathInline,
      mathBlock: mathBlock ?? this.mathBlock,
      blockSpacing: blockSpacing ?? this.blockSpacing,
      listIndent: listIndent ?? this.listIndent,
      paragraphPadding: paragraphPadding ?? this.paragraphPadding,
      headingPadding: headingPadding ?? this.headingPadding,
      codeBlockPadding: codeBlockPadding ?? this.codeBlockPadding,
      codeBlockDecoration: codeBlockDecoration ?? this.codeBlockDecoration,
      blockquotePadding: blockquotePadding ?? this.blockquotePadding,
      blockquoteDecoration: blockquoteDecoration ?? this.blockquoteDecoration,
      tableBorder: tableBorder ?? this.tableBorder,
      tableCellPadding: tableCellPadding ?? this.tableCellPadding,
      horizontalRuleColor: horizontalRuleColor ?? this.horizontalRuleColor,
      horizontalRuleThickness:
          horizontalRuleThickness ?? this.horizontalRuleThickness,
      horizontalRulePadding:
          horizontalRulePadding ?? this.horizontalRulePadding,
      softBreakAsNewline: softBreakAsNewline ?? this.softBreakAsNewline,
    );
  }

  static Color _parseHex(String hex) {
    final String value = hex.replaceAll('#', '');
    if (value.length == 8) {
      return Color(int.parse(value, radix: 16));
    }
    return Color(int.parse('FF$value', radix: 16));
  }
}
