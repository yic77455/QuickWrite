import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 图谱节点摘要
///
/// 供大纲关联选择器展示与跳转定位使用，只保留标题、正文与类型。
class SettingGraphNodeSummary {
  const SettingGraphNodeSummary({
    required this.id,
    this.title = '',
    this.content = '',
    this.type = '',
  });

  /// 节点稳定 ID
  final String id;

  /// 节点标题
  final String title;

  /// 节点正文
  final String content;

  /// 节点类型标识
  final String type;

  /// 展示用标题，空标题统一显示为「未命名节点」
  String get displayTitle => title.trim().isEmpty ? '未命名节点' : title.trim();
}

/// 设定图谱数据文件读写
class SettingGraphStore {
  SettingGraphStore._();

  /// 全局单例
  static final SettingGraphStore instance = SettingGraphStore._();

  /// 最近一次写入失败的原因，成功时为 null
  String? lastWriteError;

  static const NodeGraphCodec _codec = NodeGraphCodec();

  /// 移动端画布视口字段，桌面端沿用 viewport
  static const String mobileViewportKey = 'mobile_viewport';

  /// 将当前平台视口补到 viewport 字段，供 codec 读取
  Map<String, Object?> withCurrentViewport(Map<String, Object?> json) =>
      <String, Object?>{
        ...json,
        'viewport': PlatformCapabilities.isMobile
            ? json[mobileViewportKey]
            : json['viewport'],
      };

  /// 读取图谱文件，空文件返回空图谱
  Future<GraphDocument> read(String filePath) async {
    final Map<String, Object?>? json = await readJson(filePath);
    if (json == null) return GraphDocument(graph: NodeGraph.empty);
    return _codec.decode(withCurrentViewport(json));
  }

  /// 读取图谱 JSON，文件不存在或为空时返回 null
  Future<Map<String, Object?>?> readJson(String filePath) async {
    final File file = File(filePath);
    if (!await file.exists()) return null;

    final String content = await file.readAsString();
    if (content.trim().isEmpty) return null;

    final Object? decoded = jsonDecode(content);
    if (decoded is! Map) throw const FormatException('图谱文件格式不正确');
    return Map<String, Object?>.from(decoded);
  }

  /// 读出图谱中的节点摘要，按文件中的节点顺序返回
  ///
  /// 节点字段存放在 `fields[].values` 中，兼容旧版直接写在 `data` 下的结构。
  Future<List<SettingGraphNodeSummary>> readNodeSummaries(
    String filePath,
  ) async {
    final Map<String, Object?>? json;
    try {
      json = await readJson(filePath);
    } catch (_) {
      return const [];
    }
    if (json == null) return const [];

    final Object? rawNodes = json['nodes'];
    if (rawNodes is! List) return const [];

    final List<SettingGraphNodeSummary> summaries = [];
    for (final Object? rawNode in rawNodes) {
      if (rawNode is! Map) continue;
      final Object? id = rawNode['id'];
      if (id is! String || id.isEmpty) continue;

      final Map<String, Object?> fields = _nodeFields(rawNode);
      summaries.add(
        SettingGraphNodeSummary(
          id: id,
          title: (fields['title'] as String?) ?? '',
          content: (fields['content'] as String?) ?? '',
          type: (rawNode['type'] as String?) ?? '',
        ),
      );
    }
    return summaries;
  }

  /// 合并节点各字段分组的取值
  static Map<String, Object?> _nodeFields(Map<Object?, Object?> node) {
    final Map<String, Object?> fields = {};
    final Object? groups = node['fields'];
    if (groups is List) {
      for (final Object? group in groups) {
        if (group is! Map) continue;
        final Object? values = group['values'];
        if (values is! Map) continue;
        values.forEach((key, value) {
          if (key is String) fields[key] = value;
        });
      }
    }
    final Object? data = node['data'];
    if (data is Map) {
      data.forEach((key, value) {
        if (key is String) fields.putIfAbsent(key, () => value);
      });
    }
    return fields;
  }

  /// 读出图谱文件中引用的图片文件名
  ///
  /// 用于设定改名或移动分组时同步迁移图片，解析失败时返回空集合。
  static Set<String> imageFileNamesOf(String content) {
    final Set<String> names = {};
    try {
      final Object? decoded = jsonDecode(content);
      if (decoded is! Map || decoded['nodes'] is! List) return names;
      for (final Object? node in decoded['nodes'] as List) {
        if (node is! Map) continue;
        final Object? name = _nodeFields(node)['imageFileName'];
        if (name is String && name.isNotEmpty) names.add(name);
      }
    } catch (_) {
      // 文件不是合法图谱时视为没有图片
    }
    return names;
  }

  /// 写入图谱文件，返回是否成功
  Future<bool> write(String filePath, GraphDocument document) =>
      writeJson(filePath, _codec.encode(document));

  /// 写入图谱 JSON，返回是否成功，失败原因记录在 [lastWriteError]
  Future<bool> writeJson(String filePath, Map<String, Object?> json) async {
    try {
      final File file = File(filePath);
      Map<String, Object?> existing = const <String, Object?>{};
      if (await file.exists()) {
        try {
          existing = await readJson(filePath) ?? const <String, Object?>{};
        } catch (_) {
          // 原文件损坏时按新文件写入
        }
      }
      final Map<String, Object?> merged = <String, Object?>{
        ...json,
        if (existing[mobileViewportKey] != null)
          mobileViewportKey: existing[mobileViewportKey],
      };
      // 移动端写入时把视口落到 mobile_viewport，保留桌面端的 viewport
      if (PlatformCapabilities.isMobile) {
        if (json['viewport'] != null) {
          merged[mobileViewportKey] = json['viewport'];
        }
        if (existing['viewport'] != null) {
          merged['viewport'] = existing['viewport'];
        } else {
          merged.remove('viewport');
        }
      }
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(merged),
      );
      lastWriteError = null;
      return true;
    } on FileSystemException catch (e) {
      lastWriteError = e.osError?.message ?? e.message;
      debugPrint('保存设定图谱失败: $e');
      return false;
    } catch (e) {
      lastWriteError = e.toString();
      debugPrint('保存设定图谱失败: $e');
      return false;
    }
  }
}
