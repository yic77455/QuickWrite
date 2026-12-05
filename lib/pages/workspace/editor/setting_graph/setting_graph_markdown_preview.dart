import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:markdown/markdown.dart' as md;
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/url_opener.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_node.dart';

/// 把 <u>、<mark>、<span style="color/background-color"> 解析成带样式节点
class SettingGraphHtmlInlineSyntax extends md.InlineSyntax {
  SettingGraphHtmlInlineSyntax()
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

/// ==高亮== 简写，转成 mark 节点
class SettingGraphHighlightSyntax extends md.InlineSyntax {
  SettingGraphHighlightSyntax()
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

/// 用 builders 给自定义行内标签加样式，避免 styleSheet 动态条目在 merge 时丢失
class _SettingGraphInlineStyleBuilder extends MarkdownElementBuilder {
  _SettingGraphInlineStyleBuilder();

  static const String _fgPrefix = 'qw-fg-';
  static const String _bgPrefix = 'qw-bg-';

  @override
  Widget? visitElementAfterWithContext(
    BuildContext context,
    md.Element element,
    TextStyle? preferredStyle,
    TextStyle? parentStyle,
  ) {
    final TextStyle base =
        parentStyle ??
        preferredStyle ??
        const TextStyle(fontSize: 13, height: 1.55);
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

/// 文本卡片的 Markdown 预览
class SettingGraphMarkdownPreview extends StatefulWidget {
  const SettingGraphMarkdownPreview({
    super.key,
    required this.source,
    required this.textColor,
    required this.hintColor,
    this.onTapSourceOffset,
  });

  final String source;
  final Color textColor;
  final Color hintColor;
  final ValueChanged<int?>? onTapSourceOffset;

  @override
  State<SettingGraphMarkdownPreview> createState() =>
      SettingGraphMarkdownPreviewState();
}

class SettingGraphMarkdownPreviewState
    extends State<SettingGraphMarkdownPreview> {
  static final md.ExtensionSet _extensionSet = md.ExtensionSet(
    md.ExtensionSet.gitHubFlavored.blockSyntaxes,
    <md.InlineSyntax>[
      SettingGraphHtmlInlineSyntax(),
      SettingGraphHighlightSyntax(),
      ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
    ],
  );
  static final RegExp _hexColorPattern = RegExp(r'#([0-9a-fA-F]{6})');

  Widget? _cached;
  String? _cachedSource;
  ThemeData? _cachedTheme;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    if (_cached != null &&
        _cachedSource == widget.source &&
        identical(_cachedTheme, theme)) {
      return _cached!;
    }

    final Widget content;
    if (widget.source.trim().isEmpty) {
      content = Text(
        '输入文本内容',
        style: settingGraphTextStyle(
          TextStyle(color: widget.hintColor, height: 1.55),
          fontSize: 13,
        ),
      );
    } else {
      final MarkdownStyleSheet sheet = _buildStyleSheet(theme);
      content = MarkdownBody(
        data: widget.source,
        selectable: false,
        styleSheet: sheet,
        extensionSet: _extensionSet,
        builders: _buildElementBuilders(),
        onTapLink: (_, String? href, _) {
          if (href != null) unawaited(UrlOpener.open(href));
        },
      );
    }

    final Widget result = GestureDetector(
      onTapUp: (TapUpDetails details) {
        widget.onTapSourceOffset?.call(_sourceOffsetAt(details.localPosition));
      },
      child: content,
    );
    _cached = result;
    _cachedSource = widget.source;
    _cachedTheme = theme;
    return result;
  }

  /// 把预览里的点击位置换算回 Markdown 源码偏移
  int? _sourceOffsetAt(Offset localPosition) {
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null || !root.size.contains(localPosition)) return null;
    final List<_LeafMap> maps = _leafMaps(root);
    if (maps.isEmpty) return null;

    final BoxHitTestResult hitTest = BoxHitTestResult();
    RenderParagraph? tapped;
    if (root.hitTest(hitTest, position: localPosition)) {
      for (final HitTestEntry entry in hitTest.path) {
        if (entry.target is RenderParagraph) {
          tapped = entry.target as RenderParagraph;
          break;
        }
      }
    }

    // 点在段落文字之后的空白处：落到该段落最后一个文本片段末尾
    if (tapped != null) {
      final Offset paragraphOffset = tapped.globalToLocal(
        root.localToGlobal(localPosition),
      );
      final int textOffset = tapped
          .getPositionForOffset(paragraphOffset)
          .offset;
      _LeafMap? lastInParagraph;
      for (final _LeafMap leaf in maps) {
        if (!identical(leaf.paragraph, tapped)) continue;
        lastInParagraph = leaf;
        if (leaf.flatStart + leaf.length <= textOffset) continue;
        final int within = (textOffset - leaf.flatStart).clamp(
          0,
          leaf.length - 1,
        );
        return leaf.sourceStart + within;
      }
      if (lastInParagraph != null) return lastInParagraph.sourceEnd;
    }

    // 点在两段之间或内边距等没有段落的地方：取距离最近的文本片段末尾
    _LeafMap? nearest;
    double bestDistance = double.infinity;
    for (final _LeafMap leaf in maps) {
      final Offset caretOffset = leaf.paragraph.getOffsetForCaret(
        TextPosition(offset: leaf.flatStart + leaf.length - 1),
        Rect.zero,
      );
      final Offset point = root.globalToLocal(
        leaf.paragraph.localToGlobal(caretOffset),
      );
      final double distance =
          (point.dx - localPosition.dx).abs() +
          (point.dy - localPosition.dy).abs() * 2;
      if (distance < bestDistance) {
        bestDistance = distance;
        nearest = leaf;
      }
    }
    return nearest?.sourceEnd;
  }

