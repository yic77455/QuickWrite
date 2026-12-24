import 'package:flutter/material.dart';
import 'package:quick_write/core/models/cache_models/misc_cache.dart';
import 'package:quick_write/core/services/cache_services/cache_service.dart';

/// 杂项缓存服务
///
/// 统一管理各类零散的缓存数据，避免创建过多小文件
/// 使用独立的缓存文件（misc.cache）
///
/// 缓存内容包括：
/// - 书架上当前选中的分组 ID
/// - 每本书的未分卷组、未分组设定组折叠状态
/// - 新建章节、设定时分卷或分组选择记忆
/// - 章节、设定列表是否倒序排列
/// - 目录侧边栏是否显示笔记面板
/// - 切换标签页时目录列表是否自动定位到当前标签页
/// - 章节、设定、笔记目录是否各自使用紧凑布局
/// - 工具面板功能区与区块显示顺序
/// - 移动端正文关键词预览开关状态
/// - 正文敏感词标红开关状态
/// - 已展示过的一次性引导 ID
class MiscCacheService extends CacheService<MiscCacheData> {
  // ================= 单例模式 =================

  static final MiscCacheService instance = MiscCacheService._internal();

  /// 目录侧边栏笔记面板显示状态，供界面实时监听
  static final ValueNotifier<bool> notesVisible = ValueNotifier<bool>(true);

  /// 切换标签页时目录列表自动定位开关状态，供界面实时监听
  static final ValueNotifier<bool> locateCurrentTab = ValueNotifier<bool>(true);

  /// 章节、设定、笔记目录紧凑布局开关状态，供界面各自独立监听
  static final ValueNotifier<bool> chapterCompactLayout = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> settingCompactLayout = ValueNotifier<bool>(false);
  static final ValueNotifier<bool> noteCompactLayout = ValueNotifier<bool>(false);

  /// 私有构造函数
  MiscCacheService._internal() : super('misc');

  // ================= 状态属性 =================

  /// 当前缓存数据（内存中的副本）
  MiscCacheData _data = const MiscCacheData();

  /// 获取当前缓存数据（只读访问）
  MiscCacheData get data => _data;

  // ================= 初始化方法 =================

  @override
  Future<void> initialize() async {
    try {
      await super.initialize();

      final loadedData = await load();

      if (loadedData != null) {
        _data = loadedData;
        debugPrint('MiscCacheService: 已从缓存文件加载数据');
      } else {
        debugPrint('MiscCacheService: 使用空数据（缓存文件不存在或为空）');
      }
      notesVisible.value = _data.showNotesInSidebar;
      locateCurrentTab.value = _data.locateCurrentTabInSidebar;
      chapterCompactLayout.value = _data.isChapterCompactLayout;
      settingCompactLayout.value = _data.isSettingCompactLayout;
      noteCompactLayout.value = _data.isNoteCompactLayout;
    } catch (e, stackTrace) {
      debugPrint('MiscCacheService 初始化失败: $e');
      debugPrint('堆栈跟踪: $stackTrace');
      _data = const MiscCacheData();
    }
  }

  // ================= 反序列化实现 =================

  @override
  MiscCacheData fromJson(Map<String, dynamic> json) {
    return MiscCacheData.fromJson(json);
  }

  // ================= 书架分组选择状态 =================

  /// 获取书架选中的分组 ID
  String getSelectedGroupId() {
    return _data.selectedGroupId;
  }

  /// 保存书架选中的分组 ID
  Future<bool> saveSelectedGroupId(String groupId) async {
    _data = _data.copyWith(selectedGroupId: groupId);
    return await save(_data);
  }

  // ================= 未分卷组折叠状态 =================

  /// 获取指定书籍的未分卷组是否折叠
  bool isUnassignedCollapsed(String bookUuid) {
    return _data.books[bookUuid]?.isUnassignedCollapsed ?? false;
  }

  /// 保存指定书籍的未分卷组折叠状态
  Future<bool> saveUnassignedCollapsed(String bookUuid, bool collapsed) async {
    final bookCache = _data.books[bookUuid] ?? const BookGroupExpandCache();
    final newBooks = Map<String, BookGroupExpandCache>.from(_data.books);
    newBooks[bookUuid] = bookCache.copyWith(isUnassignedCollapsed: collapsed);
    _data = _data.copyWith(books: newBooks);
    return await save(_data);
  }

