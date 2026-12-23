import 'dart:async';
import 'dart:convert';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/rich_clipboard.dart';
import 'setting_graph_node.dart';

/// 一份可粘贴的图谱片段及其来源上下文
class SettingGraphClipboardPayload {
  const SettingGraphClipboardPayload({
    required this.fragment,
    required this.sourceFilePath,
    required this.bookUuid,
    required this.isNote,
    required this.fromSystem,
  });

  /// 相对坐标片段
  final GraphFragment fragment;

  /// 来源图谱文件路径，用于定位源图片目录
  final String sourceFilePath;

  /// 来源所属书籍 UUID（笔记图谱为 null）
  final String? bookUuid;

  /// 来源是否为笔记图谱
  final bool isNote;

  /// 是否来自系统剪贴板私有格式（false 表示来自进程内共享缓存）
  final bool fromSystem;
}

/// 一次剪贴板读取的结果：完整片段（如有）、图片与纯文本
class SettingGraphClipboardRead {
  const SettingGraphClipboardRead({
    this.payload,
    this.plainText,
    this.html,
    this.sourceUrl,
    this.hasImage = false,
    this.imageFilePaths = const <String>[],
  });

  /// 解码出的完整片段，外部内容或空剪贴板时为 null
  final SettingGraphClipboardPayload? payload;

  /// 系统剪贴板纯文本
  final String? plainText;

  /// 系统剪贴板 HTML 富文本片段
  final String? html;

  /// HTML 来源网页地址
  final String? sourceUrl;

  /// 系统剪贴板是否包含位图图片
  final bool hasImage;

  /// 系统剪贴板文件列表中的图片文件路径
  final List<String> imageFilePaths;
}

/// 设定图谱剪贴板：完整片段走私有格式，公开文本层为 Markdown，纯文本可兜底建卡
class SettingGraphClipboardBridge {
  SettingGraphClipboardBridge._();

  /// 私有格式标识，同时用作 Windows 剪贴板格式名与各平台自定义类型名
  static const String customType = 'application/x-quick-write-setting-graph';

  static const String _kind = 'quick_write/setting-graph-fragment';
  static const int _formatVersion = 1;
  static const NodeGraphCodec _codec = NodeGraphCodec();

  static SettingGraphClipboardPayload? _memoryPayload;
  static String? _memoryPlainText;
  static Future<void>? _pendingWrite;

  /// 将复制的片段写入进程内共享缓存与系统剪贴板（Markdown + 私有格式）
  static void writeCopied({
    required GraphFragment fragment,
    required String sourceFilePath,
    required String? bookUuid,
    required bool isNote,
  }) {
    if (fragment.isEmpty) return;
    String plainText = markdownForGraph(fragment.graph).trim();
    if (plainText.isEmpty) {
      plainText = fragment.graph.nodes.values
          .map((node) => settingGraphNodeTitle(node).trim())
          .firstWhere((title) => title.isNotEmpty, orElse: () => '卡片');
    }
    final payload = SettingGraphClipboardPayload(
      fragment: fragment,
      sourceFilePath: sourceFilePath,
      bookUuid: bookUuid,
      isNote: isNote,
      fromSystem: false,
    );
    _memoryPayload = payload;
    _memoryPlainText = plainText;

    final jsonText = encodeFragment(
      fragment: fragment,
      sourceFilePath: sourceFilePath,
      bookUuid: bookUuid,
      isNote: isNote,
    );
    final Future<void> task = _writeSystemQuietly(plainText, jsonText);
    _pendingWrite = task;
    unawaited(task.whenComplete(() {
      if (identical(_pendingWrite, task)) _pendingWrite = null;
    }));
  }

  static Future<void> _writeSystemQuietly(String plainText, String jsonText) async {
    try {
      await RichClipboard.writeCustom(
        plainText: plainText,
        customType: customType,
        customData: jsonText,
      );
    } catch (e) {
      debugPrint('写入图谱剪贴板失败: $e');
    }
  }

  /// 读取剪贴板：优先私有格式，其次与当前剪贴板文本匹配的内存片段，最后给纯文本
  static Future<SettingGraphClipboardRead> read() async {
    final Future<void>? pending = _pendingWrite;
    if (pending != null) await pending;

    CustomClipboardContent content;
    try {
      content = await RichClipboard.readCustom(customType);
    } catch (e) {
      debugPrint('读取图谱剪贴板失败: $e');
      return const SettingGraphClipboardRead();
    }

    final customData = content.customData;
    if (customData != null && customData.isNotEmpty) {
      final decoded = decodePayload(customData, fromSystem: true);
      if (decoded != null) {
        return SettingGraphClipboardRead(
          payload: decoded,
          plainText: content.text,
        );
      }
    }

    final cached = _memoryPayload;
    if (cached != null &&
        !content.hasImage &&
        content.imageFilePaths.isEmpty &&
        _memoryPlainText != null &&
        content.text == _memoryPlainText) {
      return SettingGraphClipboardRead(
        payload: cached,
        plainText: content.text,
      );
    }

    return SettingGraphClipboardRead(
      plainText: content.text,
      html: content.html,
      sourceUrl: content.sourceUrl,
      hasImage: content.hasImage,
      imageFilePaths: content.imageFilePaths,
    );
  }

