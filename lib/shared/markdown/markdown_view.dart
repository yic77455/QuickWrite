import 'dart:convert';
import 'package:dart_markdown/dart_markdown.dart' as md;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_math_fork/flutter_math.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'markdown_network_image.dart';
import 'markdown_parser.dart';
import 'markdown_source.dart';
import 'markdown_style.dart';

/// 通用 Markdown 预览
///
/// 完整支持 CommonMark / GFM，并保留源码区间；[QwMarkdownViewState.sourceOffsetAt]
/// 与 [QwMarkdownViewState.localYForSourceOffset] 用于预览态与编辑态之间的精确定位。
class QwMarkdownView extends StatefulWidget {
  const QwMarkdownView({
    super.key,
    required this.source,
    required this.style,
    this.highlightKeyword,
    this.highlightOccurrence = 0,
    this.onTapSourceOffset,
    this.onTapLink,
    this.placeholder,
  });

  final String source;
  final QwMarkdownStyle style;
  final String? highlightKeyword;
  final int highlightOccurrence;
  final ValueChanged<int?>? onTapSourceOffset;
  final ValueChanged<String>? onTapLink;
  final Widget? placeholder;

  @override
  State<QwMarkdownView> createState() => QwMarkdownViewState();
}

class QwMarkdownViewState extends State<QwMarkdownView> {
  _MarkdownRenderResult? _result;
  String? _resultSource;
  QwMarkdownStyle? _resultStyle;
  List<md.Node>? _nodes;
  String? _nodesSource;

  final List<TapGestureRecognizer> _recognizers = <TapGestureRecognizer>[];

  List<Rect> _highlightRects = const <Rect>[];
  List<Rect> _currentHighlightRects = const <Rect>[];
  String? _measuredKeyword;
  bool _measureScheduled = false;

  List<List<Rect>>? _cachedGroups;
  String? _cachedGroupsKeyword;
  double? _cachedGroupsWidth;
  int _cachedGroupsRunCount = -1;
  int _reloadVersion = 0;

  List<MarkdownTextRun> get _runs => _result?.runs ?? const <MarkdownTextRun>[];

