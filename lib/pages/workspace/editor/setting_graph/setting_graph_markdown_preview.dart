import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/url_opener.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_node.dart';
import 'package:quick_write/shared/widgets/markdown_extensions.dart';

/// 文本卡片的 Markdown 预览
class SettingGraphMarkdownPreview extends StatefulWidget {
  const SettingGraphMarkdownPreview({
    super.key,
    required this.source,
    required this.textColor,
    required this.hintColor,
    this.highlightKeyword,
    this.highlightOccurrence = 0,
    this.onTapSourceOffset,
  });

  final String source;
  final Color textColor;
  final Color hintColor;

  /// 需要在预览文本中高亮的关键词
  final String? highlightKeyword;

  /// 当前命中是关键词的第几次出现
  final int highlightOccurrence;
  final ValueChanged<int?>? onTapSourceOffset;

  @override
  State<SettingGraphMarkdownPreview> createState() =>
      SettingGraphMarkdownPreviewState();
}

class SettingGraphMarkdownPreviewState
    extends State<SettingGraphMarkdownPreview> {
  Widget? _cached;
  String? _cachedSource;
  ThemeData? _cachedTheme;

  /// 高亮关键词对应的预览局部矩形
  List<Rect> _highlightRects = const [];

  /// 当前命中那一次出现的矩形
  List<Rect> _currentHighlightRects = const [];
  String? _measuredKeyword;
  bool _measureScheduled = false;

  @override
  Widget build(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final String? keyword = widget.highlightKeyword;
    final bool hasHighlight = keyword != null && keyword.isNotEmpty;
    if (!hasHighlight &&
        _cached != null &&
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
        extensionSet: markdownExtensionSet,
        builders: markdownBuilders(widget.source),
        onTapLink: (_, String? href, _) {
          if (href != null) unawaited(UrlOpener.open(href));
        },
      );
    }

    Widget result = content;
    final ValueChanged<int?>? onTapSourceOffset = widget.onTapSourceOffset;
    if (onTapSourceOffset != null) {
      result = GestureDetector(
        onTapUp: (TapUpDetails details) {
          onTapSourceOffset(_sourceOffsetAt(details.localPosition));
        },
        child: result,
      );
    }

    if (hasHighlight) {
      // 高亮垫在文字下方，避免半透明色块盖住字形
      result = Stack(
        children: [
          Positioned.fill(
            child: IgnorePointer(
              child: CustomPaint(
                painter: _SearchHighlightPainter(
                  rects: _measuredKeyword == keyword
                      ? _highlightRects
                      : const [],
                  currentRects: _measuredKeyword == keyword
                      ? _currentHighlightRects
                      : const [],
                  color: FindMatchHighlighter.getMatchColor(context),
                  currentColor: FindMatchHighlighter.getCurrentMatchColor(
                    context,
                  ).withValues(alpha: 0.5),
                ),
              ),
            ),
          ),
          result,
        ],
      );
      _scheduleMeasure();
    }

    if (!hasHighlight) {
      _cached = result;
      _cachedSource = widget.source;
      _cachedTheme = theme;
    }
    return result;
  }

  /// 把预览中的点击位置换算回 Markdown 源码偏移
  int? sourceOffsetAt(Offset globalPosition) {
    final RenderBox? root = context.findRenderObject() as RenderBox?;
    if (root == null || !root.attached) return null;
    return _sourceOffsetAt(root.globalToLocal(globalPosition));
  }

  /// 当前命中在预览中的局部纵坐标，供滚动定位
  double? highlightLocalY(int occurrence) {
    final String? keyword = widget.highlightKeyword;
    if (keyword == null || keyword.isEmpty) return null;
    final List<List<Rect>> groups = _highlightGroupsOf(keyword);
    if (groups.isEmpty) return null;
    final List<Rect> rects = groups[occurrence.clamp(0, groups.length - 1)];
    if (rects.isEmpty) return null;
    return rects.first.top;
  }

  /// 布局完成后把关键词出现位置换算为预览内的矩形
  void _scheduleMeasure() {
    if (_measureScheduled) return;
    _measureScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _measureScheduled = false;
      if (!mounted) return;
      final String? current = widget.highlightKeyword;
      if (current == null || current.isEmpty) {
        if (_highlightRects.isNotEmpty) {
          setState(() {
            _highlightRects = const [];
            _currentHighlightRects = const [];
            _measuredKeyword = null;
          });
        }
        return;
      }
      final List<List<Rect>> groups = _highlightGroupsOf(current);
      final List<Rect> rects = <Rect>[for (final group in groups) ...group];
      final List<Rect> currentRects = groups.isEmpty
          ? const []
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

  /// 关键词每一次出现在预览中的局部矩形
  List<List<Rect>> _highlightGroupsOf(String keyword) {
    final RenderBox? render = context.findRenderObject() as RenderBox?;
    if (render == null || !render.attached) return const [];
    final List<List<Rect>> groups = <List<Rect>>[];
    for (final RenderParagraph paragraph in _paragraphsOf(render)) {
      final String text = paragraph.text.toPlainText(
        includeSemanticsLabels: false,
      );
      int searchStart = 0;
      while (true) {
        final int index = text.indexOf(keyword, searchStart);
        if (index < 0) break;
        final List<Rect> rects = <Rect>[];
        final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: index, extentOffset: index + keyword.length),
        );
        for (final box in boxes) {
          final Rect rect = MatrixUtils.transformRect(
            paragraph.getTransformTo(render),
            box.toRect(),
          );
          if (rect.width > 0.1) rects.add(rect);
        }
        if (rects.isNotEmpty) groups.add(rects);
        searchStart = index + keyword.length;
      }
    }
    return groups;
  }

  /// 收集预览中的所有文字段落
  List<RenderParagraph> _paragraphsOf(RenderBox root) {
    final List<RenderParagraph> paragraphs = <RenderParagraph>[];
    void collect(RenderObject node) {
      if (node is RenderParagraph) paragraphs.add(node);
      node.visitChildren(collect);
    }

    collect(root);
    return paragraphs;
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

    final ColorScheme colorScheme = theme.colorScheme;
    // 代码不使用图谱字体，否则等宽效果会被覆盖
    final TextStyle codeStyle = TextStyle(
      color: widget.textColor,
      backgroundColor: colorScheme.onSurface.withValues(alpha: 0.06),
      fontFamily: 'monospace',
      fontFamilyFallback: const <String>[
        'Consolas',
        'Cascadia Mono',
        'Menlo',
        'Courier New',
      ],
      height: 1.45,
      fontSize: settingGraphFontSize(12),
    );

    final MarkdownStyleSheet sheet = MarkdownStyleSheet.fromTheme(theme)
        .copyWith(
          // 列表整体的左缩进，默认 24 偏宽
          listIndent: 16,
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
          code: codeStyle,
          codeblockPadding: const EdgeInsets.symmetric(
            horizontal: 10,
            vertical: 8,
          ),
          codeblockDecoration: BoxDecoration(
            color: colorScheme.onSurface.withValues(alpha: 0.05),
            borderRadius: BorderRadius.circular(6),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.6),
              width: 0.8,
            ),
          ),
          blockquote: style(13),
        );
    return sheet;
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

/// 在预览文字上叠加查找命中高亮
class _SearchHighlightPainter extends CustomPainter {
  const _SearchHighlightPainter({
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
  bool shouldRepaint(covariant _SearchHighlightPainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.currentColor != currentColor ||
      !listEquals(oldDelegate.rects, rects) ||
      !listEquals(oldDelegate.currentRects, currentRects);
}
