import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:isar/isar.dart';
import 'package:uuid/uuid.dart';
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/volume.dart';
import 'package:quick_write/core/models/setting_group.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/models/recycle_item.dart';
import 'package:quick_write/core/services/app_paths.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';
import 'package:quick_write/core/utils/relative_path_utils.dart';
import 'package:quick_write/core/utils/setting_group_tree.dart';

/// 章节回收站服务
///
/// 单例模式，集中管理章节和设定项的回收站业务逻辑：
/// - 将章节/设定项移入回收站（工作台删除时调用）
/// - 从回收站恢复到原书籍
/// - 彻底删除回收项
/// - 批量操作和清空回收站
///
/// 同时被工作台窗口的 WorkspaceProvider 和主窗口的 RecycleBinProvider 使用，
/// 通过 Isar 实例访问同一个数据库
class RecycleItemService {
  // ================= 单例模式 =================
  static final RecycleItemService instance = RecycleItemService._internal();
  RecycleItemService._internal();

  /// Isar 数据库实例（由调用方初始化）
  Isar? _isar;

  /// 初始化服务，传入 Isar 实例
  void initialize(Isar isar) {
    _isar = isar;
  }

  /// 获取 Isar 实例，未初始化则抛出异常
  Isar get _db {
    final db = _isar;
    if (db == null) {
      throw StateError('RecycleItemService 未初始化');
    }
    return db;
  }

  // ================= 移入回收站 =================