  @override
  void didUpdateWidget(covariant QwMarkdownView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.source != oldWidget.source) _reloadVersion++;
  }

  @override
  void dispose() {
    _disposeRecognizers();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final _MarkdownRenderResult result = _resultFor();
    final String? keyword = widget.highlightKeyword;
    final bool hasHighlight = keyword != null && keyword.isNotEmpty;

    Widget content = widget.source.trim().isEmpty
        ? (widget.placeholder ?? const SizedBox.shrink())
        : result.content;

    if (widget.onTapSourceOffset != null) {
      content = GestureDetector(
        onTapUp: (TapUpDetails details) => widget.onTapSourceOffset?.call(
          _offsetAtLocal(details.localPosition),
        ),
        child: content,
      );
    }

    if (hasHighlight) _scheduleMeasure(keyword);
    // 高亮垫在文字下方；无高亮时保持同一结构，避免 GlobalKey 换位
    return RepaintBoundary(
      child: Stack(
        children: <Widget>[
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _HighlightPainter(
                  rects: hasHighlight && _measuredKeyword == keyword
                      ? _highlightRects
                      : const <Rect>[],
                  currentRects: hasHighlight && _measuredKeyword == keyword
                      ? _currentHighlightRects
                      : const <Rect>[],
                  color: FindMatchHighlighter.getMatchColor(context),
                  currentColor: FindMatchHighlighter.getCurrentMatchColor(
                    context,
                  ).withValues(alpha: 0.5),
                ),
              ),
            ),
          ),
          content,
        ],
      ),
    );
  }

  /// 把预览中的点击位置换算回源码偏移
  int? sourceOffsetAt(Offset globalPosition) {
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null || !root.attached) return null;
    return _offsetAtLocal(root.globalToLocal(globalPosition));
  }

  /// 当前命中在预览中的局部纵坐标
  double? highlightLocalY(int occurrence) {
    final String? keyword = widget.highlightKeyword;
    if (keyword == null || keyword.isEmpty) return null;
    final List<List<Rect>> groups = _highlightGroupsOf(keyword);
    if (groups.isEmpty) return null;
    final List<Rect> rects = groups[occurrence.clamp(0, groups.length - 1)];
    return rects.isEmpty ? null : rects.first.top;
  }

  /// 按源码偏移反查预览中的纵坐标
  double? localYForSourceOffset(int sourceOffset) {
    final List<MarkdownTextRun> runs = _runs;
    if (runs.isEmpty) return null;

    MarkdownTextRun target = runs.first;
    int bestDistance = 1 << 30;
    for (final MarkdownTextRun run in runs) {
      if (sourceOffset >= run.sourceStart && sourceOffset <= run.sourceEnd) {
        target = run;
        bestDistance = 0;
        break;
      }
      final int distance = sourceOffset < run.sourceStart
          ? run.sourceStart - sourceOffset
          : sourceOffset - run.sourceEnd;
      if (distance < bestDistance) {
        bestDistance = distance;
        target = run;
      }
    }

    final RenderParagraph? paragraph = _paragraphOf(target);
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (paragraph == null || root == null) return null;
    final Offset caret = paragraph.getOffsetForCaret(
      TextPosition(offset: target.flatOffsetForSource(sourceOffset)),
      Rect.zero,
    );
    return root.globalToLocal(paragraph.localToGlobal(caret)).dy;
  }

  _MarkdownRenderResult _resultFor() {
    final _MarkdownRenderResult? cached = _result;
    if (cached != null &&
        _resultSource == widget.source &&
        identical(_resultStyle, widget.style)) {
      return cached;
    }

    _disposeRecognizers();
    _cachedGroups = null;
    _cachedGroupsKeyword = null;
    _cachedGroupsWidth = null;
    _cachedGroupsRunCount = -1;
    if (_nodes == null || _nodesSource != widget.source) {
      _nodes = parseQwMarkdown(widget.source);
      _nodesSource = widget.source;
    }
    final _MarkdownRenderer renderer = _MarkdownRenderer(
      style: widget.style,
      theme: Theme.of(context),
      source: widget.source,
      onTapLink: widget.onTapLink,
      recognizerFactory: widget.onTapLink == null ? null : _createRecognizer,
      reloadVersion: _reloadVersion,
    );
    final Widget content = renderer.build(_nodes!);
    _resultSource = widget.source;
    _resultStyle = widget.style;
    return _result = _MarkdownRenderResult(
      content: content,
      runs: renderer.runs,
    );
  }

  TapGestureRecognizer _createRecognizer(String href) {
    final TapGestureRecognizer recognizer = TapGestureRecognizer()
      ..onTap = () => widget.onTapLink?.call(href);
    _recognizers.add(recognizer);
    return recognizer;
  }

  void _disposeRecognizers() {
    for (final TapGestureRecognizer recognizer in _recognizers) {
      recognizer.dispose();
    }
    _recognizers.clear();
  }

  int? _offsetAtLocal(Offset local) {
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null || !root.attached) return null;

    MarkdownTextRun? nearest;
    Rect? nearestRect;
    double bestDistance = double.infinity;
    for (final MarkdownTextRun run in _runs) {
      final RenderParagraph? paragraph = _paragraphOf(run);
      if (paragraph == null || !paragraph.attached) continue;
      final Rect rect = MatrixUtils.transformRect(
        paragraph.getTransformTo(root),
        Offset.zero & paragraph.size,
      );
      if (rect.width <= 0 || rect.height <= 0) continue;

      if (rect.contains(local)) {
        final Offset localInParagraph = paragraph.globalToLocal(
          root.localToGlobal(local),
        );
        final int flat = paragraph
            .getPositionForOffset(localInParagraph)
            .offset;
        return run.sourceOffsetAt(flat);
      }

      final double dx = local.dx < rect.left
          ? rect.left - local.dx
          : (local.dx > rect.right ? local.dx - rect.right : 0);
      final double dy = local.dy < rect.top
          ? rect.top - local.dy
          : (local.dy > rect.bottom ? local.dy - rect.bottom : 0);
      final double distance = dx + dy * 2;
      if (distance < bestDistance) {
        bestDistance = distance;
        nearest = run;
        nearestRect = rect;
      }
    }

    if (nearest == null || nearestRect == null) return null;
    final bool before =
        local.dy < nearestRect.center.dy ||
        (local.dy <= nearestRect.bottom && local.dx < nearestRect.left);
    return before
        ? nearest.sourceOffsetAt(0)
        : nearest.sourceOffsetAt(nearest.length);
  }

  RenderParagraph? _paragraphOf(MarkdownTextRun run) {
    final BuildContext? runContext = run.key.currentContext;
    final RenderObject? render = runContext?.findRenderObject();
    return render is RenderParagraph ? render : null;
  }

  void _scheduleMeasure(String keyword) {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final String? current = widget.highlightKeyword;
      if (current == null || current.isEmpty) {
        if (_highlightRects.isNotEmpty) {
          setState(() {
            _highlightRects = const <Rect>[];
            _currentHighlightRects = const <Rect>[];
            _measuredKeyword = null;
          });
        }
        return;
      }
      final List<List<Rect>> groups = _highlightGroupsOf(current);
      final List<Rect> rects = <Rect>[
        for (final List<Rect> group in groups) ...group,
      ];
      final List<Rect> currentRects = groups.isEmpty
          ? const <Rect>[]
          : groups[widget.highlightOccurrence.clamp(0, groups.length - 1)];
      if (_measuredKeyword != current ||
          !listEquals(rects, _highlightRects) ||
          !listEquals(currentRects, _currentHighlightRects)) {
        setState(() {
          _highlightRects = rects;
          _currentHighlightRects = currentRects;
          _measuredKeyword = current;
        });
      }
    });
  }

  List<List<Rect>> _highlightGroupsOf(String keyword) {
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null || !root.attached) return const <List<Rect>>[];

    final List<MarkdownTextRun> runs = _runs;
    final double width = root.size.width;
    final List<List<Rect>>? cached = _cachedGroups;
    if (cached != null &&
        _cachedGroupsKeyword == keyword &&
        _cachedGroupsWidth == width &&
        _cachedGroupsRunCount == runs.length) {
      return cached;
    }

    final List<List<Rect>> groups = <List<Rect>>[];
    for (final MarkdownTextRun run in runs) {
      final RenderParagraph? paragraph = _paragraphOf(run);
      if (paragraph == null || !paragraph.attached) continue;
      final String text = run.text;
      int searchStart = 0;
      while (true) {
        final int index = text.indexOf(keyword, searchStart);
        if (index < 0) break;
        final List<Rect> rects = <Rect>[];
        for (final TextBox box in paragraph.getBoxesForSelection(
          TextSelection(
            baseOffset: index,
            extentOffset: index + keyword.length,
          ),
        )) {
          final Rect rect = MatrixUtils.transformRect(
            paragraph.getTransformTo(root),
            box.toRect(),
          );
          if (rect.width > 0.1) rects.add(rect);
        }
        if (rects.isNotEmpty) groups.add(rects);
        searchStart = index + keyword.length;
      }
    }
    _cachedGroups = groups;
    _cachedGroupsKeyword = keyword;
    _cachedGroupsWidth = width;
    _cachedGroupsRunCount = runs.length;
    return groups;
  }
}

class _MarkdownRenderResult {
  const _MarkdownRenderResult({required this.content, required this.runs});

  final Widget content;
  final List<MarkdownTextRun> runs;
}

/// AST → Flutter 控件
class _MarkdownRenderer {
  _MarkdownRenderer({
    required this.style,
    required this.theme,
    required this.source,
    required this.onTapLink,
    required this.recognizerFactory,
    this.reloadVersion = 0,
  });

  final QwMarkdownStyle style;
  final ThemeData theme;
  final String source;
  final ValueChanged<String>? onTapLink;
  final TapGestureRecognizer? Function(String href)? recognizerFactory;
  final int reloadVersion;
  final List<MarkdownTextRun> runs = <MarkdownTextRun>[];
  List<({int level, String text})> _headings =
      const <({int level, String text})>[];

