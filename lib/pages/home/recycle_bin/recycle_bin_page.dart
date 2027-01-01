import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/models/book.dart';
import 'package:quick_write/core/models/recycle_item.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/setting_group.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/models/volume.dart';
import 'package:quick_write/core/providers/bookshelf_provider.dart';
import 'package:quick_write/core/providers/home_state_provider.dart';
import 'package:quick_write/core/providers/recycle_bin_provider.dart';
import 'package:quick_write/core/utils/mobile_layout.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/setting_group_tree.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'widgets/widgets.dart';

/// 回收站页面
///
/// 提供书籍回收站和章节回收站两个视图，通过顶部 Tab 切换
class RecycleBinPage extends StatefulWidget {
  const RecycleBinPage({super.key});

  @override
  State<RecycleBinPage> createState() => _RecycleBinPageState();
}

class _RecycleBinPageState extends State<RecycleBinPage> {
  /// 当前选中的回收站视图（0=书籍回收站，1=章节回收站）
  int _currentTab = 0;

  /// 书籍回收站中选中的记录 UUID 集合
  final Set<String> _selectedBookUuids = {};

  /// 章节回收站中选中的记录 UUID 集合
  final Set<String> _selectedItemUuids = {};

  /// 记录上一次的页面索引，用于判断是否切换到了回收站
  int _lastSelectedIndex = -1;