  // ================= 未分组设定组折叠状态 =================

  /// 获取指定书籍的未分组设定组是否折叠
  bool isSettingUnassignedCollapsed(String bookUuid) {
    return _data.books[bookUuid]?.isSettingUnassignedCollapsed ?? false;
  }

  /// 保存指定书籍的未分组设定组折叠状态
  Future<bool> saveSettingUnassignedCollapsed(String bookUuid, bool collapsed) async {
    final bookCache = _data.books[bookUuid] ?? const BookGroupExpandCache();
    final newBooks = Map<String, BookGroupExpandCache>.from(_data.books);
    newBooks[bookUuid] = bookCache.copyWith(isSettingUnassignedCollapsed: collapsed);
    _data = _data.copyWith(books: newBooks);
    return await save(_data);
  }

  // ================= 新建章节分卷选择记忆 =================

  /// 获取指定书籍上次新建章节时选择的分卷 UUID
  String getLastSelectedVolume(String bookUuid) {
    return _data.books[bookUuid]?.lastSelectedVolume ?? '';
  }

  /// 保存指定书籍新建章节时选择的分卷 UUID
  Future<bool> saveLastSelectedVolume(String bookUuid, String volumeUuid) async {
    final bookCache = _data.books[bookUuid] ?? const BookGroupExpandCache();
    final newBooks = Map<String, BookGroupExpandCache>.from(_data.books);
    newBooks[bookUuid] = bookCache.copyWith(lastSelectedVolume: volumeUuid);
    _data = _data.copyWith(books: newBooks);
    return await save(_data);
  }

  // ================= 新建设定分组选择记忆 =================

  /// 获取指定书籍上次新建设定时选择的分组 UUID
  String getLastSelectedSettingGroup(String bookUuid) {
    return _data.books[bookUuid]?.lastSelectedSettingGroup ?? '';
  }

  /// 保存指定书籍新建设定时选择的分组 UUID
  Future<bool> saveLastSelectedSettingGroup(String bookUuid, String groupUuid) async {
    final bookCache = _data.books[bookUuid] ?? const BookGroupExpandCache();
    final newBooks = Map<String, BookGroupExpandCache>.from(_data.books);
    newBooks[bookUuid] = bookCache.copyWith(lastSelectedSettingGroup: groupUuid);
    _data = _data.copyWith(books: newBooks);
    return await save(_data);
  }

  // ================= 章节排序状态 =================

  /// 获取章节列表是否倒序排列
  bool isChapterReversed() {
    return _data.isChapterReversed;
  }

  /// 保存章节列表排序方式
  Future<bool> saveChapterReversed(bool reversed) async {
    _data = _data.copyWith(isChapterReversed: reversed);
    return await save(_data);
  }

  // ================= 设定排序状态 =================

  /// 获取设定列表是否倒序排列
  bool isSettingReversed() {
    return _data.isSettingReversed;
  }

  /// 保存设定列表排序方式
  Future<bool> saveSettingReversed(bool reversed) async {
    _data = _data.copyWith(isSettingReversed: reversed);
    return await save(_data);
  }

  // ================= 目录侧边栏笔记面板 =================

  /// 获取目录侧边栏是否显示笔记面板
  bool isNotesVisible() => _data.showNotesInSidebar;

  /// 保存目录侧边栏笔记面板显示状态
  Future<bool> saveNotesVisible(bool visible) async {
    _data = _data.copyWith(showNotesInSidebar: visible);
    notesVisible.value = visible;
    return await save(_data);
  }

  // ================= 切换标签页自动定位 =================

  /// 获取切换标签页时目录列表是否自动定位
  bool isLocateCurrentTab() => _data.locateCurrentTabInSidebar;

  /// 保存切换标签页时目录列表自动定位状态
  Future<bool> saveLocateCurrentTab(bool enabled) async {
    _data = _data.copyWith(locateCurrentTabInSidebar: enabled);
    locateCurrentTab.value = enabled;
    return await save(_data);
  }

  // ================= 全屏模式字数浮窗位置 =================