  Widget build(List<md.Node> nodes) {
    _headings = _collectHeadings(nodes);
    final List<Widget> children = <Widget>[];
    for (int i = 0; i < nodes.length; i++) {
      final md.Node node = nodes[i];
      if (_isDetailsOpen(node)) {
        final List<md.Node> inner = <md.Node>[];
        String? afterText;
        int afterStart = 0;
        int j = i + 1;
        while (j < nodes.length) {
          final md.Node candidate = nodes[j];
          if (candidate is md.Element && candidate.type == 'htmlBlock') {
            final String raw = _htmlBlockText(candidate);
            final int close = raw.toLowerCase().indexOf('</details>');
            if (close >= 0) {
              final String remainder = raw.substring(
                close + '</details>'.length,
              );
              if (remainder.trim().isNotEmpty) {
                afterText = remainder;
                afterStart =
                    candidate.start.offset + close + '</details>'.length;
              }
              break;
            }
          }
          inner.add(candidate);
          j++;
        }
        children.add(_buildDetails(node as md.Element, inner));
        if (afterText != null) {
          final Widget? widget = _buildHtmlBlockText(afterText, afterStart);
          if (widget != null) children.add(widget);
        }
        i = j;
        continue;
      }
      final Widget? widget = _buildBlock(node);
      if (widget != null) children.add(widget);
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: children,
    );
  }

  Widget? _buildBlock(md.Node node) {
    if (node is md.Text) {
      return _inlineBlock(<md.Node>[node], style.paragraph);
    }
    if (node is! md.Element) return null;

    if (node.type == 'paragraph') {
      if (_isTocNode(node)) return _buildToc();
      if (_isMathBlockNode(node)) return _buildMathBlock(node);
      if (_isDefinitionListNode(node)) return _buildDefinitionList(node);
    }

    switch (node.type) {
      case 'paragraph':
        return _inlineBlock(
          node.children,
          style.paragraph,
          padding: EdgeInsets.only(bottom: style.blockSpacing),
        );
      case 'atxHeading':
      case 'setextHeading':
        final int level = int.tryParse(node.attributes['level'] ?? '1') ?? 1;
        return _inlineBlock(
          node.children,
          style.headingStyle(level),
          padding: style.headingPadding,
        );
      case 'blockquote':
      case 'fencedBlockquote':
        return _buildBlockquote(node);
      case 'bulletList':
      case 'orderedList':
        return _buildList(node);
      case 'listItem':
        return _buildListItem(node, ordered: false, index: 0);
      case 'indentedCodeBlock':
      case 'fencedCodeBlock':
        return _buildCodeBlock(node);
      case 'thematicBreak':
        return _buildRule();
      case 'table':
        return _buildTable(node);
      case 'htmlBlock':
        return _buildHtmlBlock(node);
      case 'linkReferenceDefinition':
        return null;
      case 'footnoteReference':
        return _buildFootnoteDefinition(node);
      case 'footnote':
        return _buildFootnote(node);
      default:
        return _inlineBlock(
          node.children,
          style.paragraph,
          padding: EdgeInsets.only(bottom: style.blockSpacing),
        );
    }
  }

  // ================= 扩展块 =================

  String _rawOf(md.Element node) {
    final int start = node.start.offset;
    final int end = node.end.offset;
    if (start < 0 || end > source.length || start >= end) return '';
    return source.substring(start, end);
  }

  List<({String text, int start, int end})> _rawLines(String raw, int base) {
    final List<({String text, int start, int end})> lines =
        <({String text, int start, int end})>[];
    int start = 0;
    for (int i = 0; i <= raw.length; i++) {
      if (i != raw.length && raw[i] != '\n') continue;
      int end = i;
      if (end > start && raw[end - 1] == '\r') end--;
      lines.add((
        text: raw.substring(start, end),
        start: base + start,
        end: base + end,
      ));
      start = i + 1;
    }
    return lines;
  }

  bool _isTocNode(md.Element node) {
    return node.type == 'paragraph' && node.textContent.trim() == '[TOC]';
  }

