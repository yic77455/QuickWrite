part of '../workspace_provider.dart';

/// 编辑器域 Mixin
///
/// 管理标签页、查找替换、全文搜索、自动保存、会话追踪、备份恢复等
/// 服务于小说编辑器与大纲编辑器的状态与操作。
///
/// 依赖 [BookDataMixin]：通过 `on WorkspaceStateBase, BookDataMixin` 约束，
/// 直接访问 currentBook / chapters / settingItems / saveChapterContent 等，
/// 并实现 [WorkspaceStateBase] 中声明的 [closeTab] 与
/// [saveChapterCursorPositionIfAny] 协调方法，供 [BookDataMixin] 反向调用。
mixin EditorMixin on WorkspaceStateBase, BookDataMixin {
  // ================= 查找替换状态 =================

  /// 查找替换栏是否可见
  bool _isFindReplaceVisible = false;

  /// 查找文本
  String _findText = '';

  /// 替换文本
  String _replaceText = '';

  /// 大小写敏感
  bool _findCaseSensitive = false;

  /// 是否显示替换区域
  bool _showReplace = false;

  /// 查找输入框聚焦请求计数，递增时通知浮窗聚焦
  int _findReplaceFocusRequest = 0;

  /// 匹配结果列表（存储每个匹配的起始和结束偏移量）
  final List<TextSelection> _findMatches = [];

  /// 当前匹配索引（在 _findMatches 中的位置，-1 表示无选中匹配）
  int _currentMatchIndex = -1;

  /// 查找起点（相对于文档全文的偏移量）
  ///
  /// 打开查找替换栏时记录编辑器光标位置，输入查找词后优先从该位置
  /// 向后定位首个匹配项，而不是每次都被拉回文件开头。
  int? _findAnchorOffset;

  /// 编辑触发的查找结果刷新防抖定时器
  Timer? _findRefreshTimer;

  // ================= 全文搜索状态 =================

  /// 全文搜索关键词
  String _globalSearchQuery = '';

  /// 全文搜索是否大小写敏感
  bool _globalSearchCaseSensitive = false;

  /// 全文搜索是否同时搜索大纲文件
  bool _globalSearchIncludeOutlines = false;

  /// 全文搜索结果列表
  List<GlobalSearchResult> _globalSearchResults = [];

  /// 全文搜索是否正在进行
  bool _isGlobalSearching = false;

  /// 等待内容加载完成的标签页（标签页ID -> 完成信号）
  ///
  /// 跳转到尚未加载内容的新标签页时，需等编辑器异步读取完章节内容后，
  /// 才能依据全文搜索记录的偏移量定位匹配位置，此表用于在加载完成时唤醒等待方。
  final Map<String, Completer<void>> _contentLoadWaiters = {};

  // ================= 多标签页状态 =================

  /// 当前选中的标签页索引
  int _currentTabIndex = -1;

  // ================= 自动保存状态 =================

  /// 自动保存防抖定时器
  Timer? _autoSaveTimer;

  // ================= 码字会话追踪器 =================

  /// 当前会话的码字统计追踪器，工作台初始化时创建
  WritingSessionTracker? _sessionTracker;

  /// 获取码字会话追踪器
  WritingSessionTracker? get sessionTracker => _sessionTracker;

  // ================= 字数统计通知 =================

  /// 字数/统计更新通知器
  ///
  /// 独立于 WorkspaceProvider 的全局 notifyListeners，编辑器内容变化时
  /// 仅通知底部状态栏等依赖字数的局部 UI 刷新，避免打字时高频触发
  /// 整棵工作台组件树重建。
  final ValueNotifier<int> wordCountNotifier = ValueNotifier<int>(0);

  /// 撤销/恢复可用状态通知器
  ///
  /// 与 [wordCountNotifier] 同理，独立于全局 notifyListeners，
  /// 仅通知顶部操作栏刷新撤销与恢复按钮的禁用态。
  final ValueNotifier<int> editHistoryNotifier = ValueNotifier<int>(0);

  /// 大纲视图模式变化通知器
  ///
  /// 仅通知顶部工具栏在「段落整理」与「平衡布局」之间切换，避免全局重建。
  final ValueNotifier<int> outlineViewModeNotifier = ValueNotifier<int>(0);

  // ================= 笔记多窗口冲突状态 =================

  /// 笔记标签页最近一次加载/保存时的正文基线
  final Map<String, String> _noteMainBaselines = {};

  /// 笔记标签页最近一次加载/保存时的伴生数据规范化基线
  final Map<String, String> _noteCompanionBaselines = {};

  /// 笔记标签页最近一次加载/保存时的标题基线
  final Map<String, String> _noteTitleBaselines = {};

  /// 存在未解决冲突的笔记标签页 ID 集合
  final Set<String> _noteConflictTabIds = {};

  /// 笔记冲突说明（标签页 ID -> 提示文案）
  final Map<String, String> _noteConflictMessages = {};

  /// 指定笔记标签页是否存在未解决的修改冲突
  bool hasNoteConflict(String tabId) => _noteConflictTabIds.contains(tabId);

  /// 获取笔记冲突说明
  String? noteConflictMessageOf(String tabId) => _noteConflictMessages[tabId];

  /// 记录笔记标签页加载完成时的文件基线
  void setNoteFileBaseline(
    String tabId, {
    required String main,
    required String companion,
    String? title,
  }) {
    _noteMainBaselines[tabId] = main;
    _noteCompanionBaselines[tabId] = companion;
    if (title != null) _noteTitleBaselines[tabId] = title;
    _noteConflictTabIds.remove(tabId);
    _noteConflictMessages.remove(tabId);
  }

  /// 清理标签页对应的笔记基线/冲突状态
  void _clearNoteTabState(String tabId) {
    _noteMainBaselines.remove(tabId);
    _noteCompanionBaselines.remove(tabId);
    _noteTitleBaselines.remove(tabId);
    _noteConflictTabIds.remove(tabId);
    _noteConflictMessages.remove(tabId);
  }

  /// 检测笔记文件是否已被其他窗口修改
  Future<String?> _detectNoteConflict(EditorTab tab) async {
    if (!tab.isNote) return null;
    final String? path = getTabFilePath(tab);
    if (path == null) return '该笔记已被其他窗口删除或移动';
    final String? baselineMain = _noteMainBaselines[tab.id];
    if (baselineMain == null) return null;

    final File file = File(path);
    String diskMain;
    try {
      if (!await file.exists()) return '该笔记文件已被其他窗口移动或删除';
      diskMain = await file.readAsString();
    } catch (e) {
      return '无法读取笔记文件：$e';
    }
    if (diskMain != baselineMain) return '该笔记内容已在其他窗口被修改';

    final item = _noteItems.where((i) => i.uuid == tab.id).firstOrNull;
    if (item != null && !item.isGraph) {
      final String baselineCompanion = _noteCompanionBaselines[tab.id] ?? '';
      final String diskCompanion = await OutlineCompanionStore.instance.readCanonical(path);
      if (diskCompanion != baselineCompanion) {
        return '该笔记的备注、关联或导图设置已在其他窗口被修改';
      }
    }
    return null;
  }

  /// 标记笔记标签页存在未解决的修改冲突
  void _markNoteConflict(EditorTab tab, String message) {
    final bool changed =
        !_noteConflictTabIds.contains(tab.id) || _noteConflictMessages[tab.id] != message;
    _noteConflictTabIds.add(tab.id);
    _noteConflictMessages[tab.id] = message;
    if (changed) notifyListeners();
  }

  /// 冲突处理：保留本窗口版本并覆盖保存
  Future<void> resolveNoteConflictOverwrite(String tabId) async {
    final tab = _openedTabs.where((t) => t.id == tabId).firstOrNull;
    if (tab == null) {
      _clearNoteTabState(tabId);
      return;
    }
    // 其他窗口可能移动/改名了笔记，先刷新目录获取最新路径
    await reloadNotesData();
    if (!_noteItems.any((i) => i.uuid == tabId)) {
      // 笔记已被删除，无法覆盖保存，关闭标签页放弃本地修改
      closeTab(tabId);
      return;
    }
    tab.isModified = true;
    final bool success = tab.type == EditorTabType.settingGraph
        ? await _saveGraphTab(tab, ignoreConflict: true)
        : await _saveOutlineTab(tab, ignoreConflict: true);
    if (success) {
      _noteConflictTabIds.remove(tabId);
      _noteConflictMessages.remove(tabId);
    }
    notifyListeners();
  }

  /// 冲突处理：放弃本地修改并加载其他窗口的版本
  Future<void> resolveNoteConflictReload(String tabId) async {
    final tab = _openedTabs.where((t) => t.id == tabId).firstOrNull;
    if (tab == null) {
      _clearNoteTabState(tabId);
      return;
    }
    await reloadNotesData();
    final item = _noteItems.where((i) => i.uuid == tabId).firstOrNull;
    if (item == null) {
      closeTab(tabId);
      return;
    }
    final String path = getSettingItemFilePath(item);
    String content = '';
    try {
      final File file = File(path);
      if (await file.exists()) content = await file.readAsString();
    } catch (e) {
      debugPrint('读取笔记文件失败: $e');
    }
    if (tab.type == EditorTabType.settingGraph) {
      final state = tab.editorKey.currentState;
      if (state is SettingGraphEditorState) {
        await state.reloadFromDisk();
      }
      _noteMainBaselines[tabId] = content;
      _noteCompanionBaselines[tabId] = '';
    } else if (tab.type == EditorTabType.settings) {
      final state = tab.editorKey.currentState;
      if (state is OutlineEditorState) {
        state.parseFromText(content);
        await state.reloadCompanionData();
      }
      _noteMainBaselines[tabId] = content;
      _noteCompanionBaselines[tabId] = await OutlineCompanionStore.instance.readCanonical(path);
    }
    tab.title = item.title;
    _noteTitleBaselines[tabId] = item.title;
    tab.isModified = false;
    _noteConflictTabIds.remove(tabId);
    _noteConflictMessages.remove(tabId);
    notifyListeners();
  }

  // ================= Getters =================

  bool get isFindReplaceVisible => _isFindReplaceVisible;
  String get findText => _findText;
  String get replaceText => _replaceText;
  bool get findCaseSensitive => _findCaseSensitive;
  bool get showReplace => _showReplace;
  int get findReplaceFocusRequest => _findReplaceFocusRequest;
  List<TextSelection> get findMatches => List.unmodifiable(_findMatches);
  int get currentMatchIndex => _currentMatchIndex;
  String get globalSearchQuery => _globalSearchQuery;
  bool get globalSearchCaseSensitive => _globalSearchCaseSensitive;
  bool get globalSearchIncludeOutlines => _globalSearchIncludeOutlines;
  List<GlobalSearchResult> get globalSearchResults =>
      List.unmodifiable(_globalSearchResults);
  bool get isGlobalSearching => _isGlobalSearching;

  /// 查找替换栏显示时，编辑器需要预留的顶边距高度
  double get findReplaceBarPadding {
    if (!_isFindReplaceVisible) return 0.0;
    // 替换区域展开时高度更大（两行），收起时仅查找行（单行）
    return _showReplace ? 88.0 : 48.0;
  }

  /// 当前匹配的序号（从1开始，0表示尚未定位，显示为?）
  int get currentMatchDisplayIndex =>
      _findMatches.isEmpty || _currentMatchIndex < 0
      ? 0
      : _currentMatchIndex + 1;

  /// 总匹配数
  int get totalMatchCount => _findMatches.length;

  List<EditorTab> get openedTabs => List.unmodifiable(_openedTabs);
  int get currentTabIndex => _currentTabIndex;

  /// 获取当前选中的标签页
  EditorTab? get currentTab {
    if (_currentTabIndex >= 0 && _currentTabIndex < _openedTabs.length) {
      return _openedTabs[_currentTabIndex];
    }
    return null;
  }

  /// 是否有打开的标签页
  bool get hasOpenedTabs => _openedTabs.isNotEmpty;

  // ================= 查找替换方法 =================

  /// 获取当前标签页对应的查找替换目标
  ///
  /// 设定图谱标签页返回图谱编辑器持有的目标（支持文本卡片与注释内容的替换）；
  /// 大纲编辑器标签页返回 [OutlineEditorState]（直接实现 [FindReplaceTarget]）；
  /// 小说编辑器标签页返回 [CodeLineFindReplaceTarget]（包装行编辑控制器）。
  FindReplaceTarget? get _currentFindReplaceTarget {
    final tab = currentTab;
    if (tab == null) return null;

    // 设定图谱标签页：使用图谱编辑器持有的查找目标
    if (tab.type == EditorTabType.settingGraph) {
      final state = tab.editorKey.currentState;
      if (state is SettingGraphEditorState) return state.findReplaceTarget;
      return null;
    }

    // 大纲编辑器标签页：直接使用编辑器状态作为查找替换目标
    if (tab.usesOutlineEditor) {
      final state = tab.editorKey.currentState;
      if (state is OutlineEditorState) return state;
      return null;
    }

    // 小说编辑器标签页：用适配器包装文本控制器
    if (tab.textController == null) return null;
    return CodeLineFindReplaceTarget(
      controller: tab.textController!,
      onScrollToSelection: () {
        final editorState = tab.editorKey.currentState;
        if (editorState is NovelEditorState) editorState.scrollToCursor();
      },
      onRequestFocus: () {
        final editorState = tab.editorKey.currentState;
        if (editorState is NovelEditorState) editorState.requestEditorFocus();
      },
    );
  }

  /// 对小说编辑器标签页应用修改标记和字数统计更新
  ///
  /// 大纲编辑器标签页的修改标记和字数统计由 [OutlineEditorState.notifyContentChanged] 通过回调链处理，
  /// 此方法仅对拥有 textController 的标签页（小说编辑器）生效。
  void _applyTabModificationAndWordCount() {
    final tab = currentTab;
    if (tab == null || tab.textController == null) return;
    if (!tab.isModified) {
      tab.isModified = true;
      notifyTabModified(tab.id);
    }
    tab.updateWordCount();
    notifyWordCountUpdated();
  }

  /// 记录当前编辑器的光标位置作为查找起点
  ///
  /// 无可用选区时清空起点，后续匹配将回退到从文档开头查找。
  void _captureFindAnchor() {
    final selection = _currentFindReplaceTarget?.selection;
    _findAnchorOffset = selection != null && selection.isValid
        ? selection.extentOffset
        : null;
  }

  /// 打开查找替换栏
  /// [initialText] 初始查找文本（可选，如选中文字后打开）
  /// [showReplace] 是否展开替换区域（Ctrl+H 时为 true）
  void openFindReplace({String? initialText, bool showReplace = false}) {
    // 没有打开的标签页时，不打开查找面板
    if (!hasOpenedTabs) return;

    // 浮窗已可见时再次触发快捷键：聚焦查找输入框，不重复搜索也不改动视口
    if (_isFindReplaceVisible) {
      if (showReplace) _showReplace = true;
      _findReplaceFocusRequest++;
      notifyListeners();
      return;
    }

    _isFindReplaceVisible = true;
    _showReplace = showReplace;
    _findReplaceFocusRequest++;

    final target = _currentFindReplaceTarget;

    // 记录打开面板时的光标位置，作为优先匹配的起点
    _captureFindAnchor();

    // 如果没有显式传入初始文本，尝试从编辑器选中区域获取
    String? searchText = initialText;
    if (target != null && (searchText == null || searchText.isEmpty)) {
      final sel = target.selection;
      if (sel.isValid && !sel.isCollapsed) {
        // 仅处理单行选中（不包含换行符）
        final selectedText = target.text.substring(sel.start, sel.end);
        if (!selectedText.contains('\n')) {
          searchText = selectedText;
        }
      }
    }

    if (searchText != null && searchText.isNotEmpty) {
      _findText = searchText;
      _performFind();
      // 如果是从编辑器选中区域获取的文本，定位到对应的匹配项索引
      if (initialText == null && _findMatches.isNotEmpty && target != null) {
        final sel = target.selection;
        if (sel.isValid && !sel.isCollapsed) {
          for (int i = 0; i < _findMatches.length; i++) {
            if (_findMatches[i].start == sel.start &&
                _findMatches[i].end == sel.end) {
              _currentMatchIndex = i;
              break;
            }
          }
        }
      }
    } else if (_findText.isNotEmpty) {
      _performFind();
    }

    // 已有查找词但尚未定位到匹配项时，从查找起点向后选中最近的匹配
    if (_currentMatchIndex < 0 && _findMatches.isNotEmpty) {
      _currentMatchIndex = _findFirstMatchIndexFromAnchor();
      _selectCurrentMatch();
    }

    notifyListeners();
  }

  /// 关闭查找替换栏
  ///
  /// [restoreFocus] 为 false 时不把焦点还给编辑器，避免移动端重新唤起软键盘
  void closeFindReplace({bool restoreFocus = true}) {
    _isFindReplaceVisible = false;
    _findRefreshTimer?.cancel();
    _clearFindMatches();
    _findAnchorOffset = null;
    _collapseFindSelection();
    // 关闭后将焦点归还给编辑器
    if (restoreFocus) requestEditorFocus();
    notifyListeners();
  }

  /// 关闭后把查找命中的选区收拢，避免下次打开时又被当成选中文字搜索
  void _collapseFindSelection() {
    final target = _currentFindReplaceTarget;
    final selection = target?.selection;
    if (target == null || selection == null || !selection.isValid) return;
    if (selection.isCollapsed) return;
    target.selection = TextSelection.collapsed(offset: selection.start);
  }

  /// 刷新当前标签页的查找结果
  ///
  /// [resetIndex] 为 true 时重置索引为 -1（显示 ?），
  /// 用于标签页切换/打开等场景；false 时保留并校准索引，
  /// 用于文本内容变化（输入、粘贴、撤销等）
  void refreshFindIfVisible({bool resetIndex = false}) {
    if (!_isFindReplaceVisible || _findText.isEmpty) {
      _findRefreshTimer?.cancel();
      return;
    }
    if (resetIndex) {
      // 标签页切换或内容重新加载后，以当前光标位置重新确定查找起点
      _captureFindAnchor();
      _performFind();
      notifyListeners();
      return;
    }
    // 输入与画布拖动会高频触发，合并为停止后的一次重建，
    // 避免每帧全量搜索文本导致画布掉帧
    _findRefreshTimer?.cancel();
    _findRefreshTimer = Timer(const Duration(milliseconds: 200), () {
      if (_isDisposed || !_isFindReplaceVisible || _findText.isEmpty) return;
      _rebuildMatches();
      notifyListeners();
    });
  }

  /// 切换查找替换栏显示/隐藏
  void toggleFindReplace() {
    if (_isFindReplaceVisible) {
      closeFindReplace();
    } else {
      openFindReplace();
    }
  }

  /// 更新查找文本并执行搜索
  void updateFindText(String text) {
    // 从空文本开始输入时，以当前光标位置作为查找起点
    if (_findText.isEmpty && text.isNotEmpty) {
      _captureFindAnchor();
    }

    _findText = text;
    _performFind();
    // 优先从查找起点向后选中最近的匹配项，避免每次都回到文件开头
    if (_findMatches.isNotEmpty) {
      _currentMatchIndex = _findFirstMatchIndexFromAnchor();
      _selectCurrentMatch();
    }
    notifyListeners();
  }

  /// 更新替换文本
  void updateReplaceText(String text) {
    _replaceText = text;
  }

  /// 设置大小写敏感
  void setFindCaseSensitive(bool value) {
    _findCaseSensitive = value;
    _performFind();
    notifyListeners();
  }

  /// 设置替换区域显示状态
  void setShowReplace(bool value) {
    _showReplace = value;
    notifyListeners();
  }

  /// 根据查找起点，找到应优先选中的匹配项索引
  ///
  /// 返回包含查找起点或位于其后的第一个匹配的索引；
  /// 查找起点在所有匹配之后时循环回第一个。
  int _findFirstMatchIndexFromAnchor() {
    final anchor = _findAnchorOffset;
    if (anchor == null) return 0;

    for (int i = 0; i < _findMatches.length; i++) {
      if (_findMatches[i].end > anchor) {
        return i;
      }
    }
    // 查找起点在所有匹配之后，循环回第一个
    return 0;
  }

  /// 根据当前光标位置，找到最近的匹配项索引
  ///
  /// 返回光标位置之后第一个匹配的索引；如果光标在所有匹配之后，则循环回第一个
  int _findNextMatchIndexFromCursor() {
    final target = _currentFindReplaceTarget;
    if (target == null) return 0;

    final cursorEnd = target.selection.extentOffset;

    for (int i = 0; i < _findMatches.length; i++) {
      if (_findMatches[i].baseOffset >= cursorEnd) {
        return i;
      }
    }
    // 光标在所有匹配之后，循环回第一个
    return 0;
  }

  /// 根据当前光标位置，找到之前最近的匹配项索引
  ///
  /// 返回光标位置之前最后一个匹配的索引；如果光标在所有匹配之前，则循环回最后一个
  int _findPreviousMatchIndexFromCursor() {
    final target = _currentFindReplaceTarget;
    if (target == null) return _findMatches.length - 1;

    final cursorStart = target.selection.baseOffset;

    for (int i = _findMatches.length - 1; i >= 0; i--) {
      if (_findMatches[i].extentOffset <= cursorStart) {
        return i;
      }
    }
    // 光标在所有匹配之前，循环回最后一个
    return _findMatches.length - 1;
  }

  /// 查找下一个匹配
  void findNext() {
    // 内容刚载入或发生变化时匹配可能为空，先按当前文本重算一次
    if (_findMatches.isEmpty) _performFind();
    if (_findMatches.isEmpty) return;
    _currentMatchIndex = _findNextMatchIndexFromCursor();
    _selectCurrentMatch();
    notifyListeners();
  }

  /// 查找上一个匹配
  void findPrevious() {
    if (_findMatches.isEmpty) _performFind();
    if (_findMatches.isEmpty) return;
    _currentMatchIndex = _findPreviousMatchIndexFromCursor();
    _selectCurrentMatch();
    notifyListeners();
  }

  /// 替换当前匹配项
  ///
  /// 判断当前光标是否正好选中了某个查找匹配项
  /// - 是（selection 非空且与某个 match 完全一致）：直接替换该 match，然后定位到下一个
  /// - 否（selection 为空 / collapsed / 选中的不是查找项）：仅执行"查找下一个"来定位，不替换
  void replaceCurrentMatch() {
    final target = _currentFindReplaceTarget;
    if (target == null) return;

    final sel = target.selection;

    // 判断当前 selection 是否恰好选中了某个查找匹配项
    int? matchedIndex;
    for (int i = 0; i < _findMatches.length; i++) {
      if (sel.baseOffset == _findMatches[i].start &&
          sel.extentOffset == _findMatches[i].end) {
        matchedIndex = i;
        break;
      }
    }

    // 未选中任何查找匹配项，先执行"查找下一个"来定位，不替换
    if (matchedIndex == null) {
      findNext();
      return;
    }

    // 已选中某个匹配项，直接替换它
    _currentMatchIndex = matchedIndex;
    final match = _findMatches[matchedIndex];
    final text = target.text;

    if (match.start < 0 || match.end > text.length) return;

    // 只允许查找的内容（标题、引入内容）跳过替换，定位到下一个
    if (!target.canReplaceRange(match.start, match.end)) {
      findNext();
      return;
    }

    target.replaceRange(match.start, match.end, _replaceText);

    // 将光标定位到替换文本之后，确保后续 _findNextMatchIndexFromCursor 从正确位置开始查找
    final cursorAfterReplace = match.start + _replaceText.length;
    target.selection = TextSelection.collapsed(offset: cursorAfterReplace);

    // 通知内容变化（大纲编辑器由此触发自动保存和字数统计）
    target.notifyContentChanged();
    // 小说编辑器标签页的修改标记和字数统计由 Provider 处理
    _applyTabModificationAndWordCount();

    // 重新搜索（文本已变化）
    _performFind();

    // 定位到下一个匹配项
    if (_findMatches.isNotEmpty) {
      _currentMatchIndex = _findNextMatchIndexFromCursor();
      _selectCurrentMatch();
    }

    notifyListeners();
  }

  /// 替换所有匹配项
  void replaceAllMatches() {
    final target = _currentFindReplaceTarget;
    if (target == null) return;
    if (_findMatches.isEmpty || _findText.isEmpty) return;

    target.replaceAll(_findMatches, _replaceText);

    // 通知内容变化（大纲编辑器由此触发自动保存和字数统计）
    target.notifyContentChanged();
    // 小说编辑器标签页的修改标记和字数统计由 Provider 处理
    _applyTabModificationAndWordCount();

    // 重新搜索
    _performFind();
    notifyListeners();
  }

  /// 仅重建匹配列表，不重置 _currentMatchIndex
  ///
  /// 用于文本内容变化（输入、粘贴、撤销等）后刷新匹配结果，
  /// 保持用户当前的导航位置不变；仅在索引超出范围时做边界修正
  void _rebuildMatches() {
    if (_findText.isEmpty) {
      _findMatches.clear();
      _currentMatchIndex = -1;
      return;
    }

    final target = _currentFindReplaceTarget;
    if (target == null) {
      _findMatches.clear();
      _currentMatchIndex = -1;
      return;
    }

    final text = target.text;

    // 保存旧索引和旧匹配项位置（用于校准）
    final oldIndex = _currentMatchIndex;
    int? oldMatchStart;

    if (oldIndex >= 0 && oldIndex < _findMatches.length) {
      oldMatchStart = _findMatches[oldIndex].baseOffset;
    }

    _findMatches.clear();

    if (text.isEmpty) {
      _currentMatchIndex = -1;
      return;
    }

    try {
      final searchText = _findCaseSensitive
          ? _findText
          : _findText.toLowerCase();
      final searchTextLength = _findText.length;
      final sourceText = _findCaseSensitive ? text : text.toLowerCase();

      int startIndex = 0;
      while (startIndex < sourceText.length) {
        final index = sourceText.indexOf(searchText, startIndex);
        if (index == -1) break;
        _findMatches.add(
          TextSelection(
            baseOffset: index,
            extentOffset: index + searchTextLength,
          ),
        );
        startIndex = index + searchTextLength;
      }
    } catch (e) {
      _findMatches.clear();
      _currentMatchIndex = -1;
      return;
    }

    // 校准索引：尝试在新的匹配列表中找到与旧索引最接近的匹配项
    if (_findMatches.isEmpty) {
      _currentMatchIndex = -1;
    } else if (oldMatchStart != null && oldIndex >= 0) {
      // 优先找到起始位置最接近旧位置的匹配项
      int bestIndex = 0;
      int bestDiff = (_findMatches[0].baseOffset - oldMatchStart).abs();
      for (int i = 1; i < _findMatches.length; i++) {
        final diff = (_findMatches[i].baseOffset - oldMatchStart).abs();
        if (diff < bestDiff) {
          bestDiff = diff;
          bestIndex = i;
        }
      }
      _currentMatchIndex = bestIndex;
    } else if (_currentMatchIndex >= _findMatches.length) {
      _currentMatchIndex = _findMatches.length - 1;
    } else if (_currentMatchIndex < 0) {
      _currentMatchIndex = 0;
    }
  }

  /// 执行查找并重置索引
  ///
  /// 用于用户主动触发查找（输入关键词、切换标签页等），
  /// 会将 _currentMatchIndex 重置为 -1
  void _performFind() {
    // 已立即重算，作废尚未执行的防抖刷新
    _findRefreshTimer?.cancel();
    _findMatches.clear();
    _currentMatchIndex = -1;

    if (_findText.isEmpty) return;

    final target = _currentFindReplaceTarget;
    if (target == null) return;

    final text = target.text;
    if (text.isEmpty) return;

    try {
      // 普通文本匹配
      final searchText = _findCaseSensitive
          ? _findText
          : _findText.toLowerCase();
      final searchTextLength = _findText.length;
      final sourceText = _findCaseSensitive ? text : text.toLowerCase();

      int startIndex = 0;
      while (startIndex < sourceText.length) {
        final index = sourceText.indexOf(searchText, startIndex);
        if (index == -1) break;
        _findMatches.add(
          TextSelection(
            baseOffset: index,
            extentOffset: index + searchTextLength,
          ),
        );
        startIndex = index + searchTextLength;
      }
    } catch (e) {
      // 匹配失败时，清空匹配结果
      _findMatches.clear();
    }
  }

  /// 清空匹配结果
  void _clearFindMatches() {
    _findMatches.clear();
    _currentMatchIndex = -1;
  }

  /// 选中当前匹配项
  void _selectCurrentMatch() {
    final target = _currentFindReplaceTarget;
    if (target == null) return;
    if (_currentMatchIndex < 0 || _currentMatchIndex >= _findMatches.length) {
      return;
    }

    final match = _findMatches[_currentMatchIndex];
    target.selection = match;

    // 通知编辑器滚动到选区位置
    target.scrollToSelection();
  }

  /// 请求当前标签页的编辑器获取焦点
  ///
  /// 无打开标签页或编辑器尚未挂载时不作处理。
  void requestEditorFocus() {
    final target = _currentFindReplaceTarget;
    if (target == null) return;
    target.requestFocus();
  }

  // ================= 全文搜索方法 =================

  /// 更新全文搜索关键词并执行搜索
  Future<void> updateGlobalSearchQuery(String query) async {
    _globalSearchQuery = query;
    if (query.isEmpty) {
      _globalSearchResults = [];
      notifyListeners();
      return;
    }
    await _performGlobalSearch();
  }

  /// 取当前编辑器选中的单行文本填入全文搜索并搜索
  ///
  /// 与查找替换一致：仅处理非空且不含换行的选区，无有效选区时保留原关键词。
  Future<void> prefillGlobalSearchFromSelection() async {
    final target = _currentFindReplaceTarget;
    if (target == null) return;
    final sel = target.selection;
    if (!sel.isValid || sel.isCollapsed) return;
    final selectedText = target.text.substring(sel.start, sel.end);
    if (selectedText.isEmpty || selectedText.contains('\n')) return;
    await updateGlobalSearchQuery(selectedText);
  }

  /// 设置全文搜索大小写敏感
  Future<void> setGlobalSearchCaseSensitive(bool value) async {
    _globalSearchCaseSensitive = value;
    if (_globalSearchQuery.isNotEmpty) {
      await _performGlobalSearch();
    }
  }

  /// 设置全文搜索是否同时搜索大纲文件（笔记工作台下始终搜索笔记，忽略该开关）
  Future<void> setGlobalSearchIncludeOutlines(bool value) async {
    if (_isNotesWorkspace) {
      notifyListeners();
      return;
    }
    _globalSearchIncludeOutlines = value;
    if (_globalSearchQuery.isNotEmpty) {
      await _performGlobalSearch();
    } else {
      // 无关键词时仅切换搜索范围，直接通知 UI 刷新复选框状态
      notifyListeners();
    }
  }

  /// 执行全文搜索
  /// 遍历当前书籍的所有章节文件，以及可选的大纲文件，搜索关键词
  /// 勾选包含大纲时，大纲文件的搜索结果排在正文之前
  ///
  /// 支持使用 "&&" 连接多个关键词进行交集搜索：
  /// 文件级筛选要求同时包含所有关键词，行级匹配则展示任意关键词的命中位置，
  /// 便于用户在通过交集筛选的文件内查看每个关键词的具体出现位置。
  Future<void> _performGlobalSearch() async {
    if (_globalSearchQuery.isEmpty || _currentBook == null) return;

    // 解析多关键词，若解析后为空（如仅输入了分隔符）则清空结果
    final keywords = SearchQueryParser.parse(_globalSearchQuery);
    if (keywords.isEmpty) {
      _globalSearchResults = [];
      _isGlobalSearching = false;
      notifyListeners();
      return;
    }

    _isGlobalSearching = true;
    notifyListeners();

    final results = <GlobalSearchResult>[];

    if (_isNotesWorkspace) {
      // 笔记工作台：始终搜索全部笔记（大纲与图谱）
      await _searchOutlineItems(
        items: _noteItems,
        isNote: true,
        keywords: keywords,
        results: results,
      );
    } else {
      // 搜索大纲文件（设定项），结果显示在正文之前
      if (_globalSearchIncludeOutlines) {
        await _searchOutlineItems(
          items: _settingItems,
          isNote: false,
          keywords: keywords,
          results: results,
        );
      }

      // 搜索正文文件（章节）
      for (final chapter in _chapters) {
        try {
          final content = await readChapterContent(chapter);
          final result = _matchGlobalSearchContent(
            content: content,
            keywords: keywords,
            targetUuid: chapter.uuid,
            title: chapter.title,
            groupName: getVolumeName(chapter.volumeUuid),
            isOutline: false,
          );
          if (result != null) results.add(result);
        } catch (e) {
          debugPrint('全文搜索读取章节失败: ${chapter.title}, $e');
        }
      }
    }

    _globalSearchResults = results;
    _isGlobalSearching = false;
    notifyListeners();
  }

  /// 搜索大纲/笔记文件（含大纲正文、备注表格与设定图谱）
  Future<void> _searchOutlineItems({
    required List<SettingItemModel> items,
    required bool isNote,
    required List<String> keywords,
    required List<GlobalSearchResult> results,
  }) async {
    for (final item in items) {
      try {
        // 设定图谱/笔记图谱只搜索标题、文本卡片与注释内容，引入内容不计入
        if (item.isGraph) {
          final result = await _matchSettingGraphItem(item, keywords, isNote: isNote);
          if (result != null) results.add(result);
          continue;
        }

        final content = await readSettingItemContent(item);
        // 大纲文件为 Markdown 序列化文本，转为节点纯文本行后再匹配，
        // 使行内容与偏移量与大纲编辑器中的文本保持一致，便于跳转定位
        final lines = OutlineMarkdownCodec.parseContentLines(content);
        final lineMeta = List<_SearchLineMeta>.filled(
          lines.length,
          const _SearchLineMeta(),
          growable: true,
        );
        try {
          await _appendOutlineAttachmentLines(item, lines, lineMeta);
        } catch (e) {
          debugPrint('全文搜索读取设定附加内容失败: ${item.title}, $e');
        }
        final result = _matchGlobalSearchContent(
          content: lines.join('\n'),
          keywords: keywords,
          targetUuid: item.uuid,
          title: item.title,
          groupName: getSettingGroupFullName(item.groupUuid, isNote: isNote),
          isOutline: true,
          lineMeta: lineMeta,
        );
        if (result != null) results.add(result);
      } catch (e) {
        debugPrint('全文搜索读取大纲文件失败: ${item.title}, $e');
      }
    }
  }

  /// 把伴生文件中的备注与表格文本追加到搜索行，并记录所属节点键
  Future<void> _appendOutlineAttachmentLines(
    SettingItemModel item,
    List<String> lines,
    List<_SearchLineMeta> meta,
  ) async {
    final notes = await OutlineCompanionStore.instance.readNotes(
      getSettingItemFilePath(item),
    );
    for (final entry in notes.entries) {
      for (final rawLine in entry.value.note.split('\n')) {
        final line = rawLine.replaceAll('\r', '').trim();
        if (line.isEmpty) continue;
        lines.add(line);
        meta.add(_SearchLineMeta(nodeKey: entry.key, label: '备注'));
      }
      final table = entry.value.table;
      if (table == null) continue;
      for (final row in table.rows) {
        final cells = row
            .map(
              (cell) =>
                  cell.text.replaceAll('\r', ' ').replaceAll('\n', ' ').trim(),
            )
            .where((text) => text.isNotEmpty);
        final line = cells.join('  ');
        if (line.isEmpty) continue;
        lines.add(line);
        meta.add(_SearchLineMeta(nodeKey: entry.key, label: '表格'));
      }
    }
  }

  /// 在设定图谱中匹配关键词
  ///
  /// 只搜索卡片标题、文本卡片内容与注释内容，引入内容属于外部引用不计入；
  /// 命中行携带节点 ID，跳转时据此定位卡片。
  Future<GlobalSearchResult?> _matchSettingGraphItem(
    SettingItemModel item,
    List<String> keywords, {
    bool isNote = false,
  }) async {
    final String filePath = getSettingItemFilePath(item);
    if (filePath.isEmpty) return null;

    final SettingGraphSearchContent content;
    try {
      final document = await SettingGraphStore.instance.read(filePath);
      content = buildSettingGraphSearchContent(
        graph: document.graph,
        includeImportedContent: false,
      );
    } catch (e) {
      debugPrint('全文搜索读取设定图谱失败: ${item.title}, $e');
      return null;
    }
    if (content.segments.isEmpty) return null;

    if (!SearchQueryParser.containsAll(
      content.text,
      keywords,
      caseSensitive: _globalSearchCaseSensitive,
    )) {
      return null;
    }

    final lines = <String>[];
    final lineMeta = <_SearchLineMeta>[];
    for (final segment in content.segments) {
      for (final rawLine in segment.text.split('\n')) {
        final line = rawLine.replaceAll('\r', '').trim();
        if (line.isNotEmpty) {
          final match = SearchQueryParser.findFirstMatch(
            rawLine,
            keywords,
            caseSensitive: _globalSearchCaseSensitive,
          );
          lines.add(line);
          lineMeta.add(
            _SearchLineMeta(
              nodeKey: segment.nodeId,
              label: segment.field.label,
              keyword: match == null
                  ? null
                  : rawLine.substring(match.start, match.start + match.length),
            ),
          );
        }
      }
    }
    if (lines.isEmpty) return null;

    return _matchGlobalSearchContent(
      content: lines.join('\n'),
      keywords: keywords,
      targetUuid: item.uuid,
      title: item.title,
      groupName: getSettingGroupFullName(item.groupUuid, isNote: isNote),
      isOutline: true,
      lineMeta: lineMeta,
      isGraph: true,
    );
  }

  /// 在单个文件内容中匹配关键词
  ///
  /// 先做文件级交集过滤（必须同时包含所有关键词），再收集行级命中；
  /// 无匹配时返回 null。[content] 的行结构需与目标编辑器中的文本保持一致，
  /// 以便按行偏移量跳转定位；[lineMeta] 标记备注/表格行所属节点。
  GlobalSearchResult? _matchGlobalSearchContent({
    required String content,
    required List<String> keywords,
    required String targetUuid,
    required String title,
    required String groupName,
    required bool isOutline,
    List<_SearchLineMeta>? lineMeta,
    bool isGraph = false,
  }) {
    if (content.isEmpty) return null;

    // 文件级交集过滤：必须同时包含所有关键词
    if (!SearchQueryParser.containsAll(
      content,
      keywords,
      caseSensitive: _globalSearchCaseSensitive,
    )) {
      return null;
    }

    // 收集行级匹配（任意关键词命中即记录该行）
    final matchLines = <GlobalSearchMatchLine>[];
    final lines = content.split('\n');
    int lineStartOffset = 0;

    for (int lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      final matchCountInLine = SearchQueryParser.countMatches(
        line,
        keywords,
        caseSensitive: _globalSearchCaseSensitive,
      );

      if (matchCountInLine > 0) {
        final meta = lineMeta != null && lineIndex < lineMeta.length
            ? lineMeta[lineIndex]
            : null;
        matchLines.add(
          GlobalSearchMatchLine(
            lineNumber: lineIndex + 1,
            lineContent: line,
            matchCount: matchCountInLine,
            startOffset: lineStartOffset,
            attachmentNodeKey: meta?.nodeKey,
            attachmentLabel: meta?.label,
            attachmentKeyword: meta?.keyword,
          ),
        );
      }

      lineStartOffset += line.length + 1;
    }

    if (matchLines.isEmpty) return null;

    return GlobalSearchResult(
      targetUuid: targetUuid,
      title: title,
      groupName: groupName,
      isOutline: isOutline,
      isGraph: isGraph,
      totalMatches: matchLines.fold<int>(0, (sum, m) => sum + m.matchCount),
      matchLines: matchLines,
    );
  }

  /// 点击全文搜索结果，打开对应文件并定位
  Future<void> navigateToGlobalSearchResult(
    GlobalSearchResult result,
    GlobalSearchMatchLine matchLine,
  ) async {
    final existingIndex = _openedTabs.indexWhere(
      (t) => t.id == result.targetUuid,
    );

    if (existingIndex != -1) {
      // 目标文件已打开，直接切换标签页
      _currentTabIndex = existingIndex;
      // 先通知切换以挂载编辑器，再等待会话恢复的标签页载入内容
      notifyListeners();
      await _awaitTabContentLoaded(_openedTabs[existingIndex]);
    } else {
      // 查找搜索结果对应的章节或设定项/笔记；目标已不存在时不跳转
      final EditorTab? tab;
      if (result.isOutline) {
        final bool isNote = _isNotesWorkspace;
        final item = (isNote ? _noteItems : _settingItems)
            .where((i) => i.uuid == result.targetUuid)
            .firstOrNull;
        tab = item == null
            ? null
            : EditorTab(
                id: item.uuid,
                title: item.title,
                type: item.isGraph
                    ? EditorTabType.settingGraph
                    : EditorTabType.settings,
                isNote: isNote,
                isPreview: true,
              );
      } else {
        if (_isNotesWorkspace) return;
        final chapter = _chapters
            .where((c) => c.uuid == result.targetUuid)
            .firstOrNull;
        tab = chapter == null
            ? null
            : EditorTab(
                id: chapter.uuid,
                title: chapter.title,
                type: EditorTabType.chapter,
                isPreview: true,
              );
      }
      if (tab == null) return;

      await _openSearchResultTab(tab);
    }

    _locateSearchMatchInTab(result, matchLine);
    notifyListeners();
  }

  /// 打开搜索结果的标签页，并等待其内容加载完成
  ///
  /// 新标签页的内容由编辑器异步读取，注册完成信号后等待内容就绪，
  /// 以便随后依据搜索记录的偏移量定位；超时兜底，避免标签页被中途切换导致永久等待。
  Future<void> _openSearchResultTab(EditorTab tab) async {
    final completer = Completer<void>();
    _contentLoadWaiters[tab.id] = completer;

    openTab(tab, isPreview: true);

    try {
      await completer.future.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      _contentLoadWaiters.remove(tab.id);
    }
  }

  /// 等待已打开的标签页内容加载完成
  ///
  /// 内容已就绪时立即返回，未就绪时等待载入完成信号，超时兜底
  Future<void> _awaitTabContentLoaded(EditorTab tab) async {
    if (_isTabContentReady(tab)) return;
    final completer = Completer<void>();
    _contentLoadWaiters[tab.id] = completer;
    try {
      await completer.future.timeout(const Duration(seconds: 2));
    } on TimeoutException {
      _contentLoadWaiters.remove(tab.id);
    }
  }

  /// 标签页内容是否已载入结束
  bool _isTabContentReady(EditorTab tab) {
    if (tab.isContentLoading) return false;
    if (tab.type == EditorTabType.settingGraph) {
      final state = tab.editorKey.currentState;
      return state is SettingGraphEditorState && state.isLoadCompleted;
    }
    if (tab.usesOutlineEditor) {
      final state = tab.editorKey.currentState;
      return state is OutlineEditorState && state.isContentLoaded;
    }
    return tab.textController != null;
  }

  /// 在已打开的标签页中定位搜索匹配行
  ///
  /// 章节标签页通过文本控制器设置选区，大纲标签页通过大纲编辑器设置选区，
  /// 两者使用相同的全局偏移量（所有文本行以换行拼接后的位置）。
  void _locateSearchMatchInTab(
    GlobalSearchResult result,
    GlobalSearchMatchLine matchLine,
  ) {
    final tab = _openedTabs.where((t) => t.id == result.targetUuid).firstOrNull;
    if (tab == null) return;

    final nodeKey = matchLine.attachmentNodeKey;
    if (nodeKey != null) {
      _revealAttachmentWhenReady(tab, matchLine, 10);
      return;
    }

    final text = _searchableTextOf(tab);
    if (text == null) return;

    final keywords = SearchQueryParser.parse(_globalSearchQuery);
    final sourceText = _globalSearchCaseSensitive ? text : text.toLowerCase();

    // 在匹配行范围内查找最早出现的关键词位置
    final lineStart = matchLine.startOffset;
    final lineEnd = lineStart + matchLine.lineContent.length;
    final match = SearchQueryParser.findFirstMatch(
      sourceText,
      keywords,
      start: lineStart,
      caseSensitive: _globalSearchCaseSensitive,
    );
    if (match == null || match.start >= lineEnd) return;

    // 按编辑器类型写入选区
    final controller = tab.textController;
    final editorState = tab.editorKey.currentState;
    if (controller != null) {
      controller.selection = CodeLineSelectionUtils.selectionFromFlat(
        controller.text,
        match.start,
        match.start + match.length,
      );
    } else if (editorState is OutlineEditorState) {
      editorState.selection = TextSelection(
        baseOffset: match.start,
        extentOffset: match.start + match.length,
      );
    }

    // 通知编辑器滚动到新选区位置（编辑器尚未挂载时延后至挂载完成）
    _scrollToSelectionWhenReady(tab, 10);
  }

  /// 在编辑器挂载并加载完成后定位命中节点（大纲备注/表格或图谱卡片）
  ///
  /// 图谱命中携带字段与关键词时，同时高亮卡片内的关键词。
  void _revealAttachmentWhenReady(
    EditorTab tab,
    GlobalSearchMatchLine matchLine,
    int maxFrames,
  ) {
    final String? nodeKey = matchLine.attachmentNodeKey;
    if (nodeKey == null) return;
    final editorState = tab.editorKey.currentState;
    if (editorState is OutlineEditorState &&
        editorState.revealNodeByKey(nodeKey)) {
      return;
    }
    if (editorState is SettingGraphEditorState) {
      final String? keyword = matchLine.attachmentKeyword;
      final SettingGraphSearchField? field = SettingGraphSearchField.fromLabel(
        matchLine.attachmentLabel,
      );
      if (keyword != null && field != null) {
        final hit = SettingGraphSearchHit(
          nodeId: nodeKey,
          field: field,
          keyword: keyword,
        );
        if (editorState.revealSearchMatch(
          hit,
          SettingGraphSearchHitSource.globalSearch,
        )) {
          return;
        }
      } else if (editorState.revealNode(nodeKey)) {
        return;
      }
    }
    if (maxFrames <= 0 || !_openedTabs.contains(tab)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealAttachmentWhenReady(tab, matchLine, maxFrames - 1);
    });
  }

  /// 取标签页编辑器可搜索的完整文本
  ///
  /// 章节标签页取文本控制器内容；大纲标签页取所有节点文本按换行拼接的结果。
  /// 编辑器尚未加载完成时返回 null。
  String? _searchableTextOf(EditorTab tab) {
    final controller = tab.textController;
    if (controller != null) return controller.text;

    final editorState = tab.editorKey.currentState;
    if (editorState is OutlineEditorState) return editorState.text;
    return null;
  }

  /// 在编辑器挂载完成后滚动到当前选区
  ///
  /// 新建标签页的内容加载完成时，编辑器组件要到随后的一帧才创建，
  /// 此时其状态尚不可用，直接滚动不会生效；此处逐帧等待挂载完成后再滚动定位。
  /// [maxFrames] 限制最大等待帧数，避免标签页被关闭等情况下无限等待。
  void _scrollToSelectionWhenReady(EditorTab tab, int maxFrames) {
    final editorState = tab.editorKey.currentState;
    if (editorState is NovelEditorState) {
      editorState.scrollToCursor();
      return;
    }
    if (editorState is OutlineEditorState) {
      editorState.scrollToSelection();
      return;
    }
    if (maxFrames <= 0 || !_openedTabs.contains(tab)) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scrollToSelectionWhenReady(tab, maxFrames - 1);
    });
  }

  // ================= 敏感词检测 =================

  /// 扫描全部章节，列出含有敏感词的章节与命中行
  ///
  /// [words] 为当前词库；每个章节读取一次正文，按行收集命中，
  /// 结果顺序与章节顺序一致，便于用户按目录顺序逐章检查。
  Future<List<SensitiveWordScanResult>> scanSensitiveWords(
    List<String> words,
  ) async {
    if (words.isEmpty || _currentBook == null) return const [];

    final results = <SensitiveWordScanResult>[];
    for (final chapter in _chapters) {
      try {
        final String content = await readChapterContent(chapter);
        final result = _matchSensitiveWordContent(content, words, chapter);
        if (result != null) results.add(result);
      } catch (e) {
        debugPrint('敏感词检测读取章节失败: ${chapter.title}, $e');
      }
    }
    return results;
  }

  /// 在单个章节内容中收集敏感词命中行
  ///
  /// 无命中时返回 null；行偏移量与编辑器文本保持一致，供跳转定位使用。
  SensitiveWordScanResult? _matchSensitiveWordContent(
    String content,
    List<String> words,
    ChapterModel chapter,
  ) {
    if (content.isEmpty) return null;

    final matchLines = <GlobalSearchMatchLine>[];
    final lines = content.split('\n');
    int lineStartOffset = 0;

    for (int lineIndex = 0; lineIndex < lines.length; lineIndex++) {
      final line = lines[lineIndex];
      final matchCount = _countSensitiveWordsInLine(line, words);
      if (matchCount > 0) {
        matchLines.add(
          GlobalSearchMatchLine(
            lineNumber: lineIndex + 1,
            lineContent: line,
            matchCount: matchCount,
            startOffset: lineStartOffset,
          ),
        );
      }
      lineStartOffset += line.length + 1;
    }

    if (matchLines.isEmpty) return null;

    return SensitiveWordScanResult(
      chapterUuid: chapter.uuid,
      title: chapter.title,
      groupName: getVolumeName(chapter.volumeUuid),
      totalMatches: matchLines.fold<int>(0, (sum, m) => sum + m.matchCount),
      matchLines: matchLines,
    );
  }

  /// 统计一行文本中的敏感词命中次数（不区分大小写）
  int _countSensitiveWordsInLine(String line, List<String> words) {
    if (line.isEmpty) return 0;
    final lowerLine = line.toLowerCase();
    int total = 0;
    for (final word in words) {
      final keyword = word.toLowerCase();
      if (keyword.isEmpty) continue;
      int start = 0;
      while (true) {
        final index = lowerLine.indexOf(keyword, start);
        if (index == -1) break;
        total++;
        start = index + keyword.length;
      }
    }
    return total;
  }

  /// 跳转到敏感词检测结果：打开章节并选中命中的敏感词
  Future<void> navigateToSensitiveWordResult(
    SensitiveWordScanResult result,
    GlobalSearchMatchLine matchLine,
    List<String> words,
  ) async {
    final existingIndex = _openedTabs.indexWhere(
      (t) => t.id == result.chapterUuid,
    );

    if (existingIndex != -1) {
      _currentTabIndex = existingIndex;
      notifyListeners();
      await _awaitTabContentLoaded(_openedTabs[existingIndex]);
    } else {
      // 目标章节已被删除时不跳转
      final chapter = _chapters
          .where((c) => c.uuid == result.chapterUuid)
          .firstOrNull;
      if (chapter == null) return;
      await _openSearchResultTab(
        EditorTab(
          id: chapter.uuid,
          title: chapter.title,
          type: EditorTabType.chapter,
          isPreview: true,
        ),
      );
    }

    _locateSensitiveWordInTab(result.chapterUuid, matchLine, words);
    notifyListeners();
  }

  /// 在已打开的章节标签页中选中指定行内的第一个敏感词
  void _locateSensitiveWordInTab(
    String chapterUuid,
    GlobalSearchMatchLine matchLine,
    List<String> words,
  ) {
    final tab = _openedTabs.where((t) => t.id == chapterUuid).firstOrNull;
    if (tab == null) return;

    final text = _searchableTextOf(tab);
    final controller = tab.textController;
    if (text == null || controller == null) return;

    final match = SearchQueryParser.findFirstMatch(
      text,
      words,
      start: matchLine.startOffset,
    );
    final lineEnd = matchLine.startOffset + matchLine.lineContent.length;
    if (match == null || match.start >= lineEnd) return;

    controller.selection = CodeLineSelectionUtils.selectionFromFlat(
      text,
      match.start,
      match.start + match.length,
    );
    _scrollToSelectionWhenReady(tab, 10);
  }

  // ================= 大纲关键词跳转 =================

  /// 目标节点的稳定键，老记录回退到层级路径
  String _outlineNodeKey(String nodeId, String nodePath) =>
      nodeId.isNotEmpty ? nodeId : nodePath;

  /// 跳转到大纲关键词绑定的节点
  ///
  /// 目标设定项未打开时以预览标签页打开并等待内容加载完成；
  /// 随后逐帧等待大纲编辑器就绪，定位并聚焦对应节点。
  Future<void> navigateToOutlineKeyword(OutlineKeywordEntry entry) async {
    final int existingIndex = _openedTabs.indexWhere(
      (t) => t.id == entry.settingItemUuid,
    );
    if (existingIndex != -1) {
      _currentTabIndex = existingIndex;
      notifyListeners();
      final EditorTab tab = _openedTabs[existingIndex];
      await _awaitTabContentLoaded(tab);
      if (!_openedTabs.contains(tab)) return;
      _revealOutlineNodeWhenReady(
        tab,
        _outlineNodeKey(entry.nodeId, entry.nodePath),
        10,
      );
      return;
    }

    // 目标设定项已被删除时不跳转
    final item = _settingItems
        .where((i) => i.uuid == entry.settingItemUuid)
        .firstOrNull;
    if (item == null) return;

    final EditorTab tab = EditorTab(
      id: item.uuid,
      title: item.title,
      type: EditorTabType.settings,
      isPreview: true,
    );
    await _openSearchResultTab(tab);
    notifyListeners();

    final EditorTab? openedTab = _openedTabs
        .where((t) => t.id == entry.settingItemUuid)
        .firstOrNull;
    if (openedTab == null) return;
    _revealOutlineNodeWhenReady(
      openedTab,
      _outlineNodeKey(entry.nodeId, entry.nodePath),
      10,
    );
  }

  /// 在大纲编辑器就绪后定位并聚焦指定节点
  ///
  /// 编辑器尚未挂载或内容尚未解析完成时逐帧重试，
  /// [maxFrames] 用尽后放弃，避免标签页被切换等情况导致无限等待。
  /// [fallbackText] 为节点定位失效时用于兜底匹配的节点文本。
  /// [onResult] 在定位结束（成功或失败）时回调，供跳转入口提示用户。
  void _revealOutlineNodeWhenReady(
    EditorTab tab,
    String nodeKey,
    int maxFrames, {
    String? fallbackText,
    void Function(bool)? onResult,
  }) {
    final editorState = tab.editorKey.currentState;
    if (editorState is OutlineEditorState) {
      // 有关联文本时同时校验目标节点文本，兼容节点被移动或文字被修改的情况
      final bool revealed = fallbackText == null
          ? editorState.revealNodeByKey(nodeKey)
          : editorState.revealLinkedNode(nodeKey: nodeKey, text: fallbackText);
      if (revealed) {
        onResult?.call(true);
        return;
      }
      // 内容已加载完成仍找不到目标，说明节点已被删除或结构变化过大，无需继续重试
      if (editorState.canSave) {
        onResult?.call(false);
        return;
      }
    }
    if (maxFrames <= 0 || !_openedTabs.contains(tab)) {
      onResult?.call(false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealOutlineNodeWhenReady(
        tab,
        nodeKey,
        maxFrames - 1,
        fallbackText: fallbackText,
        onResult: onResult,
      );
    });
  }

  // ================= 大纲关联跳转 =================

  /// 跳转到大纲关联的目标位置
  ///
  /// 正文目标打开章节标签页并按段落定位，设定目标打开设定标签页并定位节点，
  /// 图谱目标打开图谱标签页并选中节点。
  /// 返回 false 表示目标已被删除或无法定位，供调用方提示用户。
  Future<bool> navigateToOutlineLink(OutlineLinkTarget target, {bool isNote = false}) async {
    switch (target.type) {
      case OutlineLinkTargetType.setting:
        return _navigateToLinkedSetting(target, isNote: isNote);
      case OutlineLinkTargetType.graphNode:
        return _navigateToLinkedGraphNode(target, isNote: isNote);
      case OutlineLinkTargetType.chapter:
        // 笔记不与任何作品交互，不跳转到作品章节
        if (isNote) return false;
        return _navigateToLinkedChapter(target);
    }
  }

  /// 跳转到来源文件（设定项或章节），可定位到指定节点或段落
  ///
  /// [paragraphIndex] 小于 0 表示只打开整个文件，不做段落定位；
  /// [locateNode] 为 false 时设定文件只打开整个文件，为 true 时即使没有
  /// 节点键也按 [anchorText] 尝试定位节点。
  Future<bool> navigateToSourceLocation({
    required bool isChapter,
    required String sourceUuid,
    bool locateNode = false,
    String nodeId = '',
    String nodePath = '',
    String anchorText = '',
    int paragraphIndex = -1,
    int paragraphCount = 0,
    bool isNote = false,
  }) async {
    if (sourceUuid.isEmpty) return false;

    final int existingIndex = _openedTabs.indexWhere((t) => t.id == sourceUuid);
    if (isChapter) {
      if (isNote) return false;
      if (paragraphIndex < 0) {
        if (existingIndex != -1) {
          _currentTabIndex = existingIndex;
          notifyListeners();
          return true;
        }
        final chapter = _chapters
            .where((c) => c.uuid == sourceUuid)
            .firstOrNull;
        if (chapter == null) return false;
        await _openSearchResultTab(
          EditorTab(
            id: chapter.uuid,
            title: chapter.title,
            type: EditorTabType.chapter,
            isPreview: true,
          ),
        );
        notifyListeners();
        return true;
      }
      return _navigateToLinkedChapter(
        OutlineLinkTarget(
          type: OutlineLinkTargetType.chapter,
          targetUuid: sourceUuid,
          paragraphIndex: paragraphIndex,
          paragraphCount: paragraphCount,
          anchorText: anchorText,
        ),
      );
    }

    if (!locateNode) {
      if (existingIndex != -1) {
        _currentTabIndex = existingIndex;
        notifyListeners();
        return true;
      }
      final item = _itemsFor(isNote).where((i) => i.uuid == sourceUuid).firstOrNull;
      if (item == null) return false;
      await _openSearchResultTab(
        EditorTab(
          id: item.uuid,
          title: item.title,
          type: EditorTabType.settings,
          isNote: isNote,
          isPreview: true,
        ),
      );
      notifyListeners();
      return true;
    }

    return _navigateToLinkedSetting(
      OutlineLinkTarget(
        type: OutlineLinkTargetType.setting,
        targetUuid: sourceUuid,
        targetTitle: '',
        nodeId: nodeId,
        nodePath: nodePath,
        anchorText: anchorText,
      ),
      isNote: isNote,
    );
  }

  /// 跳转到关联的设定文件节点
  Future<bool> _navigateToLinkedSetting(OutlineLinkTarget target, {bool isNote = false}) async {
    final int existingIndex = _openedTabs.indexWhere(
      (t) => t.id == target.targetUuid && t.isNote == isNote,
    );
    if (existingIndex != -1) {
      _currentTabIndex = existingIndex;
      notifyListeners();
      final EditorTab tab = _openedTabs[existingIndex];
      await _awaitTabContentLoaded(tab);
      if (!_openedTabs.contains(tab)) return false;
      final completer = Completer<bool>();
      _revealOutlineNodeWhenReady(
        tab,
        _outlineNodeKey(target.nodeId, target.nodePath),
        10,
        fallbackText: target.anchorText,
        onResult: (result) {
          if (!completer.isCompleted) completer.complete(result);
        },
      );
      return completer.future;
    }

    // 目标设定项已被删除时不跳转
    final item = _itemsFor(isNote)
        .where((i) => i.uuid == target.targetUuid)
        .firstOrNull;
    if (item == null) return false;

    final EditorTab tab = EditorTab(
      id: item.uuid,
      title: item.title,
      type: EditorTabType.settings,
      isNote: isNote,
      isPreview: true,
    );
    await _openSearchResultTab(tab);
    notifyListeners();

    final EditorTab? openedTab = _openedTabs
        .where((t) => t.id == target.targetUuid)
        .firstOrNull;
    if (openedTab == null) return false;

    final completer = Completer<bool>();
    _revealOutlineNodeWhenReady(
      openedTab,
      _outlineNodeKey(target.nodeId, target.nodePath),
      10,
      fallbackText: target.anchorText,
      onResult: (result) {
        if (!completer.isCompleted) completer.complete(result);
      },
    );
    return completer.future;
  }

  /// 跳转到关联的设定图谱节点
  Future<bool> _navigateToLinkedGraphNode(OutlineLinkTarget target, {bool isNote = false}) async {
    final int existingIndex = _openedTabs.indexWhere(
      (t) => t.id == target.targetUuid && t.isNote == isNote,
    );
    if (existingIndex != -1) {
      _currentTabIndex = existingIndex;
      notifyListeners();
    } else {
      // 目标设定项已被删除时不跳转
      final item = _itemsFor(isNote)
          .where((i) => i.uuid == target.targetUuid)
          .firstOrNull;
      if (item == null) return false;

      openTab(
        EditorTab(
          id: item.uuid,
          title: item.title,
          type: item.isGraph ? EditorTabType.settingGraph : EditorTabType.settings,
          isNote: isNote,
          isPreview: true,
        ),
        isPreview: true,
      );
    }

    final EditorTab? tab = _openedTabs
        .where((t) => t.id == target.targetUuid)
        .firstOrNull;
    if (tab == null || tab.type != EditorTabType.settingGraph) return false;

    await _awaitTabContentLoaded(tab);
    if (!_openedTabs.contains(tab)) return false;

    final completer = Completer<bool>();
    _revealGraphNodeWhenReady(
      tab,
      target.nodeId,
      target.anchorText,
      60,
      (result) {
        if (!completer.isCompleted) completer.complete(result);
      },
    );
    return completer.future;
  }

  /// 在图谱编辑器就绪后定位并选中指定节点
  ///
  /// 编辑器尚未挂载或图谱尚未载入完成时逐帧重试，
  /// [maxFrames] 用尽后放弃，避免标签页被切换等情况导致无限等待。
  void _revealGraphNodeWhenReady(
    EditorTab tab,
    String nodeId,
    String title,
    int maxFrames,
    void Function(bool) onResult,
  ) {
    final editorState = tab.editorKey.currentState;
    if (editorState is SettingGraphEditorState) {
      if (editorState.revealNode(nodeId, title: title)) {
        onResult(true);
        return;
      }
      // 图谱已载入仍找不到目标，说明节点已被删除，无需继续重试
      if (editorState.isReady) {
        onResult(false);
        return;
      }
    }
    if (maxFrames <= 0 || !_openedTabs.contains(tab)) {
      onResult(false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealGraphNodeWhenReady(
        tab,
        nodeId,
        title,
        maxFrames - 1,
        onResult,
      );
    });
  }

  /// 跳转到关联的正文文件段落
  Future<bool> _navigateToLinkedChapter(OutlineLinkTarget target) async {
    final int existingIndex = _openedTabs.indexWhere(
      (t) => t.id == target.targetUuid,
    );
    if (existingIndex != -1) {
      _currentTabIndex = existingIndex;
      notifyListeners();
    } else {
      // 目标章节已被删除时不跳转
      final chapter = _chapters
          .where((c) => c.uuid == target.targetUuid)
          .firstOrNull;
      if (chapter == null) return false;

      final EditorTab tab = EditorTab(
        id: chapter.uuid,
        title: chapter.title,
        type: EditorTabType.chapter,
        isPreview: true,
      );
      await _openSearchResultTab(tab);
      notifyListeners();
    }

    final EditorTab? tab = _openedTabs
        .where((t) => t.id == target.targetUuid)
        .firstOrNull;
    if (tab == null) return false;

    await _awaitTabContentLoaded(tab);
    if (!_openedTabs.contains(tab)) return false;

    final completer = Completer<bool>();
    _revealChapterParagraphWhenReady(tab, target, 30, (result) {
      if (!completer.isCompleted) completer.complete(result);
    });
    return completer.future;
  }

  /// 在章节内容就绪后定位到关联段落
  ///
  /// 内容尚未载入完成时逐帧重试，[maxFrames] 用尽后放弃；
  /// 内容已就绪但找不到目标段落时立即回调失败，无需继续等待。
  void _revealChapterParagraphWhenReady(
    EditorTab tab,
    OutlineLinkTarget target,
    int maxFrames,
    void Function(bool) onResult,
  ) {
    final bool contentReady =
        tab.textController != null && !tab.isContentLoading;
    if (contentReady) {
      if (tab.loadErrorMessage != null ||
          !_locateChapterParagraph(tab, target)) {
        onResult(false);
        return;
      }
      _scrollToSelectionWhenReady(tab, 10);
      onResult(true);
      return;
    }

    if (maxFrames <= 0 || !_openedTabs.contains(tab)) {
      onResult(false);
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _revealChapterParagraphWhenReady(tab, target, maxFrames - 1, onResult);
    });
  }

  /// 在章节正文中选中关联段落
  ///
  /// 返回 false 表示章节内容尚未载入完成或未能定位到目标段落。
  bool _locateChapterParagraph(EditorTab tab, OutlineLinkTarget target) {
    final controller = tab.textController;
    if (controller == null || tab.isContentLoading) return false;

    final String text = controller.text;
    if (text.isEmpty) return false;

    final ({int start, int end})? range = _resolveChapterParagraphRange(
      text,
      target,
    );
    if (range == null) return false;

    controller.selection = CodeLineSelectionUtils.selectionFromFlat(
      text,
      range.start,
      range.end,
    );
    return true;
  }

  /// 计算关联段落在章节正文中的范围
  ///
  /// 依次尝试：记录段落序号处的精确文本匹配、全文精确文本匹配、
  /// 文本相似度模糊匹配，最后回退到记录段落序号。
  /// 目标段落已被大幅改写且段落序号也失效时返回 null。
  ({int start, int end})? _resolveChapterParagraphRange(
    String text,
    OutlineLinkTarget target,
  ) {
    final List<({int start, int end})> spans = _chapterParagraphSpans(text);
    if (spans.isEmpty) return null;

    final String anchor = target.anchorText.trim();
    final int paragraphIndex = target.paragraphIndex;

    // 记录段落序号处的文本与锚点一致时直接命中
    if (paragraphIndex >= 0 && paragraphIndex < spans.length) {
      final span = spans[paragraphIndex];
      final String paragraph = text.substring(span.start, span.end).trim();
      if (anchor.isEmpty || paragraph == anchor) {
        if (anchor.isEmpty) return (start: span.start, end: span.end);
        final int anchorStart = text.indexOf(anchor, span.start);
        if (anchorStart >= 0 && anchorStart < span.end) {
          final int anchorEnd = anchorStart + anchor.length > span.end
              ? span.end
              : anchorStart + anchor.length;
          return (start: anchorStart, end: anchorEnd);
        }
      }
    }

    // 全文匹配锚点，取与记录段落序号最近的一次命中
    if (anchor.isNotEmpty) {
      int? bestStart;
      int bestDistance = 1 << 30;
      int searchStart = 0;
      while (searchStart < text.length) {
        final int index = text.indexOf(anchor, searchStart);
        if (index < 0) break;

        int matchParagraphIndex = 0;
        for (int i = 0; i < spans.length; i++) {
          if (index >= spans[i].start && index < spans[i].end) {
            matchParagraphIndex = i;
            break;
          }
        }

        final int distance = (matchParagraphIndex - paragraphIndex).abs();
        if (distance < bestDistance) {
          bestDistance = distance;
          bestStart = index;
        }
        searchStart = index + anchor.length;
      }
      if (bestStart != null) {
        return (start: bestStart, end: bestStart + anchor.length);
      }
    }

    // 段落被局部修改导致文本无法精确匹配时，按相似度寻找最接近的段落
    // 过短的文本相似度不可靠，不做模糊匹配，直接进入序号兜底判断
    if (anchor.length >= 4) {
      final List<double> scores = [
        for (final span in spans)
          TextSimilarity.similarity(
            anchor,
            text.substring(span.start, span.end),
          ),
      ];
      int? bestIndex;
      double bestScore = 0;
      for (int i = 0; i < scores.length; i++) {
        if (scores[i] > bestScore) {
          bestScore = scores[i];
          bestIndex = i;
        }
      }

      if (bestIndex != null && bestScore >= TextSimilarity.matchThreshold) {
        // 分数接近时优先选择与记录段落序号更近的段落
        int chosen = bestIndex;
        int chosenDistance = (bestIndex - paragraphIndex).abs();
        for (int i = 0; i < scores.length; i++) {
          if (scores[i] < bestScore - 0.05) continue;
          final int distance = (i - paragraphIndex).abs();
          if (distance < chosenDistance) {
            chosen = i;
            chosenDistance = distance;
          }
        }
        final span = spans[chosen];
        return (start: span.start, end: span.end);
      }
    }

    // 文本与相似度均未命中时，仅在段落数量未变化的情况下按记录序号兜底：
    // 段落数量变化说明序号可能整体偏移，此时宁可不跳转也不跳到错误段落
    final bool paragraphCountUnchanged =
        target.paragraphCount <= 0 || target.paragraphCount == spans.length;
    if (paragraphCountUnchanged &&
        paragraphIndex >= 0 &&
        paragraphIndex < spans.length) {
      final span = spans[paragraphIndex];
      return (start: span.start, end: span.end);
    }
    return null;
  }

  /// 将章节正文按行拆分为非空段落范围
  ///
  /// 段落范围不含换行符，空行不产生段落，与关联弹窗中的段落序号保持一致。
  List<({int start, int end})> _chapterParagraphSpans(String text) {
    final spans = <({int start, int end})>[];
    int lineStart = 0;
    for (int i = 0; i <= text.length; i++) {
      final bool isTextEnd = i == text.length;
      if (!isTextEnd && text.codeUnitAt(i) != 0x0A) continue;
      if (i > lineStart && text.substring(lineStart, i).trim().isNotEmpty) {
        spans.add((start: lineStart, end: i));
      }
      lineStart = i + 1;
    }
    return spans;
  }

  /// 通知指定标签页的内容已加载完成
  ///
  /// 由编辑器完成异步内容读取后调用，用于唤醒等待该标签页内容就绪的调用方
  /// （如全文搜索跳转）。
  void notifyTabContentLoaded(String tabId) {
    _contentLoadWaiters.remove(tabId)?.complete();
  }

  // ================= 编辑操作 =================

  /// 当前标签页是否可以撤销
  ///
  /// 按当前标签页的编辑器类型向对应编辑器查询；无标签页时不可撤销。
  bool get canUndo {
    final tab = currentTab;
    if (tab == null) return false;
    final editorState = tab.editorKey.currentState;
    if (editorState is OutlineEditorState) return editorState.canUndo;
    if (editorState is NovelEditorState) return editorState.canUndo;
    if (editorState is SettingGraphEditorState) return editorState.canUndo;
    return false;
  }

  /// 当前标签页是否可以重做
  ///
  /// 与 [canUndo] 同理，按当前标签页的编辑器类型向对应编辑器查询。
  bool get canRedo {
    final tab = currentTab;
    if (tab == null) return false;
    final editorState = tab.editorKey.currentState;
    if (editorState is OutlineEditorState) return editorState.canRedo;
    if (editorState is NovelEditorState) return editorState.canRedo;
    if (editorState is SettingGraphEditorState) return editorState.canRedo;
    return false;
  }

  /// 撤销当前标签页的编辑
  ///
  /// 按当前标签页的编辑器类型分派：大纲编辑器标签页调用大纲编辑器的撤销，
  /// 小说编辑器标签页调用小说编辑器的撤销。供顶部工具栏等外部入口调用。
  void undo() {
    final tab = currentTab;
    if (tab == null) return;
    final editorState = tab.editorKey.currentState;
    if (tab.usesOutlineEditor) {
      if (editorState is OutlineEditorState) editorState.undo();
    } else if (tab.type == EditorTabType.settingGraph) {
      if (editorState is SettingGraphEditorState) editorState.undo();
    } else if (editorState is NovelEditorState) {
      editorState.undo();
    }
    notifyEditHistoryChanged();
  }

  /// 重做当前标签页的编辑
  ///
  /// 与 [undo] 同理，按当前标签页的编辑器类型分派到对应编辑器的重做。
  void redo() {
    final tab = currentTab;
    if (tab == null) return;
    final editorState = tab.editorKey.currentState;
    if (tab.usesOutlineEditor) {
      if (editorState is OutlineEditorState) editorState.redo();
    } else if (tab.type == EditorTabType.settingGraph) {
      if (editorState is SettingGraphEditorState) editorState.redo();
    } else if (editorState is NovelEditorState) {
      editorState.redo();
    }
    notifyEditHistoryChanged();
  }

  // ================= 标签页管理 =================

  /// 在当前标签页右方插入新标签页并选中，无标签页时插入到开头。
  void _insertTabAfterCurrent(EditorTab tab) {
    final insertIndex = _currentTabIndex < 0 ? 0 : _currentTabIndex + 1;
    _openedTabs.insert(insertIndex, tab);
    _currentTabIndex = insertIndex;
  }

  /// 预览落点：当前为预览则原地替换，否则释放旧预览后插到当前右方
  void _insertPreviewTab(EditorTab tab) {
    final previewIndex = _openedTabs.indexWhere((t) => t.isPreview);
    if (previewIndex != -1 && previewIndex == _currentTabIndex) {
      final oldTab = _openedTabs[previewIndex];
      _disposeTabResources(oldTab);
      _openedTabs[previewIndex] = tab;
      return;
    }
    if (previewIndex != -1) {
      final oldTab = _openedTabs.removeAt(previewIndex);
      _disposeTabResources(oldTab);
      if (previewIndex < _currentTabIndex) {
        _currentTabIndex--;
      }
    }
    _insertTabAfterCurrent(tab);
  }

  /// 打开新标签页
  /// 如果标签页已存在，则切换到该标签页
  /// [isPreview] 是否以预览模式打开（默认 true）
  /// 预览模式下，已有预览标签页会被替换为新标签页
  void openTab(EditorTab tab, {bool isPreview = true}) {
    // 如果全局设置关闭了预览模式，则始终以固定模式打开
    if (isPreview && !SettingsService.instance.previewModeEnabled) {
      isPreview = false;
      tab.isPreview = false;
    }

    // 检查是否已存在相同ID的标签页
    final existingIndex = _openedTabs.indexWhere((t) => t.id == tab.id);
    if (existingIndex != -1) {
      // 已存在，切换到该标签页
      _currentTabIndex = existingIndex;
      // 切换到已加载过的标签页，尝试刷新查找结果
      refreshFindIfVisible(resetIndex: true);
    } else if (isPreview) {
      _insertPreviewTab(tab);
    } else {
      // 非预览模式，在当前标签页右方插入
      _insertTabAfterCurrent(tab);
    }

    notifyListeners();
  }

  /// 打开备份预览标签页
  ///
  /// 如果同一备份文件已打开，则切换到该标签页
  /// 标签页标题格式：章节名 - 备份时间
  /// 备份预览标签页默认以预览模式打开，会替换已有的预览标签页
  void openBackupPreviewTab({
    required String backupFilePath,
    required String chapterTitle,
    required String formattedTime,
    required String bookUuid,
    required String volumeName,
    bool isPreview = true,
    bool originalIsSetting = false,
    String? originalSettingItemFilePath,
  }) {
    // 如果全局设置关闭了预览模式，则始终以固定模式打开
    if (isPreview && !SettingsService.instance.previewModeEnabled) {
      isPreview = false;
    }

    // 按 backupFilePath 去重
    final existingIndex = _openedTabs.indexWhere(
      (t) =>
          t.type == EditorTabType.backupPreview &&
          t.backupFilePath == backupFilePath,
    );

    if (existingIndex != -1) {
      _currentTabIndex = existingIndex;
      refreshFindIfVisible(resetIndex: true);
    } else {
      final tab = EditorTab(
        id: 'backup_${DateTime.now().millisecondsSinceEpoch}',
        title: '$chapterTitle - $formattedTime',
        type: EditorTabType.backupPreview,
        isPreview: isPreview,
        backupFilePath: backupFilePath,
        originalChapterTitle: chapterTitle,
        originalBookUuid: bookUuid,
        originalVolumeName: volumeName,
        originalIsSetting: originalIsSetting,
        originalSettingItemFilePath: originalSettingItemFilePath,
      );

      if (isPreview) {
        // 当前标签页为预览模式的章节/设定时，固定该标签页，
        // 将历史版本预览作为新标签页打开，避免当前文档被替换
        final currentTab = this.currentTab;
        final shouldPinCurrent =
            currentTab != null &&
            currentTab.isPreview &&
            (currentTab.type == EditorTabType.chapter ||
                currentTab.type == EditorTabType.settings ||
                currentTab.type == EditorTabType.settingGraph);

        if (shouldPinCurrent) {
          currentTab.isPreview = false;
          _insertTabAfterCurrent(tab);
        } else {
          _insertPreviewTab(tab);
        }
      } else {
        // 非预览模式，在当前标签页右方插入
        _insertTabAfterCurrent(tab);
      }
    }
    notifyListeners();
  }

  /// 释放标签页资源（停止备份计时器、保存光标位置、释放控制器）
  void _disposeTabResources(EditorTab tab) {
    // 停止备份计时器
    BackupService.instance.stopTabBackupTimer(tab.id);
    _clearNoteTabState(tab.id);

    // 如果是章节标签页，保存光标位置到缓存
    if (tab.type == EditorTabType.chapter &&
        _currentBook != null &&
        tab.cursorPosition != null) {
      _saveChapterCursorPosition(tab);
    }

    // 释放资源
    tab.textController?.dispose();
    tab.chapterTitleController?.dispose();
  }

  /// 关闭标签页
  ///
  /// 实现 [WorkspaceStateBase] 声明的协调方法，
  /// 供 [BookDataMixin] 在删除章节/设定时反向调用。
  @override
  void closeTab(String tabId) {
    final index = _openedTabs.indexWhere((t) => t.id == tabId);
    if (index == -1) return;

    final tab = _openedTabs.removeAt(index);

    // 释放标签页资源
    _disposeTabResources(tab);

    // 调整当前选中的标签页索引
    if (_openedTabs.isEmpty) {
      _currentTabIndex = -1;
    } else if (index == _currentTabIndex) {
      // 关闭当前标签：焦点给左边标签，无左边则取右邻
      _currentTabIndex = index > 0 ? index - 1 : 0;
    } else if (_currentTabIndex > index) {
      _currentTabIndex--;
    }

    // 关闭标签页后，如果查找替换栏处于打开状态，在当前激活的标签页上刷新查找结果
    refreshFindIfVisible(resetIndex: true);

    notifyListeners();
  }

  /// 保存章节光标位置到缓存
  ///
  /// 在关闭章节标签页时调用，将当前光标位置保存到缓存文件
  Future<void> _saveChapterCursorPosition(EditorTab tab) async {
    if (_currentBook == null || tab.cursorPosition == null) return;

    try {
      await ChapterCursorCacheService.instance.saveCursorPosition(
        bookUuid: _currentBook!.uuid,
        chapterUuid: tab.id,
        offset: tab.cursorPosition!.baseOffset,
      );
    } catch (e) {
      debugPrint('保存章节光标位置失败: $e');
    }
  }

  /// 保存指定章节对应的标签页光标位置（若该标签页已打开）
  ///
  /// 实现 [WorkspaceStateBase] 声明的协调方法，
  /// 供 [BookDataMixin] 在保存章节内容后反向调用，
  /// 确保无论是手动保存还是自动保存都能持久化光标位置。
  @override
  Future<void> saveChapterCursorPositionIfAny(String chapterUuid) async {
    final tab = _openedTabs.where((t) => t.id == chapterUuid).firstOrNull;
    if (tab != null && tab.cursorPosition != null) {
      await _saveChapterCursorPosition(tab);
    }
  }

  /// 切换到指定标签页
  void switchToTab(int index) {
    if (index >= 0 && index < _openedTabs.length && _currentTabIndex != index) {
      // 在切换标签页之前，保存当前标签页的光标位置
      final currentTab = this.currentTab;
      if (currentTab != null &&
          currentTab.type == EditorTabType.chapter &&
          _currentBook != null &&
          currentTab.cursorPosition != null) {
        _saveChapterCursorPosition(currentTab);
      }

      _currentTabIndex = index;

      // 如果查找替换栏处于打开状态，尝试刷新查找结果
      refreshFindIfVisible(resetIndex: true);

      notifyListeners();
    }
  }

  /// 将预览模式的标签页转为固定状态（退出预览模式）
  void pinTab(String tabId) {
    final tab = _openedTabs.where((t) => t.id == tabId).firstOrNull;
    if (tab != null && tab.isPreview) {
      tab.isPreview = false;
      notifyListeners();
    }
  }

  /// 异步保存所有章节光标位置（主要用于应用关闭前）
  Future<void> saveAllCursorPositions() async {
    if (_currentBook == null) return;

    for (final tab in _openedTabs) {
      if (tab.type == EditorTabType.chapter && tab.cursorPosition != null) {
        await _saveChapterCursorPosition(tab);
      }
    }
  }

  /// 关闭所有标签页
  void closeAllTabs() {
    // 停止所有备份计时器
    BackupService.instance.stopAllBackupTimers();

    // 保存所有章节标签页的光标位置
    if (_currentBook != null) {
      for (final tab in _openedTabs) {
        if (tab.type == EditorTabType.chapter && tab.cursorPosition != null) {
          _saveChapterCursorPosition(tab);
        }
      }
    }

    for (final tab in _openedTabs) {
      tab.textController?.dispose();
      _clearNoteTabState(tab.id);
    }
    _openedTabs.clear();
    _currentTabIndex = -1;
    notifyListeners();
  }

  /// 关闭其他标签页
  void closeOtherTabs(String tabId) {
    final tabsToRemove = _openedTabs.where((t) => t.id != tabId).toList();

    // 停止被关闭标签页的备份计时器
    for (final tab in tabsToRemove) {
      BackupService.instance.stopTabBackupTimer(tab.id);
    }

    // 保存要关闭的章节标签页的光标位置
    if (_currentBook != null) {
      for (final tab in tabsToRemove) {
        if (tab.type == EditorTabType.chapter && tab.cursorPosition != null) {
          _saveChapterCursorPosition(tab);
        }
      }
    }

    for (final tab in tabsToRemove) {
      tab.textController?.dispose();
      _clearNoteTabState(tab.id);
    }
    _openedTabs.removeWhere((t) => t.id != tabId);
    _currentTabIndex = _openedTabs.isEmpty ? -1 : 0;
    notifyListeners();
  }

  /// 关闭已保存的标签页
  void closeSavedTabs() {
    final tabsToRemove = _openedTabs.where((t) => !t.isModified).toList();

    // 停止被关闭标签页的备份计时器
    for (final tab in tabsToRemove) {
      BackupService.instance.stopTabBackupTimer(tab.id);
    }

    // 保存要关闭的章节标签页的光标位置
    if (_currentBook != null) {
      for (final tab in tabsToRemove) {
        if (tab.type == EditorTabType.chapter && tab.cursorPosition != null) {
          _saveChapterCursorPosition(tab);
        }
      }
    }

    for (final tab in tabsToRemove) {
      tab.textController?.dispose();
      _clearNoteTabState(tab.id);
    }
    _openedTabs.removeWhere((t) => !t.isModified);
    if (_currentTabIndex >= _openedTabs.length) {
      _currentTabIndex = _openedTabs.isEmpty ? -1 : _openedTabs.length - 1;
    }
    notifyListeners();
  }

  /// 关闭指定标签页右侧的所有标签页
  void closeRightTabs(String tabId) {
    final index = _openedTabs.indexWhere((t) => t.id == tabId);
    if (index == -1) return;

    final tabsToRemove = _openedTabs.sublist(index + 1);

    // 停止被关闭标签页的备份计时器
    for (final tab in tabsToRemove) {
      BackupService.instance.stopTabBackupTimer(tab.id);
    }

    // 保存要关闭的章节标签页的光标位置
    if (_currentBook != null) {
      for (final tab in tabsToRemove) {
        if (tab.type == EditorTabType.chapter && tab.cursorPosition != null) {
          _saveChapterCursorPosition(tab);
        }
      }
    }

    for (final tab in tabsToRemove) {
      tab.textController?.dispose();
      _clearNoteTabState(tab.id);
    }
    _openedTabs.removeRange(index + 1, _openedTabs.length);
    // 如果当前选中的标签页被关闭了，调整索引
    if (_currentTabIndex > index) {
      _currentTabIndex = index;
    }
    notifyListeners();
  }

  /// 检查是否有未保存的标签页
  bool hasUnsavedTabs() {
    return _openedTabs.any((t) => t.isModified);
  }

  /// 获取未保存标签页的数量
  int unsavedTabsCount() {
    return _openedTabs.where((t) => t.isModified).length;
  }

  /// 重新排序标签页
  void reorderTabs(int oldIndex, int newIndex) {
    if (oldIndex < newIndex) {
      newIndex -= 1;
    }
    final tab = _openedTabs.removeAt(oldIndex);
    _openedTabs.insert(newIndex, tab);

    // 更新当前选中的标签页索引
    if (_currentTabIndex == oldIndex) {
      _currentTabIndex = newIndex;
    } else if (_currentTabIndex > oldIndex && _currentTabIndex <= newIndex) {
      _currentTabIndex--;
    } else if (_currentTabIndex < oldIndex && _currentTabIndex >= newIndex) {
      _currentTabIndex++;
    }

    notifyListeners();
  }

  /// 通知标签页已修改（用于更新 UI）
  void notifyTabModified(String tabId) {
    // 首次修改时启动备份计时器
    _startBackupTimerIfNeeded(tabId);
    // 触发 UI 更新以显示修改标记
    notifyListeners();
  }

  /// 为指定标签页启动备份计时器
  ///
  /// 仅对章节和大纲类型的标签页生效，且仅在自动备份开启时启动
  void _startBackupTimerIfNeeded(String tabId) {
    if (!SettingsService.instance.autoBackupEnabled) return;

    final tab = _openedTabs.where((t) => t.id == tabId).firstOrNull;
    if (tab == null) return;
    if (_currentBook == null && !tab.isNote) return;
    final String scopeUuid = tab.isNote ? GlobalConstants.notesBookUuid : _currentBook!.uuid;

    // 章节类型：通过文本控制器获取内容
    if (tab.type == EditorTabType.chapter) {
      if (tab.textController == null) return;

      // 查找章节的分卷名
      final chapter = _chapters.where((c) => c.uuid == tab.id).firstOrNull;
      final volumeName = getVolumeName(chapter?.volumeUuid ?? '');

      BackupService.instance.startTabBackupTimer(
        tabId: tabId,
        bookUuid: scopeUuid,
        chapterTitle: tab.title,
        volumeName: volumeName,
        contentGetter: () => tab.textController!.text,
      );
      return;
    }

    // 设定/笔记类型：通过大纲编辑器状态获取序列化内容
    if (tab.type == EditorTabType.settings) {
      BackupService.instance.startTabBackupTimer(
        tabId: tabId,
        bookUuid: scopeUuid,
        chapterTitle: tab.title,
        volumeName: '',
        contentGetter: () {
          final state = tab.editorKey.currentState;
          if (state is OutlineEditorState) {
            return state.serializeToText();
          }
          return '';
        },
        isSetting: true,
        // 直接读取内存中的伴生数据，未保存的改动也能进入备份
        companionGetter: () {
          final state = tab.editorKey.currentState;
          if (state is OutlineEditorState) {
            return state.serializeCompanionData();
          }
          return '';
        },
      );
    }
  }

  /// 通知图谱选区或文本编辑态变化，供移动端快捷输入栏刷新
  void notifySettingGraphSelectionChanged() => notifyListeners();

  /// 通知字数统计更新
  ///
  /// 当编辑器内容变化时调用，通过 [wordCountNotifier] 局部通知底部状态栏
  /// 刷新字数显示，不触发全局 notifyListeners。
  /// 内容变化同样会改变撤销/恢复的可用状态，故一并刷新顶部操作栏。
  void notifyWordCountUpdated() {
    if (_isDisposed) return;
    wordCountNotifier.value++;
    notifyEditHistoryChanged();
  }

  /// 通知撤销/恢复可用状态变化
  ///
  /// 通过 [editHistoryNotifier] 局部通知顶部操作栏刷新撤销与恢复按钮的
  /// 禁用态，不触发全局 notifyListeners。
  void notifyEditHistoryChanged() {
    if (_isDisposed) return;
    editHistoryNotifier.value++;
  }

  /// 通知大纲视图模式变化（节点树 ↔ 思维导图）
  ///
  /// 顶部工具栏据此在「段落整理」与「平衡布局」之间切换功能按钮。
  void notifyOutlineViewModeChanged() {
    if (_isDisposed) return;
    outlineViewModeNotifier.value++;
  }

  // ================= 标签页会话持久化 =================

  /// 保存当前打开的标签页会话到缓存
  ///
  /// 仅保存可恢复的章节与设定标签页（跳过只读的备份预览标签页），
  /// 同时记录当前选中的标签页与每个标签页的光标位置，
  /// 供下次打开作品时回到上次的工作位置
  Future<void> saveTabSession() async {
    if (_currentBook == null || _isNotesWorkspace) return;

    final entries = <TabSessionEntry>[];
    for (final tab in _openedTabs) {
      if (tab.type == EditorTabType.backupPreview) continue;
      // 笔记为全作品通用内容，不随作品会话保存与恢复
      if (tab.isNote) continue;
      entries.add(
        TabSessionEntry(
          id: tab.id,
          title: tab.title,
          type: tab.type.name,
          cursorOffset: tab.cursorPosition?.baseOffset,
        ),
      );
    }

    // 计算保存列表中被选中的标签页索引（跳过备份预览后按标识重新定位）
    int currentIndex = -1;
    if (_currentTabIndex >= 0 && _currentTabIndex < _openedTabs.length) {
      final currentId = _openedTabs[_currentTabIndex].id;
      currentIndex = entries.indexWhere((e) => e.id == currentId);
    }

    await WorkspaceSessionCacheService.instance.saveSession(
      bookUuid: _currentBook!.uuid,
      tabs: entries,
      currentIndex: currentIndex,
    );
  }

  /// 按设置恢复上次退出时打开的标签页
  ///
  /// 在书籍数据加载完成后调用：读取缓存中的标签页会话，
  /// 过滤掉已被删除的章节/设定后重建标签页，并恢复退出时选中的标签页，
  /// 同时带入每个标签页退出时的光标位置；大纲标签页标记为恢复上次编辑节点，
  /// 使其内容加载后回到关闭前的编辑位置。
  /// 由 [WorkspaceProvider.initialize] 在初始化末尾调用。
  void _restoreTabSessionIfEnabled() {
    if (!SettingsService.instance.restoreTabsOnOpenWork) return;
    if (_currentBook == null) return;

    final session = WorkspaceSessionCacheService.instance.getSession(
      _currentBook!.uuid,
    );
    if (session == null || session.tabs.isEmpty) return;

    // 记录退出时选中的标签页标识，过滤失效标签页后据此重新定位
    final savedCurrentId =
        session.currentIndex >= 0 && session.currentIndex < session.tabs.length
        ? session.tabs[session.currentIndex].id
        : null;

    for (final entry in session.tabs) {
      final type = _parseEditorTabType(entry.type);
      if (type == EditorTabType.chapter) {
        final chapter = _chapters.where((c) => c.uuid == entry.id).firstOrNull;
        if (chapter == null) continue;
        _openedTabs.add(
          EditorTab(
            id: chapter.uuid,
            title: chapter.title,
            type: EditorTabType.chapter,
            cursorPosition: _restoredCursorPosition(entry),
          ),
        );
      } else if (type == EditorTabType.settings) {
        final item = _settingItems.where((i) => i.uuid == entry.id).firstOrNull;
        if (item == null || item.isGraph) continue;
        _openedTabs.add(
          EditorTab(
            id: item.uuid,
            title: item.title,
            type: EditorTabType.settings,
            // 恢复出的设定标签页回到关闭前的编辑节点
            restoreLastEditPosition: true,
          ),
        );
      } else if (type == EditorTabType.settingGraph) {
        final item = _settingItems.where((i) => i.uuid == entry.id).firstOrNull;
        if (item == null || !item.isGraph) continue;
        _openedTabs.add(
          EditorTab(
            id: item.uuid,
            title: item.title,
            type: EditorTabType.settingGraph,
          ),
        );
      }
    }

    if (_openedTabs.isEmpty) return;

    _currentTabIndex = savedCurrentId == null
        ? 0
        : _openedTabs.indexWhere((t) => t.id == savedCurrentId);
    if (_currentTabIndex < 0) _currentTabIndex = 0;
  }

  /// 计算恢复标签页时应带入的光标位置
  ///
  /// 优先取会话条目中记录的光标偏移量；旧版本缓存未记录该字段时，
  /// 回退到章节光标缓存（该缓存在切换、关闭与保存章节时都会写入）。
  /// 均无记录时返回 null，由「打开文件时」的设置决定定位位置。
  TextSelection? _restoredCursorPosition(TabSessionEntry entry) {
    final int? offset =
        entry.cursorOffset ??
        ChapterCursorCacheService.instance
            .getCursorPosition(
              bookUuid: _currentBook!.uuid,
              chapterUuid: entry.id,
            )
            ?.offset;
    if (offset == null || offset < 0) return null;
    return TextSelection.collapsed(offset: offset);
  }

  /// 将缓存的标签页类型名称解析为枚举值
  EditorTabType _parseEditorTabType(String name) {
    return EditorTabType.values.firstWhere(
      (type) => type.name == name,
      orElse: () => EditorTabType.chapter,
    );
  }

  // ================= 标签页保存方法 =================

  /// 保存当前标签页的内容
  ///
  /// 返回是否保存成功
  Future<bool> saveCurrentTab() async {
    final tab = currentTab;
    if (tab == null) return false;
    // 内容尚未载入或读取失败时禁止保存，避免空内容覆盖原文件
    if (tab.isContentLoading || tab.loadErrorMessage != null) {
      return false;
    }
    // 章节类型需要文本控制器；大纲类型使用编辑器状态，无需文本控制器
    if (tab.type == EditorTabType.chapter && tab.textController == null) {
      return false;
    }

    // 章节类型保存到文件
    if (tab.type == EditorTabType.chapter) {
      final chapter = _chapters.firstWhere(
        (c) => c.uuid == tab.id,
        orElse: () => throw Exception('找不到章节: ${tab.id}'),
      );

      // 更新章节标题
      final titleUpdated = await _updateChapterTitle(chapter, tab.title);
      if (!titleUpdated) return false;

      final content = tab.textController!.text;
      final success = await saveChapterContent(chapter, content);

      if (success) {
        tab.isModified = false;
        notifyListeners();
      }

      return success;
    }

    // 设定图谱/笔记图谱保存
    if (tab.type == EditorTabType.settingGraph) {
      final success = await _saveGraphTab(tab);
      if (success) notifyListeners();
      return success;
    }

    // 设定项/笔记类型保存到文件
    if (tab.type == EditorTabType.settings) {
      final success = await _saveOutlineTab(tab);
      if (success) notifyListeners();
      return success;
    }

    // 其他类型的标签页不支持保存
    return false;
  }

  /// 保存大纲/笔记标签页
  Future<bool> _saveOutlineTab(EditorTab tab, {bool ignoreConflict = false}) async {
    // 从大纲编辑器状态获取序列化后的纯文本内容
    final outlineState = tab.editorKey.currentState;
    if (outlineState == null || outlineState is! OutlineEditorState) {
      return false;
    }
    // 大纲仍在载入或读取失败时禁止保存，避免空内容覆盖原文件
    if (!outlineState.canSave) {
      return false;
    }
    if (tab.isNote && !ignoreConflict) {
      final conflict = await _detectNoteConflict(tab);
      if (conflict != null) {
        _markNoteConflict(tab, conflict);
        return false;
      }
    }

    final item = _itemsFor(tab.isNote).where((i) => i.uuid == tab.id).firstOrNull;
    if (item == null) {
      if (tab.isNote) _markNoteConflict(tab, '该笔记已被其他窗口删除或移动');
      return false;
    }

    if (tab.isNote) {
      // 其他窗口修改过标题且本窗口未改标题时，采用其他窗口的标题避免改回旧名
      final baselineTitle = _noteTitleBaselines[tab.id];
      if (baselineTitle != null &&
          item.title != baselineTitle &&
          tab.title == baselineTitle) {
        tab.title = item.title;
      } else if (baselineTitle != null &&
          item.title != baselineTitle &&
          tab.title != baselineTitle &&
          tab.title != item.title) {
        _markNoteConflict(tab, '笔记标题已在其他窗口被修改');
        return false;
      }
    }

    final content = outlineState.serializeToText();

    // 更新设定项标题
    final titleUpdated = await renameSettingItem(
      itemUuid: item.uuid,
      newTitle: tab.title,
      isNote: tab.isNote,
    );
    if (!titleUpdated) return false;

    // 重命名会刷新列表，重新取最新的设定项对象
    final latestItem = _itemsFor(tab.isNote).where((i) => i.uuid == tab.id).firstOrNull ?? item;
    final success = await saveSettingItemContent(latestItem, content);

    if (success) {
      // 关键词、关联、备注与图片等伴生数据随设定文件一同落盘
      await outlineState.saveCompanionData();
      if (tab.isNote) {
        final String? path = getTabFilePath(tab);
        _noteMainBaselines[tab.id] = content;
        _noteCompanionBaselines[tab.id] = path == null
            ? ''
            : await OutlineCompanionStore.instance.readCanonical(path);
        _noteTitleBaselines[tab.id] = tab.title;
        _noteConflictTabIds.remove(tab.id);
        _noteConflictMessages.remove(tab.id);
      }
      tab.isModified = false;
    }

    return success;
  }

  /// 保存图谱/笔记图谱标签页
  Future<bool> _saveGraphTab(EditorTab tab, {bool ignoreConflict = false}) async {
    final editorState = tab.editorKey.currentState;
    if (editorState is! SettingGraphEditorState) return false;
    if (tab.isNote && !ignoreConflict) {
      final conflict = await _detectNoteConflict(tab);
      if (conflict != null) {
        _markNoteConflict(tab, conflict);
        return false;
      }
    }
    final success = await editorState.saveNow();
    if (!success) return false;
    await markSettingGraphSaved(tab.id, isNote: tab.isNote);
    if (tab.isNote) {
      final String? path = getTabFilePath(tab);
      if (path != null) {
        try {
          final File file = File(path);
          if (await file.exists()) {
            _noteMainBaselines[tab.id] = await file.readAsString();
          }
        } catch (_) {}
      }
      _noteCompanionBaselines[tab.id] = '';
      _noteTitleBaselines[tab.id] = tab.title;
      _noteConflictTabIds.remove(tab.id);
      _noteConflictMessages.remove(tab.id);
    }
    tab.isModified = false;
    return true;
  }

  /// 保存所有已修改的标签页
  ///
  /// 返回保存成功的数量
  Future<int> saveAllTabs() async {
    int savedCount = 0;

    for (final tab in _openedTabs) {
      if (!tab.isModified) continue;
      // 跳过内容仍在载入或读取失败的标签页，避免把空内容写回文件
      if (tab.isContentLoading || tab.loadErrorMessage != null) continue;
      // 存在未解决的笔记冲突时跳过，等待用户选择处理方式
      if (tab.isNote && _noteConflictTabIds.contains(tab.id)) continue;

      // 章节类型保存
      if (tab.type == EditorTabType.chapter && tab.textController != null) {
        try {
          final chapter = _chapters.firstWhere((c) => c.uuid == tab.id);

          // 更新章节标题
          final titleUpdated = await _updateChapterTitle(chapter, tab.title);
          if (!titleUpdated) continue;

          final content = tab.textController!.text;
          final success = await saveChapterContent(chapter, content);

          if (success) {
            tab.isModified = false;
            savedCount++;
          }
        } catch (e) {
          debugPrint('保存标签页失败: ${tab.title}, 错误: $e');
        }
      }

      // 设定图谱/笔记图谱保存
      if (tab.type == EditorTabType.settingGraph) {
        try {
          if (await _saveGraphTab(tab)) savedCount++;
        } catch (e) {
          debugPrint('保存图谱标签页失败: ${tab.title}, 错误: $e');
        }
      }

      // 大纲/笔记类型保存
      if (tab.type == EditorTabType.settings) {
        try {
          if (await _saveOutlineTab(tab)) savedCount++;
        } catch (e) {
          debugPrint('保存大纲标签页失败: ${tab.title}, 错误: $e');
        }
      }
    }

    if (savedCount > 0) {
      notifyListeners();
    }

    return savedCount;
  }

  // ================= 自动保存方法 =================

  /// 触发自动保存
  ///
  /// 在编辑器内容变化时调用，使用防抖机制避免频繁保存：
  /// 每次输入重置定时器，停止输入 1 秒后执行保存
  ///
  /// [recordActivity] 为 false 时不刷新会话追踪器的活动时间，
  /// 用于不计入码字时长的编辑场景
  void triggerAutoSave({bool recordActivity = true}) {
    // 同步更新会话追踪器的活动时间（用于码字时长活跃判定）
    if (recordActivity) _sessionTracker?.onActivity();

    if (!SettingsService.instance.autoSaveEnabled) return;

    _autoSaveTimer?.cancel();
    _autoSaveTimer = Timer(const Duration(seconds: 1), () {
      _performAutoSave();
    });
  }

  /// 执行自动保存
  ///
  /// 保存所有已修改的标签页
  Future<void> _performAutoSave() async {
    if (_isDisposed) return;
    if (!SettingsService.instance.autoSaveEnabled) return;

    // 跳过内容仍在载入或读取失败、以及存在未解决冲突的标签页
    final modifiedTabs = _openedTabs
        .where(
          (t) =>
              t.isModified &&
              !t.isContentLoading &&
              t.loadErrorMessage == null &&
              !(t.isNote && _noteConflictTabIds.contains(t.id)),
        )
        .toList();
    if (modifiedTabs.isEmpty) return;

    bool savedAny = false;
    for (final tab in modifiedTabs) {
      // 章节类型自动保存
      if (tab.textController != null && tab.type == EditorTabType.chapter) {
        try {
          final chapter = _chapters.firstWhere((c) => c.uuid == tab.id);
          await _updateChapterTitle(chapter, tab.title);
          final content = tab.textController!.text;
          final success = await saveChapterContent(chapter, content);
          if (success) {
            tab.isModified = false;
            savedAny = true;
          }
        } catch (e) {
          debugPrint('自动保存失败: ${tab.title}, 错误: $e');
        }
      }

      // 设定图谱/笔记图谱自动保存
      if (tab.type == EditorTabType.settingGraph) {
        try {
          final state = tab.editorKey.currentState;
          // 拖动中不做主线程序列化与全局刷新，延后一秒重试
          if (state is SettingGraphEditorState && state.isDraggingCard) {
            triggerAutoSave(recordActivity: false);
            continue;
          }
          if (await _saveGraphTab(tab)) savedAny = true;
        } catch (e) {
          debugPrint('自动保存图谱失败: ${tab.title}, 错误: $e');
        }
      }

      // 大纲/笔记类型自动保存
      if (tab.type == EditorTabType.settings) {
        try {
          if (await _saveOutlineTab(tab)) savedAny = true;
        } catch (e) {
          debugPrint('自动保存大纲失败: ${tab.title}, 错误: $e');
        }
      }
    }

    if (savedAny) notifyListeners();
  }

  /// 立即执行自动保存（用于窗口关闭前等场景）
  ///
  /// 取消防抖定时器，直接执行保存
  Future<void> flushAutoSave() async {
    _autoSaveTimer?.cancel();
    await _performAutoSave();
  }

  // ================= 码字会话回调方法 =================

  /// 跨天回调：重置所有章节与设定项标签页的码字基线
  ///
  /// 新一天开始后，已打开标签页的旧基线失效（昨日内容已成"旧内容"），
  /// 以当前字数重新作为基线，避免删除昨日内容被错误计入今日码字。
  void _onSessionDayChanged() {
    for (final tab in _openedTabs) {
      if (tab.type == EditorTabType.chapter) {
        tab.updateWordCount();
        tab.sessionBaselineWordCount = tab.wordCount;
        tab.recordedSessionWords = 0;
      } else if (tab.type == EditorTabType.settings &&
          !tab.isNote &&
          tab.sessionBaselineInitialized) {
        // 设定项字数由大纲编辑器持续上报，直接以当前字数重置基线
        tab.sessionBaselineWordCount = tab.wordCount;
        tab.recordedSessionWords = 0;
      }
    }
  }

  /// 持久化完成回调：统计写入数据库后通知首页/书架刷新
  ///
  /// 由 WritingSessionTracker 在字数或时长落库后触发。
  /// 这里只是统计数据变化，正文并未改动，因此不触发云同步
  void _onSessionFlushed() {
    _notifyBookshelfRefresh(contentChanged: false);
  }

  /// 初始化码字会话追踪器
  ///
  /// 由 [WorkspaceProvider.initialize] 在书籍加载完成后调用，
  /// 加载今日码字数据并注册跨天与持久化回调。
  Future<void> _initSessionTracker() async {
    if (_currentBook == null) return;

    _sessionTracker = WritingSessionTracker();
    // 设定图谱与笔记的编辑不计入码字统计与码字时长
    _sessionTracker!.isStatsSuppressed =
        () => currentTab?.type == EditorTabType.settingGraph || (currentTab?.isNote ?? false);
    await _sessionTracker!.init(_currentBook!.uuid);
    // 注册跨天与持久化回调
    _sessionTracker!.onDayChanged = _onSessionDayChanged;
    _sessionTracker!.onFlushed = _onSessionFlushed;
  }

  // ================= 备份恢复方法 =================

  /// 从备份内容恢复当前标签页
  ///
  /// 章节类型：将内容写入文本控制器
  /// 大纲类型：恢复正文，并还原备份中的关键词、关联、备注、图片与表格
  /// [backupFilePath] 备份文件路径，用于定位伴生数据
  /// 标记为已修改
  Future<void> restoreFromBackup(
    String content, {
    String? backupFilePath,
  }) async {
    final tab = currentTab;
    if (tab == null) return;

    // 章节类型：通过文本控制器恢复
    if (tab.type == EditorTabType.chapter && tab.textController != null) {
      // 程序化改写全文，不产生编辑事件
      NovelEditorState.runSilently(() {
        tab.textController!.text = content;
        tab.textController!.selection =
            CodeLineSelectionUtils.collapsedSelection(content, content.length);
      });
      tab.isModified = true;
      tab.updateWordCount();
      // 恢复后内容已变化，触发自动保存
      triggerAutoSave();
      notifyListeners();
      return;
    }

    // 大纲类型：恢复伴生文件后解析正文，并重新加载伴生数据
    if (tab.type == EditorTabType.settings) {
      final state = tab.editorKey.currentState;
      if (state is OutlineEditorState) {
        if (backupFilePath != null) {
          await BackupService.instance.restoreBackupCompanion(
            backupFilePath: backupFilePath,
            settingItemFilePath: getTabFilePath(tab),
          );
        }
        state.parseFromText(content);
        await state.reloadCompanionData();
        if (tab.isNote) {
          final path = getTabFilePath(tab);
          _noteMainBaselines[tab.id] = content;
          _noteCompanionBaselines[tab.id] = path == null
              ? ''
              : await OutlineCompanionStore.instance.readCanonical(path);
          _noteTitleBaselines[tab.id] = tab.title;
          _noteConflictTabIds.remove(tab.id);
          _noteConflictMessages.remove(tab.id);
        }
        tab.isModified = true;
        // 恢复后内容已变化，触发自动保存
        triggerAutoSave();
        notifyListeners();
      }
    }
  }

  /// 从备份恢复到指定章节/大纲（用于备份预览标签页的恢复操作）
  ///
  /// 查找原始章节或大纲标签页并替换其内容，如果标签页未打开则不执行操作；
  /// 大纲类型会连同备份中的伴生数据一起还原。
  Future<void> restoreBackupToChapter(
    String content,
    String chapterTitle, {
    String? backupFilePath,
    bool isNote = false,
  }) async {
    // 优先查找匹配标题的章节标签页（笔记不涉及章节）
    final chapterIndex = isNote
        ? -1
        : _openedTabs.indexWhere(
            (t) => t.type == EditorTabType.chapter && t.title == chapterTitle,
          );

    if (chapterIndex != -1) {
      final chapterTab = _openedTabs[chapterIndex];
      if (chapterTab.textController != null) {
        // 程序化改写全文，不产生编辑事件
        NovelEditorState.runSilently(() {
          chapterTab.textController!.text = content;
          chapterTab.textController!.selection =
              CodeLineSelectionUtils.collapsedSelection(
                content,
                content.length,
              );
        });
        chapterTab.isModified = true;
        chapterTab.updateWordCount();
      }

      // 恢复后内容已变化，触发自动保存
      triggerAutoSave();

      // 如果当前标签页不是被恢复的章节，跳转到该标签页
      if (_currentTabIndex != chapterIndex) {
        _currentTabIndex = chapterIndex;
        refreshFindIfVisible(resetIndex: true);
      }
      notifyListeners();
      return;
    }

    // 未找到章节标签页时，查找匹配标题的大纲/笔记标签页
    final outlineIndex = _openedTabs.indexWhere(
      (t) =>
          t.type == EditorTabType.settings &&
          t.isNote == isNote &&
          t.title == chapterTitle,
    );

    if (outlineIndex == -1) return;

    final outlineTab = _openedTabs[outlineIndex];
    final state = outlineTab.editorKey.currentState;
    if (state is OutlineEditorState) {
      if (backupFilePath != null) {
        await BackupService.instance.restoreBackupCompanion(
          backupFilePath: backupFilePath,
          settingItemFilePath: getTabFilePath(outlineTab),
        );
      }
      state.parseFromText(content);
      await state.reloadCompanionData();
      if (outlineTab.isNote) {
        final path = getTabFilePath(outlineTab);
        _noteMainBaselines[outlineTab.id] = content;
        _noteCompanionBaselines[outlineTab.id] = path == null
            ? ''
            : await OutlineCompanionStore.instance.readCanonical(path);
        _noteTitleBaselines[outlineTab.id] = outlineTab.title;
        _noteConflictTabIds.remove(outlineTab.id);
        _noteConflictMessages.remove(outlineTab.id);
      }
      outlineTab.isModified = true;
    }

    // 恢复后内容已变化，触发自动保存
    triggerAutoSave();

    // 如果当前标签页不是被恢复的大纲，跳转到该标签页
    if (_currentTabIndex != outlineIndex) {
      _currentTabIndex = outlineIndex;
      refreshFindIfVisible(resetIndex: true);
    }

    notifyListeners();
  }

  // ================= 资源释放 =================

  /// 释放编辑器域持有的资源
  ///
  /// 由 [WorkspaceProvider.dispose] 调用，释放自动保存定时器、
  /// 会话追踪器、备份计时器与所有标签页资源。
  void disposeEditorResources() {
    // 取消自动保存定时器
    _autoSaveTimer?.cancel();
    // 取消查找结果刷新定时器
    _findRefreshTimer?.cancel();

    // 释放码字会话追踪器（内部会 flush 剩余字数与时长）
    _sessionTracker?.dispose();

    // 停止所有备份计时器
    BackupService.instance.stopAllBackupTimers();

    // 释放所有标签页的资源（文本控制器、撤销管理器等）
    for (final tab in _openedTabs) {
      tab.textController?.dispose();
    }
    _openedTabs.clear();

    // 释放字数统计通知器与撤销/恢复可用状态通知器
    wordCountNotifier.dispose();
    editHistoryNotifier.dispose();
    outlineViewModeNotifier.dispose();
  }
}

/// 全文搜索行的附加归属信息
///
/// 记录备注/表格所属节点，或图谱卡片命中的字段与原文。
class _SearchLineMeta {
  const _SearchLineMeta({this.nodeKey, this.label, this.keyword});

  final String? nodeKey;
  final String? label;
  final String? keyword;
}