  /// 按源码偏移反查预览中的纵坐标，供退出编辑时还原视口
  double? localYForSourceOffset(int sourceOffset) {
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null) return null;
    final List<_LeafMap> maps = _leafMaps(root);
    if (maps.isEmpty) return null;

    // 空行、段末等落在标记之间的偏移，归到最近的文本片段而不是文末
    _LeafMap target = maps.first;
    int within = 0;
    int bestDistance = 1 << 30;
    for (final _LeafMap leaf in maps) {
      if (sourceOffset >= leaf.sourceStart && sourceOffset < leaf.sourceEnd) {
        target = leaf;
        within = (sourceOffset - leaf.sourceStart).clamp(0, leaf.length - 1);
        break;
      }
      final int distance = sourceOffset < leaf.sourceStart
          ? leaf.sourceStart - sourceOffset
          : sourceOffset - leaf.sourceEnd;
      if (distance < bestDistance) {
        bestDistance = distance;
        target = leaf;
        within = sourceOffset < leaf.sourceStart ? 0 : leaf.length - 1;
      }
    }
    final Offset offset = target.paragraph.getOffsetForCaret(
      TextPosition(offset: target.flatStart + within),
      Rect.zero,
    );
    return root.globalToLocal(target.paragraph.localToGlobal(offset)).dy;
  }

  List<_LeafMap> _leafMaps(RenderBox root) {
    final List<RenderParagraph> paragraphs = <RenderParagraph>[];
    void collect(RenderObject node) {
      if (node is RenderParagraph) paragraphs.add(node);
      node.visitChildren(collect);
    }

    collect(root);

    final List<_LeafMap> maps = <_LeafMap>[];
    int cursor = 0;
    for (final RenderParagraph paragraph in paragraphs) {
      final List<TextSpan> leaves = <TextSpan>[];
      void walk(InlineSpan current) {
        if (current is TextSpan) {
          if (current.text != null && current.text!.isNotEmpty) {
            leaves.add(current);
          }
          for (final InlineSpan child in current.children ?? const []) {
            walk(child);
          }
        }
      }

      walk(paragraph.text);

      int flat = 0;
      for (final TextSpan leaf in leaves) {
        final String text = leaf.text!;
        final int found = widget.source.indexOf(text, cursor);
        final int sourceStart = found < 0 ? cursor : found;
        maps.add(
          _LeafMap(
            paragraph,
            sourceStart,
            sourceStart + text.length,
            flat,
            text.length,
          ),
        );
        flat += text.length;
        if (found >= 0) cursor = found + text.length;
      }
    }
    return maps;
  }

  MarkdownStyleSheet _buildStyleSheet(ThemeData theme) {
    TextStyle style(
      double size, {
      FontWeight? fontWeight,
      FontStyle? fontStyle,
      TextDecoration? decoration,
    }) => settingGraphTextStyle(
      TextStyle(
        color: widget.textColor,
        height: 1.55,
        fontWeight: fontWeight,
        fontStyle: fontStyle,
        decoration: decoration,
      ),
      fontSize: size,
    );

    final MarkdownStyleSheet sheet = MarkdownStyleSheet.fromTheme(theme)
        .copyWith(
          p: style(13),
          h1: style(19, fontWeight: FontWeight.w700),
          h2: style(16, fontWeight: FontWeight.w700),
          h3: style(14, fontWeight: FontWeight.w700),
          h4: style(13, fontWeight: FontWeight.w600),
          h5: style(13, fontWeight: FontWeight.w600),
          h6: style(13, fontWeight: FontWeight.w600),
          em: style(13, fontStyle: FontStyle.italic),
          strong: style(13, fontWeight: FontWeight.bold),
          del: style(13, decoration: TextDecoration.lineThrough),
          code: settingGraphTextStyle(
            TextStyle(
              color: widget.textColor,
              fontFamily: 'monospace',
              height: 1.45,
            ),
            fontSize: 12,
          ),
          blockquote: style(13),
        );
    return sheet;
  }

  Map<String, MarkdownElementBuilder> _buildElementBuilders() {
    final _SettingGraphInlineStyleBuilder builder =
        _SettingGraphInlineStyleBuilder();
    final Map<String, MarkdownElementBuilder> builders =
        <String, MarkdownElementBuilder>{'u': builder, 'mark': builder};
    for (final Match match in _hexColorPattern.allMatches(widget.source)) {
      final String hex = match.group(1)!.toUpperCase();
      builders['qw-fg-$hex'] = builder;
      builders['qw-bg-$hex'] = builder;
    }
    return builders;
  }
}

class _LeafMap {
  const _LeafMap(
    this.paragraph,
    this.sourceStart,
    this.sourceEnd,
    this.flatStart,
    this.length,
  );

  final RenderParagraph paragraph;
  final int sourceStart;
  final int sourceEnd;
  final int flatStart;
  final int length;
}
