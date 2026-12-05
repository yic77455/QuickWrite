import 'package:flutter/material.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:quick_write/core/utils/color_utils.dart';

/// 自定义 Markdown 语法：`<kbd>` 键帽、常见行内 HTML、`==高亮==`
///
/// 自定义语法需排在 GFM 内置语法之前，否则行内 HTML 会被当作普通文本。
final md.ExtensionSet markdownExtensionSet = md.ExtensionSet(
  md.ExtensionSet.gitHubFlavored.blockSyntaxes,
  <md.InlineSyntax>[
    MarkdownKbdSyntax(),
    MarkdownHtmlInlineSyntax(),
    MarkdownHighlightSyntax(),
    ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
  ],
);

/// 自定义标签对应的元素构建器
///
/// `<span style>` 的颜色标签按文本内容动态注册，因此需传入 [source]。
Map<String, MarkdownElementBuilder> markdownBuilders(String source) {
  final styleBuilder = _MarkdownInlineStyleBuilder();
  final builders = <String, MarkdownElementBuilder>{
    'kbd': MarkdownKbdBuilder(),
    'u': styleBuilder,
    'mark': styleBuilder,
  };
  for (final match in _hexColorPattern.allMatches(source)) {
    final hex = match.group(1)!.toUpperCase();
    builders['qw-fg-$hex'] = styleBuilder;
    builders['qw-bg-$hex'] = styleBuilder;
  }
  return builders;
}

final RegExp _hexColorPattern = RegExp(r'#([0-9a-fA-F]{6})');

/// 把 `<kbd>…</kbd>` 解析成 kbd 元素
class MarkdownKbdSyntax extends md.InlineSyntax {
  MarkdownKbdSyntax()
    : super(r'<kbd>([^<]+)</kbd>', startCharacter: 0x3C, caseSensitive: false);

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    parser.addNode(md.Element('kbd', <md.Node>[md.Text(match.group(1)!)]));
    return true;
  }
}

/// 把 `<u>`、`<mark>`、`<span style="color/background-color">` 解析成带样式节点
class MarkdownHtmlInlineSyntax extends md.InlineSyntax {
  MarkdownHtmlInlineSyntax()
    : super(
        r'<u>(.*?)</u>|<mark>(.*?)</mark>|<span\s+style\s*=\s*["\x27]?([^>"\x27]*)["\x27]?\s*>(.*?)</span>',
        startCharacter: 0x3C,
        caseSensitive: false,
      );

  static final RegExp _fgPattern = RegExp(
    r'(?:^|;)\s*color\s*:\s*#([0-9a-fA-F]{6})',
  );
  static final RegExp _bgPattern = RegExp(
    r'(?:^|;)\s*background(?:-color)?\s*:\s*#([0-9a-fA-F]{6})',
  );
  static final md.Document _innerDocument = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
  );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final String? underline = match.group(1);
    final String? mark = match.group(2);
    if (underline != null) {
      parser.addNode(md.Element('u', _innerDocument.parseInline(underline)));
      return true;
    }
    if (mark != null) {
      parser.addNode(md.Element('mark', _innerDocument.parseInline(mark)));
      return true;
    }

    final String? style = match.group(3);
    final String? content = match.group(4);
    if (style == null || content == null) return false;
    final String? foreground = _colorOf(_fgPattern, style);
    final String? background = _colorOf(_bgPattern, style);
    if (foreground == null && background == null) {
      parser.addNode(md.Text(match.group(0)!));
      return true;
    }

    List<md.Node> children = _innerDocument.parseInline(content);
    if (foreground != null) {
      children = <md.Node>[md.Element('qw-fg-$foreground', children)];
    }
    if (background != null) {
      children = <md.Node>[md.Element('qw-bg-$background', children)];
    }
    parser.addNode(children.single);
    return true;
  }

  static String? _colorOf(RegExp pattern, String style) =>
      pattern.firstMatch(style)?.group(1)?.toUpperCase();
}

/// `==高亮==` 简写，转成 mark 节点
class MarkdownHighlightSyntax extends md.InlineSyntax {
  MarkdownHighlightSyntax()
    : super(r'==(.*?)==', startCharacter: 0x3D, caseSensitive: false);

  static final md.Document _innerDocument = md.Document(
    extensionSet: md.ExtensionSet.gitHubFlavored,
  );

  @override
  bool onMatch(md.InlineParser parser, Match match) {
    final String? content = match.group(1);
    if (content == null) return false;
    parser.addNode(md.Element('mark', _innerDocument.parseInline(content)));
    return true;
  }
}

/// 把 kbd 元素渲染成键帽样式
class MarkdownKbdBuilder extends MarkdownElementBuilder {
  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final base =
        parentStyle ?? preferredStyle ?? DefaultTextStyle.of(context).style;
    final colorScheme = Theme.of(context).colorScheme;

    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.6,
                ),
                border: Border.all(
                  color: colorScheme.outlineVariant,
                  width: 0.8,
                ),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                element.textContent,
                style: base.copyWith(
                  fontFamily: 'monospace',
                  fontSize: (base.fontSize ?? 12) - 1,
                  height: 1.2,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 给自定义行内标签加样式
///
/// 用 builders 而非 styleSheet 动态条目，避免 merge 时样式丢失。
class _MarkdownInlineStyleBuilder extends MarkdownElementBuilder {
  static const String _fgPrefix = 'qw-fg-';
  static const String _bgPrefix = 'qw-bg-';

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final base =
        parentStyle ?? preferredStyle ?? DefaultTextStyle.of(context).style;
    return RichText(text: _span(element, base), textAlign: TextAlign.start);
  }

  InlineSpan _span(md.Node node, TextStyle style) {
    if (node is md.Text) return TextSpan(text: node.text, style: style);
    if (node is! md.Element) {
      return TextSpan(text: node.textContent, style: style);
    }
    final TextStyle next = _applyTag(node.tag, style);
    return TextSpan(
      style: next,
      children: [
        for (final md.Node child in node.children ?? const <md.Node>[])
          _span(child, next),
      ],
    );
  }

  TextStyle _applyTag(String tag, TextStyle style) {
    switch (tag) {
      case 'u':
        return style.copyWith(decoration: TextDecoration.underline);
      case 'mark':
        return style.copyWith(
          backgroundColor: Colors.amber.withValues(alpha: 0.45),
        );
      case 'strong':
        return style.copyWith(fontWeight: FontWeight.bold);
      case 'em':
        return style.copyWith(fontStyle: FontStyle.italic);
      case 'del':
        return style.copyWith(decoration: TextDecoration.lineThrough);
      case 'code':
        return style.copyWith(fontFamily: 'monospace');
      default:
        if (tag.startsWith(_fgPrefix)) {
          return style.copyWith(
            color: ColorUtils.parseHex('#${tag.substring(_fgPrefix.length)}'),
          );
        }
        if (tag.startsWith(_bgPrefix)) {
          return style.copyWith(
            backgroundColor: ColorUtils.parseHex(
              '#${tag.substring(_bgPrefix.length)}',
            ),
          );
        }
        return style;
    }
  }
}
