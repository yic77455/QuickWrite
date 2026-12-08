import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';

/// 同步冲突处理
///
/// 负责在用户选择冲突副本后，把副本内容落回正式文件，
/// 使下一次同步能够把用户确认的版本推送到云端
class SyncConflictResolver {
  SyncConflictResolver._();

  /// 冲突副本文件名中的固定标记
  ///
  /// 保留连字符并要求完整时间戳，避免章节名中只是包含「冲突」时被误判
  static const String _copyMarker = '(冲突-';

  /// 不参与冲突副本扫描的目录
  static const Set<String> _skippedDirs = {'sync', 'cache'};

  /// 扫描本机当前存在的全部冲突副本
  static Future<List<SyncConflictCopy>> findAll() async {
    if (!AppPaths.instance.isInitialized) return const [];

    final copies = <SyncConflictCopy>[];
    await _scanDirectory(Directory(AppPaths.instance.appRootPath), copies);
    copies.sort((a, b) {
      final aTime = a.createdAt;
      final bTime = b.createdAt;
      if (aTime != null && bTime != null) {
        final byTime = bTime.compareTo(aTime);
        if (byTime != 0) return byTime;
      } else if (aTime != bTime) {
        return aTime == null ? 1 : -1;
      }
      return a.copyPath.compareTo(b.copyPath);
    });
    return copies;
  }

  /// 递归扫描目录中的冲突副本
  static Future<void> _scanDirectory(
    Directory directory,
    List<SyncConflictCopy> copies,
  ) async {
    try {
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is Directory) {
          final name = entity.path.split(Platform.pathSeparator).last;
          if (_skippedDirs.contains(name)) continue;
          await _scanDirectory(entity, copies);
          continue;
        }
        if (entity is! File) continue;

        final originalPath = originalPathOfCopy(entity.path);
        if (originalPath != null) {
          copies.add(
            SyncConflictCopy(
              copyPath: entity.path,
              originalPath: originalPath,
              createdAt: generatedAtOfCopy(entity.path) ??
                  (await entity.stat()).modified,
            ),
          );
        }
      }
    } catch (e) {
      debugPrint('扫描冲突副本失败: ${directory.path}，$e');
    }
  }

  /// 拆分文件名与扩展名，复合扩展名整体保留
  static ({String stem, String extension}) _splitFileName(String name) {
    for (final extension in kConflictCompoundExtensions) {
      final lower = name.toLowerCase();
      if (lower.endsWith(extension)) {
        return (
          stem: name.substring(0, name.length - extension.length),
          extension: extension,
        );
      }
    }
    final dotIndex = name.lastIndexOf('.');
    if (dotIndex <= 0) return (stem: name, extension: '');
    return (
      stem: name.substring(0, dotIndex),
      extension: name.substring(dotIndex),
    );
  }

  /// 从冲突副本文件名中解析产生时间
  static DateTime? generatedAtOfCopy(String copyPath) {
    final name = copyPath.split(Platform.pathSeparator).last;
    final parts = _splitFileName(name);
    var stem = parts.stem;
    if (stem.endsWith(')')) stem = stem.substring(0, stem.length - 1);
    final markerIndex = stem.lastIndexOf(_copyMarker);
    if (markerIndex == -1) return null;

    final suffix = stem.substring(markerIndex + _copyMarker.length);
    final match = RegExp(r'-(\d{8})-(\d{6})$').firstMatch(suffix);
    if (match == null) return null;

    final date = match.group(1)!;
    final time = match.group(2)!;
    return DateTime.tryParse(
      '${date.substring(0, 4)}-${date.substring(4, 6)}-${date.substring(6, 8)}'
      'T${time.substring(0, 2)}:${time.substring(2, 4)}:${time.substring(4, 6)}',
    );
  }

  /// 由冲突副本路径还原其对应的正式文件路径
  ///
  /// 副本命名格式为「原文件名(冲突-设备名-时间戳).扩展名」
  static String? originalPathOfCopy(String copyPath) {
    final separatorIndex = copyPath.lastIndexOf(Platform.pathSeparator);
    final directory = separatorIndex == -1
        ? ''
        : copyPath.substring(0, separatorIndex);
    final name = separatorIndex == -1
        ? copyPath
        : copyPath.substring(separatorIndex + 1);

    final parts = _splitFileName(name);
    var stem = parts.stem;
    final extension = parts.extension;
    if (stem.endsWith(')')) stem = stem.substring(0, stem.length - 1);

    final markerIndex = stem.lastIndexOf(_copyMarker);
    if (markerIndex == -1) return null;

    final suffix = stem.substring(markerIndex + _copyMarker.length);
    if (!RegExp(r'-\d{8}-\d{6}$').hasMatch(suffix)) return null;

    final originalName = '${stem.substring(0, markerIndex)}$extension';
    return directory.isEmpty
        ? originalName
        : '$directory${Platform.pathSeparator}$originalName';
  }

  /// 删除冲突副本，保留当前正式文件
  static Future<void> deleteCopy(SyncConflictCopy conflict) async {
    final file = File(conflict.copyPath);
    if (await file.exists()) await file.delete();
  }

  /// 用冲突副本替换正式文件
  ///
  /// 先复制到正式文件旁的临时文件，再重命名覆盖目标，避免写入中途失败留下半截内容；
  /// 替换成功后删除冲突副本，避免同一内容以副本形式长期残留。
  /// 副本不存在时抛出异常，由调用方提示用户
  static Future<void> replaceWithCopy(SyncConflictCopy conflict) async {
    final copyFile = File(conflict.copyPath);
    if (!await copyFile.exists()) {
      throw StateError('冲突副本已不存在');
    }

    final originalFile = File(conflict.originalPath);
    final originalDir = originalFile.parent;
    if (!await originalDir.exists()) {
      await originalDir.create(recursive: true);
    }

    // 清理可能残留的同名临时文件，避免复制时读到旧内容
    final tempFile = File('${conflict.originalPath}$kSyncTempSuffix');
    if (await tempFile.exists()) {
      await tempFile.delete();
    }

    await copyFile.copy(tempFile.path);
    try {
      // 目标已存在时 rename 会直接替换，避免出现「先删除再改名」的空窗
      await tempFile.rename(conflict.originalPath);
    } catch (e) {
      // 替换失败时清理临时文件，避免残留半成品干扰后续同步
      if (await tempFile.exists()) {
        await tempFile.delete();
      }
      rethrow;
    }

    // 正式文件已持有用户选择的版本，副本不再需要保留
    await copyFile.delete();
    debugPrint('已用冲突副本替换正式文件: ${conflict.originalPath}');
  }
}
