import 'dart:convert';
import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/cloud_sync/cloud_sync_service.dart';
import 'package:quick_write/core/services/cloud_sync/sync_models.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';

/// 设定项图片文件服务
///
/// 负责删除设定项引用的图片，并在应用启动后清理所有未被引用的图片文件。
class SettingImageService {
  SettingImageService._();

  static final SettingImageService instance = SettingImageService._();

  static const Set<String> _imageExtensions = {
    '.png',
    '.jpg',
    '.jpeg',
    '.gif',
    '.webp',
    '.bmp',
    '.tif',
    '.tiff',
    '.ico',
    '.avif',
    '.heic',
    '.svg',
  };

  static const String _settingsDirName = 'settings';

  bool _isCleaning = false;

  /// 批量删除设定项 image 目录下的图片文件
  ///
  /// 有文件实际被删除时通知云同步。
  Future<void> deleteImages({
    required String? settingItemFilePath,
    required Iterable<String> imageFileNames,
  }) async {
    bool deleted = false;
    for (final String imageFileName in imageFileNames) {
      final String? imagePath = BookFolderService.settingImageFilePath(
        settingItemFilePath,
        imageFileName,
      );
      if (imagePath == null) continue;
      try {
        final File file = File(imagePath);
        if (!await file.exists()) continue;
        await file.delete();
        deleted = true;
      } catch (e) {
        debugPrint('删除设定图片失败: $imagePath，$e');
      }
    }
    if (deleted) CloudSyncService.instance.notifyLocalChange();
  }

  /// 清理未被引用的设定图片
  ///
  /// 仅清理修改时间早于 [before] 的文件，返回删除的图片数量。
  Future<int> cleanupUnusedImages({required DateTime before}) async {
    if (_isCleaning) return 0;
    _isCleaning = true;
    try {
      final Set<String> protectedNames = await _collectRecycleImageNames();
      int deleted = 0;

      final List<Directory> settingsDirs = await _collectSettingsDirs();
      for (final Directory dir in settingsDirs) {
        deleted += await _cleanupSettingsDir(dir, protectedNames, before);
      }

      if (deleted > 0) {
        CloudSyncService.instance.notifyLocalChange();
        debugPrint('已清理未引用设定图片 $deleted 张');
      }
      return deleted;
    } catch (e) {
      debugPrint('清理未引用设定图片失败: $e');
      return 0;
    } finally {
      _isCleaning = false;
    }
  }

  /// 收集所有书籍与全局笔记的 settings 目录
  Future<List<Directory>> _collectSettingsDirs() async {
    final List<Directory> result = [];
    final Directory worksDir = Directory(AppPaths.instance.booksPath);
    if (await worksDir.exists()) {
      await for (final FileSystemEntity entity in worksDir.list(followLinks: false)) {
        if (entity is! Directory) continue;
        final Directory settingsDir = Directory(
          '${entity.path}${Platform.pathSeparator}$_settingsDirName',
        );
        if (await settingsDir.exists()) result.add(settingsDir);
      }
    }

    final Directory notesSettingsDir = Directory(
      '${AppPaths.instance.notesPath}${Platform.pathSeparator}$_settingsDirName',
    );
    if (await notesSettingsDir.exists()) result.add(notesSettingsDir);
    return result;
  }

  /// 递归清理 settings 目录下的 image 子目录
  Future<int> _cleanupSettingsDir(
    Directory dir,
    Set<String> protectedNames,
    DateTime before,
  ) async {
    int deleted = 0;
    final List<FileSystemEntity> children;
    try {
      children = await dir.list(followLinks: false).toList();
    } catch (e) {
      debugPrint('读取设定目录失败: ${dir.path}，$e');
      return 0;
    }

    for (final FileSystemEntity entity in children) {
      if (entity is! Directory) continue;
      final String name = _baseName(entity.path);
      if (name == BookFolderService.settingImageDirName) {
        deleted += await _cleanupImageDir(entity, dir, protectedNames, before);
      } else {
        deleted += await _cleanupSettingsDir(entity, protectedNames, before);
      }
    }
    return deleted;
  }

