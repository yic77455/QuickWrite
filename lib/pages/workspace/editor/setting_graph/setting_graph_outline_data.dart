import 'dart:io';
import 'package:quick_write/core/models/outline_note.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';
import 'package:quick_write/core/services/workspace/outline_companion_store.dart';
import 'package:quick_write/core/utils/outline_markdown_codec.dart';
import 'package:quick_write/core/utils/text_style_range.dart';

/// 图谱卡片展示的大纲节点快照
class SettingGraphOutlineNode {
  const SettingGraphOutlineNode({
    this.nodeId = '',
    this.nodePath = '',
    this.text = '',
    this.headingLevel = 0,
    this.styleRanges = const [],
    this.note = '',
    this.imagePath = '',
    this.table,
    this.children = const [],
  });

  /// 稳定节点 ID（老文件为空）
  final String nodeId;

  /// 节点在大纲树中的层级索引路径，老文件用于定位
  final String nodePath;

  final String text;
  final int headingLevel;
  final List<TextStyleRange> styleRanges;

  /// 节点备注
  final String note;

  /// 节点图片绝对路径
  final String imagePath;

  final OutlineTableData? table;

  final List<SettingGraphOutlineNode> children;

  /// 折叠状态使用的唯一键
  String get key => nodeId.isNotEmpty ? nodeId : nodePath;

  /// 按稳定 ID 或层级路径查找节点，找不到时按文本兜底
  static SettingGraphOutlineNode? find(
    SettingGraphOutlineNode root, {
    String nodeId = '',
    String nodePath = '',
    String? textFallback,
  }) {
    final SettingGraphOutlineNode? located = _searchByKey(
      root,
      nodeId: nodeId,
      nodePath: nodePath,
    );
    if (located != null) return located;
    final String text = textFallback?.trim() ?? '';
    if (text.isEmpty) return null;
    return _searchByText(root, text);
  }

  static SettingGraphOutlineNode? _searchByKey(
    SettingGraphOutlineNode node, {
    required String nodeId,
    required String nodePath,
  }) {
    if (nodeId.isNotEmpty && node.nodeId == nodeId) return node;
    if (nodeId.isEmpty && nodePath.isNotEmpty && node.nodePath == nodePath) {
      return node;
    }
    for (final SettingGraphOutlineNode child in node.children) {
      final SettingGraphOutlineNode? found = _searchByKey(
        child,
        nodeId: nodeId,
        nodePath: nodePath,
      );
      if (found != null) return found;
    }
    return null;
  }

  static SettingGraphOutlineNode? _searchByText(
    SettingGraphOutlineNode node,
    String text,
  ) {
    if (node.text.trim() == text) return node;
    for (final SettingGraphOutlineNode child in node.children) {
      final SettingGraphOutlineNode? found = _searchByText(child, text);
      if (found != null) return found;
    }
    return null;
  }
}

/// 读取设定项大纲并解析为可供卡片展示的节点树
class SettingGraphOutlineData {
  SettingGraphOutlineData._();

  /// 允许解析的最大大纲层级
  static const int _maxDepth = 20;

  /// 读取整个设定项大纲，根节点为不含内容的虚拟节点
  static Future<SettingGraphOutlineNode?> read(
    String settingItemFilePath,
  ) async {
    try {
      final File file = File(settingItemFilePath);
      if (!await file.exists()) return null;

      final String content = await file.readAsString();
      final Map<String, OutlineNoteData> notes = await OutlineCompanionStore
          .instance
          .readNotes(settingItemFilePath);
      return _parse(content, settingItemFilePath, notes);
    } catch (_) {
      return null;
    }
  }

  static SettingGraphOutlineNode _parse(
    String content,
    String settingItemFilePath,
    Map<String, OutlineNoteData> notes,
  ) {
    final List<String> rawLines = content.split('\n');
    if (rawLines.isNotEmpty && rawLines.last.isEmpty) rawLines.removeLast();

    final List<_Draft> rootChildren = [];
    // 当前打开的层级：深度 → 该层最近的节点
    final List<({int depth, _Draft node})> stack = [];
    // 每个树层级当前已使用的同级索引
    final List<int> counters = [];
    final List<int> levelDepths = [];

    for (final String rawLine in rawLines) {
      String line = rawLine;
      int depth = 0;
      while (line.startsWith('\t')) {
        if (depth < _maxDepth) depth++;
        line = line.substring(1);
      }
      while (line.startsWith('    ')) {
        if (depth < _maxDepth) depth++;
        line = line.substring(4);
      }

      while (levelDepths.isNotEmpty && levelDepths.last >= depth) {
        levelDepths.removeLast();
      }
      final int treeDepth = levelDepths.length;

      while (counters.length <= treeDepth) {
        counters.add(-1);
      }
      if (counters.length > treeDepth + 1) {
        counters.removeRange(treeDepth + 1, counters.length);
      }
      counters[treeDepth]++;

      final ({String text, String? nodeId}) parts =
          OutlineMarkdownCodec.splitNodeId(line);
      final String nodeId = parts.nodeId ?? '';
      final String nodePath = counters.join('.');
      final ({String text, int headingLevel, List<TextStyleRange> styleRanges})
      parsed = OutlineMarkdownCodec.deserialize(parts.text);
      final OutlineNoteData? note =
          notes[nodeId.isNotEmpty ? nodeId : nodePath];

      final _Draft draft = _Draft(
        nodeId: nodeId,
        nodePath: nodePath,
        text: parsed.text,
        headingLevel: parsed.headingLevel,
        styleRanges: parsed.styleRanges,
        note: note?.note ?? '',
        imagePath: note == null || note.imageFileName.isEmpty
            ? ''
            : BookFolderService.settingImageFilePath(
                    settingItemFilePath,
                    note.imageFileName,
                  ) ??
                  '',
        table: note?.table,
      );

      while (stack.isNotEmpty && stack.last.depth >= depth) {
        stack.removeLast();
      }
      if (stack.isEmpty) {
        rootChildren.add(draft);
      } else {
        stack.last.node.children.add(draft);
      }
      stack.add((depth: depth, node: draft));
      levelDepths.add(depth);
    }

    return SettingGraphOutlineNode(
      children: [for (final _Draft draft in rootChildren) draft.toNode()],
    );
  }
}

/// 解析过程中的可变节点
class _Draft {
  _Draft({
    required this.nodeId,
    required this.nodePath,
    required this.text,
    required this.headingLevel,
    required this.styleRanges,
    required this.note,
    required this.imagePath,
    required this.table,
  });

  final String nodeId;
  final String nodePath;
  final String text;
  final int headingLevel;
  final List<TextStyleRange> styleRanges;
  final String note;
  final String imagePath;
  final OutlineTableData? table;
  final List<_Draft> children = [];

  SettingGraphOutlineNode toNode() => SettingGraphOutlineNode(
    nodeId: nodeId,
    nodePath: nodePath,
    text: text,
    headingLevel: headingLevel,
    styleRanges: styleRanges,
    note: note,
    imagePath: imagePath,
    table: table,
    children: [for (final _Draft child in children) child.toNode()],
  );
}