  Widget _buildToc() {
    if (_headings.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          for (final ({int level, String text}) heading in _headings)
            Padding(
              padding: EdgeInsets.only(
                left: (heading.level - 1).clamp(0, 5).toDouble() * 12,
                bottom: 2,
              ),
              child: Text('• ${heading.text}', style: style.link),
            ),
        ],
      ),
    );
  }

  List<({int level, String text})> _collectHeadings(List<md.Node> nodes) {
    final List<({int level, String text})> result =
        <({int level, String text})>[];
    void walk(md.Node node) {
      if (node is! md.Element) return;
      if (node.type == 'atxHeading' || node.type == 'setextHeading') {
        result.add((
          level: int.tryParse(node.attributes['level'] ?? '1') ?? 1,
          text: restoreMarkdownFullWidthSpaces(node.textContent.trim()),
        ));
      }
      for (final md.Node child in node.children) {
        walk(child);
      }
    }

    for (final md.Node node in nodes) {
      walk(node);
    }
    return result;
  }

  bool _isMathBlockNode(md.Element node) {
    if (node.type != 'paragraph') return false;
    final String raw = _rawOf(node).trim();
    return raw.startsWith(r'$$') && raw.endsWith(r'$$') && raw.length > 4;
  }

  Widget _buildMathBlock(md.Element node) {
    final String raw = _rawOf(node);
    final int open = raw.indexOf(r'$$');
    final int close = raw.lastIndexOf(r'$$');
    if (open < 0 || close <= open + 1) return const SizedBox.shrink();
    final String content = raw.substring(open + 2, close);
    final String display = content.trim();
    if (display.isEmpty) return const SizedBox.shrink();

    final int displayStart =
        node.start.offset + open + 2 + content.indexOf(display);
    final MarkdownTextSpan span = MarkdownTextSpan(
      text: '\uFFFC',
      sourceStart: displayStart,
      sourceEnd: displayStart + display.length,
      sourceOffsets: <int>[displayStart, displayStart + display.length],
      style: const MarkdownInlineStyle(math: true),
      widget: Math.tex(
        display,
        mathStyle: MathStyle.display,
        textStyle: style.mathBlock,
      ),
    );
    final MarkdownTextRun run = MarkdownTextRun(
      spans: <MarkdownTextSpan>[span],
      sourceStart: span.sourceStart,
      sourceEnd: span.sourceEnd,
    );
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Align(
        alignment: Alignment.center,
        child: _buildRunWidget(run, style.mathBlock, TextAlign.center),
      ),
    );
  }

  bool _isDefinitionListNode(md.Element node) {
    if (node.type != 'paragraph') return false;
    final List<String> lines = node.textContent.split('\n');
    if (lines.length < 2) return false;
    return lines.skip(1).any((String line) => line.trimLeft().startsWith(':'));
  }

  Widget _buildDefinitionList(md.Element node) {
    final List<({String text, int start, int end})> lines = _rawLines(
      _rawOf(node),
      node.start.offset,
    );
    final List<({String text, int start, int end})> terms =
        <({String text, int start, int end})>[];
    final List<({String text, int start, int end})> definitions =
        <({String text, int start, int end})>[];
    bool inDefinition = false;
    for (final ({String text, int start, int end}) line in lines) {
      final String left = line.text.trimLeft();
      if (left.startsWith(':')) {
        inDefinition = true;
        final int colon = line.text.indexOf(':');
        final String tail = line.text.substring(colon + 1);
        final String text = tail.trimLeft();
        if (text.isNotEmpty) {
          definitions.add((
            text: text,
            start: line.start + colon + 1 + (tail.length - text.length),
            end: line.end,
          ));
        }
      } else if (!inDefinition && line.text.trim().isNotEmpty) {
        final String text = line.text.trim();
        terms.add((
          text: text,
          start: line.start + (line.text.length - line.text.trimLeft().length),
          end: line.end,
        ));
      }
    }

    final List<Widget> children = <Widget>[];
    if (terms.isNotEmpty) {
      final ({String text, int start, int end}) term = terms.first;
      final MarkdownTextRun termRun = MarkdownTextRun(
        spans: <MarkdownTextSpan>[
          buildMarkdownTextSpan(
            sourceText: term.text,
            sourceStart: term.start,
            style: const MarkdownInlineStyle(),
          ),
        ],
        sourceStart: term.start,
        sourceEnd: term.start + term.text.length,
      );
      children.add(_buildRunWidget(termRun, style.strong, null));
    }
    for (final ({String text, int start, int end}) definition in definitions) {
      final MarkdownTextRun run = MarkdownTextRun(
        spans: <MarkdownTextSpan>[
          buildMarkdownTextSpan(
            sourceText: definition.text,
            sourceStart: definition.start,
            style: const MarkdownInlineStyle(),
          ),
        ],
        sourceStart: definition.start,
        sourceEnd: definition.start + definition.text.length,
      );
      children.add(
        Padding(
          padding: EdgeInsets.only(left: style.listIndent, top: 2),
          child: _buildRunWidget(run, style.paragraph, null),
        ),
      );
    }
    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  bool _isDetailsOpen(md.Node node) {
    if (node is! md.Element || node.type != 'htmlBlock') return false;
    return _htmlBlockText(node).trimLeft().toLowerCase().startsWith('<details');
  }

  String _htmlBlockText(md.Element node) {
    return node.children
        .whereType<md.Text>()
        .map((md.Text text) => text.text)
        .join();
  }

  Widget _buildDetails(md.Element node, List<md.Node> inner) {
    final String raw = _htmlBlockText(node);
    final RegExpMatch? summaryMatch = RegExp(
      r'<summary[^>]*>([\s\S]*?)</summary>',
      caseSensitive: false,
    ).firstMatch(raw);
    String summary = '详情';
    if (summaryMatch != null) {
      final String content = summaryMatch.group(1)!;
      final int contentStart =
          node.start.offset +
          summaryMatch.end -
          '</summary>'.length -
          content.length;
      final String text = buildMarkdownHtmlTextSpan(
        sourceText: content,
        sourceStart: contentStart,
        style: const MarkdownInlineStyle(),
      ).text.trim();
      if (text.isNotEmpty) summary = text;
    }

    return _DetailsBlock(
      summary: summary,
      style: style,
      buildChild: () => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: _buildGroupedChildren(inner),
      ),
    );
  }

  Widget _buildFootnoteDefinition(md.Element node) {
    final String number = node.attributes['number'] ?? '*';
    final MarkdownTextRun run = _buildRun(node.children);
    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: style.listIndent,
            child: Text('[$number]', style: style.bullet),
          ),
          Expanded(child: _buildRunWidget(run, style.paragraph, null)),
        ],
      ),
    );
  }

  Widget _inlineBlock(
    List<md.Node> nodes,
    TextStyle base, {
    EdgeInsets padding = const EdgeInsets.only(bottom: 6),
    TextAlign? align,
  }) {
    final MarkdownTextRun run = _buildRun(nodes);
    return Padding(padding: padding, child: _buildRunWidget(run, base, align));
  }

  /// 把连续的块内行内节点合并为一段，避免 tight list 的 `含 ` + 代码 + ` 的项`
  /// 被拆成多个独立段落
  List<Widget> _buildGroupedChildren(List<md.Node> nodes) {
    final List<Widget> widgets = <Widget>[];
    final List<md.Node> inline = <md.Node>[];
    void flushInline() {
      if (inline.isEmpty) return;
      widgets.add(
        _inlineBlock(
          List<md.Node>.of(inline),
          style.paragraph,
          padding: EdgeInsets.only(bottom: 2),
        ),
      );
      inline.clear();
    }

    for (final md.Node node in nodes) {
      final bool isBlock = node is md.Element && node.isBlock;
      if (isBlock) {
        flushInline();
        final Widget? widget = _buildBlock(node);
        if (widget != null) widgets.add(widget);
      } else {
        inline.add(node);
      }
    }
    flushInline();
    return widgets;
  }

  Widget _buildRunWidget(
    MarkdownTextRun run,
    TextStyle base,
    TextAlign? align,
  ) {
    if (run.spans.isEmpty) return const SizedBox.shrink();
    runs.add(run);
    return Text.rich(
      TextSpan(
        children: <InlineSpan>[
          for (final MarkdownTextSpan span in run.spans)
            _inlineSpan(span, base),
        ],
      ),
      key: run.key,
      style: base,
      textAlign: align ?? TextAlign.start,
    );
  }

  InlineSpan _inlineSpan(MarkdownTextSpan span, TextStyle base) {
    if (span.widget != null) {
      return WidgetSpan(
        child: span.widget!,
        alignment: PlaceholderAlignment.middle,
      );
    }
    final String? href = span.linkHref ?? span.style.linkHref;
    final TapGestureRecognizer? recognizer = href == null
        ? null
        : recognizerFactory?.call(href);
    return TextSpan(
      text: span.text,
      style: style.composeInline(base, span.style),
      recognizer: recognizer,
    );
  }

  MarkdownTextRun _buildRun(List<md.Node> nodes) {
    final _InlineWalker walker = _InlineWalker(this);
    walker.walk(nodes, const MarkdownInlineStyle());
    final List<MarkdownTextSpan> spans = walker.spans
        .where((span) => span.text.isNotEmpty || span.widget != null)
        .toList(growable: false);
    final int start = nodes.isEmpty ? 0 : nodes.first.start.offset;
    final int end = nodes.isEmpty ? 0 : nodes.last.end.offset;
    return MarkdownTextRun(spans: spans, sourceStart: start, sourceEnd: end);
  }

  Widget _buildBlockquote(md.Element node) {
    return Container(
      margin: EdgeInsets.only(bottom: style.blockSpacing),
      padding: style.blockquotePadding,
      decoration: style.blockquoteDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: _buildGroupedChildren(node.children),
      ),
    );
  }

  Widget _buildList(md.Element node) {
    final bool ordered = node.type == 'orderedList';
    final List<Widget> children = <Widget>[];
    int index = 0;
    for (final md.Node child in node.children) {
      if (child is md.Element && child.type == 'listItem') {
        children.add(_buildListItem(child, ordered: ordered, index: index));
        index++;
      }
    }
    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: children,
      ),
    );
  }

  Widget _buildListItem(
    md.Element item, {
    required bool ordered,
    required int index,
  }) {
    final String? task = item.attributes['taskListItem'];
    final Widget bullet;
    if (task != null) {
      bullet = Icon(
        task == 'checked'
            ? Icons.check_box_rounded
            : Icons.check_box_outline_blank_rounded,
        size: 15,
        color: task == 'checked'
            ? theme.colorScheme.primary
            : theme.colorScheme.outline,
      );
    } else if (ordered) {
      final String number = item.attributes['number'] ?? '${index + 1}';
      bullet = Text(number, textAlign: TextAlign.right, style: style.bullet);
    } else {
      bullet = Text('•', textAlign: TextAlign.center, style: style.bullet);
    }

    final List<Widget> blocks = _buildGroupedChildren(item.children);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: <Widget>[
        SizedBox(
          width: style.listIndent,
          child: Padding(
            padding: const EdgeInsets.only(top: 1),
            child: Align(alignment: Alignment.topCenter, child: bullet),
          ),
        ),
        const SizedBox(width: 2),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: blocks,
          ),
        ),
      ],
    );
  }

  Widget _buildCodeBlock(md.Element node) {
    final List<MarkdownTextSpan> spans = <MarkdownTextSpan>[];
    for (final md.Node child in node.children) {
      if (child is md.Text) {
        spans.add(
          buildMarkdownTextSpan(
            sourceText: child.text,
            sourceStart: child.start.offset,
            style: const MarkdownInlineStyle(),
            decodeEntities: false,
            collapseLineEndings: false,
          ),
        );
      }
    }
    final MarkdownTextRun run = MarkdownTextRun(
      spans: spans,
      sourceStart: node.start.offset,
      sourceEnd: node.end.offset,
    );
    final String? language = node.attributes['language'];
    final Widget code = SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: _buildRunWidget(run, style.codeBlock, null),
    );
    return Container(
      margin: EdgeInsets.only(bottom: style.blockSpacing),
      clipBehavior: Clip.antiAlias,
      decoration: style.codeBlockDecoration,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          if (language != null && language.trim().isNotEmpty)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: theme.colorScheme.surfaceContainerHighest.withValues(
                  alpha: 0.35,
                ),
                border: Border(
                  bottom: BorderSide(
                    color: theme.colorScheme.outlineVariant.withValues(
                      alpha: 0.5,
                    ),
                  ),
                ),
              ),
              child: Text(
                language.trim().toLowerCase(),
                style: style.bullet.copyWith(
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          Padding(padding: style.codeBlockPadding, child: code),
        ],
      ),
    );
  }

  Widget _buildRule() {
    return Container(
      height: style.horizontalRuleThickness,
      margin: style.horizontalRulePadding,
      color: style.horizontalRuleColor ?? theme.colorScheme.outlineVariant,
    );
  }

  Widget _buildTable(md.Element node) {
    final List<List<Widget>> rows = <List<Widget>>[];
    for (final md.Node section in node.children) {
      if (section is! md.Element) continue;
      for (final md.Node row in section.children) {
        if (row is! md.Element || row.type != 'tableRow') continue;
        final List<Widget> cells = <Widget>[];
        for (final md.Node cell in row.children) {
          if (cell is! md.Element) continue;
          final bool head = cell.type == 'tableHeadCell';
          final TextAlign align = switch (cell.attributes['textAlign']) {
            'center' => TextAlign.center,
            'right' => TextAlign.right,
            _ => TextAlign.left,
          };
          final MarkdownTextRun run = _buildRun(cell.children);
          cells.add(
            Padding(
              padding: style.tableCellPadding,
              child: _buildRunWidget(
                run,
                head ? style.tableHead : style.tableBody,
                align,
              ),
            ),
          );
        }
        rows.add(cells);
      }
    }
    if (rows.isEmpty) return const SizedBox.shrink();

    final int columns = rows.fold<int>(
      0,
      (int max, List<Widget> row) => row.length > max ? row.length : max,
    );
    for (final List<Widget> row in rows) {
      while (row.length < columns) {
        row.add(const SizedBox.shrink());
      }
    }

    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: Table(
        defaultColumnWidth: const FlexColumnWidth(),
        border: style.tableBorder,
        children: <TableRow>[
          for (final List<Widget> row in rows) TableRow(children: row),
        ],
      ),
    );
  }

  Widget? _buildHtmlBlock(md.Element node) {
    return _buildHtmlBlockText(_htmlBlockText(node), node.start.offset);
  }

  Widget? _buildHtmlBlockText(String raw, int start) {
    final String trimmed = raw.trim();
    if (trimmed.isEmpty) return null;
    final String lower = trimmed.toLowerCase();
    if (RegExp(r'^<br\s*/?>$').hasMatch(lower)) {
      return SizedBox(height: (style.paragraph.fontSize ?? 14) * 1.4);
    }
    if (lower.startsWith('<details') ||
        lower == '</details>' ||
        lower.startsWith('<summary')) {
      return null;
    }

    final MarkdownTextSpan span = buildMarkdownHtmlTextSpan(
      sourceText: raw,
      sourceStart: start,
      style: const MarkdownInlineStyle(),
    );
    if (span.text.trim().isEmpty) return null;
    final MarkdownTextRun run = MarkdownTextRun(
      spans: <MarkdownTextSpan>[span],
      sourceStart: start,
      sourceEnd: start + raw.length,
    );
    final TextAlign? align =
        RegExp(
          r'''align\s*=\s*["']center["']''',
          caseSensitive: false,
        ).hasMatch(raw)
        ? TextAlign.center
        : null;
    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: _buildRunWidget(run, style.paragraph, align),
    );
  }

  /// 键帽样式
  Widget buildKeycap(String label) {
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(4),
        border: Border.all(color: scheme.outlineVariant, width: 0.8),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: scheme.outline.withValues(alpha: 0.35),
            offset: const Offset(0, 1.5),
            blurRadius: 0,
          ),
        ],
      ),
      child: Text(
        label,
        style: style.kbd.copyWith(color: scheme.onSurface, height: 1.15),
      ),
    );
  }

  /// 行内代码胶囊
  Widget buildInlineCode(String code) {
    final ColorScheme scheme = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 1),
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
        border: Border.all(
          color: scheme.outlineVariant.withValues(alpha: 0.8),
          width: 0.7,
        ),
      ),
      child: Text(
        code,
        style: style.codeSpan.copyWith(
          color: scheme.onSurface,
          backgroundColor: Colors.transparent,
          height: 1.2,
        ),
      ),
    );
  }

  Widget _buildFootnote(md.Element node) {
    final String number = node.attributes['number'] ?? '*';
    final List<Widget> blocks = _buildGroupedChildren(node.children);
    return Padding(
      padding: EdgeInsets.only(bottom: style.blockSpacing),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          SizedBox(
            width: style.listIndent,
            child: Text('[$number]', style: style.bullet),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisSize: MainAxisSize.min,
              children: blocks,
            ),
          ),
        ],
      ),
    );
  }

  /// 行内图片；无法展示时返回 null，由调用方退化为 alt 文本
  Widget? buildInlineImage(md.Element node) {
    final String src = (node.attributes['destination'] ?? '').trim();
    final String alt = node.attributes['description'] ?? '';
    if (src.startsWith('data:image/')) {
      final int commaIndex = src.indexOf(',');
      if (commaIndex <= 0) return null;
      try {
        final Uint8List bytes = base64Decode(src.substring(commaIndex + 1));
        return ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 320, maxHeight: 240),
          child: Image.memory(
            bytes,
            fit: BoxFit.contain,
            cacheWidth: 640,
            errorBuilder:
                (BuildContext context, Object error, StackTrace? stack) {
                  return Text(
                    alt.isEmpty ? '[图片]' : alt,
                    style: style.paragraph.copyWith(color: style.bullet.color),
                  );
                },
          ),
        );
      } catch (_) {
        return null;
      }
    }
    if (src.startsWith('http://') || src.startsWith('https://')) {
      return MarkdownNetworkImage(
        src: src,
        alt: alt,
        fallbackStyle: style.paragraph.copyWith(color: style.bullet.color),
        reloadVersion: reloadVersion,
      );
    }
    return null;
  }
}

