import 'dart:io';
import 'package:flutter/material.dart';
import 'package:isar/isar.dart';
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/models/book.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/setting_group.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/models/volume.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';
import 'package:quick_write/core/services/workspace/outline_companion_store.dart';
import 'package:quick_write/core/services/workspace/setting_graph_store.dart';
import 'package:quick_write/core/utils/docx_builder.dart';
import 'package:quick_write/core/utils/relative_path_utils.dart';
import 'package:quick_write/core/utils/setting_docx_exporter.dart';
import 'package:quick_write/core/utils/setting_group_tree.dart';
import 'package:quick_write/core/utils/setting_markdown_exporter.dart';
import 'package:path/path.dart' as p;

/// 导出格式
enum ExportFormat {
  /// TXT 纯文本格式
  txt,
  /// DOCX 文档格式
  docx,
}

/// 设定文件导出格式
enum SettingExportFormat {
  /// 原格式：设定文件与伴生文件原样复制
  original,
  /// Markdown：伴生数据按 MD 语法写入设定文件
  markdown,
  /// DOCX：还原节点样式与层级
  docx,
}

/// 导出进度回调类型
typedef ExportProgressCallback = void Function(int current, int total, String status);

/// 构建分组 UUID 到名称路径的映射，以及按分组树先序排列的分组 UUID 列表
({Map<String, List<String>> paths, List<String> preorder}) _buildSettingGroupPaths(
  List<SettingGroupModel> groups,
) {
  final tree = SettingGroupTree(groups);
  final paths = <String, List<String>>{};
  final preorder = <String>[];
  for (final group in tree.flattenPreorder()) {
    paths[group.uuid] = tree.pathNamesOf(group.uuid);
    preorder.add(group.uuid);
  }
  return (paths: paths, preorder: preorder);
}

/// 获取设定项相对于导出根分组的子分组名称路径
List<String> _relativeGroupPathNames(
  Map<String, List<String>> groupPaths,
  String? rootGroupUuid,
  String itemGroupUuid,
) {
  final itemPath = groupPaths[itemGroupUuid] ?? const <String>[];
  if (rootGroupUuid == null || rootGroupUuid.isEmpty) return itemPath;
  final rootPath = groupPaths[rootGroupUuid];
  if (rootPath == null || itemPath.length < rootPath.length) return itemPath;
  for (var i = 0; i < rootPath.length; i++) {
    if (itemPath[i] != rootPath[i]) return itemPath;
  }
  return itemPath.sublist(rootPath.length);
}

/// 导出结果
class ExportResult {
  /// 是否成功
  final bool success;
  /// 错误信息
  final String? errorMessage;
  /// 导出的文件/文件夹路径
  final String? exportPath;
  /// 导出的书籍数量
  final int bookCount;

  ExportResult({
    required this.success,
    this.errorMessage,
    this.exportPath,
    this.bookCount = 0,
  });
}

/// 书籍导出服务
///
/// 负责将书籍导出为 txt 或 docx 格式：
/// - 合并导出：将一本书的所有章节合并为一个文件
/// - 按结构导出：按照分卷建文件夹、每章一个文件的目录结构导出
class BookExportService {
  /// 单例实例
  static final BookExportService instance = BookExportService._internal();
  BookExportService._internal();

  /// 导出单本书籍
  ///
  /// [book] 要导出的书籍模型
  /// [exportDir] 导出目标目录
  /// [format] 导出格式（txt 或 docx）
  /// [mergeIntoOneFile] 是否合并为一个文件导出
  /// [isar] Isar 数据库实例，用于查询章节和分卷数据
  /// [onProgress] 进度回调
  Future<ExportResult> exportBook({
    required BookModel book,
    required String exportDir,
    required ExportFormat format,
    required bool mergeIntoOneFile,
    required Isar isar,
    ExportProgressCallback? onProgress,
  }) async {
    try {
      // 查询该书籍的所有章节和分卷
      final chapters = await isar.chapterModels
          .where()
          .filter()
          .bookUuidEqualTo(book.uuid)
          .sortByOrderIndex()
          .findAll();

      final volumes = await isar.volumeModels
          .where()
          .filter()
          .bookUuidEqualTo(book.uuid)
          .sortByOrderIndex()
          .findAll();

      // 查询该书籍的所有设定项和设定分组
      final settingItems = await isar.settingItemModels
          .where()
          .filter()
          .bookUuidEqualTo(book.uuid)
          .sortByOrderIndex()
          .findAll();

      final settingGroups = await isar.settingGroupModels
          .where()
          .filter()
          .bookUuidEqualTo(book.uuid)
          .sortByOrderIndex()
          .findAll();

      if (chapters.isEmpty && settingItems.isEmpty) {
        return ExportResult(
          success: false,
          errorMessage: '书籍「${book.title}」没有可导出的内容',
        );
      }

      // 获取书籍文件夹路径
      final worksPath = await AppPaths.instance.getBooksPath();
      final bookFolderPath = '$worksPath${Platform.pathSeparator}${book.title}';

      final extension = format == ExportFormat.txt ? '.txt' : '.docx';

      if (mergeIntoOneFile) {
        // 合并为文件导出
        return await _exportMerged(
          book: book,
          chapters: chapters,
          volumes: volumes,
          settingItems: settingItems,
          settingGroups: settingGroups,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          extension: extension,
          format: format,
          onProgress: onProgress,
        );
      } else {
        // 按目录结构导出
        return await _exportStructured(
          book: book,
          chapters: chapters,
          volumes: volumes,
          settingItems: settingItems,
          settingGroups: settingGroups,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          extension: extension,
          format: format,
          onProgress: onProgress,
        );
      }
    } catch (e) {
      debugPrint('导出书籍失败: $e');
      return ExportResult(
        success: false,
        errorMessage: '导出失败: $e',
      );
    }
  }