  /// 清理单个 image 目录中未被同级设定文件引用的图片
  Future<int> _cleanupImageDir(
    Directory imageDir,
    Directory parentDir,
    Set<String> protectedNames,
    DateTime before,
  ) async {
    final List<File> files;
    final List<FileSystemEntity> entities;
    try {
      entities = await imageDir.list(followLinks: false).toList();
    } catch (e) {
      debugPrint('读取图片目录失败: ${imageDir.path}，$e');
      return 0;
    }
    files = entities.whereType<File>().toList();
    if (files.isEmpty) return 0;

    final Set<String> referenced = Set<String>.of(protectedNames);
    final bool parsed = await _collectSiblingReferences(parentDir, referenced);
    // 同级设定文件解析失败时跳过该目录
    if (!parsed) return 0;

    int deleted = 0;
    for (final File file in files) {
      final String name = _baseName(file.path);
      if (name.isEmpty || name.endsWith(kSyncTempSuffix)) continue;
      if (!_isImageFile(name)) continue;
      if (referenced.contains(name)) continue;
      try {
        final FileStat stat = await file.stat();
        if (!stat.modified.isBefore(before)) continue;
        await file.delete();
        deleted++;
      } catch (e) {
        debugPrint('删除未引用图片失败: ${file.path}，$e');
      }
    }
    return deleted;
  }

  /// 收集同级设定文件（伴生 JSON、图谱 JSON）中引用的图片名
  ///
  /// 任一文件解析失败时返回 false，交由调用方放弃该目录的清理。
  Future<bool> _collectSiblingReferences(
    Directory parentDir,
    Set<String> result,
  ) async {
    final List<FileSystemEntity> entities;
    try {
      entities = await parentDir.list(followLinks: false).toList();
    } catch (e) {
      debugPrint('读取设定文件失败: ${parentDir.path}，$e');
      return false;
    }

    for (final FileSystemEntity entity in entities) {
      if (entity is! File) continue;
      final String name = _baseName(entity.path);
      if (!name.endsWith('.json')) continue;
      if (name.endsWith(BookFolderService.viewStateFileSuffix)) continue;
      if (name.endsWith(BookFolderService.legacyFoldStateFileSuffix)) continue;
      try {
        final String content = await entity.readAsString();
        if (content.trim().isEmpty) continue;
        _collectImageNames(jsonDecode(content), result);
      } catch (e) {
        debugPrint('解析设定文件失败: ${entity.path}，$e');
        return false;
      }
    }
    return true;
  }

  /// 收集回收站项中引用的图片名
  ///
  /// 设定项图片不随正文移入回收站，恢复时仍需使用，因此保留这些图片。
  Future<Set<String>> _collectRecycleImageNames() async {
    final Set<String> result = {};
    final String recycleBinPath = await AppPaths.instance.getRecycleBinPath();
    final Directory itemsDir = Directory(
      '$recycleBinPath${Platform.pathSeparator}items',
    );
    if (!await itemsDir.exists()) return result;

    await for (final FileSystemEntity entity in itemsDir.list(followLinks: false)) {
      if (entity is! File) continue;
      final String name = _baseName(entity.path);
      if (name.endsWith(kSyncTempSuffix)) continue;
      if (!name.endsWith('.json') && !name.endsWith('.txt')) continue;
      try {
        final File file = entity;
        // 回收站中的章节正文可能很大，先判断是否为 JSON 再整体读取
        if (name.endsWith('.txt')) {
          final RandomAccessFile raf = await file.open();
          String head = '';
          try {
            head = utf8.decode(await raf.read(64), allowMalformed: true);
          } finally {
            await raf.close();
          }
          if (!head.trimLeft().startsWith('{')) continue;
        }
        final String content = await file.readAsString();
        final String trimmed = content.trimLeft();
        if (!trimmed.startsWith('{')) continue;
        _collectImageNames(jsonDecode(trimmed), result);
      } catch (_) {
        // 回收站中的正文等多半不是 JSON，解析失败直接跳过
      }
    }
    return result;
  }

  /// 递归收集对象中记录的图片文件名
  static void _collectImageNames(dynamic node, Set<String> result) {
    if (node is Map) {
      for (final String key in const ['image', 'imageFileName']) {
        final dynamic value = node[key];
        if (value is String && value.isNotEmpty) {
          final String safeName = _baseName(value);
          if (safeName.isNotEmpty) result.add(safeName);
        }
      }
      for (final dynamic value in node.values) {
        _collectImageNames(value, result);
      }
    } else if (node is List) {
      for (final dynamic value in node) {
        _collectImageNames(value, result);
      }
    }
  }

  static bool _isImageFile(String name) {
    final int dotIndex = name.lastIndexOf('.');
    if (dotIndex <= 0) return false;
    return _imageExtensions.contains(name.substring(dotIndex).toLowerCase());
  }

  static String _baseName(String path) {
    return path.split(RegExp(r'[\\/]')).last;
  }
}
