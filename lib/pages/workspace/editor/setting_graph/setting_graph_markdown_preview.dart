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
  final ValueChanged<int>? onTapSourceOffset;

  @override
  State<SettingGraphMarkdownPreview> createState() =>
      _SettingGraphMarkdownPreviewState();
}

class _SettingGraphMarkdownPreviewState
    extends State<SettingGraphMarkdownPreview> {
  static final md.ExtensionSet _extensionSet = md.ExtensionSet(
    md.ExtensionSet.gitHubFlavored.blockSyntaxes,
    <md.InlineSyntax>[
      SettingGraphHtmlInlineSyntax(),
      ...md.ExtensionSet.gitHubFlavored.inlineSyntaxes,
    ],
  );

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
        onTapLink: (_, String? href, _) {
          if (href != null) unawaited(UrlOpener.open(href));
        },
      );
    }

    final Widget result = GestureDetector(
      onTapUp: (TapUpDetails details) {
        widget.onTapSourceOffset?.call(
          _sourceOffsetAt(details.localPosition) ?? widget.source.length,
        );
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
    final BoxHitTestResult hitTest = BoxHitTestResult();
    if (!root.hitTest(hitTest, position: localPosition)) return null;

    RenderParagraph? tapped;
    for (final HitTestEntry entry in hitTest.path) {
      if (entry.target is RenderParagraph) {
        tapped = entry.target as RenderParagraph;
        break;
      }
    }
    if (tapped == null) return null;

    final List<RenderParagraph> paragraphs = <RenderParagraph>[];
    void collect(RenderObject node) {
      if (node is RenderParagraph) paragraphs.add(node);
      node.visitChildren(collect);
    }
    collect(root);
    final int paragraphIndex = paragraphs.indexOf(tapped);
    if (paragraphIndex < 0) return null;

    final Offset paragraphOffset = tapped.globalToLocal(
      root.localToGlobal(localPosition),
    );
    final int textOffset = tapped.getPositionForOffset(paragraphOffset).offset;

    int cursor = 0;
    for (int i = 0; i <= paragraphIndex; i++) {
      final InlineSpan span = paragraphs[i].text;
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
      walk(span);

      int flat = 0;
      for (final TextSpan leaf in leaves) {
        final String text = leaf.text!;
        final int found = widget.source.indexOf(text, cursor);
        if (i == paragraphIndex && flat + text.length >= textOffset) {
          final int within = (textOffset - flat).clamp(0, text.length - 1);
          return (found < 0 ? cursor : found) + within;
        }
        flat += text.length;
        if (found >= 0) cursor = found + text.length;
      }
    }
    return null;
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

    final MarkdownStyleSheet sheet = MarkdownStyleSheet.fromTheme(
      theme,
    ).copyWith(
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
    sheet.styles['u'] = const TextStyle(decoration: TextDecoration.underline);
    sheet.styles['mark'] = TextStyle(
      backgroundColor: Colors.amber.withValues(alpha: 0.45),
      color: widget.textColor,
    );
    for (final Match match
        in SettingGraphHtmlInlineSyntax._fgPattern.allMatches(
          widget.source,
        )) {
      sheet.styles['qw-fg-${match.group(1)!.toUpperCase()}'] = style(
        13,
      ).copyWith(color: ColorUtils.parseHex('#${match.group(1)}'));
    }
    for (final Match match
        in SettingGraphHtmlInlineSyntax._bgPattern.allMatches(
          widget.source,
        )) {
      sheet.styles['qw-bg-${match.group(1)!.toUpperCase()}'] = style(
        13,
      ).copyWith(backgroundColor: ColorUtils.parseHex('#${match.group(1)}'));
    }
    return sheet;
  }
}