  /// 合并为文件导出
  ///
  /// 章节合并为一个文件，设定项合并为另一个文件。
  /// 如果设定项为空，则只导出章节文件。
  Future<ExportResult> _exportMerged({
    required BookModel book,
    required List<ChapterModel> chapters,
    required List<VolumeModel> volumes,
    required List<SettingItemModel> settingItems,
    required List<SettingGroupModel> settingGroups,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    final totalItems = chapters.length + settingItems.length;
    int processedItems = 0;
    onProgress?.call(0, totalItems, '正在准备导出...');

    // 分卷 UUID -> 分卷名称 的映射
    final volumeMap = <String, String>{};
    for (final v in volumes) {
      volumeMap[v.uuid] = v.name;
    }

    // 分组 UUID -> 分组名称路径 的映射
    final groupInfo = _buildSettingGroupPaths(settingGroups);
    final groupPaths = groupInfo.paths;

    // ========== 导出正文合并文件 ==========
    if (chapters.isNotEmpty) {
      final sortedChapters = _sortChaptersForMerged(chapters, volumes.map((v) => v.uuid).toList());
      final chapterFileName = _sanitizeFileName(book.title) + extension;
      final chapterFilePath = p.join(exportDir, chapterFileName);

      if (format == ExportFormat.txt) {
        final buffer = StringBuffer();
        String currentVolumeUuid = '';
        bool hasUnvolumeHeader = false;

        for (final chapter in sortedChapters) {
          if (chapter.volumeUuid.isNotEmpty && chapter.volumeUuid != currentVolumeUuid) {
            currentVolumeUuid = chapter.volumeUuid;
            final volumeName = volumeMap[chapter.volumeUuid] ?? '';
            if (volumeName.isNotEmpty) {
              buffer.writeln();
              buffer.writeln('【$volumeName】');
              buffer.writeln();
            }
          } else if (chapter.volumeUuid.isEmpty && !hasUnvolumeHeader) {
            hasUnvolumeHeader = true;
            buffer.writeln();
            buffer.writeln('【未分卷】');
            buffer.writeln();
          }

          buffer.writeln(chapter.title);
          buffer.writeln();

          final content = await _readChapterContent(bookFolderPath, chapter.filePath);
          if (content.isNotEmpty) {
            buffer.writeln(content);
            buffer.writeln();
          }

          processedItems++;
          onProgress?.call(processedItems, totalItems, '正在导出: ${chapter.title}');
        }

        await File(chapterFilePath).writeAsString(buffer.toString());
      } else {
        final docx = DocxBuilder();
        docx.addHeading(book.title, level: 1);
        docx.addEmptyParagraph();

        String currentVolumeUuid = '';
        bool hasUnvolumeHeader = false;
        for (final chapter in sortedChapters) {
          if (chapter.volumeUuid.isNotEmpty && chapter.volumeUuid != currentVolumeUuid) {
            currentVolumeUuid = chapter.volumeUuid;
            final volumeName = volumeMap[chapter.volumeUuid] ?? '';
            if (volumeName.isNotEmpty) {
              docx.addHeading(volumeName, level: 2);
            }
          } else if (chapter.volumeUuid.isEmpty && !hasUnvolumeHeader) {
            hasUnvolumeHeader = true;
            docx.addHeading('未分卷', level: 2);
          }

          docx.addHeading(chapter.title, level: 3);

          final content = await _readChapterContent(bookFolderPath, chapter.filePath);
          if (content.isNotEmpty) {
            for (final line in content.split('\n')) {
              docx.addParagraph(line);
            }
          }
          docx.addEmptyParagraph();

          processedItems++;
          onProgress?.call(processedItems, totalItems, '正在导出: ${chapter.title}');
        }

        await docx.save(chapterFilePath);
      }
    }

    // ========== 导出设定合并文件 ==========
    if (settingItems.isNotEmpty) {
      final sortedSettings = _sortSettingsForMerged(settingItems, groupInfo.preorder);
      final settingBaseName = _sanitizeFileName('${book.title}（设定）');
      final settingFileName = settingBaseName + extension;
      final settingFilePath = p.join(exportDir, settingFileName);

      if (format == ExportFormat.txt) {
        final buffer = StringBuffer();
        String currentGroupUuid = '';
        bool hasUngroupHeader = false;

        for (final item in sortedSettings) {
          if (item.groupUuid.isNotEmpty && item.groupUuid != currentGroupUuid) {
            currentGroupUuid = item.groupUuid;
            final groupName = groupPaths[item.groupUuid]?.join(' / ') ?? '';
            if (groupName.isNotEmpty) {
              buffer.writeln();
              buffer.writeln('【$groupName】');
              buffer.writeln();
            }
          } else if (item.groupUuid.isEmpty && !hasUngroupHeader) {
            hasUngroupHeader = true;
            buffer.writeln();
            buffer.writeln('【未分组】');
            buffer.writeln();
          }

          buffer.writeln(item.title);
          buffer.writeln();

          final content = await _readSettingContent(bookFolderPath, item.filePath);
          if (content.isNotEmpty) {
            buffer.writeln(content);
            buffer.writeln();
          }

          processedItems++;
          onProgress?.call(processedItems, totalItems, '正在导出: ${item.title}');
        }

        await File(settingFilePath).writeAsString(buffer.toString());
      } else {
        final docx = DocxBuilder();
        docx.addHeading('${book.title}（设定）', level: 1);
        docx.addEmptyParagraph();

        String currentGroupUuid = '';
        bool hasUngroupHeader = false;
        for (final item in sortedSettings) {
          if (item.groupUuid.isNotEmpty && item.groupUuid != currentGroupUuid) {
            currentGroupUuid = item.groupUuid;
            final groupName = groupPaths[item.groupUuid]?.join(' / ') ?? '';
            if (groupName.isNotEmpty) {
              docx.addHeading(groupName, level: 2);
            }
          } else if (item.groupUuid.isEmpty && !hasUngroupHeader) {
            hasUngroupHeader = true;
            docx.addHeading('未分组', level: 2);
          }

          docx.addHeading(item.title, level: 3);

          final content = await _readSettingContent(bookFolderPath, item.filePath);
          if (content.isNotEmpty) {
            for (final line in content.split('\n')) {
              docx.addParagraph(line);
            }
          }
          docx.addEmptyParagraph();

          processedItems++;
          onProgress?.call(processedItems, totalItems, '正在导出: ${item.title}');
        }

        await docx.save(settingFilePath);
      }

      // 合并导出没有单个正文文件，伴生文件统一归档到附件目录
      await _exportMergedSettingCompanions(
        settingItems: settingItems,
        bookFolderPath: bookFolderPath,
        attachmentRoot: p.join(exportDir, '$settingBaseName附件'),
      );
    }

    return ExportResult(
      success: true,
      exportPath: exportDir,
      bookCount: 1,
    );
  }

  /// 按目录结构导出
  ///
  /// 在导出目录下创建以书名命名的文件夹，
  /// 章节放在"正文"子文件夹（按分卷建子目录），设定放在"设定相关"子文件夹（按分组建子目录）
  Future<ExportResult> _exportStructured({
    required BookModel book,
    required List<ChapterModel> chapters,
    required List<VolumeModel> volumes,
    required List<SettingItemModel> settingItems,
    required List<SettingGroupModel> settingGroups,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    final totalItems = chapters.length + settingItems.length;
    int processedItems = 0;
    onProgress?.call(0, totalItems, '正在准备导出...');

    // 创建以书名命名的导出文件夹
    final bookExportDir = p.join(exportDir, _sanitizeFileName(book.title));
    await Directory(bookExportDir).create(recursive: true);

    // 分卷 UUID -> 分卷名称 的映射
    final volumeMap = <String, String>{};
    for (final v in volumes) {
      volumeMap[v.uuid] = v.name;
    }

    // 分组 UUID -> 分组名称路径 的映射
    final groupPaths = _buildSettingGroupPaths(settingGroups).paths;

    // ========== 导出正文（按分卷建子文件夹） ==========
    if (chapters.isNotEmpty) {
      for (final chapter in chapters) {
        // 确定章节文件的存放目录
        String chapterDir;
        if (chapter.volumeUuid.isNotEmpty) {
          final volumeName = volumeMap[chapter.volumeUuid] ?? '未命名分卷';
          chapterDir = p.join(bookExportDir, '正文', _sanitizeFileName(volumeName));
        } else {
          chapterDir = p.join(bookExportDir, '正文');
        }

        await Directory(chapterDir).create(recursive: true);

        final content = await _readChapterContent(bookFolderPath, chapter.filePath);
        final fileName = _sanitizeFileName(chapter.title) + extension;
        final filePath = p.join(chapterDir, fileName);

        if (format == ExportFormat.txt) {
          await File(filePath).writeAsString(content);
        } else {
          final docx = DocxBuilder();
          docx.addHeading(chapter.title, level: 3);
          if (content.isNotEmpty) {
            for (final line in content.split('\n')) {
              docx.addParagraph(line);
            }
          }
          await docx.save(filePath);
        }

        processedItems++;
        onProgress?.call(processedItems, totalItems, '正在导出: ${chapter.title}');
      }
    }

    // ========== 导出设定（按分组建子文件夹） ==========
    if (settingItems.isNotEmpty) {
      for (final item in settingItems) {
        // 确定设定项文件的存放目录（按分组层级建子文件夹）
        String settingDir;
        if (item.groupUuid.isNotEmpty) {
          final groupNames = groupPaths[item.groupUuid] ?? const ['未命名分组'];
          settingDir = p.joinAll([bookExportDir, '设定相关', ...groupNames.map(_sanitizeFileName)]);
        } else {
          settingDir = p.join(bookExportDir, '设定相关');
        }

        await Directory(settingDir).create(recursive: true);

        final content = await _readSettingContent(bookFolderPath, item.filePath);
        final fileName = _sanitizeFileName(item.title) + extension;
        final filePath = p.join(settingDir, fileName);

        if (format == ExportFormat.txt) {
          await File(filePath).writeAsString(content);
        } else {
          final docx = DocxBuilder();
          docx.addHeading(item.title, level: 3);
          if (content.isNotEmpty) {
            for (final line in content.split('\n')) {
              docx.addParagraph(line);
            }
          }
          await docx.save(filePath);
        }

        // 伴生文件与导出的设定文件同名同目录，保证关键词、关联、
        // 备注、表格与图片在归档后仍能与正文配对
        await _exportSettingCompanion(
          bookFolderPath: bookFolderPath,
          relativePath: item.filePath,
          targetDir: settingDir,
          targetBaseName: _sanitizeFileName(item.title),
        );

        processedItems++;
        onProgress?.call(processedItems, totalItems, '正在导出: ${item.title}');
      }
    }

    return ExportResult(
      success: true,
      exportPath: bookExportDir,
      bookCount: 1,
    );
  }

  /// 合并导出时按分卷顺序、卷内序号排列章节，未分卷置于末尾
  List<ChapterModel> _sortChaptersForMerged(
    List<ChapterModel> chapters,
    List<String> volumeUuids,
  ) {
    final groups = <String, List<ChapterModel>>{};
    for (final chapter in chapters) {
      groups.putIfAbsent(chapter.volumeUuid, () => []).add(chapter);
    }
    for (final group in groups.values) {
      group.sort((a, b) {
        final result = a.volumeOrderIndex.compareTo(b.volumeOrderIndex);
        return result != 0 ? result : a.orderIndex.compareTo(b.orderIndex);
      });
    }

    final unassigned = groups.remove('');
    final sorted = <ChapterModel>[];
    for (final uuid in volumeUuids) {
      final group = groups.remove(uuid);
      if (group != null) sorted.addAll(group);
    }
    // 卷已删除等情况下的孤立章节
    for (final group in groups.values) {
      sorted.addAll(group);
    }
    if (unassigned != null) sorted.addAll(unassigned);
    return sorted;
  }

  /// 合并导出时按分组顺序、组内序号排列设定项，未分组置于末尾
  List<SettingItemModel> _sortSettingsForMerged(
    List<SettingItemModel> items,
    List<String> groupUuids,
  ) {
    final groups = <String, List<SettingItemModel>>{};
    for (final item in items) {
      groups.putIfAbsent(item.groupUuid, () => []).add(item);
    }
    for (final group in groups.values) {
      group.sort((a, b) {
        final result = a.groupOrderIndex.compareTo(b.groupOrderIndex);
        return result != 0 ? result : a.orderIndex.compareTo(b.orderIndex);
      });
    }

    final ungrouped = groups.remove('');
    final sorted = <SettingItemModel>[];
    for (final uuid in groupUuids) {
      final group = groups.remove(uuid);
      if (group != null) sorted.addAll(group);
    }
    for (final group in groups.values) {
      sorted.addAll(group);
    }
    if (ungrouped != null) sorted.addAll(ungrouped);
    return sorted;
  }

  /// 读取章节内容
  ///
  /// [bookFolderPath] 书籍文件夹路径
  /// [relativePath] 章节文件的相对路径
  Future<String> _readChapterContent(String bookFolderPath, String relativePath) async {
    if (relativePath.isEmpty) return '';

    final fullPath = p.join(bookFolderPath, 'chapters', relativePathToPlatform(relativePath));
    final file = File(fullPath);

    if (!await file.exists()) return '';

    try {
      return await file.readAsString();
    } catch (e) {
      debugPrint('读取章节文件失败: $fullPath, 错误: $e');
      return '';
    }
  }

  /// 读取设定项内容
  ///
  /// [bookFolderPath] 书籍文件夹路径
  /// [relativePath] 设定项文件的相对路径
  Future<String> _readSettingContent(String bookFolderPath, String relativePath) async {
    if (relativePath.isEmpty) return '';

    final fullPath = p.join(bookFolderPath, 'settings', relativePathToPlatform(relativePath));
    final file = File(fullPath);

    if (!await file.exists()) return '';

    try {
      return await file.readAsString();
    } catch (e) {
      debugPrint('读取设定项文件失败: $fullPath, 错误: $e');
      return '';
    }
  }

  /// 导出章节列表（分卷/章节导出）
  ///
  /// [chapters] 要导出的章节列表
  /// [bookTitle] 书籍标题，用于定位数据文件夹和命名
  /// [volumeName] 分卷名称（分卷导出时使用）
  /// [exportDir] 导出目标目录
  /// [format] 导出格式
  /// [mergeIntoOneFile] 是否合并为一个文件导出
  /// [isar] Isar 数据库实例，用于查询分卷数据
  /// [onProgress] 进度回调
  Future<ExportResult> exportChapters({
    required List<ChapterModel> chapters,
    required String bookTitle,
    String? volumeName,
    required String exportDir,
    required ExportFormat format,
    required bool mergeIntoOneFile,
    Isar? isar,
    ExportProgressCallback? onProgress,
  }) async {
    try {
      if (chapters.isEmpty) {
        return ExportResult(
          success: false,
          errorMessage: '没有可导出的章节内容',
        );
      }

      // 获取书籍文件夹路径
      final worksPath = await AppPaths.instance.getBooksPath();
      final bookFolderPath = '$worksPath${Platform.pathSeparator}$bookTitle';

      final extension = format == ExportFormat.txt ? '.txt' : '.docx';

      // 查询分卷映射（volumeUuid -> volumeName）
      final volumeMap = <String, String>{};
      if (isar != null) {
        final bookUuid = chapters.first.bookUuid;
        final volumes = await isar.volumeModels
            .where()
            .filter()
            .bookUuidEqualTo(bookUuid)
            .sortByOrderIndex()
            .findAll();
        for (final v in volumes) {
          volumeMap[v.uuid] = v.name;
        }
      }

      // 单章导出：直接导出为单个文件
      if (chapters.length == 1) {
        return await _exportSingleChapter(
          chapter: chapters.first,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          extension: extension,
          format: format,
          onProgress: onProgress,
        );
      }

      if (mergeIntoOneFile) {
        // 合并为一个文件导出
        return await _exportChaptersMerged(
          chapters: chapters,
          bookTitle: bookTitle,
          volumeName: volumeName,
          volumeMap: volumeMap,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          extension: extension,
          format: format,
          onProgress: onProgress,
        );
      } else {
        // 按目录结构导出
        return await _exportChaptersStructured(
          chapters: chapters,
          bookTitle: bookTitle,
          volumeName: volumeName,
          volumeMap: volumeMap,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          extension: extension,
          format: format,
          onProgress: onProgress,
        );
      }
    } catch (e) {
      debugPrint('导出章节失败: $e');
      return ExportResult(
        success: false,
        errorMessage: '导出失败: $e',
      );
    }
  }

  /// 导出单个章节
  Future<ExportResult> _exportSingleChapter({
    required ChapterModel chapter,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, 1, '正在导出: ${chapter.title}');

    // 读取章节内容
    final content = await _readChapterContent(bookFolderPath, chapter.filePath);

    // 文件名使用章节名
    final fileName = _sanitizeFileName(chapter.title) + extension;
    final filePath = p.join(exportDir, fileName);

    if (format == ExportFormat.txt) {
      await File(filePath).writeAsString(content);
    } else {
      final docx = DocxBuilder();
      docx.addHeading(chapter.title, level: 3);
      if (content.isNotEmpty) {
        for (final line in content.split('\n')) {
          docx.addParagraph(line);
        }
      }
      await docx.save(filePath);
    }

    onProgress?.call(1, 1, '导出完成');

    return ExportResult(
      success: true,
      exportPath: filePath,
      bookCount: 1,
    );
  }

  /// 合并章节为一个文件导出
  Future<ExportResult> _exportChaptersMerged({
    required List<ChapterModel> chapters,
    required String bookTitle,
    String? volumeName,
    required Map<String, String> volumeMap,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, chapters.length, '正在准备导出...');

    final sortedChapters = _sortChaptersForMerged(chapters, volumeMap.keys.toList());

    // 确定导出文件名
    final fileName = _sanitizeFileName(volumeName ?? bookTitle) + extension;
    final filePath = p.join(exportDir, fileName);

    if (format == ExportFormat.txt) {
      final buffer = StringBuffer();
      // 如果有分卷名称，写入分卷标题
      if (volumeName != null && volumeName.isNotEmpty) {
        buffer.writeln('【$volumeName】');
        buffer.writeln();
      }

      // 记录当前分卷，用于在分卷切换时插入分卷标题
      String currentVolumeUuid = '';
      bool hasUnvolumeHeader = false;

      for (int i = 0; i < sortedChapters.length; i++) {
        final chapter = sortedChapters[i];

        // 分卷切换时插入分卷标题
        if (volumeName == null && chapter.volumeUuid.isNotEmpty && chapter.volumeUuid != currentVolumeUuid) {
          currentVolumeUuid = chapter.volumeUuid;
          final vName = volumeMap[chapter.volumeUuid] ?? '';
          if (vName.isNotEmpty) {
            buffer.writeln();
            buffer.writeln('【$vName】');
            buffer.writeln();
          }
        } else if (volumeName == null && chapter.volumeUuid.isEmpty && !hasUnvolumeHeader) {
          hasUnvolumeHeader = true;
          buffer.writeln();
          buffer.writeln('【未分卷】');
          buffer.writeln();
        }

        buffer.writeln(chapter.title);
        buffer.writeln();

        final content = await _readChapterContent(bookFolderPath, chapter.filePath);
        if (content.isNotEmpty) {
          buffer.writeln(content);
          buffer.writeln();
        }

        onProgress?.call(i + 1, sortedChapters.length, '正在导出: ${chapter.title}');
      }

      await File(filePath).writeAsString(buffer.toString());
    } else {
      final docx = DocxBuilder();
      // 如果有分卷名称，写入分卷标题
      if (volumeName != null && volumeName.isNotEmpty) {
        docx.addHeading(volumeName, level: 2);
        docx.addEmptyParagraph();
      }

      // 记录当前分卷，用于在分卷切换时插入分卷标题
      String currentVolumeUuid = '';
      bool hasUnvolumeHeader = false;

      for (int i = 0; i < sortedChapters.length; i++) {
        final chapter = sortedChapters[i];

        // 分卷切换时插入分卷标题
        if (volumeName == null && chapter.volumeUuid.isNotEmpty && chapter.volumeUuid != currentVolumeUuid) {
          currentVolumeUuid = chapter.volumeUuid;
          final vName = volumeMap[chapter.volumeUuid] ?? '';
          if (vName.isNotEmpty) {
            docx.addHeading(vName, level: 2);
          }
        } else if (volumeName == null && chapter.volumeUuid.isEmpty && !hasUnvolumeHeader) {
          hasUnvolumeHeader = true;
          docx.addHeading('未分卷', level: 2);
        }

        docx.addHeading(chapter.title, level: 3);

        final content = await _readChapterContent(bookFolderPath, chapter.filePath);
        if (content.isNotEmpty) {
          for (final line in content.split('\n')) {
            docx.addParagraph(line);
          }
        }
        docx.addEmptyParagraph();

        onProgress?.call(i + 1, chapters.length, '正在导出: ${chapter.title}');
      }

      await docx.save(filePath);
    }

    return ExportResult(
      success: true,
      exportPath: filePath,
      bookCount: 1,
    );
  }

  /// 按目录结构导出章节
  Future<ExportResult> _exportChaptersStructured({
    required List<ChapterModel> chapters,
    required String bookTitle,
    String? volumeName,
    required Map<String, String> volumeMap,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, chapters.length, '正在准备导出...');

    // 创建以书名命名的导出文件夹
    final bookExportDir = p.join(exportDir, _sanitizeFileName(bookTitle));
    await Directory(bookExportDir).create(recursive: true);

    for (int i = 0; i < chapters.length; i++) {
      final chapter = chapters[i];

      // 确定章节文件的存放目录
      String chapterDir;
      if (volumeName != null && volumeName.isNotEmpty) {
        // 分卷导出模式：在书名文件夹下创建分卷文件夹
        chapterDir = p.join(bookExportDir, _sanitizeFileName(volumeName));
      } else if (chapter.volumeUuid.isNotEmpty) {
        // 批量导出模式：按章节所属分卷建文件夹
        final vName = volumeMap[chapter.volumeUuid] ?? '未命名分卷';
        chapterDir = p.join(bookExportDir, _sanitizeFileName(vName));
      } else {
        // 无分卷：直接放在书名文件夹下
        chapterDir = bookExportDir;
      }

      // 确保目录存在
      await Directory(chapterDir).create(recursive: true);

      // 读取章节内容
      final content = await _readChapterContent(bookFolderPath, chapter.filePath);

      // 写入章节文件
      final fileName = _sanitizeFileName(chapter.title) + extension;
      final filePath = p.join(chapterDir, fileName);

      if (format == ExportFormat.txt) {
        await File(filePath).writeAsString(content);
      } else {
        final docx = DocxBuilder();
        docx.addHeading(chapter.title, level: 3);
        if (content.isNotEmpty) {
          for (final line in content.split('\n')) {
            docx.addParagraph(line);
          }
        }
        await docx.save(filePath);
      }

      onProgress?.call(i + 1, chapters.length, '正在导出: ${chapter.title}');
    }

    return ExportResult(
      success: true,
      exportPath: bookExportDir,
      bookCount: 1,
    );
  }

  /// 清理文件名中的非法字符
  String _sanitizeFileName(String fileName) {
    return fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  }

  /// 导出设定项列表（分组/设定项导出）
  ///
  /// [settingItems] 要导出的设定项列表
  /// [bookTitle] 书籍标题，用于定位数据文件夹和命名
  /// [groupName] 分组名称（分组导出时使用）
  /// [exportDir] 导出目标目录
  /// [format] 导出格式（书籍导出沿用）
  /// [settingFormat] 设定专用导出格式；非空时优先使用
  /// [mergeIntoOneFile] 是否合并为一个文件导出
  /// [isar] Isar 数据库实例，用于查询分组数据
  /// [onProgress] 进度回调
  Future<ExportResult> exportSettings({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required String exportDir,
    required ExportFormat format,
    SettingExportFormat? settingFormat,
    required bool mergeIntoOneFile,
    Isar? isar,
    ExportProgressCallback? onProgress,
  }) async {
    try {
      if (settingItems.isEmpty) {
        return ExportResult(
          success: false,
          errorMessage: '没有可导出的设定内容',
        );
      }

      // 获取设定文件所在根目录（全局笔记使用笔记目录，其余使用书籍文件夹）
      final bool isNotes = settingItems.first.bookUuid == GlobalConstants.notesBookUuid;
      final String bookFolderPath;
      if (isNotes) {
        bookFolderPath = AppPaths.instance.notesPath;
      } else {
        final worksPath = await AppPaths.instance.getBooksPath();
        bookFolderPath = '$worksPath${Platform.pathSeparator}$bookTitle';
      }

      final extension = format == ExportFormat.txt ? '.txt' : '.docx';

      // 查询分组映射（groupUuid -> 分组名称路径）
      final groupPaths = <String, List<String>>{};
      var orderedGroupUuids = <String>[];
      if (isar != null) {
        final bookUuid = settingItems.first.bookUuid;
        final groups = await isar.settingGroupModels
            .where()
            .filter()
            .bookUuidEqualTo(bookUuid)
            .sortByOrderIndex()
            .findAll();
        final groupInfo = _buildSettingGroupPaths(groups);
        groupPaths.addAll(groupInfo.paths);
        orderedGroupUuids = groupInfo.preorder;
      }

      final graphItems = settingItems.where((i) => i.isGraph).toList();
      final textItems = settingItems.where((i) => !i.isGraph).toList();
      final bool hasGraphs = graphItems.isNotEmpty;
      final bool hasText = textItems.isNotEmpty;
      final bool needsSplit = hasGraphs && settingFormat != SettingExportFormat.original;

      // 图谱仅支持原格式导出；混合选择时格式只作用于普通设定项
      if (needsSplit && hasText) {
        void textProgress(int current, int total, String status) {
          onProgress?.call(current, settingItems.length, status);
        }
        final ExportResult textResult;
        if (settingFormat == SettingExportFormat.markdown) {
          textResult = await _exportSettingsMarkdown(
            settingItems: textItems,
            bookTitle: bookTitle,
            groupName: groupName,
            groupUuid: groupUuid,
            groupPaths: groupPaths,
            bookFolderPath: bookFolderPath,
            exportDir: exportDir,
            onProgress: textProgress,
          );
        } else if (settingFormat == SettingExportFormat.docx) {
          textResult = await _exportSettingsDocx(
            settingItems: textItems,
            bookTitle: bookTitle,
            groupName: groupName,
            groupUuid: groupUuid,
            groupPaths: groupPaths,
            bookFolderPath: bookFolderPath,
            exportDir: exportDir,
            onProgress: textProgress,
          );
        } else {
          textResult = await _exportSettingsLegacy(
            settingItems: textItems,
            bookTitle: bookTitle,
            groupName: groupName,
            groupUuid: groupUuid,
            groupPaths: groupPaths,
            orderedGroupUuids: orderedGroupUuids,
            bookFolderPath: bookFolderPath,
            exportDir: exportDir,
            extension: extension,
            format: format,
            mergeIntoOneFile: mergeIntoOneFile,
            onProgress: textProgress,
          );
        }
        if (!textResult.success) return textResult;

        final graphResult = await _exportSettingsOriginal(
          settingItems: graphItems,
          bookTitle: bookTitle,
          groupName: groupName,
          groupUuid: groupUuid,
          groupPaths: groupPaths,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          onProgress: (current, total, status) {
            onProgress?.call(textItems.length + current, settingItems.length, status);
          },
        );
        if (!graphResult.success) return graphResult;
        return ExportResult(success: true, exportPath: textResult.exportPath ?? graphResult.exportPath, bookCount: 1);
      }

      if (!hasGraphs && settingFormat == SettingExportFormat.markdown) {
        return await _exportSettingsMarkdown(
          settingItems: settingItems,
          bookTitle: bookTitle,
          groupName: groupName,
          groupUuid: groupUuid,
          groupPaths: groupPaths,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          onProgress: onProgress,
        );
      }

      if (!hasGraphs && settingFormat == SettingExportFormat.docx) {
        return await _exportSettingsDocx(
          settingItems: settingItems,
          bookTitle: bookTitle,
          groupName: groupName,
          groupUuid: groupUuid,
          groupPaths: groupPaths,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          onProgress: onProgress,
        );
      }

      if (!hasGraphs && settingFormat == null) {
        return await _exportSettingsLegacy(
          settingItems: settingItems,
          bookTitle: bookTitle,
          groupName: groupName,
          groupUuid: groupUuid,
          groupPaths: groupPaths,
          orderedGroupUuids: orderedGroupUuids,
          bookFolderPath: bookFolderPath,
          exportDir: exportDir,
          extension: extension,
          format: format,
          mergeIntoOneFile: mergeIntoOneFile,
          onProgress: onProgress,
        );
      }

      // 原格式导出：逐项复制设定文件、伴生文件与图片，不做合并
      return await _exportSettingsOriginal(
        settingItems: settingItems,
        bookTitle: bookTitle,
        groupName: groupName,
        groupUuid: groupUuid,
        groupPaths: groupPaths,
        bookFolderPath: bookFolderPath,
        exportDir: exportDir,
        onProgress: onProgress,
      );
    } catch (e) {
      debugPrint('导出设定项失败: $e');
      return ExportResult(
        success: false,
        errorMessage: '导出失败: $e',
      );
    }
  }

  /// 旧版 TXT/DOCX 设定导出：单文件、合并或按目录结构
  Future<ExportResult> _exportSettingsLegacy({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required Map<String, List<String>> groupPaths,
    required List<String> orderedGroupUuids,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    required bool mergeIntoOneFile,
    ExportProgressCallback? onProgress,
  }) async {
    if (settingItems.length == 1) {
      return await _exportSingleSetting(
        settingItem: settingItems.first,
        bookFolderPath: bookFolderPath,
        exportDir: exportDir,
        extension: extension,
        format: format,
        onProgress: onProgress,
      );
    }
    if (mergeIntoOneFile) {
      return await _exportSettingsMerged(
        settingItems: settingItems,
        bookTitle: bookTitle,
        groupName: groupName,
        groupUuid: groupUuid,
        groupPaths: groupPaths,
        orderedGroupUuids: orderedGroupUuids,
        bookFolderPath: bookFolderPath,
        exportDir: exportDir,
        extension: extension,
        format: format,
        onProgress: onProgress,
      );
    }
    return await _exportSettingsStructured(
      settingItems: settingItems,
      bookTitle: bookTitle,
      groupName: groupName,
      groupUuid: groupUuid,
      groupPaths: groupPaths,
      bookFolderPath: bookFolderPath,
      exportDir: exportDir,
      extension: extension,
      format: format,
      onProgress: onProgress,
    );
  }

  /// 原格式导出：逐项复制设定文件、伴生文件与用到的图片
  Future<ExportResult> _exportSettingsOriginal({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required Map<String, List<String>> groupPaths,
    required String bookFolderPath,
    required String exportDir,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, settingItems.length, '正在准备导出...');

    final String rootDir = settingItems.length == 1
        ? exportDir
        : p.join(exportDir, _sanitizeFileName(bookTitle));
    await Directory(rootDir).create(recursive: true);

    final failed = <String>[];
    for (int i = 0; i < settingItems.length; i++) {
      final item = settingItems[i];

      String settingDir = rootDir;
      if (groupName != null && groupName.isNotEmpty) {
        settingDir = p.joinAll([
          rootDir,
          _sanitizeFileName(groupName),
          ..._relativeGroupPathNames(groupPaths, groupUuid, item.groupUuid).map(_sanitizeFileName),
        ]);
      } else if (item.groupUuid.isNotEmpty) {
        final groupNames = groupPaths[item.groupUuid] ?? const ['未命名分组'];
        settingDir = p.joinAll([rootDir, ...groupNames.map(_sanitizeFileName)]);
      }
      await Directory(settingDir).create(recursive: true);

      final String sourcePath = p.join(
        bookFolderPath,
        'settings',
        relativePathToPlatform(item.filePath),
      );
      final File sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        failed.add('${item.title}: 设定文件不存在');
        onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
        continue;
      }

      final String baseName = _sanitizeFileName(item.title);
      final String extension = item.isGraph
          ? GlobalConstants.settingGraphFileExtension
          : GlobalConstants.settingFileExtension;
      await sourceFile.copy(p.join(settingDir, '$baseName$extension'));
      if (item.isGraph) {
        await _copyGraphImages(sourcePath, settingDir, await sourceFile.readAsString());
      } else {
        await OutlineCompanionStore.copyTo(
          sourceSettingItemFilePath: sourcePath,
          targetDir: settingDir,
          targetBaseName: baseName,
        );
      }
      onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
    }

    if (failed.isNotEmpty) {
      return ExportResult(
        success: false,
        errorMessage: '导出失败: ${failed.join('；')}',
      );
    }
    return ExportResult(success: true, exportPath: rootDir, bookCount: 1);
  }

  /// 复制图谱文件中引用且实际存在的图片
  Future<void> _copyGraphImages(String sourcePath, String targetDir, String content) async {
    final names = SettingGraphStore.imageFileNamesOf(content);
    final String? sourceImageDir = BookFolderService.settingImageDirectory(sourcePath);
    if (names.isEmpty || sourceImageDir == null) return;

    final String targetImageDir = p.join(targetDir, BookFolderService.settingImageDirName);
    for (final name in names) {
      final safeName = name.split(RegExp(r'[\\/]')).last.trim();
      if (safeName.isEmpty) continue;
      final File source = File(p.join(sourceImageDir, safeName));
      if (!await source.exists()) continue;
      await Directory(targetImageDir).create(recursive: true);
      await source.copy(p.join(targetImageDir, safeName));
    }
  }

  /// Markdown 导出：按设定项逐个写出 MD 文件与用到的图片
  Future<ExportResult> _exportSettingsMarkdown({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required Map<String, List<String>> groupPaths,
    required String bookFolderPath,
    required String exportDir,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, settingItems.length, '正在准备导出...');

    final String rootDir = settingItems.length == 1
        ? exportDir
        : p.join(exportDir, _sanitizeFileName(bookTitle));
    await Directory(rootDir).create(recursive: true);

    final failed = <String>[];
    for (int i = 0; i < settingItems.length; i++) {
      final item = settingItems[i];

      String settingDir = rootDir;
      if (groupName != null && groupName.isNotEmpty) {
        settingDir = p.joinAll([
          rootDir,
          _sanitizeFileName(groupName),
          ..._relativeGroupPathNames(groupPaths, groupUuid, item.groupUuid).map(_sanitizeFileName),
        ]);
      } else if (item.groupUuid.isNotEmpty) {
        final groupNames = groupPaths[item.groupUuid] ?? const ['未命名分组'];
        settingDir = p.joinAll([rootDir, ...groupNames.map(_sanitizeFileName)]);
      }
      await Directory(settingDir).create(recursive: true);

      final String sourcePath = p.join(
        bookFolderPath,
        'settings',
        relativePathToPlatform(item.filePath),
      );
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        failed.add('${item.title}: 设定文件不存在');
        onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
        continue;
      }

      final content = await sourceFile.readAsString();
      final companion = await OutlineCompanionStore.instance.read(sourcePath);
      final markdown = SettingMarkdownExporter.build(
        title: item.title,
        content: content,
        notes: companion.notes,
      );
      final String baseName = _sanitizeFileName(item.title);
      await File(
        p.join(settingDir, '$baseName${GlobalConstants.settingFileExtension}'),
      ).writeAsString(markdown);
      await OutlineCompanionStore.copyImagesTo(
        sourceSettingItemFilePath: sourcePath,
        targetDir: settingDir,
      );

      onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
    }

    if (failed.isNotEmpty) {
      return ExportResult(
        success: false,
        errorMessage: '导出失败: ${failed.join('；')}',
      );
    }
    return ExportResult(success: true, exportPath: rootDir, bookCount: 1);
  }

