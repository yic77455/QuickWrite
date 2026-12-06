import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/widgets.dart';
import 'package:quick_write/core/utils/find_replace_target.dart';
import 'package:quick_write/shared/markdown/markdown_search_mask.dart';
import 'setting_graph_node.dart';
import 'setting_graph_outline_data.dart';

/// 图谱查找的文本字段
enum SettingGraphSearchField {
  title('标题'),
  textContent('文本'),
  comment('注释'),
  importedContent('引入内容');

  const SettingGraphSearchField(this.label);

  /// 结果列表显示名
  final String label;

  /// 仅文本卡片与注释的内容可替换，标题与引入内容只查找
  bool get replaceable => this == textContent || this == comment;

  /// 由结果标签反查字段，未知标签返回 null
  static SettingGraphSearchField? fromLabel(String? label) {
    for (final field in values) {
      if (field.label == label) return field;
    }
    return null;
  }
}

/// 关键词高亮的来源，关闭对应面板时据此清除高亮
enum SettingGraphSearchHitSource { findReplace, globalSearch }

/// 图谱查找命中，[keyword] 为命中的原文，[occurrence] 为所属字段内第几次出现
class SettingGraphSearchHit {
  const SettingGraphSearchHit({
    required this.nodeId,
    required this.field,
    required this.keyword,
    this.occurrence = 0,
  });

  final String nodeId;
  final SettingGraphSearchField field;
  final String keyword;
  final int occurrence;
}

/// 把 [keyword] 在 [text] 中的所有出现处加上高亮底色，未命中返回 null
///
/// [currentOccurrence] 指定哪一次出现是当前命中，用 [currentColor] 区分显示。
List<TextSpan>? buildSettingGraphKeywordSpans({
  required String text,
  required String keyword,
  required TextStyle style,
  required Color highlightColor,
  Color? currentColor,
  int currentOccurrence = -1,
}) {
  if (keyword.isEmpty) return null;
  final List<int> indices = <int>[];
  int searchStart = 0;
  while (true) {
    final int index = text.indexOf(keyword, searchStart);
    if (index < 0) break;
    indices.add(index);
    searchStart = index + keyword.length;
  }
  if (indices.isEmpty) return null;

  final List<TextSpan> spans = <TextSpan>[];
  int cursor = 0;
  for (int i = 0; i < indices.length; i++) {
    final int index = indices[i];
    if (index > cursor) {
      spans.add(TextSpan(text: text.substring(cursor, index)));
    }
    final bool isCurrent = i == currentOccurrence;
    spans.add(
      TextSpan(
        text: keyword,
        style: style.copyWith(
          backgroundColor: isCurrent && currentColor != null
              ? currentColor
              : highlightColor,
        ),
      ),
    );
    cursor = index + keyword.length;
  }
  if (cursor < text.length) {
    spans.add(TextSpan(text: text.substring(cursor)));
  }
  return spans;
}

/// 图谱查找文本片段，[start] 为在拼接文本中的起始偏移
class SettingGraphSearchSegment {
  const SettingGraphSearchSegment({
    required this.nodeId,
    required this.field,
    required this.text,
    required this.start,
  });

  final String nodeId;
  final SettingGraphSearchField field;
  final String text;
  final int start;

  int get end => start + text.length;

  bool get replaceable => field.replaceable;
}

/// 拼接后的查找文本及其片段表
class SettingGraphSearchContent {
  const SettingGraphSearchContent({required this.text, required this.segments});

  final String text;
  final List<SettingGraphSearchSegment> segments;

  /// 偏移所在片段，越界时为 null
  SettingGraphSearchSegment? segmentAt(int offset) {
    for (final segment in segments) {
      if (offset >= segment.start && offset < segment.end) return segment;
    }
    return null;
  }
}

/// 图谱查找宿主，由图谱编辑器实现
abstract class SettingGraphSearchHost {
  /// 取当前图谱的查找文本
  SettingGraphSearchContent buildSearchContent({bool includeImportedContent});

