import 'dart:async';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_markdown_plus/flutter_markdown_plus.dart';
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
        extensionSet: markdownExtensionSet,
        builders: markdownBuilders(widget.source),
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