  /// DOCX 导出：按设定项逐个写出带样式和层级的文档
  Future<ExportResult> _exportSettingsDocx({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required Map<String, List<String>> groupPaths,
    required String bookFolderPath,
    required String exportDir,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, settingItems.length, '正在准备导出...');

    final String rootDir = settingItems.length == 1
        ? exportDir
        : p.join(exportDir, _sanitizeFileName(bookTitle));
    await Directory(rootDir).create(recursive: true);

    final failed = <String>[];
    for (int i = 0; i < settingItems.length; i++) {
      final item = settingItems[i];

      String settingDir = rootDir;
      if (groupName != null && groupName.isNotEmpty) {
        settingDir = p.joinAll([
          rootDir,
          _sanitizeFileName(groupName),
          ..._relativeGroupPathNames(groupPaths, groupUuid, item.groupUuid).map(_sanitizeFileName),
        ]);
      } else if (item.groupUuid.isNotEmpty) {
        final groupNames = groupPaths[item.groupUuid] ?? const ['未命名分组'];
        settingDir = p.joinAll([rootDir, ...groupNames.map(_sanitizeFileName)]);
      }
      await Directory(settingDir).create(recursive: true);

      final String sourcePath = p.join(
        bookFolderPath,
        'settings',
        relativePathToPlatform(item.filePath),
      );
      final sourceFile = File(sourcePath);
      if (!await sourceFile.exists()) {
        failed.add('${item.title}: 设定文件不存在');
        onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
        continue;
      }

      final companion = await OutlineCompanionStore.instance.read(sourcePath);
      final docx = DocxBuilder();
      await SettingDocxExporter.build(
        docx: docx,
        title: item.title,
        content: await sourceFile.readAsString(),
        notes: companion.notes,
        settingItemFilePath: sourcePath,
      );
      await docx.save(
        p.join(settingDir, '${_sanitizeFileName(item.title)}.docx'),
      );

      onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
    }

    if (failed.isNotEmpty) {
      return ExportResult(
        success: false,
        errorMessage: '导出失败: ${failed.join('；')}',
      );
    }
    return ExportResult(success: true, exportPath: rootDir, bookCount: 1);
  }