class _InlineWalker {
  _InlineWalker(this.renderer);

  final _MarkdownRenderer renderer;
  final List<MarkdownTextSpan> spans = <MarkdownTextSpan>[];

  void walk(
    List<md.Node> nodes,
    MarkdownInlineStyle style, {
    bool decodeEntities = true,
    bool allowMath = true,
  }) {
    MarkdownInlineStyle current = style;
    final List<_RawHtmlFrame> stack = <_RawHtmlFrame>[];
    for (final md.Node node in nodes) {
      if (node is md.Element && node.type == 'rawHtml') {
        current = _applyRawHtml(node, current, stack);
        continue;
      }
      _walkNode(
        node,
        current,
        decodeEntities: decodeEntities,
        allowMath: allowMath,
      );
    }
  }

  void _walkNode(
    md.Node node,
    MarkdownInlineStyle style, {
    required bool decodeEntities,
    bool allowMath = true,
  }) {
    if (node is md.Text) {
      _addText(
        node,
        style,
        decodeEntities: decodeEntities,
        allowMath: allowMath,
      );
      return;
    }
    if (node is! md.Element) return;

    switch (node.type) {
      case 'emphasis':
        walk(
          node.children,
          style.copyWith(italic: true),
          decodeEntities: decodeEntities,
        );
      case 'strongEmphasis':
        walk(
          node.children,
          style.copyWith(bold: true),
          decodeEntities: decodeEntities,
        );
      case 'strikethrough':
        walk(
          node.children,
          style.copyWith(strike: true),
          decodeEntities: decodeEntities,
        );
      case 'highlight':
        walk(
          node.children,
          style.copyWith(highlight: true),
          decodeEntities: decodeEntities,
        );
      case 'subscript':
        walk(
          node.children,
          style.copyWith(subscript: true),
          decodeEntities: decodeEntities,
        );
      case 'superscript':
        walk(
          node.children,
          style.copyWith(superscript: true),
          decodeEntities: decodeEntities,
        );
      case 'kbd':
        _addKbd(node, style);
      case 'codeSpan':
        _addInlineCode(node, style);
      case 'link':
      case 'autolink':
      case 'autolinkExtension':
        _walkLink(node, style, decodeEntities: decodeEntities);
      case 'image':
        _walkImage(node, style);
      case 'hardLineBreak':
        spans.add(
          MarkdownTextSpan(
            text: '\n',
            sourceStart: node.start.offset,
            sourceEnd: node.end.offset,
            sourceOffsets: <int>[node.start.offset, node.end.offset],
            style: style,
          ),
        );
      case 'emoji':
        _addEmoji(node, style);
      case 'footnote':
      case 'footnoteReference':
        final String number = node.attributes['number'] ?? '*';
        spans.add(
          MarkdownTextSpan(
            text: number,
            sourceStart: node.start.offset,
            sourceEnd: node.end.offset,
            sourceOffsets: <int>[
              node.start.offset,
              for (int i = 1; i < number.length; i++) node.start.offset,
              node.end.offset,
            ],
            style: style.copyWith(superscript: true),
          ),
        );
      case 'rawHtml':
        break;
      default:
        walk(node.children, style, decodeEntities: decodeEntities);
    }
  }