  /// 将章节移入回收站
  ///
  /// [chapter] 要移入回收站的章节
  /// [bookTitle] 所属书籍标题
  /// [volumeName] 所属分卷名称（空字符串表示未分卷）
  /// [chapterFilePath] 章节文件的完整路径
  /// 返回是否成功移入回收站
  Future<bool> moveChapterToRecycleBin({
    required ChapterModel chapter,
    required String bookTitle,
    required String volumeName,
    required String chapterFilePath,
  }) async {
    try {
      // 生成回收站中的文件相对路径（items/{uuid}.txt）
      final recycleFileUuid = const Uuid().v4();
      final recycleFilePath = 'items${Platform.pathSeparator}$recycleFileUuid.txt';

      // 将章节文件移动到回收站
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}$recycleFilePath';

      // 确保回收站 items 子目录存在
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');
      if (!itemsDir.existsSync()) {
        await itemsDir.create(recursive: true);
      }

      // 移动文件到回收站
      final sourceFile = File(chapterFilePath);
      if (sourceFile.existsSync()) {
        await sourceFile.rename(recycleFileFullPath);
      }

      // 创建回收项记录
      final recycleItem = RecycleItemModel.fromChapter(
        chapter: chapter,
        bookTitle: bookTitle,
        containerName: volumeName,
        recycleFilePath: recycleFilePath,
      );

      // 存入数据库
      await _db.writeTxn(() async {
        await _db.recycleItemModels.put(recycleItem);
      });

      return true;
    } catch (e) {
      debugPrint('章节移入回收站失败: $e');
      return false;
    }
  }

  /// 将设定项移入回收站
  ///
  /// [item] 要移入回收站的设定项
  /// [bookTitle] 所属书籍标题
  /// [groupName] 所属分组名称（空字符串表示未分组）
  /// [itemFilePath] 设定项文件的完整路径
  /// 返回是否成功移入回收站
  Future<bool> moveSettingItemToRecycleBin({
    required SettingItemModel item,
    required String bookTitle,
    required String groupName,
    required String itemFilePath,
  }) async {
    try {
      // 生成回收站中的文件相对路径（items/{uuid}.txt）
      final recycleFileUuid = const Uuid().v4();
      final recycleFilePath = 'items${Platform.pathSeparator}$recycleFileUuid.txt';

      // 将设定项文件移动到回收站
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}$recycleFilePath';

      // 确保回收站 items 子目录存在
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');
      if (!itemsDir.existsSync()) {
        await itemsDir.create(recursive: true);
      }

      // 移动文件到回收站
      final sourceFile = File(itemFilePath);
      if (sourceFile.existsSync()) {
        await sourceFile.rename(recycleFileFullPath);
      }

      // 伴生文件随正文一同移入回收站，恢复时才能与正文重新配对
      await _moveSettingCompanionFilesToRecycleBin(
        itemFilePath: itemFilePath,
        recycleBinPath: recycleBinPath,
        recycleFilePath: recycleFilePath,
      );

      // 创建回收项记录
      final recycleItem = RecycleItemModel.fromSettingItem(
        item: item,
        bookTitle: bookTitle,
        containerName: groupName,
        recycleFilePath: recycleFilePath,
      );

      // 存入数据库
      await _db.writeTxn(() async {
        await _db.recycleItemModels.put(recycleItem);
      });

      return true;
    } catch (e) {
      debugPrint('设定项移入回收站失败: $e');
      return false;
    }
  }

  /// 批量将章节移入回收站
  ///
  /// [chapters] 要移入回收站的章节列表
  /// [bookTitle] 所属书籍标题
  /// [bookFolderPath] 书籍文件夹根路径（用于定位 chapters 子目录）
  /// [volumeNameOf] 根据 volumeUuid 返回分卷名的函数
  /// 返回成功移入回收站的数量
  Future<int> moveChaptersToRecycleBinBatch({
    required List<ChapterModel> chapters,
    required String bookTitle,
    required String bookFolderPath,
    required String Function(String volumeUuid) volumeNameOf,
  }) async {
    if (chapters.isEmpty) return 0;

    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      // 确保 items 子目录存在（一次性创建）
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');
      if (!itemsDir.existsSync()) {
        await itemsDir.create(recursive: true);
      }

      final recycleItems = <RecycleItemModel>[];

      for (final chapter in chapters) {
        // 生成回收站中的文件相对路径（items/{uuid}.txt）
        final recycleFileUuid = const Uuid().v4();
        final recycleFilePath = 'items${Platform.pathSeparator}$recycleFileUuid.txt';
        final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}$recycleFilePath';

        // 移动章节文件到回收站
        final sourceFilePath =
            '$bookFolderPath${Platform.pathSeparator}chapters'
            '${Platform.pathSeparator}${relativePathToPlatform(chapter.filePath)}';
        final sourceFile = File(sourceFilePath);
        if (sourceFile.existsSync()) {
          await sourceFile.rename(recycleFileFullPath);
        }

        // 创建回收项记录
        recycleItems.add(RecycleItemModel.fromChapter(
          chapter: chapter,
          bookTitle: bookTitle,
          containerName: volumeNameOf(chapter.volumeUuid),
          recycleFilePath: recycleFilePath,
        ));
      }

      // 单事务批量写入所有回收项记录
      await _db.writeTxn(() async {
        await _db.recycleItemModels.putAll(recycleItems);
      });

      return recycleItems.length;
    } catch (e) {
      debugPrint('批量章节移入回收站失败: $e');
      return 0;
    }
  }

  /// 批量将设定项移入回收站
  ///
  /// 相比循环调用 [moveSettingItemToRecycleBin]，本方法只开启一次数据库事务，
  /// 一次性写入所有回收项记录，显著减少事务开销
  ///
  /// [items] 要移入回收站的设定项列表
  /// [bookTitle] 所属书籍标题
  /// [bookFolderPath] 书籍文件夹根路径（用于定位 settings 子目录）
  /// [groupNameOf] 根据 groupUuid 返回分组名的函数
  /// 返回成功移入回收站的数量
  Future<int> moveSettingItemsToRecycleBinBatch({
    required List<SettingItemModel> items,
    required String bookTitle,
    required String bookFolderPath,
    required String Function(String groupUuid) groupNameOf,
  }) async {
    if (items.isEmpty) return 0;

    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      // 确保 items 子目录存在（一次性创建）
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');
      if (!itemsDir.existsSync()) {
        await itemsDir.create(recursive: true);
      }

      final recycleItems = <RecycleItemModel>[];

      for (final item in items) {
        // 生成回收站中的文件相对路径（items/{uuid}.txt）
        final recycleFileUuid = const Uuid().v4();
        final recycleFilePath = 'items${Platform.pathSeparator}$recycleFileUuid.txt';
        final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}$recycleFilePath';

        // 移动设定项文件到回收站
        final sourceFilePath =
            '$bookFolderPath${Platform.pathSeparator}settings'
            '${Platform.pathSeparator}${relativePathToPlatform(item.filePath)}';
        final sourceFile = File(sourceFilePath);
        if (sourceFile.existsSync()) {
          await sourceFile.rename(recycleFileFullPath);
        }

        // 伴生文件随正文一同移入回收站，恢复时才能与正文重新配对
        await _moveSettingCompanionFilesToRecycleBin(
          itemFilePath: sourceFilePath,
          recycleBinPath: recycleBinPath,
          recycleFilePath: recycleFilePath,
        );

        // 创建回收项记录
        recycleItems.add(RecycleItemModel.fromSettingItem(
          item: item,
          bookTitle: bookTitle,
          containerName: groupNameOf(item.groupUuid),
          recycleFilePath: recycleFilePath,
        ));
      }

      // 单事务批量写入所有回收项记录
      await _db.writeTxn(() async {
        await _db.recycleItemModels.putAll(recycleItems);
      });

      return recycleItems.length;
    } catch (e) {
      debugPrint('批量设定项移入回收站失败: $e');
      return 0;
    }
  }

  /// 将分卷及其章节移入回收站
  ///
  /// 分卷自身生成一条回收项，章节作为其子项一并记录，
  /// 恢复或彻底删除分卷时按父子关系整体处理
  Future<bool> moveVolumeToRecycleBin({
    required VolumeModel volume,
    required List<ChapterModel> chapters,
    required String bookTitle,
    required String bookFolderPath,
  }) async {
    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');
      if (!itemsDir.existsSync()) {
        await itemsDir.create(recursive: true);
      }

      final volumeItem = RecycleItemModel.fromVolume(
        volume: volume,
        bookTitle: bookTitle,
        childCount: chapters.length,
      );
      final recycleItems = <RecycleItemModel>[volumeItem];

      for (final chapter in chapters) {
        final recycleFileUuid = const Uuid().v4();
        final recycleFilePath = 'items${Platform.pathSeparator}$recycleFileUuid.txt';
        final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}$recycleFilePath';
        final sourceFilePath =
            '$bookFolderPath${Platform.pathSeparator}chapters'
            '${Platform.pathSeparator}${relativePathToPlatform(chapter.filePath)}';
        final sourceFile = File(sourceFilePath);
        if (sourceFile.existsSync()) {
          await sourceFile.rename(recycleFileFullPath);
        }

        recycleItems.add(
          RecycleItemModel.fromChapter(
            chapter: chapter,
            bookTitle: bookTitle,
            containerName: volume.name,
            recycleFilePath: recycleFilePath,
          )..parentRecycleUuid = volumeItem.uuid,
        );
      }

      await _db.writeTxn(() async {
        await _db.recycleItemModels.putAll(recycleItems);
      });
      return true;
    } catch (e) {
      debugPrint('分卷移入回收站失败: $e');
      return false;
    }
  }

  /// 将设定分组及其子分组、设定项移入回收站
  ///
  /// 根分组生成一条回收项，子分组与设定项作为其子项记录，
  /// 恢复或彻底删除分组时按父子关系整体处理
  Future<bool> moveSettingGroupToRecycleBin({
    required SettingGroupModel group,
    required List<SettingGroupModel> subtreeGroups,
    required List<SettingItemModel> items,
    required String bookTitle,
    required String bookFolderPath,
    required SettingGroupTree tree,
  }) async {
    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');
      if (!itemsDir.existsSync()) {
        await itemsDir.create(recursive: true);
      }

      final parentNamePath = group.parentUuid.isEmpty
          ? ''
          : tree.pathNamesOf(group.parentUuid).join(' / ');
      final rootItem = RecycleItemModel.fromSettingGroup(
        group: group,
        bookTitle: bookTitle,
        parentNamePath: parentNamePath,
        childCount: items.length,
      );
      final recycleItems = <RecycleItemModel>[rootItem];

      for (final childGroup in subtreeGroups) {
        if (childGroup.uuid == group.uuid) continue;
        final childParentPath = childGroup.parentUuid.isEmpty
            ? ''
            : tree.pathNamesOf(childGroup.parentUuid).join(' / ');
        recycleItems.add(
          RecycleItemModel.fromSettingGroup(
            group: childGroup,
            bookTitle: bookTitle,
            parentNamePath: childParentPath,
            childCount: items.where((i) => i.groupUuid == childGroup.uuid).length,
          )..parentRecycleUuid = rootItem.uuid,
        );
      }

      for (final item in items) {
        final recycleFileUuid = const Uuid().v4();
        final recycleFilePath = 'items${Platform.pathSeparator}$recycleFileUuid.txt';
        final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}$recycleFilePath';
        final sourceFilePath =
            '$bookFolderPath${Platform.pathSeparator}settings'
            '${Platform.pathSeparator}${relativePathToPlatform(item.filePath)}';
        final sourceFile = File(sourceFilePath);
        if (sourceFile.existsSync()) {
          await sourceFile.rename(recycleFileFullPath);
        }

        await _moveSettingCompanionFilesToRecycleBin(
          itemFilePath: sourceFilePath,
          recycleBinPath: recycleBinPath,
          recycleFilePath: recycleFilePath,
        );

        recycleItems.add(
          RecycleItemModel.fromSettingItem(
            item: item,
            bookTitle: bookTitle,
            containerName: tree.byUuid(item.groupUuid)?.name ?? '',
            recycleFilePath: recycleFilePath,
          )..parentRecycleUuid = rootItem.uuid,
        );
      }

      await _db.writeTxn(() async {
        await _db.recycleItemModels.putAll(recycleItems);
      });
      return true;
    } catch (e) {
      debugPrint('设定分组移入回收站失败: $e');
      return false;
    }
  }

  // ================= 读取数据 =================

  /// 加载所有回收项（按删除时间降序）
  Future<List<RecycleItemModel>> loadAllItems() async {
    final items = await _db.recycleItemModels.where().findAll();
    items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return items;
  }

  /// 根据 UUID 获取回收项
  RecycleItemModel? getItemByUuid(String uuid) {
    try {
      return _db.recycleItemModels.where().uuidEqualTo(uuid).findFirstSync();
    } catch (_) {
      return null;
    }
  }

  // ================= 恢复操作 =================

  /// 恢复章节到指定书籍
  ///
  /// [item] 回收项记录
  /// [bookFolderPath] 目标书籍文件夹路径
  /// [existingChapters] 书籍现有的章节列表（用于计算排序索引和检测重名）
  /// [existingVolumes] 书籍现有的分卷列表（用于检测原分卷是否存在并查找分卷名）
  /// 返回恢复后的 ChapterModel，失败返回 null
  ///
  /// 若原分卷已被删除，章节会被恢复到"未分卷"下
  Future<ChapterModel?> restoreChapter({
    required RecycleItemModel item,
    required String bookFolderPath,
    required List<ChapterModel> existingChapters,
    required List<VolumeModel> existingVolumes,
  }) async {
    try {
      // 从回收站读取文件内容
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}${item.recycleFilePath}';
      final recycleFile = File(recycleFileFullPath);
      if (!recycleFile.existsSync()) {
        debugPrint('回收站文件不存在: $recycleFileFullPath');
        return null;
      }

      // 原 UUID 已被同书章节占用时说明它已通过其他途径重新存在，
      // 恢复副本改用新 UUID，避免写入时与现有章节冲突
      final bool uuidOccupied = existingChapters.any((c) => c.uuid == item.itemUuid);
      final String restoredUuid = uuidOccupied ? const Uuid().v4() : item.itemUuid;

      // 检测重名，必要时添加后缀
      String finalTitle = item.title;
      int suffix = 1;
      while (existingChapters.any((c) => c.title == finalTitle)) {
        finalTitle = '${item.title} ($suffix)';
        suffix++;
      }

      // 检测原分卷是否还存在
      // 若分卷已被删除，恢复到"未分卷"下，避免出现指向不存在分卷的幽灵记录
      String targetVolumeUuid = '';
      String volumeName = '';
      if (item.containerUuid.isNotEmpty) {
        final volume = existingVolumes.where((v) => v.uuid == item.containerUuid).firstOrNull;
        if (volume != null) {
          targetVolumeUuid = volume.uuid;
          volumeName = volume.name;
        }
      }

      // 计算新的排序索引
      // 恢复到目标分卷末尾（或未分卷末尾）
      final sameContainerChapters = existingChapters
          .where((c) => c.volumeUuid == targetVolumeUuid)
          .toList();
      final newVolumeOrderIndex = sameContainerChapters.length;
      final newOrderIndex = existingChapters.length;

      // 生成新的文件相对路径
      final String sanitizedTitle = _sanitizeFileName(finalTitle);
      final String sanitizedVolume = _sanitizeFileName(volumeName);
      final String newRelativePath = volumeName.isNotEmpty
          ? joinRelativePath([sanitizedVolume, '$sanitizedTitle.txt'])
          : '$sanitizedTitle.txt';

      // 确保目标目录存在
      final String targetDirPath = volumeName.isNotEmpty
          ? '$bookFolderPath${Platform.pathSeparator}chapters${Platform.pathSeparator}$sanitizedVolume'
          : '$bookFolderPath${Platform.pathSeparator}chapters';
      final targetDir = Directory(targetDirPath);
      if (!targetDir.existsSync()) {
        await targetDir.create(recursive: true);
      }

      // 移动文件到原位置
      final targetFilePath = '$bookFolderPath${Platform.pathSeparator}chapters'
          '${Platform.pathSeparator}${relativePathToPlatform(newRelativePath)}';
      await recycleFile.rename(targetFilePath);

      // 创建恢复后的 ChapterModel
      final restoredChapter = item.toChapterModel(
        uuid: restoredUuid,
        filePath: newRelativePath,
        orderIndex: newOrderIndex,
        volumeOrderIndex: newVolumeOrderIndex,
      )
        ..title = finalTitle
        ..volumeUuid = targetVolumeUuid;

      // 写入数据库：删除回收项记录，存入章节记录
      await _db.writeTxn(() async {
        await _db.recycleItemModels.delete(item.id);
        await _db.chapterModels.put(restoredChapter);
      });

      return restoredChapter;
    } catch (e) {
      debugPrint('恢复章节失败: $e');
      return null;
    }
  }

  /// 恢复设定项到指定书籍
  ///
  /// [item] 回收项记录
  /// [bookFolderPath] 目标书籍文件夹路径
  /// [existingItems] 书籍现有的设定项列表（用于计算排序索引和检测重名）
  /// [existingGroups] 书籍现有的分组列表（用于检测原分组是否存在并查找分组名）
  /// 返回恢复后的 SettingItemModel，失败返回 null
  ///
  /// 若原分组已被删除，设定项会被恢复到"未分组"下
  Future<SettingItemModel?> restoreSettingItem({
    required RecycleItemModel item,
    required String bookFolderPath,
    required List<SettingItemModel> existingItems,
    required List<SettingGroupModel> existingGroups,
  }) async {
    try {
      // 从回收站读取文件内容
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final recycleFileFullPath = '$recycleBinPath${Platform.pathSeparator}${item.recycleFilePath}';
      final recycleFile = File(recycleFileFullPath);
      if (!recycleFile.existsSync()) {
        debugPrint('回收站文件不存在: $recycleFileFullPath');
        return null;
      }

      // 原 UUID 已被同书设定项占用时说明它已通过其他途径重新存在，
      // 恢复副本改用新 UUID，避免写入时与现有设定项冲突
      final bool uuidOccupied = existingItems.any((i) => i.uuid == item.itemUuid);
      final String restoredUuid = uuidOccupied ? const Uuid().v4() : item.itemUuid;

      // 检测重名，必要时添加后缀
      String finalTitle = item.title;
      int suffix = 1;
      while (existingItems.any((i) => i.title == finalTitle)) {
        finalTitle = '${item.title} ($suffix)';
        suffix++;
      }

      // 检测原分组是否还存在
      // 若分组已被删除，恢复到"未分组"下，避免出现指向不存在分组的幽灵记录
      String targetGroupUuid = '';
      List<String> groupNames = const [];
      if (item.containerUuid.isNotEmpty) {
        final tree = SettingGroupTree(existingGroups);
        final group = tree.byUuid(item.containerUuid);
        if (group != null) {
          targetGroupUuid = group.uuid;
          groupNames = tree.pathNamesOf(group.uuid);
        }
      }

      // 计算新的排序索引
      // 恢复到目标分组末尾（或未分组末尾）
      final sameContainerItems = existingItems
          .where((i) => i.groupUuid == targetGroupUuid)
          .toList();
      final newGroupOrderIndex = sameContainerItems.length;
      final newOrderIndex = existingItems.length;

      // 生成新的文件相对路径；图谱数据恢复后仍使用图谱扩展名
      final bool isGraph = await _looksLikeGraphFile(recycleFile);
      final String extension = isGraph
          ? GlobalConstants.settingGraphFileExtension
          : GlobalConstants.settingFileExtension;
      final String sanitizedTitle = _sanitizeFileName(finalTitle);
      final List<String> sanitizedGroupNames = groupNames.map(_sanitizeFileName).toList();
      final String newRelativePath = sanitizedGroupNames.isNotEmpty
          ? joinRelativePath([...sanitizedGroupNames, '$sanitizedTitle$extension'])
          : '$sanitizedTitle$extension';

      // 确保目标目录存在
      final String targetDirPath = sanitizedGroupNames.isNotEmpty
          ? [bookFolderPath, 'settings', ...sanitizedGroupNames].join(Platform.pathSeparator)
          : '$bookFolderPath${Platform.pathSeparator}settings';
      final targetDir = Directory(targetDirPath);
      if (!targetDir.existsSync()) {
        await targetDir.create(recursive: true);
      }

      // 移动文件到原位置
      final targetFilePath = '$bookFolderPath${Platform.pathSeparator}settings'
          '${Platform.pathSeparator}${relativePathToPlatform(newRelativePath)}';
      await recycleFile.rename(targetFilePath);

      // 伴生文件按恢复后的正文路径重新落位
      await _restoreSettingCompanionFiles(
        recycleBinPath: recycleBinPath,
        recycleFilePath: item.recycleFilePath,
        targetFilePath: targetFilePath,
      );

      // 创建恢复后的 SettingItemModel
      final restoredItem = item.toSettingItemModel(
        uuid: restoredUuid,
        filePath: newRelativePath,
        orderIndex: newOrderIndex,
        groupOrderIndex: newGroupOrderIndex,
      )
        ..title = finalTitle
        ..groupUuid = targetGroupUuid;

      // 写入数据库：删除回收项记录，存入设定项记录
      await _db.writeTxn(() async {
        await _db.recycleItemModels.delete(item.id);
        await _db.settingItemModels.put(restoredItem);
      });

      return restoredItem;
    } catch (e) {
      debugPrint('恢复设定项失败: $e');
      return null;
    }
  }

  /// 恢复分卷及其章节
  ///
  /// [item] 分卷回收项
  /// [bookFolderPath] 目标书籍文件夹路径
  /// [existingChapters] 书籍现有章节列表（可变副本由方法内部维护）
  /// [existingVolumes] 书籍现有分卷列表
  /// 返回恢复后的 VolumeModel，失败返回 null
  Future<VolumeModel?> restoreVolume({
    required RecycleItemModel item,
    required String bookFolderPath,
    required List<ChapterModel> existingChapters,
    required List<VolumeModel> existingVolumes,
  }) async {
    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final allItems = await _db.recycleItemModels.where().findAll();
      final children = allItems
          .where((c) => c.parentRecycleUuid == item.uuid && c.isChapter)
          .toList()
        ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

      final chapters = List<ChapterModel>.from(existingChapters);
      final volumes = List<VolumeModel>.from(existingVolumes);

      final bool volumeUuidOccupied = volumes.any((v) => v.uuid == item.itemUuid);
      final String volumeUuid = volumeUuidOccupied ? const Uuid().v4() : item.itemUuid;
      String volumeName = item.title;
      int volumeSuffix = 1;
      while (volumes.any((v) => v.name == volumeName)) {
        volumeName = '${item.title} ($volumeSuffix)';
        volumeSuffix++;
      }
      final int maxVolumeOrder = volumes.fold<int>(
        0,
        (max, v) => v.orderIndex > max ? v.orderIndex : max,
      );
      final restoredVolume = item.toVolumeModel(
        uuid: volumeUuid,
        orderIndex: maxVolumeOrder + 1,
      )..name = volumeName;
      volumes.add(restoredVolume);

      final String sanitizedVolume = _sanitizeFileName(volumeName);
      final String targetDirPath =
          '$bookFolderPath${Platform.pathSeparator}chapters${Platform.pathSeparator}$sanitizedVolume';
      final targetDir = Directory(targetDirPath);
      if (!targetDir.existsSync()) {
        await targetDir.create(recursive: true);
      }

      final restoredChapters = <ChapterModel>[];
      final deleteIds = <int>[item.id];
      final detachedChildren = <RecycleItemModel>[];

      for (final child in children) {
        try {
          final recycleFile = File(
            '$recycleBinPath${Platform.pathSeparator}${child.recycleFilePath}',
          );
          if (!recycleFile.existsSync()) {
            detachedChildren.add(child..parentRecycleUuid = '');
            continue;
          }

          final bool uuidOccupied = chapters.any((c) => c.uuid == child.itemUuid);
          final String restoredUuid = uuidOccupied ? const Uuid().v4() : child.itemUuid;

          String finalTitle = child.title;
          int suffix = 1;
          while (chapters.any((c) => c.title == finalTitle)) {
            finalTitle = '${child.title} ($suffix)';
            suffix++;
          }

          final String sanitizedTitle = _sanitizeFileName(finalTitle);
          final String newRelativePath = joinRelativePath([sanitizedVolume, '$sanitizedTitle.txt']);
          final String targetFilePath =
              '$bookFolderPath${Platform.pathSeparator}chapters'
              '${Platform.pathSeparator}${relativePathToPlatform(newRelativePath)}';
          await recycleFile.rename(targetFilePath);

          final sameContainerChapters =
              chapters.where((c) => c.volumeUuid == volumeUuid).toList();
          final restoredChapter = child.toChapterModel(
            uuid: restoredUuid,
            filePath: newRelativePath,
            orderIndex: chapters.length,
            volumeOrderIndex: sameContainerChapters.length,
          )
            ..title = finalTitle
            ..volumeUuid = volumeUuid;

          restoredChapters.add(restoredChapter);
          chapters.add(restoredChapter);
          deleteIds.add(child.id);
        } catch (e) {
          debugPrint('恢复分卷内章节失败: $e');
          detachedChildren.add(child..parentRecycleUuid = '');
        }
      }

      await _db.writeTxn(() async {
        await _db.recycleItemModels.deleteAll(deleteIds);
        if (detachedChildren.isNotEmpty) {
          await _db.recycleItemModels.putAll(detachedChildren);
        }
        await _db.volumeModels.put(restoredVolume);
        if (restoredChapters.isNotEmpty) {
          await _db.chapterModels.putAll(restoredChapters);
        }
      });

      return restoredVolume;
    } catch (e) {
      debugPrint('恢复分卷失败: $e');
      return null;
    }
  }

  /// 恢复设定分组及其子分组、设定项
  ///
  /// [item] 分组回收项
  /// [bookFolderPath] 目标书籍文件夹路径
  /// [existingItems] 书籍现有设定项列表
  /// [existingGroups] 书籍现有分组列表
  /// 返回恢复后的根分组，失败返回 null
  Future<SettingGroupModel?> restoreSettingGroup({
    required RecycleItemModel item,
    required String bookFolderPath,
    required List<SettingItemModel> existingItems,
    required List<SettingGroupModel> existingGroups,
  }) async {
    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final allItems = await _db.recycleItemModels.where().findAll();
      final children = allItems.where((c) => c.parentRecycleUuid == item.uuid).toList();
      final childGroups = children.where((c) => c.isSettingGroup).toList()
        ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));
      final childItems = children.where((c) => c.isSetting).toList()
        ..sort((a, b) => a.orderIndex.compareTo(b.orderIndex));

      final groups = List<SettingGroupModel>.from(existingGroups);
      final items = List<SettingItemModel>.from(existingItems);

      final bool parentExists = item.containerUuid.isNotEmpty &&
          groups.any((g) => g.uuid == item.containerUuid);
      final rootGroup = _createRestoredGroup(
        recycleItem: item,
        groups: groups,
        parentUuid: parentExists ? item.containerUuid : '',
      );
      groups.add(rootGroup);

      final restoredGroups = <SettingGroupModel>[rootGroup];
      final groupUuidMap = <String, String>{item.itemUuid: rootGroup.uuid};

      // 按原父分组映射逐层恢复子分组，无法解析父级的剩余分组挂到根分组
      final pending = List<RecycleItemModel>.from(childGroups);
      var progressed = true;
      while (pending.isNotEmpty && progressed) {
        progressed = false;
        for (int i = 0; i < pending.length; i++) {
          final child = pending[i];
          final String mappedParent = child.containerUuid == item.itemUuid
              ? rootGroup.uuid
              : groupUuidMap[child.containerUuid] ?? '';
          if (mappedParent.isEmpty && child.containerUuid.isNotEmpty) continue;

          final restored = _createRestoredGroup(
            recycleItem: child,
            groups: groups,
            parentUuid: mappedParent.isEmpty ? rootGroup.uuid : mappedParent,
          );
          groups.add(restored);
          restoredGroups.add(restored);
          groupUuidMap[child.itemUuid] = restored.uuid;
          pending.removeAt(i);
          i--;
          progressed = true;
        }
      }
      for (final child in pending) {
        final restored = _createRestoredGroup(
          recycleItem: child,
          groups: groups,
          parentUuid: rootGroup.uuid,
        );
        groups.add(restored);
        restoredGroups.add(restored);
        groupUuidMap[child.itemUuid] = restored.uuid;
      }

      final restoredItems = <SettingItemModel>[];
      final deleteIds = <int>[item.id];
      final detachedChildren = <RecycleItemModel>[];

      for (final child in childItems) {
        try {
          final recycleFile = File(
            '$recycleBinPath${Platform.pathSeparator}${child.recycleFilePath}',
          );
          if (!recycleFile.existsSync()) {
            detachedChildren.add(child..parentRecycleUuid = '');
            continue;
          }

          final bool uuidOccupied = items.any((i) => i.uuid == child.itemUuid);
          final String restoredUuid = uuidOccupied ? const Uuid().v4() : child.itemUuid;

          String finalTitle = child.title;
          int suffix = 1;
          while (items.any((i) => i.title == finalTitle)) {
            finalTitle = '${child.title} ($suffix)';
            suffix++;
          }

          final String targetGroupUuid = groupUuidMap[child.containerUuid] ?? rootGroup.uuid;
          final tree = SettingGroupTree(groups);
          final List<String> groupNames = tree.pathNamesOf(targetGroupUuid);

          final bool isGraph = await _looksLikeGraphFile(recycleFile);
          final String extension = isGraph
              ? GlobalConstants.settingGraphFileExtension
              : GlobalConstants.settingFileExtension;
          final String sanitizedTitle = _sanitizeFileName(finalTitle);
          final List<String> sanitizedGroupNames = groupNames.map(_sanitizeFileName).toList();
          final String newRelativePath = sanitizedGroupNames.isNotEmpty
              ? joinRelativePath([...sanitizedGroupNames, '$sanitizedTitle$extension'])
              : '$sanitizedTitle$extension';

          final String targetDirPath = sanitizedGroupNames.isNotEmpty
              ? [bookFolderPath, 'settings', ...sanitizedGroupNames].join(Platform.pathSeparator)
              : '$bookFolderPath${Platform.pathSeparator}settings';
          final targetDir = Directory(targetDirPath);
          if (!targetDir.existsSync()) {
            await targetDir.create(recursive: true);
          }

          final String targetFilePath =
              '$bookFolderPath${Platform.pathSeparator}settings'
              '${Platform.pathSeparator}${relativePathToPlatform(newRelativePath)}';
          await recycleFile.rename(targetFilePath);

          await _restoreSettingCompanionFiles(
            recycleBinPath: recycleBinPath,
            recycleFilePath: child.recycleFilePath,
            targetFilePath: targetFilePath,
          );

          final sameContainerItems =
              items.where((i) => i.groupUuid == targetGroupUuid).toList();
          final restoredItem = child.toSettingItemModel(
            uuid: restoredUuid,
            filePath: newRelativePath,
            orderIndex: items.length,
            groupOrderIndex: sameContainerItems.length,
          )
            ..title = finalTitle
            ..groupUuid = targetGroupUuid;

          restoredItems.add(restoredItem);
          items.add(restoredItem);
          deleteIds.add(child.id);
        } catch (e) {
          debugPrint('恢复分组内设定项失败: $e');
          detachedChildren.add(child..parentRecycleUuid = '');
        }
      }

      await _db.writeTxn(() async {
        await _db.recycleItemModels.deleteAll(deleteIds);
        if (detachedChildren.isNotEmpty) {
          await _db.recycleItemModels.putAll(detachedChildren);
        }
        await _db.settingGroupModels.putAll(restoredGroups);
        if (restoredItems.isNotEmpty) {
          await _db.settingItemModels.putAll(restoredItems);
        }
      });

      return rootGroup;
    } catch (e) {
      debugPrint('恢复设定分组失败: $e');
      return null;
    }
  }

  /// 创建恢复后的设定分组，处理 UUID 与同级重名冲突
  SettingGroupModel _createRestoredGroup({
    required RecycleItemModel recycleItem,
    required List<SettingGroupModel> groups,
    required String parentUuid,
  }) {
    final tree = SettingGroupTree(groups);
    final siblings = tree.childrenOf(parentUuid);
    final bool uuidOccupied = groups.any((g) => g.uuid == recycleItem.itemUuid);
    final String uuid = uuidOccupied ? const Uuid().v4() : recycleItem.itemUuid;

    String name = recycleItem.title;
    int suffix = 1;
    while (siblings.any((g) => g.name == name)) {
      name = '${recycleItem.title} ($suffix)';
      suffix++;
    }

    final int maxOrder = siblings.fold<int>(
      0,
      (max, g) => g.orderIndex > max ? g.orderIndex : max,
    );
    return recycleItem.toSettingGroupModel(
      uuid: uuid,
      parentUuid: parentUuid,
      orderIndex: maxOrder + 1,
    )..name = name;
  }

  /// 批量恢复章节
  ///
  /// [items] 要恢复的回收项列表
  /// [bookFolderPathOf] 根据 bookUuid 返回书籍文件夹根路径
  /// [existingChaptersOf] 根据 bookUuid 返回该书现有章节列表
  /// [existingVolumesOf] 根据 bookUuid 返回该书现有分卷列表
  /// 返回 (成功数量, 失败数量)
  Future<({int success, int fail})> restoreChaptersBatch({
    required List<RecycleItemModel> items,
    required String Function(String bookUuid) bookFolderPathOf,
    required List<ChapterModel> Function(String bookUuid) existingChaptersOf,
    required List<VolumeModel> Function(String bookUuid) existingVolumesOf,
  }) async {
    if (items.isEmpty) return (success: 0, fail: 0);

    final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
    final restoredChapters = <ChapterModel>[];
    final itemIdsToDelete = <int>[];
    int successCount = 0;
    int failCount = 0;

    // 按书籍分组，便于动态维护每本书的章节列表（重名检测需要）
    final itemsByBook = <String, List<RecycleItemModel>>{};
    for (final item in items) {
      itemsByBook.putIfAbsent(item.bookUuid, () => []).add(item);
    }

    for (final entry in itemsByBook.entries) {
      final bookUuid = entry.key;
      final bookItems = entry.value;
      final bookFolderPath = bookFolderPathOf(bookUuid);
      // 复制一份现有章节列表，后续恢复的章节会追加进去用于重名检测
      final existingChapters = List<ChapterModel>.from(existingChaptersOf(bookUuid));
      final existingVolumes = existingVolumesOf(bookUuid);

      for (final item in bookItems) {
        try {
          // 从回收站读取文件
          final recycleFileFullPath =
              '$recycleBinPath${Platform.pathSeparator}${item.recycleFilePath}';
          final recycleFile = File(recycleFileFullPath);
          if (!recycleFile.existsSync()) {
            failCount++;
            continue;
          }

          // 原 UUID 已被同书章节占用时说明它已通过其他途径重新存在，
          // 恢复副本改用新 UUID，避免写入时与现有章节冲突
          final bool uuidOccupied = existingChapters.any((c) => c.uuid == item.itemUuid);
          final String restoredUuid = uuidOccupied ? const Uuid().v4() : item.itemUuid;

          // 检测重名，必要时添加后缀
          String finalTitle = item.title;
          int suffix = 1;
          while (existingChapters.any((c) => c.title == finalTitle)) {
            finalTitle = '${item.title} ($suffix)';
            suffix++;
          }

          // 检测原分卷是否还存在
          String targetVolumeUuid = '';
          String volumeName = '';
          if (item.containerUuid.isNotEmpty) {
            final volume =
                existingVolumes.where((v) => v.uuid == item.containerUuid).firstOrNull;
            if (volume != null) {
              targetVolumeUuid = volume.uuid;
              volumeName = volume.name;
            }
          }

          // 计算排序索引
          final sameContainerChapters = existingChapters
              .where((c) => c.volumeUuid == targetVolumeUuid)
              .toList();
          final newVolumeOrderIndex = sameContainerChapters.length;
          final newOrderIndex = existingChapters.length;

          // 生成文件路径
          final String sanitizedTitle = _sanitizeFileName(finalTitle);
          final String sanitizedVolume = _sanitizeFileName(volumeName);
          final String newRelativePath = volumeName.isNotEmpty
              ? joinRelativePath([sanitizedVolume, '$sanitizedTitle.txt'])
              : '$sanitizedTitle.txt';

          // 确保目标目录存在
          final String targetDirPath = volumeName.isNotEmpty
              ? '$bookFolderPath${Platform.pathSeparator}chapters${Platform.pathSeparator}$sanitizedVolume'
              : '$bookFolderPath${Platform.pathSeparator}chapters';
          final targetDir = Directory(targetDirPath);
          if (!targetDir.existsSync()) {
            await targetDir.create(recursive: true);
          }

          // 移动文件
          final targetFilePath =
              '$bookFolderPath${Platform.pathSeparator}chapters'
              '${Platform.pathSeparator}${relativePathToPlatform(newRelativePath)}';
          await recycleFile.rename(targetFilePath);

          // 创建恢复后的 ChapterModel
          final restoredChapter = item.toChapterModel(
            uuid: restoredUuid,
            filePath: newRelativePath,
            orderIndex: newOrderIndex,
            volumeOrderIndex: newVolumeOrderIndex,
          )
            ..title = finalTitle
            ..volumeUuid = targetVolumeUuid;

          restoredChapters.add(restoredChapter);
          itemIdsToDelete.add(item.id);
          // 动态更新现有章节列表，以便后续项的重名检测
          existingChapters.add(restoredChapter);
          successCount++;
        } catch (e) {
          debugPrint('批量恢复章节失败: $e');
          failCount++;
        }
      }
    }

    // 单事务批量写入：删除回收项记录 + 存入恢复的章节记录
    if (restoredChapters.isNotEmpty || itemIdsToDelete.isNotEmpty) {
      await _db.writeTxn(() async {
        if (itemIdsToDelete.isNotEmpty) {
          await _db.recycleItemModels.deleteAll(itemIdsToDelete);
        }
        if (restoredChapters.isNotEmpty) {
          await _db.chapterModels.putAll(restoredChapters);
        }
      });
    }

    return (success: successCount, fail: failCount);
  }

  /// 批量恢复设定项
  ///
  /// [items] 要恢复的回收项列表
  /// [bookFolderPathOf] 根据 bookUuid 返回书籍文件夹根路径
  /// [existingItemsOf] 根据 bookUuid 返回该书现有设定项列表
  /// [existingGroupsOf] 根据 bookUuid 返回该书现有分组列表
  /// 返回 (成功数量, 失败数量)
  Future<({int success, int fail})> restoreSettingItemsBatch({
    required List<RecycleItemModel> items,
    required String Function(String bookUuid) bookFolderPathOf,
    required List<SettingItemModel> Function(String bookUuid) existingItemsOf,
    required List<SettingGroupModel> Function(String bookUuid) existingGroupsOf,
  }) async {
    if (items.isEmpty) return (success: 0, fail: 0);

    final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
    final restoredItems = <SettingItemModel>[];
    final itemIdsToDelete = <int>[];
    int successCount = 0;
    int failCount = 0;

    // 按书籍分组，便于动态维护每本书的设定项列表（重名检测需要）
    final itemsByBook = <String, List<RecycleItemModel>>{};
    for (final item in items) {
      itemsByBook.putIfAbsent(item.bookUuid, () => []).add(item);
    }

    for (final entry in itemsByBook.entries) {
      final bookUuid = entry.key;
      final bookItems = entry.value;
      final bookFolderPath = bookFolderPathOf(bookUuid);
      // 复制一份现有设定项列表，后续恢复的设定项会追加进去用于重名检测
      final existingItems = List<SettingItemModel>.from(existingItemsOf(bookUuid));
      final existingGroups = existingGroupsOf(bookUuid);

      for (final item in bookItems) {
        try {
          // 从回收站读取文件
          final recycleFileFullPath =
              '$recycleBinPath${Platform.pathSeparator}${item.recycleFilePath}';
          final recycleFile = File(recycleFileFullPath);
          if (!recycleFile.existsSync()) {
            failCount++;
            continue;
          }

          // 原 UUID 已被同书设定项占用时说明它已通过其他途径重新存在，
          // 恢复副本改用新 UUID，避免写入时与现有设定项冲突
          final bool uuidOccupied = existingItems.any((i) => i.uuid == item.itemUuid);
          final String restoredUuid = uuidOccupied ? const Uuid().v4() : item.itemUuid;

          // 检测重名，必要时添加后缀
          String finalTitle = item.title;
          int suffix = 1;
          while (existingItems.any((i) => i.title == finalTitle)) {
            finalTitle = '${item.title} ($suffix)';
            suffix++;
          }

          // 检测原分组是否还存在
          String targetGroupUuid = '';
          List<String> groupNames = const [];
          if (item.containerUuid.isNotEmpty) {
            final tree = SettingGroupTree(existingGroups);
            final group = tree.byUuid(item.containerUuid);
            if (group != null) {
              targetGroupUuid = group.uuid;
              groupNames = tree.pathNamesOf(group.uuid);
            }
          }

          // 计算排序索引
          final sameContainerItems = existingItems
              .where((i) => i.groupUuid == targetGroupUuid)
              .toList();
          final newGroupOrderIndex = sameContainerItems.length;
          final newOrderIndex = existingItems.length;

          // 生成文件路径；图谱数据恢复后仍使用图谱扩展名
          final bool isGraph = await _looksLikeGraphFile(recycleFile);
          final String extension = isGraph
              ? GlobalConstants.settingGraphFileExtension
              : GlobalConstants.settingFileExtension;
          final String sanitizedTitle = _sanitizeFileName(finalTitle);
          final List<String> sanitizedGroupNames = groupNames.map(_sanitizeFileName).toList();
          final String newRelativePath = sanitizedGroupNames.isNotEmpty
              ? joinRelativePath([...sanitizedGroupNames, '$sanitizedTitle$extension'])
              : '$sanitizedTitle$extension';

          // 确保目标目录存在
          final String targetDirPath = sanitizedGroupNames.isNotEmpty
              ? [bookFolderPath, 'settings', ...sanitizedGroupNames].join(Platform.pathSeparator)
              : '$bookFolderPath${Platform.pathSeparator}settings';
          final targetDir = Directory(targetDirPath);
          if (!targetDir.existsSync()) {
            await targetDir.create(recursive: true);
          }

          // 移动文件
          final targetFilePath =
              '$bookFolderPath${Platform.pathSeparator}settings'
              '${Platform.pathSeparator}${relativePathToPlatform(newRelativePath)}';
          await recycleFile.rename(targetFilePath);

          // 伴生文件按恢复后的正文路径重新落位
          await _restoreSettingCompanionFiles(
            recycleBinPath: recycleBinPath,
            recycleFilePath: item.recycleFilePath,
            targetFilePath: targetFilePath,
          );

          // 创建恢复后的 SettingItemModel
          final restoredItem = item.toSettingItemModel(
            uuid: restoredUuid,
            filePath: newRelativePath,
            orderIndex: newOrderIndex,
            groupOrderIndex: newGroupOrderIndex,
          )
            ..title = finalTitle
            ..groupUuid = targetGroupUuid;

          restoredItems.add(restoredItem);
          itemIdsToDelete.add(item.id);
          // 动态更新现有设定项列表，以便后续项的重名检测
          existingItems.add(restoredItem);
          successCount++;
        } catch (e) {
          debugPrint('批量恢复设定项失败: $e');
          failCount++;
        }
      }
    }

    // 单事务批量写入：删除回收项记录 + 存入恢复的设定项记录
    if (restoredItems.isNotEmpty || itemIdsToDelete.isNotEmpty) {
      await _db.writeTxn(() async {
        if (itemIdsToDelete.isNotEmpty) {
          await _db.recycleItemModels.deleteAll(itemIdsToDelete);
        }
        if (restoredItems.isNotEmpty) {
          await _db.settingItemModels.putAll(restoredItems);
        }
      });
    }

    return (success: successCount, fail: failCount);
  }

  // ================= 彻底删除 =================

  /// 彻底删除单个回收项
  ///
  /// 容器项（分卷/分组）会连同其子项一并彻底删除
  Future<void> deleteItemPermanently(RecycleItemModel item) async {
    try {
      final allItems = await _db.recycleItemModels.where().findAll();
      final targets = _withDescendants(item, allItems);
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();

      for (final target in targets) {
        await _deleteRecycleFiles(target, recycleBinPath);
      }

      await _db.writeTxn(() async {
        await _db.recycleItemModels.deleteAll(targets.map((t) => t.id).toList());
      });
    } catch (e) {
      debugPrint('彻底删除回收项失败: $e');
    }
  }

  /// 批量彻底删除回收项
  ///
  /// [items] 要彻底删除的回收项列表，容器项会连同其子项一并删除
  Future<void> deleteItemsPermanentlyBatch(List<RecycleItemModel> items) async {
    if (items.isEmpty) return;

    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final allItems = await _db.recycleItemModels.where().findAll();
      final targetById = <int, RecycleItemModel>{};
      for (final item in items) {
        for (final target in _withDescendants(item, allItems)) {
          targetById[target.id] = target;
        }
      }
      final targets = targetById.values.toList();

      for (final target in targets) {
        await _deleteRecycleFiles(target, recycleBinPath);
      }

      await _db.writeTxn(() async {
        await _db.recycleItemModels.deleteAll(targets.map((t) => t.id).toList());
      });
    } catch (e) {
      debugPrint('批量彻底删除回收项失败: $e');
    }
  }

  /// 收集回收项自身及其全部后代回收项
  List<RecycleItemModel> _withDescendants(
    RecycleItemModel root,
    List<RecycleItemModel> allItems,
  ) {
    final result = <RecycleItemModel>[];
    final visited = <String>{};
    final queue = <RecycleItemModel>[root];
    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      if (!visited.add(current.uuid)) continue;
      result.add(current);
      queue.addAll(allItems.where((i) => i.parentRecycleUuid == current.uuid));
    }
    return result;
  }

  /// 删除回收项在回收站目录中的正文与伴生文件
  Future<void> _deleteRecycleFiles(
    RecycleItemModel item,
    String recycleBinPath,
  ) async {
    if (item.recycleFilePath.isEmpty) return;
    final file = File('$recycleBinPath${Platform.pathSeparator}${item.recycleFilePath}');
    if (file.existsSync()) {
      await file.delete();
    }
    if (item.isSetting) {
      await _deleteSettingCompanionFiles(recycleBinPath, item.recycleFilePath);
    }
  }

  // ================= 清空回收站 =================

  /// 清空所有回收项
  Future<void> emptyItems() async {
    try {
      final recycleBinPath = await AppPaths.instance.getRecycleBinPath();
      final itemsDir = Directory('$recycleBinPath${Platform.pathSeparator}items');

      // 删除整个 items 目录
      if (itemsDir.existsSync()) {
        await itemsDir.delete(recursive: true);
      }

      // 清空数据库记录
      await _db.writeTxn(() async {
        await _db.recycleItemModels.clear();
      });
    } catch (e) {
      debugPrint('清空回收项失败: $e');
    }
  }

  // ================= 辅助方法 =================

  /// 回收站中正文文件的扩展名
  static const String _recycleFileExtension = '.txt';

  /// 由回收站正文路径派生伴生文件的回收站相对路径
  ///
  /// 正文保存为 items/{uuid}.txt，伴生文件与其同目录，
  /// 文件名沿用相同的 uuid 并保留各自的伴生后缀，避免同名覆盖
  String _recycleCompanionPath(String recycleFilePath, String suffix) {
    final String base = recycleFilePath.endsWith(_recycleFileExtension)
        ? recycleFilePath.substring(
            0,
            recycleFilePath.length - _recycleFileExtension.length,
          )
        : recycleFilePath;
    return '$base$suffix';
  }

  /// 将设定项的伴生文件移入回收站
  ///
  /// 伴生文件与正文同目录同名，正文移入回收站后若继续留在原处，
  /// 恢复时会与正文脱节，因此需要一同移动
  Future<void> _moveSettingCompanionFilesToRecycleBin({
    required String itemFilePath,
    required String recycleBinPath,
    required String recycleFilePath,
  }) async {
    for (final String suffix in BookFolderService.settingCompanionFileSuffixes) {
      final String? sourcePath = BookFolderService.companionFilePath(itemFilePath, suffix);
      if (sourcePath == null) continue;

      final File sourceFile = File(sourcePath);
      if (!sourceFile.existsSync()) continue;

      final String targetPath =
          '$recycleBinPath${Platform.pathSeparator}${_recycleCompanionPath(recycleFilePath, suffix)}';
      // 单个伴生文件移动失败不影响正文已完成的回收
      try {
        await sourceFile.rename(targetPath);
      } catch (e) {
        debugPrint('设定项伴生文件移入回收站失败: $sourcePath，$e');
      }
    }
  }

  /// 将设定项的伴生文件从回收站恢复到正文所在位置
  ///
  /// 恢复后的正文路径可能与删除前不同（分组变化或重名后缀），
  /// 伴生文件需按新路径重新派生，才能继续与正文同名
  Future<void> _restoreSettingCompanionFiles({
    required String recycleBinPath,
    required String recycleFilePath,
    required String targetFilePath,
  }) async {
    for (final String suffix in BookFolderService.settingCompanionFileSuffixes) {
      final File sourceFile = File(
        '$recycleBinPath${Platform.pathSeparator}${_recycleCompanionPath(recycleFilePath, suffix)}',
      );
      if (!sourceFile.existsSync()) continue;

      final String? targetPath = BookFolderService.companionFilePath(targetFilePath, suffix);
      if (targetPath == null) continue;

      final File targetFile = File(targetPath);
      // 目标位置已有同名伴生文件时先移除，避免重命名失败
      // 单个伴生文件恢复失败不影响正文已完成的恢复
      try {
        if (targetFile.existsSync()) {
          await targetFile.delete();
        }
        await sourceFile.rename(targetPath);
      } catch (e) {
        debugPrint('设定项伴生文件恢复失败: $targetPath，$e');
      }
    }
  }

  /// 彻底删除设定项在回收站中的伴生文件
  Future<void> _deleteSettingCompanionFiles(
    String recycleBinPath,
    String recycleFilePath,
  ) async {
    for (final String suffix in BookFolderService.settingCompanionFileSuffixes) {
      final File file = File(
        '$recycleBinPath${Platform.pathSeparator}${_recycleCompanionPath(recycleFilePath, suffix)}',
      );
      // 单个伴生文件删除失败不影响回收项的其余清理
      try {
        if (file.existsSync()) {
          await file.delete();
        }
      } catch (e) {
        debugPrint('设定项伴生文件彻底删除失败: ${file.path}，$e');
      }
    }
  }

  /// 判断回收站正文是否为图谱 JSON
  Future<bool> _looksLikeGraphFile(File file) async {
    try {
      final Object? decoded = jsonDecode(await file.readAsString());
      return decoded is Map && decoded.containsKey('nodes');
    } catch (_) {
      return false;
    }
  }

  /// 文件名安全化处理
  ///
  /// 移除文件名中不允许的字符，避免文件创建失败
  String _sanitizeFileName(String fileName) {
    // 替换 Windows 文件系统不允许的字符
    return fileName.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
  }
}