  /// 导出单个设定项
  Future<ExportResult> _exportSingleSetting({
    required SettingItemModel settingItem,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, 1, '正在导出: ${settingItem.title}');

    final content = await _readSettingContent(bookFolderPath, settingItem.filePath);

    final fileName = _sanitizeFileName(settingItem.title) + extension;
    final filePath = p.join(exportDir, fileName);

    if (format == ExportFormat.txt) {
      await File(filePath).writeAsString(content);
    } else {
      final docx = DocxBuilder();
      docx.addHeading(settingItem.title, level: 3);
      if (content.isNotEmpty) {
        for (final line in content.split('\n')) {
          docx.addParagraph(line);
        }
      }
      await docx.save(filePath);
    }

    // 伴生文件与导出的设定文件同名同目录，保证关键词、关联、
    // 备注、表格与图片在归档后仍能与正文配对
    await _exportSettingCompanion(
      bookFolderPath: bookFolderPath,
      relativePath: settingItem.filePath,
      targetDir: exportDir,
      targetBaseName: _sanitizeFileName(settingItem.title),
    );

    onProgress?.call(1, 1, '导出完成');

    return ExportResult(
      success: true,
      exportPath: filePath,
      bookCount: 1,
    );
  }

  /// 合并设定项为一个文件导出
  Future<ExportResult> _exportSettingsMerged({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required Map<String, List<String>> groupPaths,
    required List<String> orderedGroupUuids,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, settingItems.length, '正在准备导出...');

    final sortedSettings = _sortSettingsForMerged(settingItems, orderedGroupUuids);

    final mergedBaseName = _sanitizeFileName(groupName != null ? '$groupName（设定）' : '$bookTitle（设定）');
    final filePath = p.join(exportDir, mergedBaseName + extension);

    if (format == ExportFormat.txt) {
      final buffer = StringBuffer();
      // 如果有分组名称，写入分组标题
      if (groupName != null && groupName.isNotEmpty) {
        buffer.writeln('【$groupName】');
        buffer.writeln();
      }

      String currentGroupUuid = groupName != null ? (groupUuid ?? '') : '';
      bool hasUngroupHeader = false;

      for (int i = 0; i < sortedSettings.length; i++) {
        final item = sortedSettings[i];

        // 分组切换时插入分组标题（分组导出时仅子分组再显示标题）
        if (item.groupUuid.isNotEmpty && item.groupUuid != currentGroupUuid) {
          currentGroupUuid = item.groupUuid;
          final gName = groupPaths[item.groupUuid]?.join(' / ') ?? '';
          if (gName.isNotEmpty) {
            buffer.writeln();
            buffer.writeln('【$gName】');
            buffer.writeln();
          }
        } else if (groupName == null && item.groupUuid.isEmpty && !hasUngroupHeader) {
          hasUngroupHeader = true;
          buffer.writeln();
          buffer.writeln('【未分组】');
          buffer.writeln();
        }

        buffer.writeln(item.title);
        buffer.writeln();

        final content = await _readSettingContent(bookFolderPath, item.filePath);
        if (content.isNotEmpty) {
          buffer.writeln(content);
          buffer.writeln();
        }

        onProgress?.call(i + 1, sortedSettings.length, '正在导出: ${item.title}');
      }

      await File(filePath).writeAsString(buffer.toString());
    } else {
      final docx = DocxBuilder();
      if (groupName != null && groupName.isNotEmpty) {
        docx.addHeading(groupName, level: 2);
        docx.addEmptyParagraph();
      }

      String currentGroupUuid = groupName != null ? (groupUuid ?? '') : '';
      bool hasUngroupHeader = false;
      final int groupHeadingLevel = groupName != null ? 3 : 2;
      final int itemHeadingLevel = groupName != null ? 4 : 3;

      for (int i = 0; i < sortedSettings.length; i++) {
        final item = sortedSettings[i];

        if (item.groupUuid.isNotEmpty && item.groupUuid != currentGroupUuid) {
          currentGroupUuid = item.groupUuid;
          final gName = groupPaths[item.groupUuid]?.join(' / ') ?? '';
          if (gName.isNotEmpty) {
            docx.addHeading(gName, level: groupHeadingLevel);
          }
        } else if (groupName == null && item.groupUuid.isEmpty && !hasUngroupHeader) {
          hasUngroupHeader = true;
          docx.addHeading('未分组', level: 2);
        }

        docx.addHeading(item.title, level: itemHeadingLevel);

        final content = await _readSettingContent(bookFolderPath, item.filePath);
        if (content.isNotEmpty) {
          for (final line in content.split('\n')) {
            docx.addParagraph(line);
          }
        }
        docx.addEmptyParagraph();

        onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
      }

      await docx.save(filePath);
    }

    // 合并导出没有单个正文文件，伴生文件统一归档到附件目录
    await _exportMergedSettingCompanions(
      settingItems: settingItems,
      bookFolderPath: bookFolderPath,
      attachmentRoot: p.join(exportDir, '$mergedBaseName附件'),
    );

    return ExportResult(
      success: true,
      exportPath: filePath,
      bookCount: 1,
    );
  }

