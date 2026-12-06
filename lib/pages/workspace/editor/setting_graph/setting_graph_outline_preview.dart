import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import 'package:quick_write/core/utils/text_style_range.dart';
import 'package:quick_write/pages/workspace/editor/utils/outline_text_style.dart';
import 'setting_graph_node.dart';
import 'setting_graph_outline_data.dart';
import 'setting_graph_search.dart';

/// 图谱卡片中的大纲节点预览
///
/// 按层级缩进渲染节点文本、备注、图片与表格，
/// 折叠状态只保存在卡片内部，不影响设定文件。
class SettingGraphOutlinePreview extends StatefulWidget {
  const SettingGraphOutlinePreview({
    super.key,
    required this.node,
    required this.accent,
    required this.colorScheme,
    this.showSelfContent = false,
    this.highlightKeyword,
    this.highlightOccurrence = 0,
    this.scrollController,
    this.padding = const EdgeInsets.fromLTRB(12, 6, 12, 10),
  });

  /// 要展示子节点的大纲节点（整篇设定时为虚拟根节点）
  final SettingGraphOutlineNode node;

  /// 是否同时展示节点自身的备注、图片与表格
  final bool showSelfContent;

  final Color accent;
  final ColorScheme colorScheme;

  /// 需要在预览中高亮的关键词
  final String? highlightKeyword;

  /// 当前命中是关键词的第几次出现
  final int highlightOccurrence;

  /// 预览外层滚动控制器，用于滚动到命中位置
  final ScrollController? scrollController;

  /// 内容四周留白，由外层卡片传入
  final EdgeInsetsGeometry padding;

  @override
  State<SettingGraphOutlinePreview> createState() =>
      _SettingGraphOutlinePreviewState();
}