  void _walkLink(
    md.Element node,
    MarkdownInlineStyle style, {
    required bool decodeEntities,
  }) {
    final String? href =
        node.attributes['destination'] ?? node.attributes['text'];
    final MarkdownInlineStyle next = style.copyWith(linkHref: href);
    if (node.children.isEmpty) {
      final String text = node.attributes['text'] ?? href ?? '';
      if (text.isEmpty) return;
      spans.add(
        MarkdownTextSpan(
          text: text,
          sourceStart: node.start.offset,
          sourceEnd: node.end.offset,
          sourceOffsets: <int>[
            node.start.offset,
            for (int i = 1; i < text.length; i++) node.start.offset,
            node.end.offset,
          ],
          style: next,
          linkHref: href,
        ),
      );
      return;
    }
    walk(node.children, next, decodeEntities: decodeEntities);
  }

  void _walkImage(md.Element node, MarkdownInlineStyle style) {
    Widget? widget = renderer.buildInlineImage(node);
    final String? href = style.linkHref;
    if (widget != null && href != null && renderer.onTapLink != null) {
      final ValueChanged<String> callback = renderer.onTapLink!;
      widget = GestureDetector(onTap: () => callback(href), child: widget);
    }
    final String alt = node.attributes['description'] ?? '';
    if (widget == null) {
      final String text = alt.isEmpty ? '[图片]' : alt;
      spans.add(
        MarkdownTextSpan(
          text: text,
          sourceStart: node.start.offset,
          sourceEnd: node.end.offset,
          sourceOffsets: <int>[
            node.start.offset,
            for (int i = 1; i < text.length; i++) node.start.offset,
            node.end.offset,
          ],
          style: style,
        ),
      );
      return;
    }
    spans.add(
      MarkdownTextSpan(
        text: '\uFFFC',
        sourceStart: node.start.offset,
        sourceEnd: node.end.offset,
        sourceOffsets: <int>[node.start.offset, node.end.offset],
        style: style,
        widget: widget,
      ),
    );
  }

