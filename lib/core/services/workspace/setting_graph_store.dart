import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';

/// 设定图谱数据文件读写
class SettingGraphStore {
  SettingGraphStore._();

  /// 全局单例
  static final SettingGraphStore instance = SettingGraphStore._();

  static const NodeGraphCodec _codec = NodeGraphCodec();

  /// 读取图谱文件，空文件返回空图谱
  Future<GraphDocument> read(String filePath) async {
    final Map<String, Object?>? json = await readJson(filePath);
    if (json == null) return GraphDocument(graph: NodeGraph.empty);
    return _codec.decode(json);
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
        final Object? data = node['data'];
        if (data is! Map) continue;
        final Object? name = data['imageFileName'];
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

  /// 写入图谱 JSON，返回是否成功
  Future<bool> writeJson(String filePath, Map<String, Object?> json) async {
    try {
      final File file = File(filePath);
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      await file.writeAsString(
        const JsonEncoder.withIndent('  ').convert(json),
      );
      return true;
    } catch (e) {
      debugPrint('保存设定图谱失败: $e');
      return false;
    }
  }
}