class _SettingGraphOutlinePreviewState
    extends State<SettingGraphOutlinePreview> {
  static const double _baseFontSize = 12.5;
  static const double _lineHeight = 1.5;
  static const double _indent = 14;
  static const int _noteMaxLines = 4;

  /// 卡片内已折叠的节点键
  final Set<String> _collapsed = {};

  /// 鼠标悬停的节点键，用于在圆点上显示折叠图标
  String? _hoveredNodeKey;

  /// 构建过程中累计的关键词出现次数，用于定位当前命中项
  int _occurrenceCursor = 0;

  @override
  void initState() {
    super.initState();
    if (widget.highlightKeyword?.isNotEmpty == true) _scheduleReveal();
  }

  @override
  void didUpdateWidget(covariant SettingGraphOutlinePreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 切换到另一份大纲内容时重置折叠与悬停状态
    if (!identical(oldWidget.node, widget.node)) {
      _collapsed.clear();
      _hoveredNodeKey = null;
    }
    if (oldWidget.highlightKeyword != widget.highlightKeyword ||
        oldWidget.highlightOccurrence != widget.highlightOccurrence) {
      _scheduleReveal();
    }
  }

  /// 下一帧把命中位置滚动到视口中间
  void _scheduleReveal() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ScrollController? scroll = widget.scrollController;
      final String? keyword = widget.highlightKeyword;
      if (scroll == null || !scroll.hasClients) return;
      if (keyword == null || keyword.isEmpty) return;
      final double? offset = _occurrenceScrollOffset(
        keyword,
        widget.highlightOccurrence,
      );
      if (offset == null) return;
      scroll.animateTo(
        offset.clamp(
          scroll.position.minScrollExtent,
          scroll.position.maxScrollExtent,
        ),
        duration: const Duration(milliseconds: 160),
        curve: Curves.easeOut,
      );
    });
  }

  /// 第 [occurrence] 次出现在滚动内容中的偏移
  double? _occurrenceScrollOffset(String keyword, int occurrence) {
    final RenderObject? root = context.findRenderObject();
    if (root is! RenderBox || !root.attached) return null;
    int seen = 0;
    for (final RenderParagraph paragraph in _paragraphsOf(root)) {
      final String text = paragraph.text.toPlainText(
        includeSemanticsLabels: false,
      );
      int from = 0;
      while (true) {
        final int index = text.indexOf(keyword, from);
        if (index < 0) break;
        if (seen == occurrence) {
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: index,
              extentOffset: index + keyword.length,
            ),
          );
          if (boxes.isEmpty) return null;
          final RenderAbstractViewport viewport =
              RenderAbstractViewport.of(paragraph);
          return viewport
              .getOffsetToReveal(paragraph, 0.5, rect: boxes.first.toRect())
              .offset;
        }
        seen++;
        from = index + keyword.length;
      }
    }
    return null;
  }

  List<RenderParagraph> _paragraphsOf(RenderBox root) {
    final List<RenderParagraph> paragraphs = <RenderParagraph>[];
    void collect(RenderObject node) {
      if (node is RenderParagraph) paragraphs.add(node);
      node.visitChildren(collect);
    }

    collect(root);
    return paragraphs;
  }

  @override
  Widget build(BuildContext context) {
    _occurrenceCursor = 0;
    final bool showSelf =
        widget.showSelfContent && _hasAttachments(widget.node);
    if (!showSelf && widget.node.children.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 10),
        child: Center(
          child: Text(
            '该节点没有子节点',
            style: settingGraphTextStyle(
              TextStyle(
                color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
              ),
              fontSize: 12,
            ),
          ),
        ),
      );
    }

    final List<_PreviewRow> rows = _collectRows();
    // 查找定位需要整棵树都构建出来才能按段落滚动；平时只按需构建可见行，
    // 避免一张卡片把整份大纲的控件全部建出来造成卡顿
    if (widget.highlightKeyword?.isNotEmpty == true) {
      return SingleChildScrollView(
        controller: widget.scrollController,
        padding: widget.padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showSelf) ..._buildAttachments(widget.node),
            for (final _PreviewRow row in rows) _buildRow(row),
          ],
        ),
      );
    }

    final int lead = showSelf ? 1 : 0;
    return ListView.builder(
      controller: widget.scrollController,
      padding: widget.padding,
      itemCount: rows.length + lead,
      itemBuilder: (context, index) {
        if (showSelf && index == 0) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              ..._buildAttachments(widget.node),
              const SizedBox(height: 6),
            ],
          );
        }
        return _buildRow(rows[index - lead]);
      },
    );
  }

  bool _hasAttachments(SettingGraphOutlineNode node) =>
      node.imagePath.isNotEmpty || node.note.isNotEmpty || node.table != null;

  /// 构建节点自身的备注、图片与表格
  List<Widget> _buildAttachments(SettingGraphOutlineNode node) {
    return [
      if (node.imagePath.isNotEmpty) ...[
        _buildImage(node),
        const SizedBox(height: 5),
      ],
      if (node.note.isNotEmpty) ...[
        _buildHighlightedText(
          node.note,
          settingGraphTextStyle(
            TextStyle(
              height: 1.45,
              color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.78),
            ),
            fontSize: 11.5,
          ),
          maxLines: widget.highlightKeyword?.isNotEmpty == true
              ? null
              : _noteMaxLines,
        ),
        const SizedBox(height: 4),
      ],
      if (node.table != null) _buildTable(node.table!),
    ];
  }

  /// 按折叠状态把可见节点摊平成行，供懒加载列表按需构建
  List<_PreviewRow> _collectRows() {
    final List<_PreviewRow> rows = <_PreviewRow>[];
    final bool expandAll = widget.highlightKeyword?.isNotEmpty == true;
    void visit(List<SettingGraphOutlineNode> nodes, int depth) {
      for (final SettingGraphOutlineNode node in nodes) {
        rows.add(_PreviewRow(node, depth));
        if (node.children.isEmpty) continue;
        if (!expandAll && _collapsed.contains(node.key)) continue;
        visit(node.children, depth + 1);
      }
    }

    visit(widget.node.children, 0);
    return rows;
  }

  Widget _buildRow(_PreviewRow row) {
    final SettingGraphOutlineNode node = row.node;
    final int depth = row.depth;
    final bool hasChildren = node.children.isNotEmpty;
    // 查找高亮期间展开全部节点，保证命中内容可见
    final bool expanded =
        widget.highlightKeyword?.isNotEmpty == true ||
        !_collapsed.contains(node.key);
    final double fontSize =
        _baseFontSize + outlineHeadingFontOffset(node.headingLevel);

    return Padding(
      padding: EdgeInsets.only(left: depth * _indent, top: 2, bottom: 3),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _buildFoldHandle(node, hasChildren, expanded, fontSize),
          const SizedBox(width: 6),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                if (node.text.isNotEmpty) _buildRichText(node, fontSize),
                if (node.text.isNotEmpty && _hasAttachments(node))
                  const SizedBox(height: 5),
                ..._buildAttachments(node),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// 圆点默认显示；有子节点时悬停显示折叠图标，折叠状态常显展开图标
  Widget _buildFoldHandle(
    SettingGraphOutlineNode node,
    bool hasChildren,
    bool expanded,
    double fontSize,
  ) {
    final double lineHeight = fontSize * _lineHeight;
    final bool hovering = _hoveredNodeKey == node.key;
    final bool showArrow = hasChildren && (!expanded || hovering);

    final Widget marker = showArrow
        ? AnimatedRotation(
            turns: expanded ? 0.25 : 0,
            duration: const Duration(milliseconds: 140),
            child: Icon(
              Icons.chevron_right_rounded,
              size: 15,
              color: widget.colorScheme.onSurfaceVariant.withValues(
                alpha: 0.65,
              ),
            ),
          )
        : Container(
            width: 4,
            height: 4,
            decoration: BoxDecoration(
              color: widget.accent.withValues(alpha: 0.6),
              shape: BoxShape.circle,
            ),
          );

    final Widget handle = SizedBox(
      width: 18,
      height: lineHeight,
      child: Center(
        child: AnimatedSwitcher(
          duration: const Duration(milliseconds: 120),
          child: KeyedSubtree(key: ValueKey<bool>(showArrow), child: marker),
        ),
      ),
    );

    if (!hasChildren) return handle;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hoveredNodeKey = node.key),
      onExit: (_) {
        if (_hoveredNodeKey == node.key) {
          setState(() => _hoveredNodeKey = null);
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => setState(() {
          if (!_collapsed.add(node.key)) _collapsed.remove(node.key);
        }),
        child: handle,
      ),
    );
  }

  Widget _buildRichText(SettingGraphOutlineNode node, double fontSize) {
    final TextStyle baseStyle = settingGraphTextStyle(
      TextStyle(
        height: _lineHeight,
        color: widget.colorScheme.onSurface.withValues(alpha: 0.92),
      ),
      fontSize: fontSize,
    );
    final List<TextStyleRange> ranges = List<TextStyleRange>.of(
      node.styleRanges,
    )..sort((a, b) => a.start.compareTo(b.start));
    final String text = node.text;
    final List<TextSpan> spans = [];
    int position = 0;

    for (final TextStyleRange range in ranges) {
      if (range.flags.isEmpty) continue;
      final int start = range.start.clamp(0, text.length);
      final int end = range.end.clamp(0, text.length);
      if (start >= end || start < position) continue;
      if (position < start) {
        spans.add(
          TextSpan(text: text.substring(position, start), style: baseStyle),
        );
      }
      spans.add(
        TextSpan(
          text: text.substring(start, end),
          style: defaultStyleResolver(baseStyle, range.flags),
        ),
      );
      position = end;
    }

    if (spans.isEmpty) {
      spans.add(TextSpan(text: text, style: baseStyle));
    } else if (position < text.length) {
      spans.add(TextSpan(text: text.substring(position), style: baseStyle));
    }
    return Text.rich(
      TextSpan(
        style: baseStyle,
        children: _applyKeywordHighlight(spans, text),
      ),
    );
  }

  /// 在已有样式片段上叠加关键词高亮
  List<TextSpan> _applyKeywordHighlight(List<TextSpan> spans, String text) {
    final String? keyword = widget.highlightKeyword;
    if (keyword == null || keyword.isEmpty) return spans;
    final List<TextSelection> matches = <TextSelection>[];
    int from = 0;
    while (true) {
      final int index = text.indexOf(keyword, from);
      if (index < 0) break;
      matches.add(
        TextSelection(baseOffset: index, extentOffset: index + keyword.length),
      );
      from = index + keyword.length;
    }
    final int currentLocal = _takeCurrentOccurrence(matches.length);
    if (matches.isEmpty) return spans;
    return FindMatchHighlighter.apply(
      spans: spans,
      matches: matches,
      currentMatchIndex: currentLocal,
      matchColor: FindMatchHighlighter.getMatchColor(context),
      currentMatchColor: FindMatchHighlighter.getCurrentMatchColor(context),
    );
  }

  /// 给纯文本（备注、表格单元格）叠加关键词高亮
  Widget _buildHighlightedText(
    String text,
    TextStyle style, {
    int? maxLines,
    TextAlign? textAlign,
  }) {
    final String? keyword = widget.highlightKeyword;
    if (keyword == null || keyword.isEmpty) {
      return Text(
        text,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
        textAlign: textAlign,
        style: style,
      );
    }
    final int currentLocal = _takeCurrentOccurrence(
      _countOccurrences(text, keyword),
    );
    final List<TextSpan>? spans = buildSettingGraphKeywordSpans(
      text: text,
      keyword: keyword,
      style: style,
      highlightColor: FindMatchHighlighter.getMatchColor(context),
      currentColor: FindMatchHighlighter.getCurrentMatchColor(context),
      currentOccurrence: currentLocal,
    );
    if (spans == null) {
      return Text(
        text,
        maxLines: maxLines,
        overflow: maxLines == null ? null : TextOverflow.ellipsis,
        textAlign: textAlign,
        style: style,
      );
    }
    return Text.rich(
      TextSpan(style: style, children: spans),
      maxLines: maxLines,
      overflow: maxLines == null ? null : TextOverflow.ellipsis,
      textAlign: textAlign,
    );
  }

  /// 用本次文本的命中数推进游标，返回当前命中在本段内的索引（无则为 -1）
  int _takeCurrentOccurrence(int matchCount) {
    final int target = widget.highlightOccurrence;
    final int local = target >= _occurrenceCursor &&
            target < _occurrenceCursor + matchCount
        ? target - _occurrenceCursor
        : -1;
    _occurrenceCursor += matchCount;
    return local;
  }

  static int _countOccurrences(String text, String keyword) {
    int count = 0;
    int from = 0;
    while (true) {
      final int index = text.indexOf(keyword, from);
      if (index < 0) return count;
      count++;
      from = index + keyword.length;
    }
  }

  Widget _buildImage(SettingGraphOutlineNode node) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 150, maxHeight: 110),
        child: Image.file(
          File(node.imagePath),
          fit: BoxFit.contain,
          errorBuilder: (context, error, stackTrace) => Container(
            width: 110,
            height: 64,
            color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
            child: Icon(
              Icons.broken_image_outlined,
              size: 22,
              color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildTable(OutlineTableData table) {
    if (table.rowCount == 0 || table.columnCount == 0) {
      return const SizedBox.shrink();
    }

    final Color gridColor = widget.colorScheme.outlineVariant.withValues(
      alpha: 0.55,
    );
    final TextAlign textAlign = switch (table.alignment) {
      OutlineTableAlignment.left => TextAlign.left,
      OutlineTableAlignment.center => TextAlign.center,
      OutlineTableAlignment.right => TextAlign.right,
    };

    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: Table(
        border: TableBorder.all(color: gridColor, width: 0.8),
        defaultColumnWidth: const FlexColumnWidth(),
        defaultVerticalAlignment: TableCellVerticalAlignment.middle,
        children: [
          for (int row = 0; row < table.rowCount; row++)
            TableRow(
              decoration: row == 0
                  ? BoxDecoration(
                      color: widget.colorScheme.surfaceContainerHighest
                          .withValues(alpha: 0.5),
                    )
                  : null,
              children: [
                for (final OutlineTableCell cell in table.rows[row])
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 5,
                      vertical: 3,
                    ),
                    child: _buildHighlightedText(
                      cell.text,
                      defaultStyleResolver(
                        settingGraphTextStyle(
                          TextStyle(
                            height: 1.35,
                            color: widget.colorScheme.onSurface.withValues(
                              alpha: 0.9,
                            ),
                          ),
                          fontSize:
                              11.5 +
                              outlineHeadingFontOffset(cell.headingLevel),
                        ),
                        cell.flags,
                      ),
                      textAlign: textAlign,
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

/// 预览列表中的一行：一个节点与其层级缩进
class _PreviewRow {
  const _PreviewRow(this.node, this.depth);

  final SettingGraphOutlineNode node;
  final int depth;
}