  void _addText(
    md.Text node,
    MarkdownInlineStyle style, {
    required bool decodeEntities,
    bool allowMath = true,
  }) {
    final String text = node.text;
    final int base = node.start.offset;
    final bool collapseLineEndings = !renderer.style.softBreakAsNewline;
    if (!allowMath || !text.contains(r'$')) {
      final MarkdownTextSpan span = buildMarkdownTextSpan(
        sourceText: text,
        sourceStart: base,
        style: style,
        decodeEntities: decodeEntities,
        collapseLineEndings: collapseLineEndings,
      );
      if (span.text.isNotEmpty) spans.add(span);
      return;
    }

    int cursor = 0;
    for (final Match match in _inlineMathPattern.allMatches(text)) {
      if (match.start > cursor) {
        final MarkdownTextSpan span = buildMarkdownTextSpan(
          sourceText: text.substring(cursor, match.start),
          sourceStart: base + cursor,
          style: style,
          decodeEntities: decodeEntities,
          collapseLineEndings: collapseLineEndings,
        );
        if (span.text.isNotEmpty) spans.add(span);
      }
      final String formula = match.group(1)!;
      final int formulaStart = base + match.start + 1;
      spans.add(
        MarkdownTextSpan(
          text: '\uFFFC',
          sourceStart: formulaStart,
          sourceEnd: formulaStart + formula.length,
          sourceOffsets: <int>[formulaStart, formulaStart + formula.length],
          style: style.copyWith(math: true),
          widget: Math.tex(
            formula,
            mathStyle: MathStyle.text,
            textStyle: renderer.style.mathInline,
          ),
        ),
      );
      cursor = match.end;
    }
    if (cursor < text.length) {
      final MarkdownTextSpan span = buildMarkdownTextSpan(
        sourceText: text.substring(cursor),
        sourceStart: base + cursor,
        style: style,
        decodeEntities: decodeEntities,
        collapseLineEndings: collapseLineEndings,
      );
      if (span.text.isNotEmpty) spans.add(span);
    }
  }

  static final RegExp _inlineMathPattern = RegExp(
    r'(?<!\$)\$(?![\s$])([^$\n]+?)(?<![\s])\$(?!\$)',
  );