  /// 按目录结构导出设定项
  Future<ExportResult> _exportSettingsStructured({
    required List<SettingItemModel> settingItems,
    required String bookTitle,
    String? groupName,
    String? groupUuid,
    required Map<String, List<String>> groupPaths,
    required String bookFolderPath,
    required String exportDir,
    required String extension,
    required ExportFormat format,
    ExportProgressCallback? onProgress,
  }) async {
    onProgress?.call(0, settingItems.length, '正在准备导出...');

    // 创建以书名命名的导出文件夹
    final bookExportDir = p.join(exportDir, _sanitizeFileName(bookTitle));
    await Directory(bookExportDir).create(recursive: true);

    for (int i = 0; i < settingItems.length; i++) {
      final item = settingItems[i];

      // 确定设定项文件的存放目录
      String settingDir;
      if (groupName != null && groupName.isNotEmpty) {
        // 分组导出模式：在书名文件夹下创建分组文件夹及相对子分组目录
        settingDir = p.joinAll([
          bookExportDir,
          _sanitizeFileName(groupName),
          ..._relativeGroupPathNames(groupPaths, groupUuid, item.groupUuid).map(_sanitizeFileName),
        ]);
      } else if (item.groupUuid.isNotEmpty) {
        // 批量导出模式：按设定项所属分组层级建文件夹
        final groupNames = groupPaths[item.groupUuid] ?? const ['未命名分组'];
        settingDir = p.joinAll([bookExportDir, ...groupNames.map(_sanitizeFileName)]);
      } else {
        // 无分组：直接放在书名文件夹下
        settingDir = bookExportDir;
      }

      await Directory(settingDir).create(recursive: true);

      final content = await _readSettingContent(bookFolderPath, item.filePath);
      final fileName = _sanitizeFileName(item.title) + extension;
      final filePath = p.join(settingDir, fileName);

      if (format == ExportFormat.txt) {
        await File(filePath).writeAsString(content);
      } else {
        final docx = DocxBuilder();
        docx.addHeading(item.title, level: 3);
        if (content.isNotEmpty) {
          for (final line in content.split('\n')) {
            docx.addParagraph(line);
          }
        }
        await docx.save(filePath);
      }

      // 伴生文件与导出的设定文件同名同目录，保证关键词、关联、
      // 备注、表格与图片在归档后仍能与正文配对
      await _exportSettingCompanion(
        bookFolderPath: bookFolderPath,
        relativePath: item.filePath,
        targetDir: settingDir,
        targetBaseName: _sanitizeFileName(item.title),
      );

      onProgress?.call(i + 1, settingItems.length, '正在导出: ${item.title}');
    }

    return ExportResult(
      success: true,
      exportPath: bookExportDir,
      bookCount: 1,
    );
  }