  /// 获取全屏模式字数浮窗位置（null 表示默认右下角）
  Offset? getFullscreenWordCountPosition() {
    final position = _data.fullscreenWordCountPosition;
    if (position == null || position.length != 2) return null;
    return Offset(position[0], position[1]);
  }

  /// 保存全屏模式字数浮窗位置
  Future<bool> saveFullscreenWordCountPosition(Offset position) async {
    _data = _data.copyWith(
      fullscreenWordCountPosition: [position.dx, position.dy],
    );
    return await save(_data);
  }

  // ================= 目录紧凑布局 =================

  /// 保存章节目录紧凑布局状态
  Future<bool> saveChapterCompactLayout(bool compact) async {
    _data = _data.copyWith(isChapterCompactLayout: compact);
    chapterCompactLayout.value = compact;
    return await save(_data);
  }

  /// 保存设定目录紧凑布局状态
  Future<bool> saveSettingCompactLayout(bool compact) async {
    _data = _data.copyWith(isSettingCompactLayout: compact);
    settingCompactLayout.value = compact;
    return await save(_data);
  }

  /// 保存笔记目录紧凑布局状态
  Future<bool> saveNoteCompactLayout(bool compact) async {
    _data = _data.copyWith(isNoteCompactLayout: compact);
    noteCompactLayout.value = compact;
    return await save(_data);
  }

  // ================= 工具面板显示设置 =================

  /// 获取工具面板功能区显示顺序（仅包含可见工具）
  ///
  /// 列表按显示顺序存储开启显示的工具 ID，默认为 ['nameGen', 'sensitiveWord']
  List<String> getToolsFunctionOrder() {
    return _data.toolsFunctionOrder.toList();
  }

  /// 保存工具面板功能区显示顺序
  Future<bool> saveToolsFunctionOrder(List<String> order) async {
    _data = _data.copyWith(toolsFunctionOrder: order);
    return await save(_data);
  }

  /// 获取工具面板区块显示顺序（仅包含可见区块）
  ///
  /// 列表按显示顺序存储开启显示的区块 ID，默认为 ['bookInfo', 'stats']
  List<String> getToolsSectionOrder() {
    return _data.toolsSectionOrder.toList();
  }

  /// 保存工具面板区块显示顺序
  Future<bool> saveToolsSectionOrder(List<String> order) async {
    _data = _data.copyWith(toolsSectionOrder: order);
    return await save(_data);
  }

  // ================= 移动端正文关键词开关 =================

  /// 获取移动端正文关键词预览开关是否开启
  bool isKeywordHighlightEnabled() {
    return _data.keywordHighlightEnabled;
  }

  /// 保存移动端正文关键词预览开关状态
  Future<bool> saveKeywordHighlightEnabled(bool enabled) async {
    _data = _data.copyWith(keywordHighlightEnabled: enabled);
    return await save(_data);
  }

  // ================= 正文敏感词标红开关 =================

  /// 获取正文敏感词标红开关是否开启
  bool isSensitiveWordHighlightEnabled() {
    return _data.sensitiveWordHighlightEnabled;
  }

  /// 保存正文敏感词标红开关状态
  Future<bool> saveSensitiveWordHighlightEnabled(bool enabled) async {
    _data = _data.copyWith(sensitiveWordHighlightEnabled: enabled);
    return await save(_data);
  }

  // ================= 一次性引导 =================

  /// 判断引导是否已展示过
  bool isGuideShown(String id) {
    return _data.shownGuideIds.contains(id);
  }

  /// 记录引导已展示
  Future<bool> markGuideShown(String id) async {
    if (isGuideShown(id)) return true;
    _data = _data.copyWith(shownGuideIds: [..._data.shownGuideIds, id]);
    return await save(_data);
  }

  // ================= 通用方法 =================

  /// 移除指定书籍的所有缓存
  Future<bool> removeBook(String bookUuid) async {
    final newBooks = Map<String, BookGroupExpandCache>.from(_data.books);
    newBooks.remove(bookUuid);
    _data = _data.copyWith(books: newBooks);
    return await save(_data);
  }

  /// 清空所有缓存
  Future<bool> clearAll() async {
    _data = const MiscCacheData();
    return await save(_data);
  }
}