  /// 在片段内替换 [start, end)，返回是否替换成功
  bool replaceSearchText(
    SettingGraphSearchSegment segment,
    int start,
    int end,
    String replacement,
  );

  /// 定位到命中所在的卡片并高亮关键词，[source] 标明命中来自哪个面板
  ///
  /// 返回 false 表示节点尚未加载完成，调用方可稍后重试。
  bool revealSearchMatch(
    SettingGraphSearchHit hit,
    SettingGraphSearchHitSource source,
  );

  /// 批量替换时合并为一条撤销记录
  void beginSearchReplaceBatch();

  void endSearchReplaceBatch();
}

/// 设定图谱的查找替换目标
///
/// 以拼接文本为查找范围，选区偏移持久保存在本对象上；
/// 替换只作用于文本卡片与注释内容，标题和引入内容被跳过。
class SettingGraphFindReplaceTarget implements FindReplaceTarget {
  SettingGraphFindReplaceTarget(this.host);

  final SettingGraphSearchHost host;

  TextSelection _selection = const TextSelection.collapsed(offset: 0);

  SettingGraphSearchContent get _content =>
      host.buildSearchContent(includeImportedContent: true);

  @override
  String get text => _content.text;

  @override
  TextSelection get selection => _selection;

  @override
  set selection(TextSelection value) => _selection = value;

  @override
  bool canReplaceRange(int start, int end) {
    final segment = _content.segmentAt(start);
    return segment != null && segment.replaceable && end <= segment.end;
  }

  @override
  void replaceRange(int start, int end, String replacement) {
    final segment = _content.segmentAt(start);
    if (segment == null || !segment.replaceable || end > segment.end) return;
    host.replaceSearchText(
      segment,
      start - segment.start,
      end - segment.start,
      replacement,
    );
  }

  @override
  void replaceAll(List<TextSelection> matches, String replacement) {
    if (matches.isEmpty) return;
    final content = _content;
    // 从后往前替换，避免同一片段内的偏移变化影响后续匹配
    final sorted = List<TextSelection>.from(matches)
      ..sort((a, b) => b.start.compareTo(a.start));

    host.beginSearchReplaceBatch();
    try {
      for (final match in sorted) {
        final segment = content.segmentAt(match.start);
        if (segment == null || !segment.replaceable) continue;
        if (match.end > segment.end) continue;
        host.replaceSearchText(
          segment,
          match.start - segment.start,
          match.end - segment.start,
          replacement,
        );
      }
    } finally {
      host.endSearchReplaceBatch();
    }
  }

  @override
  void scrollToSelection() {
    final content = _content;
    final segment = content.segmentAt(_selection.start);
    if (segment == null) return;
    final int start = _selection.start.clamp(segment.start, segment.end);
    final int end = _selection.end.clamp(start, segment.end);
    final String keyword = content.text.substring(start, end);
    final int localStart = start - segment.start;
    host.revealSearchMatch(
      SettingGraphSearchHit(
        nodeId: segment.nodeId,
        field: segment.field,
        keyword: keyword,
        occurrence: _countOccurrencesBefore(segment.text, keyword, localStart),
      ),
      SettingGraphSearchHitSource.findReplace,
    );
  }

  /// 统计 [keyword] 在 [text] 的前 [limit] 个字符内出现多少次
  static int _countOccurrencesBefore(String text, String keyword, int limit) {
    if (keyword.isEmpty || limit <= 0) return 0;
    int count = 0;
    int from = 0;
    while (true) {
      final int index = text.indexOf(keyword, from);
      if (index < 0 || index >= limit) break;
      count++;
      from = index + keyword.length;
    }
    return count;
  }

  @override
  void requestFocus() {}

  @override
  void notifyContentChanged() {}
}