  // ================= 伴生文件导出 =================

  /// 导出单个设定项的伴生文件
  ///
  /// 伴生文件与设定项正文同目录同名，包含合并 `.json`
  /// （关键词、关联、备注与表格）以及 image 目录中被引用的图片。
  /// 导出的伴生文件与导出的设定文件同名同目录，便于重新配对；
  /// 没有伴生文件时直接跳过，不影响正文导出。
  Future<void> _exportSettingCompanion({
    required String bookFolderPath,
    required String relativePath,
    required String targetDir,
    required String targetBaseName,
  }) async {
    if (relativePath.isEmpty) return;

    // 设定项正文的完整路径，伴生文件路径由其派生
    final String settingItemPath = p.join(
      bookFolderPath,
      'settings',
      relativePathToPlatform(relativePath),
    );
    await OutlineCompanionStore.copyTo(
      sourceSettingItemFilePath: settingItemPath,
      targetDir: targetDir,
      targetBaseName: targetBaseName,
    );
  }

  /// 导出合并模式下所有设定项的伴生文件
  ///
  /// 合并导出没有对应的单个正文文件，伴生文件统一放入附件目录，
  /// 并按设定项原有的分组目录结构归档，避免同名设定项互相覆盖。
  Future<void> _exportMergedSettingCompanions({
    required List<SettingItemModel> settingItems,
    required String bookFolderPath,
    required String attachmentRoot,
  }) async {
    for (final item in settingItems) {
      if (item.filePath.isEmpty) continue;

      final String platformRelativePath = relativePathToPlatform(item.filePath);
      final String relativeDir = p.dirname(platformRelativePath);
      final String targetDir =
          relativeDir == '.' ? attachmentRoot : p.join(attachmentRoot, relativeDir);

      await _exportSettingCompanion(
        bookFolderPath: bookFolderPath,
        relativePath: item.filePath,
        targetDir: targetDir,
        targetBaseName: p.basenameWithoutExtension(platformRelativePath),
      );
    }
  }
}