  @override
  void initState() {
    super.initState();
    // 页面初始化时刷新数据
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _refreshData();
    });
  }

  /// 切换 Tab
  void _switchTab(int index) {
    if (_currentTab == index) return;
    setState(() {
      _currentTab = index;
      // 切换 Tab 时清空当前选中状态，避免跨视图混淆
      _selectedBookUuids.clear();
      _selectedItemUuids.clear();
    });
  }

  /// 刷新回收站数据
  Future<void> _refreshData() async {
    if (!mounted) return;
    await context.read<RecycleBinProvider>().refresh();
  }

  /// 获取当前 Tab 的选中数量
  int get _currentSelectedCount =>
      _currentTab == 0 ? _selectedBookUuids.length : _selectedItemUuids.length;

  /// 获取当前 Tab 是否有选中项
  bool get _hasSelection => _currentSelectedCount > 0;

  /// 获取当前 Tab 的说明文字
  String get _currentDescription => _currentTab == 0
      ? '删除的作品会在这里保留，可随时恢复'
      : '删除的章节、设定项、笔记、分卷和分组会在这里保留，可随时恢复';

  // ================= 选中状态管理 =================

  /// 全选当前视图的所有项
  void _selectAll() {
    final provider = context.read<RecycleBinProvider>();
    setState(() {
      if (_currentTab == 0) {
        _selectedBookUuids.clear();
        _selectedBookUuids.addAll(provider.recycledBooks.map((b) => b.uuid));
      } else {
        _selectedItemUuids.clear();
        _selectedItemUuids.addAll(provider.recycledItems.map((i) => i.uuid));
      }
    });
  }

  /// 取消全选
  void _deselectAll() {
    setState(() {
      if (_currentTab == 0) {
        _selectedBookUuids.clear();
      } else {
        _selectedItemUuids.clear();
      }
    });
  }

  /// 切换单个选中状态
  void _toggleSelection(String uuid) {
    setState(() {
      final selectedSet = _currentTab == 0 ? _selectedBookUuids : _selectedItemUuids;
      if (selectedSet.contains(uuid)) {
        selectedSet.remove(uuid);
      } else {
        selectedSet.add(uuid);
      }
    });
  }

  // ================= 批量操作 =================

  /// 批量恢复
  Future<void> _restoreSelected() async {
    if (!_hasSelection) return;

    if (_currentTab == 0) {
      await _restoreSelectedBooks();
    } else {
      await _restoreSelectedItems();
    }
  }

  /// 批量恢复书籍
  Future<void> _restoreSelectedBooks() async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final bookshelfProvider = context.read<BookshelfProvider>();
    final selectedBooks = recycleBinProvider.recycledBooks
        .where((b) => _selectedBookUuids.contains(b.uuid))
        .toList();

    showConfirmDialog(
      context: context,
      title: '恢复书籍',
      description: '确定要恢复选中的 ${selectedBooks.length} 本书籍吗？',
      type: ConfirmType.info,
      confirmText: '恢复',
      cancelText: '取消',
      icon: Icons.restore,
      onConfirm: () async {
        int successCount = 0;
        for (final book in selectedBooks) {
          final success = await bookshelfProvider.restoreFromRecycleBin(book);
          if (success) {
            successCount++;
          }
        }
        await recycleBinProvider.refresh();
        _deselectAll();
        if (mounted) {
          SnackBarService.show(context, '已恢复 $successCount 本作品');
        }
      },
    );
  }

  /// 批量恢复章节/设定项
  Future<void> _restoreSelectedItems() async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final bookshelfProvider = context.read<BookshelfProvider>();
    final selectedItems = recycleBinProvider.recycledItems
        .where((i) => _selectedItemUuids.contains(i.uuid))
        .toList();

    // 收集所有涉及的书籍 UUID，一次性查询
    final bookUuids = selectedItems.map((i) => i.bookUuid).toSet();
    final existingBooks = <String, BookModel>{};
    for (final bookUuid in bookUuids) {
      final book = bookshelfProvider.books.where((b) => b.uuid == bookUuid).firstOrNull;
      if (book != null) {
        existingBooks[bookUuid] = book;
      }
    }

    final restorableCount = selectedItems
        .where((i) => i.isNote || existingBooks.containsKey(i.bookUuid))
        .length;
    final unRestorableCount = selectedItems.length - restorableCount;

    String description = '确定要恢复选中的 ${selectedItems.length} 个项目吗？';
    if (unRestorableCount > 0) {
      description += '\n其中 $unRestorableCount 个项目所属书籍已被删除，无法恢复。';
    }

    showConfirmDialog(
      context: context,
      title: '恢复项目',
      description: description,
      type: ConfirmType.info,
      confirmText: '恢复',
      cancelText: '取消',
      icon: Icons.restore,
      onConfirm: () async {
        final dismissLoading = showLoadingDialog(
          context: context,
          message: '正在恢复 ${selectedItems.length} 个项目，请稍候...',
        );
        try {
          // 过滤出可恢复的项（原书籍存在，或属于全局笔记）
          final restorableItems = selectedItems
              .where((i) => i.isNote || existingBooks.containsKey(i.bookUuid))
              .toList();
          final unRestorableCount = selectedItems.length - restorableItems.length;

          // 按类型分组
          final chapterItems = restorableItems.where((i) => i.isChapter).toList();
          final settingItems = restorableItems.where((i) => i.isSetting).toList();
          final containerItems = restorableItems.where((i) => i.isContainer).toList();

          // 按书籍收集现有数据（每个 bookUuid 只查询一次）
          final existingChaptersByBook = <String, List<ChapterModel>>{};
          final existingVolumesByBook = <String, List<VolumeModel>>{};
          for (final item in chapterItems) {
            if (!existingChaptersByBook.containsKey(item.bookUuid)) {
              existingChaptersByBook[item.bookUuid] =
                  await recycleBinProvider.getBookChapters(item.bookUuid);
              existingVolumesByBook[item.bookUuid] =
                  await recycleBinProvider.getBookVolumes(item.bookUuid);
            }
          }

          final existingItemsByBook = <String, List<SettingItemModel>>{};
          final existingGroupsByBook = <String, List<SettingGroupModel>>{};
          for (final item in settingItems) {
            if (!existingItemsByBook.containsKey(item.bookUuid)) {
              existingItemsByBook[item.bookUuid] =
                  await recycleBinProvider.getBookSettingItems(item.bookUuid);
              existingGroupsByBook[item.bookUuid] =
                  await recycleBinProvider.getBookSettingGroups(item.bookUuid);
            }
          }

          int successCount = 0;
          int failCount = unRestorableCount;

          // 批量恢复章节
          if (chapterItems.isNotEmpty) {
            final result = await recycleBinProvider.restoreChaptersFromRecycleBatch(
              items: chapterItems,
              books: existingBooks,
              existingChaptersByBook: existingChaptersByBook,
              existingVolumesByBook: existingVolumesByBook,
            );
            successCount += result.success;
            failCount += result.fail;
          }

          // 批量恢复设定项
          if (settingItems.isNotEmpty) {
            final result = await recycleBinProvider.restoreSettingItemsFromRecycleBatch(
              items: settingItems,
              books: existingBooks,
              existingItemsByBook: existingItemsByBook,
              existingGroupsByBook: existingGroupsByBook,
            );
            successCount += result.success;
            failCount += result.fail;
          }

          // 恢复分卷与设定分组（连同其子项整体恢复）
          for (final item in containerItems) {
            final book = existingBooks[item.bookUuid];
            bool restored = false;
            if (item.isVolume) {
              final chapters = await recycleBinProvider.getBookChapters(item.bookUuid);
              final volumes = await recycleBinProvider.getBookVolumes(item.bookUuid);
              restored = await recycleBinProvider.restoreVolumeFromRecycle(
                item: item,
                book: book!,
                existingChapters: chapters,
                volumes: volumes,
              ) != null;
            } else {
              final items = await recycleBinProvider.getBookSettingItems(item.bookUuid);
              final groups = await recycleBinProvider.getBookSettingGroups(item.bookUuid);
              restored = await recycleBinProvider.restoreSettingGroupFromRecycle(
                item: item,
                book: book,
                existingItems: items,
                groups: groups,
              ) != null;
            }
            if (restored) {
              successCount++;
            } else {
              failCount++;
            }
          }

          await recycleBinProvider.refreshItems();
          _deselectAll();
          if (mounted) {
            String message = '已恢复 $successCount 个项目';
            if (failCount > 0) {
              message += '，$failCount 个失败';
            }
            SnackBarService.show(context, message);
          }
        } finally {
          dismissLoading();
        }
      },
    );
  }

  /// 批量彻底删除
  Future<void> _deleteSelectedPermanently() async {
    if (!_hasSelection) return;

    if (_currentTab == 0) {
      await _deleteSelectedBooksPermanently();
    } else {
      await _deleteSelectedItemsPermanently();
    }
  }

  /// 批量彻底删除书籍
  Future<void> _deleteSelectedBooksPermanently() async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final selectedBooks = recycleBinProvider.recycledBooks
        .where((b) => _selectedBookUuids.contains(b.uuid))
        .toList();

    showConfirmDialog(
      context: context,
      title: '彻底删除',
      description: '确定要彻底删除选中的 ${selectedBooks.length} 本书籍吗？\n此操作无法撤销，文件将被永久删除。',
      type: ConfirmType.delete,
      confirmText: '删除',
      cancelText: '取消',
      onConfirm: () async {
        final dismissLoading = showLoadingDialog(context: context, message: '正在删除，请稍候...');
        try {
          await recycleBinProvider.deletePermanentlyBatch(selectedBooks);
        } finally {
          dismissLoading();
        }
        _deselectAll();
        if (mounted) {
          SnackBarService.show(context, '已彻底删除 ${selectedBooks.length} 本作品');
        }
      },
    );
  }

  /// 批量彻底删除章节/设定项
  Future<void> _deleteSelectedItemsPermanently() async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final selectedItems = recycleBinProvider.recycledItems
        .where((i) => _selectedItemUuids.contains(i.uuid))
        .toList();

    showConfirmDialog(
      context: context,
      title: '彻底删除',
      description: '确定要彻底删除选中的 ${selectedItems.length} 个项目吗？\n此操作无法撤销，文件将被永久删除。',
      type: ConfirmType.delete,
      confirmText: '删除',
      cancelText: '取消',
      onConfirm: () async {
        final dismissLoading = showLoadingDialog(
          context: context,
          message: '正在彻底删除 ${selectedItems.length} 个项目，请稍候...',
        );
        try {
          await recycleBinProvider.deleteItemsPermanentlyBatch(selectedItems);
          _deselectAll();
          if (mounted) {
            SnackBarService.show(context, '已彻底删除 ${selectedItems.length} 个项目');
          }
        } finally {
          dismissLoading();
        }
      },
    );
  }

  /// 清空回收站
  Future<void> _emptyRecycleBin() async {
    final recycleBinProvider = context.read<RecycleBinProvider>();

    if (_currentTab == 0) {
      if (recycleBinProvider.isBooksEmpty) {
        SnackBarService.show(context, '书籍回收站是空的');
        return;
      }
      await _emptyBooksRecycleBin(recycleBinProvider);
    } else {
      if (recycleBinProvider.isItemsEmpty) {
        SnackBarService.show(context, '章节回收站是空的');
        return;
      }
      await _emptyItemsRecycleBin(recycleBinProvider);
    }
  }

  /// 清空书籍回收站
  Future<void> _emptyBooksRecycleBin(RecycleBinProvider provider) async {
    final count = provider.recycledBooksCount;
    showConfirmDialog(
      context: context,
      title: '清空书籍回收站',
      description: '确定要清空书籍回收站吗？\n此操作将永久删除所有书籍，无法撤销。',
      type: ConfirmType.delete,
      confirmText: '清空',
      cancelText: '取消',
      onConfirm: () async {
        final dismissLoading = showLoadingDialog(context: context, message: '正在清空回收站，请稍候...');
        try {
          await provider.emptyRecycleBin();
        } finally {
          dismissLoading();
        }
        _deselectAll();
        if (mounted) {
          SnackBarService.show(context, '已清空书籍回收站，共删除 $count 本作品');
        }
      },
    );
  }

  /// 清空章节回收站
  Future<void> _emptyItemsRecycleBin(RecycleBinProvider provider) async {
    final count = provider.recycledItemsCount;
    showConfirmDialog(
      context: context,
      title: '清空章节回收站',
      description: '确定要清空章节回收站吗？\n此操作将永久删除所有章节、设定项和笔记，无法撤销。',
      type: ConfirmType.delete,
      confirmText: '清空',
      cancelText: '取消',
      onConfirm: () async {
        final dismissLoading = showLoadingDialog(context: context, message: '正在清空回收站，请稍候...');
        try {
          await provider.emptyItemsRecycleBin();
        } finally {
          dismissLoading();
        }
        _deselectAll();
        if (mounted) {
          SnackBarService.show(context, '已清空章节回收站，共删除 $count 个项目');
        }
      },
    );
  }

  // ================= 单项操作 =================

  /// 恢复单个书籍
  Future<void> _restoreSingleBook(String uuid) async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final bookshelfProvider = context.read<BookshelfProvider>();
    final book = recycleBinProvider.getRecycledBookByUuid(uuid);
    if (book == null) return;

    showConfirmDialog(
      context: context,
      title: '恢复书籍',
      description: '确定要恢复「${book.title}」吗？\n书籍将恢复到书架最前面。',
      type: ConfirmType.info,
      confirmText: '恢复',
      cancelText: '取消',
      icon: Icons.restore,
      onConfirm: () async {
        final success = await bookshelfProvider.restoreFromRecycleBin(book);
        if (success) {
          await recycleBinProvider.refresh();
          // 从选中集合中移除已恢复的项目，同步全选复选框和选中计数
          setState(() {
            _selectedBookUuids.remove(uuid);
          });
          if (mounted) {
            SnackBarService.show(context, '「${book.title}」已恢复');
          }
        }
      },
    );
  }

  /// 彻底删除单个书籍
  Future<void> _deleteSingleBookPermanently(String uuid) async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final book = recycleBinProvider.getRecycledBookByUuid(uuid);
    if (book == null) return;

    showConfirmDialog(
      context: context,
      title: '彻底删除',
      description: '确定要彻底删除「${book.title}」吗？\n此操作无法撤销，文件将被永久删除。',
      type: ConfirmType.delete,
      confirmText: '删除',
      cancelText: '取消',
      onConfirm: () async {
        await recycleBinProvider.deletePermanently(book);
        // 从选中集合中移除已删除的项目，同步全选复选框和选中计数
        setState(() {
          _selectedBookUuids.remove(uuid);
        });
        if (mounted) {
          SnackBarService.show(context, '「${book.title}」已彻底删除');
        }
      },
    );
  }

  /// 获取回收项类型名称
  String _typeTextOf(RecycleItemModel item) {
    if (item.isChapter) return '章节';
    if (item.isVolume) return '分卷';
    if (item.isSettingGroup) return item.isNote ? '笔记分组' : '分组';
    return item.isNote ? '笔记' : '设定';
  }

  /// 生成恢复目标路径说明文案
  Future<String> _restorePathTextOf(
    RecycleItemModel item,
    String bookTitle,
    RecycleBinProvider provider,
  ) async {
    final String itemLabel = item.isNote ? '笔记' : '设定项';
    if (item.isVolume) {
      return '将恢复到「$bookTitle」的分卷列表末尾，并恢复其中的 ${item.childCount} 个章节。';
    }
    if (item.isSettingGroup) {
      if (item.containerUuid.isNotEmpty) {
        final groups = await provider.getBookSettingGroups(item.bookUuid);
        final tree = SettingGroupTree(groups);
        final parent = tree.byUuid(item.containerUuid);
        if (parent != null) {
          return '将恢复到「$bookTitle」的「${tree.fullNameOf(parent.uuid)}」分组下，并恢复其中的 ${item.childCount} 个$itemLabel。';
        }
        return '原分组「${item.containerName}」已不存在，将恢复到「$bookTitle」末尾，并恢复其中的 ${item.childCount} 个$itemLabel。';
      }
      return '将恢复到「$bookTitle」的末尾，并恢复其中的 ${item.childCount} 个$itemLabel。';
    }
    if (item.isChapter) {
      if (item.containerUuid.isNotEmpty) {
        final volumes = await provider.getBookVolumes(item.bookUuid);
        final volume = volumes.where((v) => v.uuid == item.containerUuid).firstOrNull;
        if (volume != null) {
          return '将恢复到「$bookTitle」的「${volume.name}」分卷末尾。';
        }
        return '原分卷「${item.containerName}」已不存在，将恢复到「$bookTitle」的未分卷末尾。';
      }
      return '将恢复到「$bookTitle」的未分卷末尾。';
    }
    if (item.containerUuid.isNotEmpty) {
      final groups = await provider.getBookSettingGroups(item.bookUuid);
      final tree = SettingGroupTree(groups);
      final group = tree.byUuid(item.containerUuid);
      if (group != null) {
        return '将恢复到「$bookTitle」的「${tree.fullNameOf(group.uuid)}」分组末尾。';
      }
      return '原分组「${item.containerName}」已不存在，将恢复到「$bookTitle」的未分组末尾。';
    }
    return '将恢复到「$bookTitle」的未分组末尾。';
  }

  /// 恢复单个章节/设定项/分卷/分组
  Future<void> _restoreSingleItem(String uuid) async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final bookshelfProvider = context.read<BookshelfProvider>();
    final item = recycleBinProvider.getRecycledItemByUuid(uuid);
    if (item == null) return;

    // 检查原书籍是否存在（全局笔记不依赖作品，始终可恢复）
    final book = bookshelfProvider.books.where((b) => b.uuid == item.bookUuid).firstOrNull;
    if (!item.isNote && book == null) {
      SnackBarService.show(context, '原书籍「${item.bookTitle}」已被删除，无法恢复');
      return;
    }

    final typeText = _typeTextOf(item);
    final pathText = await _restorePathTextOf(item, item.bookTitle, recycleBinProvider);
    if (!mounted) return;
    showConfirmDialog(
      context: context,
      title: '恢复$typeText',
      description: '确定要恢复$typeText「${item.title}」吗？\n$pathText',
      type: ConfirmType.info,
      confirmText: '恢复',
      cancelText: '取消',
      icon: Icons.restore,
      onConfirm: () async {
        bool success = false;
        if (item.isChapter) {
          final chapters = await recycleBinProvider.getBookChapters(item.bookUuid);
          final volumes = await recycleBinProvider.getBookVolumes(item.bookUuid);
          final restored = await recycleBinProvider.restoreChapterFromRecycle(
            item: item,
            book: book!,
            existingChapters: chapters,
            volumes: volumes,
          );
          success = restored != null;
        } else if (item.isSetting) {
          final items = await recycleBinProvider.getBookSettingItems(item.bookUuid);
          final groups = await recycleBinProvider.getBookSettingGroups(item.bookUuid);
          final restored = await recycleBinProvider.restoreSettingItemFromRecycle(
            item: item,
            book: book,
            existingItems: items,
            groups: groups,
          );
          success = restored != null;
        } else if (item.isVolume) {
          final chapters = await recycleBinProvider.getBookChapters(item.bookUuid);
          final volumes = await recycleBinProvider.getBookVolumes(item.bookUuid);
          final restored = await recycleBinProvider.restoreVolumeFromRecycle(
            item: item,
            book: book!,
            existingChapters: chapters,
            volumes: volumes,
          );
          success = restored != null;
        } else {
          final items = await recycleBinProvider.getBookSettingItems(item.bookUuid);
          final groups = await recycleBinProvider.getBookSettingGroups(item.bookUuid);
          final restored = await recycleBinProvider.restoreSettingGroupFromRecycle(
            item: item,
            book: book,
            existingItems: items,
            groups: groups,
          );
          success = restored != null;
        }
        if (success) {
          // 从选中集合中移除已恢复的项目，同步全选复选框和选中计数
          setState(() {
            _selectedItemUuids.remove(uuid);
          });
          if (mounted) {
            SnackBarService.show(context, '「${item.title}」已恢复');
          }
        }
      },
    );
  }

  /// 彻底删除单个章节/设定项/分卷/分组
  Future<void> _deleteSingleItemPermanently(String uuid) async {
    final recycleBinProvider = context.read<RecycleBinProvider>();
    final item = recycleBinProvider.getRecycledItemByUuid(uuid);
    if (item == null) return;

    final typeText = _typeTextOf(item);
    final detail = item.isContainer
        ? '将一并彻底删除其中的 ${item.childCount} 个子项，且无法撤销。'
        : '此操作无法撤销，文件将被永久删除。';
    showConfirmDialog(
      context: context,
      title: '彻底删除',
      description: '确定要彻底删除$typeText「${item.title}」吗？\n$detail',
      type: ConfirmType.delete,
      confirmText: '删除',
      cancelText: '取消',
      onConfirm: () async {
        await recycleBinProvider.deleteItemPermanently(item);
        // 从选中集合中移除已删除的项目，同步全选复选框和选中计数
        setState(() {
          _selectedItemUuids.remove(uuid);
        });
        if (mounted) {
          SnackBarService.show(context, '「${item.title}」已彻底删除');
        }
      },
    );
  }

  // ================= 构建界面 =================

  @override
  Widget build(BuildContext context) {
    // 监听页面切换，当切换到回收站时刷新数据
    final selectedIndex = context.watch<HomeStateProvider>().selectedIndex;
    // 回收站页面对应的主页索引
    if (selectedIndex == HomePageEnum.recycle.pageIndex && _lastSelectedIndex != HomePageEnum.recycle.pageIndex) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _refreshData();
      });
    }
    _lastSelectedIndex = selectedIndex;

    return Consumer<RecycleBinProvider>(
      builder: (context, provider, child) {
        // 如果还在初始化，显示加载中
        if (!provider.isInitialized) {
          return const Center(
            child: CircularProgressIndicator(),
          );
        }

        final bool mobileLandscape = PlatformCapabilities.isMobile && MobileLayout.isLandscape(context);

        return Column(
          children: [
            // 移动端横屏：返回标题与 Tab 切换合并为一行，把纵向空间留给列表
            if (mobileLandscape) ...[
              _buildMobileLandscapeHeader(context, provider),
            ] else ...[
              // 页面标题：仅移动端竖屏展示，同时提供返回入口
              if (PlatformCapabilities.isMobile) _buildMobileHeader(context),
              // 顶部：Tab 切换栏
              _buildTabBar(context),
            ],
            // 工具栏（仅在对应视图有数据时显示）
            if ((_currentTab == 0 && !provider.isBooksEmpty) ||
                (_currentTab == 1 && !provider.isItemsEmpty))
              RecycleBinToolbar(
                selectedCount: _currentSelectedCount,
                totalCount: _currentTab == 0
                    ? provider.recycledBooksCount
                    : provider.recycledItemsCount,
                hasSelection: _hasSelection,
                onSelectAll: _selectAll,
                onDeselectAll: _deselectAll,
                onRestore: _restoreSelected,
                onDelete: _deleteSelectedPermanently,
                onEmpty: _emptyRecycleBin,
                // 移动端的 Tab 切换栏已标明当前视图，清空按钮无需再区分书籍与章节
                emptyLabel: PlatformCapabilities.isMobile
                    ? '清空回收站'
                    : (_currentTab == 0 ? '清空书籍回收站' : '清空章节回收站'),
              ),
            // 内容区域
            Expanded(
              child: _currentTab == 0
                  ? BookRecycleView(
                      recycledBooks: provider.recycledBooks,
                      selectedUuids: _selectedBookUuids,
                      onToggleSelection: _toggleSelection,
                      onRestore: _restoreSingleBook,
                      onDelete: _deleteSingleBookPermanently,
                    )
                  : ItemRecycleView(
                      recycledItems: provider.recycledItems,
                      existingBookUuids: {
                        ...context.watch<BookshelfProvider>().books.map((b) => b.uuid),
                        GlobalConstants.notesBookUuid,
                      },
                      selectedUuids: _selectedItemUuids,
                      onToggleSelection: _toggleSelection,
                      onRestore: _restoreSingleItem,
                      onDelete: _deleteSingleItemPermanently,
                    ),
            ),
            // 移动端：批量操作栏位于列表下方，仅在存在选中项时展示
            if (PlatformCapabilities.isMobile && _hasSelection)
              RecycleBinActionBar(
                onRestore: _restoreSelected,
                onDelete: _deleteSelectedPermanently,
              ),
          ],
        );
      },
    );
  }

  /// 构建移动端横屏标题区域：返回、标题与 Tab 切换同行展示
  Widget _buildMobileLandscapeHeader(BuildContext context, RecycleBinProvider provider) {
    final labels = [
      '书籍回收站 (${provider.recycledBooksCount})',
      '章节回收站 (${provider.recycledItemsCount})',
    ];
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 10, 20, 4),
      child: MobilePageHeader(
        title: Text(
          '回收站',
          style: context.headlineSmall?.copyWith(
            fontWeight: FontWeight.bold,
            letterSpacing: 0.2,
          ),
        ),
        onBack: () =>
            context.read<HomeStateProvider>().setPage(HomePageEnum.tools),
        actions: [
          SizedBox(
            width: 320,
            child: SegmentedControl(
              labels: labels,
              selectedIndex: _currentTab,
              onChanged: _switchTab,
              height: 36,
            ),
          ),
        ],
      ),
    );
  }

  /// 构建移动端页面标题区域
  ///
  /// 大标题下方展示当前视图的说明文字，并提供返回进入回收站前的「工具」页面的入口
  Widget _buildMobileHeader(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
      child: MobilePageHeader(
        title: Text(
          '回收站',
          style: context.headlineMedium?.copyWith(
            fontWeight: FontWeight.bold,
            letterSpacing: 0.2,
          ),
        ),
        subtitle: Text(
          '删除的作品、章节、设定项、笔记、分卷和分组会在这里保留，可随时恢复',
          style: context.bodyMedium?.copyWith(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
          ),
        ),
        onBack: () =>
            context.read<HomeStateProvider>().setPage(HomePageEnum.tools),
      ),
    );
  }

  /// 构建顶部 Tab 切换栏
  Widget _buildTabBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final provider = context.read<RecycleBinProvider>();
    final labels = [
      '书籍回收站 (${provider.recycledBooksCount})',
      '章节回收站 (${provider.recycledItemsCount})',
    ];

    // 移动端：Tab 切换栏占满整行，说明文字已移至页面标题下方
    if (PlatformCapabilities.isMobile) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
        child: SegmentedControl(
          labels: labels,
          selectedIndex: _currentTab,
          onChanged: _switchTab,
          height: 36,
        ),
      );
    }

    return Padding(
      padding: const EdgeInsets.fromLTRB(32, 24, 32, 8),
      child: Row(
        children: [
          // 左侧：Tab 切换
          SizedBox(
            width: 280,
            child: SegmentedControl(
              labels: labels,
              selectedIndex: _currentTab,
              onChanged: _switchTab,
            ),
          ),
          const SizedBox(width: 16),
          // 右侧：说明文字
          Expanded(
            child: Text(
              _currentDescription,
              style: context.bodySmall?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.5),
              ),
              textAlign: TextAlign.right,
            ),
          ),
        ],
      ),
    );
  }
}