/// 构建设定图谱的查找文本
///
/// 标题、文本卡片与注释内容默认纳入；引入内容需 [includeImportedContent] 为 true
/// （全文搜索会过滤引入内容，图谱内查找则包含它）。
SettingGraphSearchContent buildSettingGraphSearchContent({
  required NodeGraph graph,
  Map<String, SettingGraphOutlineNode> sourcePreviews = const {},
  bool includeImportedContent = true,
}) {
  final segments = <SettingGraphSearchSegment>[];
  final buffer = StringBuffer();
  int offset = 0;

  void add(String nodeId, SettingGraphSearchField field, String text) {
    if (text.isEmpty) return;
    if (buffer.isNotEmpty) {
      buffer.write('\n');
      offset += 1;
    }
    segments.add(
      SettingGraphSearchSegment(
        nodeId: nodeId,
        field: field,
        text: text,
        start: offset,
      ),
    );
    buffer.write(text);
    offset += text.length;
  }

  for (final node in _orderedNodes(graph)) {
    if (NodeComment.isComment(node)) {
      add(node.id, SettingGraphSearchField.comment, NodeComment.textOf(node));
      continue;
    }

    add(node.id, SettingGraphSearchField.title, settingGraphNodeTitle(node));
    final type = SettingGraphNodeType.fromValue(node.type);
    switch (type) {
      case SettingGraphNodeType.text:
        // 查找文本只保留可见文字，语法用零宽空格占位，偏移仍与源码一致
        final String markdown = settingGraphNodeContentMarkdown(node);
        add(
          node.id,
          SettingGraphSearchField.textContent,
          maskMarkdownSyntaxForSearch(markdown),
        );
        break;
      case SettingGraphNodeType.chapter:
        if (includeImportedContent) {
          add(
            node.id,
            SettingGraphSearchField.importedContent,
            settingGraphNodeContent(node),
          );
        }
        break;
      case SettingGraphNodeType.setting:
      case SettingGraphNodeType.outline:
        final preview = sourcePreviews[node.id];
        if (includeImportedContent && preview != null) {
          add(
            node.id,
            SettingGraphSearchField.importedContent,
            _flattenPreview(
              preview,
              showSelfContent: type == SettingGraphNodeType.outline,
            ),
          );
        }
        break;
      case SettingGraphNodeType.image:
        break;
    }
  }

  return SettingGraphSearchContent(text: buffer.toString(), segments: segments);
}

/// 按位置从左上到右下排列节点，保证结果顺序稳定
List<GraphNode> _orderedNodes(NodeGraph graph) {
  final nodes = graph.nodes.values.toList();
  nodes.sort((a, b) {
    final int dy = a.position.dy.compareTo(b.position.dy);
    if (dy != 0) return dy;
    final int dx = a.position.dx.compareTo(b.position.dx);
    if (dx != 0) return dx;
    return a.id.compareTo(b.id);
  });
  return nodes;
}

/// 按卡片展示顺序拼接大纲预览文本，与预览组件保持一致的可见内容
String _flattenPreview(
  SettingGraphOutlineNode node, {
  required bool showSelfContent,
}) {
  final buffer = StringBuffer();

  void write(String text) {
    if (text.trim().isEmpty) return;
    if (buffer.isNotEmpty) buffer.write('\n');
    buffer.write(text);
  }

  void writeAttachments(SettingGraphOutlineNode target) {
    write(target.note);
    final table = target.table;
    if (table == null) return;
    for (final row in table.rows) {
      final line = row
          .map(
            (cell) =>
                cell.text.replaceAll('\r', ' ').replaceAll('\n', ' ').trim(),
          )
          .where((text) => text.isNotEmpty)
          .join('  ');
      write(line);
    }
  }

  void writeChildren(SettingGraphOutlineNode target) {
    for (final child in target.children) {
      write(child.text);
      writeAttachments(child);
      writeChildren(child);
    }
  }

  if (showSelfContent) writeAttachments(node);
  writeChildren(node);
  return buffer.toString();
}