  /// 供右键菜单、移动端按钮同步缓存的异步状态刷新
  static Future<bool> canPaste() async {
    try {
      final result = await read();
      if (result.payload != null) return true;
      if (result.hasImage || result.imageFilePaths.isNotEmpty) return true;
      final text = result.plainText;
      return text != null && text.trim().isNotEmpty;
    } catch (_) {
      return true;
    }
  }

  /// 编码片段为私有 JSON 文本
  static String encodeFragment({
    required GraphFragment fragment,
    required String sourceFilePath,
    required String? bookUuid,
    required bool isNote,
  }) {
    final Map<String, Object?> document = _codec.encode(
      GraphDocument(graph: fragment.graph),
    );
    return jsonEncode(<String, Object?>{
      'kind': _kind,
      'version': _formatVersion,
      'origin': <double>[fragment.origin.dx, fragment.origin.dy],
      'sourceFilePath': sourceFilePath,
      'bookUuid': bookUuid,
      'isNote': isNote,
      'document': document,
    });
  }

  /// 解码私有 JSON 文本，非本格式或损坏时返回 null
  static SettingGraphClipboardPayload? decodePayload(
    String jsonText, {
    bool fromSystem = true,
  }) {
    try {
      final Object? raw = jsonDecode(jsonText);
      if (raw is! Map || raw['kind'] != _kind) return null;
      final rawDoc = raw['document'];
      if (rawDoc is! Map) return null;
      final GraphDocument doc = _codec.decode(
        Map<String, Object?>.from(rawDoc),
      );
      if (doc.graph.nodes.isEmpty) return null;

      Offset origin = Offset.zero;
      final rawOrigin = raw['origin'];
      if (rawOrigin is List && rawOrigin.length == 2) {
        final dx = rawOrigin[0];
        final dy = rawOrigin[1];
        if (dx is num && dy is num) {
          origin = Offset(dx.toDouble(), dy.toDouble());
        }
      }
      final rawBookUuid = raw['bookUuid'];
      return SettingGraphClipboardPayload(
        fragment: GraphFragment(graph: doc.graph, origin: origin),
        sourceFilePath: raw['sourceFilePath'] as String? ?? '',
        bookUuid: rawBookUuid is String && rawBookUuid.isNotEmpty
            ? rawBookUuid
            : null,
        isNote: raw['isNote'] == true,
        fromSystem: fromSystem,
      );
    } catch (_) {
      return null;
    }
  }

  /// 生成对外公开的 Markdown 文本，供外部应用与大纲/正文直接粘贴
  static String markdownForGraph(NodeGraph graph) {
    final List<GraphNode> nodes = graph.nodes.values.toList()..sort((a, b) {
      final int dy = a.position.dy.compareTo(b.position.dy);
      return dy != 0 ? dy : a.position.dx.compareTo(b.position.dx);
    });
    final List<String> blocks = <String>[];
    for (final node in nodes) {
      final String? block = _markdownBlock(node);
      if (block != null && block.isNotEmpty) blocks.add(block);
    }
    return blocks.join('\n\n');
  }

  static String? _markdownBlock(GraphNode node) {
    if (NodeComment.isComment(node)) {
      final String text = node.fieldOr<String>(NodeComment.textKey, '').trim();
      return text.isEmpty ? null : text;
    }
    final SettingGraphNodeType type = SettingGraphNodeType.fromValue(node.type);
    if (type == SettingGraphNodeType.image) {
      final String fileName = settingGraphNodeImageFileName(node);
      String title = settingGraphNodeTitle(node).trim();
      if (title.isEmpty || title == '未命名') title = '图片';
      if (fileName.isEmpty) return title;
      return '![$title](image/$fileName)';
    }

    String title = node.fieldOr<String>('title', '').trim();
    if (title == '未命名') title = '';
    String markdown = settingGraphNodeContentMarkdown(node).trim();
    if (markdown.isEmpty) {
      markdown = node.fieldOr<String>('content', '').trim();
    }
    if (type == SettingGraphNodeType.text &&
        (title.isEmpty || title == 'Markdown')) {
      return markdown.isEmpty ? null : markdown;
    }
    if (markdown.isEmpty) return title.isEmpty ? null : '## $title';
    return title.isEmpty ? markdown : '## $title\n\n$markdown';
  }

  /// 把剪贴板纯文本构造成单张文本卡片的片段
  static GraphFragment fragmentFromPlainText(String text) =>
      fragmentFromMarkdown(text);

  /// 把 Markdown 文本构造成单张文本卡片的片段
  static GraphFragment fragmentFromMarkdown(String markdown) {
    final String trimmed = markdown.trim();
    GraphNode node = createSettingGraphNode(
      id: 'clipboard_text',
      type: SettingGraphNodeType.text,
      position: Offset.zero,
      title: 'Markdown',
    );
    node = settingGraphNodeWithMarkdownContent(
      node,
      trimmed,
      settingGraphMarkdownToPlainText(trimmed),
    );
    return GraphFragment(
      graph: NodeGraph(nodes: <GraphNode>[node]),
      origin: Offset.zero,
    );
  }
}