  void _addEmoji(md.Element node, MarkdownInlineStyle style) {
    final String emoji = node.attributes['emoji'] ?? node.textContent;
    if (emoji.isEmpty) return;
    spans.add(
      MarkdownTextSpan(
        text: emoji,
        sourceStart: node.start.offset,
        sourceEnd: node.end.offset,
        sourceOffsets: <int>[
          node.start.offset,
          for (int i = 1; i < emoji.length; i++) node.start.offset,
          node.end.offset,
        ],
        style: style,
      ),
    );
  }

  void _addKbd(md.Element node, MarkdownInlineStyle style) {
    final String label = node.textContent.trim();
    if (label.isEmpty) return;
    spans.add(
      MarkdownTextSpan(
        text: '\uFFFC',
        sourceStart: node.start.offset,
        sourceEnd: node.end.offset,
        sourceOffsets: <int>[node.start.offset, node.end.offset],
        style: style.copyWith(kbd: true),
        widget: renderer.buildKeycap(label),
      ),
    );
  }

  void _addInlineCode(md.Element node, MarkdownInlineStyle style) {
    final String code = node.textContent;
    if (code.isEmpty) return;
    spans.add(
      MarkdownTextSpan(
        text: '\uFFFC',
        sourceStart: node.start.offset,
        sourceEnd: node.end.offset,
        sourceOffsets: <int>[node.start.offset, node.end.offset],
        style: style.copyWith(code: true),
        widget: renderer.buildInlineCode(code),
      ),
    );
  }

  MarkdownInlineStyle _applyRawHtml(
    md.Element node,
    MarkdownInlineStyle current,
    List<_RawHtmlFrame> stack,
  ) {
    final String raw = node.textContent.trim();
    if (raw.isEmpty) return current;
    if (raw.startsWith('<!--')) return current;

    final RegExpMatch? br = RegExp(
      r'^<br\s*/?>$',
      caseSensitive: false,
    ).firstMatch(raw);
    if (br != null) {
      spans.add(
        MarkdownTextSpan(
          text: '\n',
          sourceStart: node.start.offset,
          sourceEnd: node.end.offset,
          sourceOffsets: <int>[node.start.offset, node.end.offset],
          style: current,
        ),
      );
      return current;
    }

    final RegExpMatch? tag = RegExp(
      r'^<\s*(/?)\s*([a-zA-Z][a-zA-Z0-9-]*)',
    ).firstMatch(raw);
    if (tag == null) return current;
    final bool closing = tag.group(1)!.isNotEmpty;
    final String name = tag.group(2)!.toLowerCase();

    if (closing) {
      for (int i = stack.length - 1; i >= 0; i--) {
        if (stack[i].tag == name) {
          final MarkdownInlineStyle previous = stack[i].style;
          stack.removeRange(i, stack.length);
          return previous;
        }
      }
      return current;
    }
    if (raw.trimRight().endsWith('/>')) return current;

    switch (name) {
      case 'u':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(underline: true);
      case 'mark':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(highlight: true);
      case 'kbd':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(kbd: true);
      case 'em':
      case 'i':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(italic: true);
      case 'strong':
      case 'b':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(bold: true);
      case 'code':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(code: true);
      case 'del':
      case 's':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(strike: true);
      case 'sub':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(subscript: true);
      case 'sup':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(superscript: true);
      case 'span':
        stack.add(_RawHtmlFrame(name, current));
        return current.copyWith(
          colorHex: _cssColor(raw, background: false),
          backgroundHex: _cssColor(raw, background: true),
        );
      default:
        return current;
    }
  }

  static String? _cssColor(String raw, {required bool background}) {
    final RegExp pattern = background
        ? RegExp(r'background(?:-color)?\s*:\s*#([0-9a-fA-F]{6,8})')
        : RegExp(r'''(?:^|[;"'\s])\s*color\s*:\s*#([0-9a-fA-F]{6,8})''');
    return pattern.firstMatch(raw)?.group(1)?.toUpperCase();
  }
}

class _RawHtmlFrame {
  const _RawHtmlFrame(this.tag, this.style);

  final String tag;
  final MarkdownInlineStyle style;
}

/// 原始 HTML 的 details/summary 折叠块
class _DetailsBlock extends StatefulWidget {
  const _DetailsBlock({
    required this.summary,
    required this.style,
    required this.buildChild,
  });

  final String summary;
  final QwMarkdownStyle style;
  final Widget Function() buildChild;

  @override
  State<_DetailsBlock> createState() => _DetailsBlockState();
}

class _DetailsBlockState extends State<_DetailsBlock> {
  bool _open = false;
  Widget? _child;

  @override
  Widget build(BuildContext context) {
    final Color color =
        widget.style.bullet.color ??
        Theme.of(context).colorScheme.onSurfaceVariant;
    if (_open) _child ??= widget.buildChild();
    return Padding(
      padding: EdgeInsets.only(bottom: widget.style.blockSpacing),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: <Widget>[
          MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => setState(() => _open = !_open),
              child: Row(
                children: <Widget>[
                  Icon(
                    _open ? Icons.expand_less : Icons.expand_more,
                    size: 16,
                    color: color,
                  ),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(widget.summary, style: widget.style.strong),
                  ),
                ],
              ),
            ),
          ),
          if (_open)
            Padding(
              padding: const EdgeInsets.only(left: 4, top: 4),
              child: _child,
            ),
        ],
      ),
    );
  }
}

class _HighlightPainter extends CustomPainter {
  const _HighlightPainter({
    required this.rects,
    required this.currentRects,
    required this.color,
    required this.currentColor,
  });

  final List<Rect> rects;
  final List<Rect> currentRects;
  final Color color;
  final Color currentColor;

  @override
  void paint(Canvas canvas, Size size) {
    void draw(List<Rect> targets, Color paintColor) {
      final Paint paint = Paint()
        ..color = paintColor
        ..style = PaintingStyle.fill;
      for (final Rect rect in targets) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(rect.inflate(0.5), const Radius.circular(2)),
          paint,
        );
      }
    }

    draw(rects, color);
    draw(currentRects, currentColor);
  }

  @override
  bool shouldRepaint(covariant _HighlightPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.currentColor != currentColor ||
      !listEquals(oldDelegate.rects, rects) ||
      !listEquals(oldDelegate.currentRects, currentRects);
}
