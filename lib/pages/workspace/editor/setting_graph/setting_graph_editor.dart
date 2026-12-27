import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/models/app_settings.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/cache_services/custom_color_cache_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';
import 'package:quick_write/core/services/workspace/setting_graph_store.dart';
import 'package:quick_write/core/services/workspace/setting_image_service.dart';
import 'package:quick_write/core/utils/clipboard_state_cache.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/html_to_markdown.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/rich_clipboard.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/workspace/editor/utils/drag_cursor.dart';
import 'package:quick_write/pages/workspace/editor/utils/shortcut_catalog.dart';
import 'package:quick_write/pages/workspace/editor/widgets/editor_shortcut_panel.dart';
import 'package:quick_write/pages/workspace/editor/widgets/editor_top_bar.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_palette.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_swatch_menu.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_editor_widgets.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'setting_graph_auto_size.dart';
import 'setting_graph_clipboard.dart';
import 'setting_graph_collapse_animation.dart';
import 'setting_graph_comment_view.dart';
import 'setting_graph_edit_dialog.dart';
import 'setting_graph_import_dialog.dart';
import 'setting_graph_localizations.dart';
import 'setting_graph_node.dart';
import 'setting_graph_node_card.dart';
import 'setting_graph_node_sketch.dart';
import 'setting_graph_outline_data.dart';
import 'setting_graph_search.dart';
import 'setting_graph_settings_card.dart';
import 'setting_graph_text_editor.dart';

/// 设定图谱编辑器
class SettingGraphEditor extends StatefulWidget {
  const SettingGraphEditor({
    super.key,
    required this.filePath,
    required this.title,
    this.isNote = false,
    this.onFileLoaded,
    this.onContentChanged,
    this.onContentLoaded,
    this.onNodeCountChanged,
    this.onSave,
  });

  /// 图谱数据文件绝对路径
  final String filePath;

  /// 图谱名称（标签页标题）
  final String title;

  /// 是否为全局笔记图谱（引入内容与来源跳转仅作用于笔记作用域）
  final bool isNote;

  /// 图谱文件加载完成回调（文件原始文本），供笔记工作台记录文件基线
  final void Function(String content)? onFileLoaded;

  /// 图谱内容变化回调
  final VoidCallback? onContentChanged;

  /// 图谱载入完成回调，供外部等待内容就绪（如全文搜索跳转）
  final VoidCallback? onContentLoaded;

  /// 节点数量变化回调，用于状态栏显示
  final ValueChanged<int>? onNodeCountChanged;

  /// 保存回调，由工作台保存当前标签页
  final Future<bool> Function()? onSave;

  @override
  State<SettingGraphEditor> createState() => SettingGraphEditorState();
}

/// 图谱编辑器状态，对外提供保存与撤销重做入口
class SettingGraphEditorState extends State<SettingGraphEditor>
    with TickerProviderStateMixin, WidgetsBindingObserver
    implements SettingGraphSearchHost {
  late final NodeEditorController _controller;

  /// 剪贴板是否有可粘贴内容的缓存，供右键菜单与移动端按钮同步读取
  bool _canPasteNow = true;
  bool _isCheckingPaste = false;

  /// 卡片折叠与展开时的高度过渡
  late final SettingGraphCollapseAnimation _collapseAnimation;

  Size _viewportSize = Size.zero;
  bool _isLoading = true;
  String? _loadError;

  /// 最近一次保存失败的原因
  String? _saveError;

  /// 本次会话中出现过的图片文件名，保存时据此清理已不再引用的图片
  final Set<String> _trackedImageFileNames = {};

  /// 载入图谱期间抑制「已修改」标记
  bool _suppressDirty = true;

  /// 是否正在拖动卡片，期间合并内容变更通知
  bool _isDraggingCard = false;
  bool _cardContentDirty = false;
  bool _needInitialFit = false;

  /// 新建节点的错位序号，避免连续添加时完全重叠
  int _placementSeed = 0;

  /// 是否处于节点内联编辑事务中
  bool _nodeEditActive = false;

  /// 是否正在编辑注释
  bool _commentEditing = false;

  /// 正在编辑的注释 ID
  String? _commentEditingId;

  /// 弹窗编辑是否已打开，避免同一次点击重复触发
  bool _editDialogOpen = false;

  /// 画布状态，供宿主把焦点交还给卡片
  final GlobalKey<NodeEditorState> _canvasKey = GlobalKey<NodeEditorState>();

  /// 是否处于透明度拉条事务中
  bool _opacityEditActive = false;

  /// 上一次上报的节点数，避免拖动时反复通知状态栏
  int _lastNodeCount = -1;

  /// 上一次处理通知时的图谱修订号，用于识别真正的内容变化
  int _lastContentRevision = -1;

  /// 上一次处理通知时的选区版本号
  int _lastSelectionRevision = -1;

  /// 移动端选中的锚点，null 表示未选中
  PortRef? _selectedPort;

  /// 是否处于批量选择模式（仅卡片可多选）
  bool _isBatchSelectionMode = false;

  /// 批量选择模式下选中的卡片 ID
  final Set<String> _batchSelectedIds = <String>{};

  /// 选中态版本号，供移动端底部快捷栏刷新
  final ValueNotifier<int> _selectionChange = ValueNotifier<int>(0);

  /// 二级快捷栏是否展开，供右下角浮层避让
  final ValueNotifier<bool> _secondaryPanelVisible = ValueNotifier<bool>(false);

  /// 图谱节点 ID → 引用的大纲内容
  final Map<String, SettingGraphOutlineNode> _sourcePreviews = {};

  /// 来源预览加载序号，用于丢弃过期结果
  int _sourcePreviewRequest = 0;

  /// 图谱导航面板的尺寸、显示项等状态
  late final MinimapController _minimapController;

  /// 拖拽/平移时使用的抓取光标
  MouseCursor _dragCursor = DragCursor.current;

  /// 设置入口按钮，用于定位设置卡片
  final GlobalKey _settingsButtonKey = GlobalKey();
  bool _isSettingsCardVisible = false;

  // 一次性引导：画布内的透明定位区，卡片处于草图模式时也能定位
  final GlobalKey _guideCardKey = GlobalKey();
  final GlobalKey _guideHeaderKey = GlobalKey();
  final GlobalKey _guidePortKey = GlobalKey();
  final GlobalKey _importGuideCardKey = GlobalKey();
  Rect? _cardGuideRect;
  Rect? _headerGuideRect;
  Rect? _portGuideRect;
  Rect? _importGuideRect;
  bool _guideCardHasHeader = false;
  bool _baseGuidesPrepared = false;
  bool _importGuidePrepared = false;
  bool _preparingGuides = false;
  final List<GuideHandle> _guideHandles = <GuideHandle>[];

  /// 低缩放下的卡片草图配置，按主题与字号缓存，避免每帧重建导致草图失效
  NodeSketches? _sketches;
  (ColorScheme, String, double)? _sketchesKey;

  /// 快捷键侧边栏的宽度
  static const double _shortcutPanelWidth = 320;

  /// 快捷键侧边栏是否可见
  bool _isShortcutPanelVisible = false;

  /// 当前查找或全文搜索的命中位置，供卡片高亮关键词
  final ValueNotifier<SettingGraphSearchHit?> _searchHit =
      ValueNotifier<SettingGraphSearchHit?>(null);

  /// 当前高亮的来源面板，面板关闭后据此清除高亮
  SettingGraphSearchHitSource? _searchHitSource;

  /// 工作台状态，用于监听查找替换与全文搜索面板的开关
  late final WorkspaceProvider _provider;

  /// 请求注释卡片进入编辑的信号
  final SettingGraphCommentEditRequest _commentEditRequest =
      SettingGraphCommentEditRequest();

  @override
  void initState() {
    super.initState();
    _controller = NodeEditorController(definitions: settingGraphDefinitions);
    _collapseAnimation = SettingGraphCollapseAnimation(
      vsync: this,
      controller: _controller,
    );
    _controller.snapToGrid = SettingsService.instance.settingGraphSnapToGrid;
    _minimapController = MinimapController();
    _controller.layout.onMeasured = _handleLayoutMeasured;
    _controller.history.onJump = _handleHistoryJump;
    _controller.addListener(_handleGraphChanged);
    _controller.clipboard.onFragmentCopied = _handleFragmentCopied;
    _controller.clipboard.externalCanPaste = () => _canPasteNow;
    WidgetsBinding.instance.addObserver(this);
    _provider = context.read<WorkspaceProvider>();
    _provider.addListener(_syncSearchHitVisibility);
    SettingsService.instance.addListener(_handleSettingsChanged);
    DragCursor.notifier.addListener(_handleDragCursorChanged);
    unawaited(DragCursor.load());
    _configureProject();
    _loadGraph();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_refreshCanPaste());
    });
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state != AppLifecycleState.resumed) _flushCardContentDirty();
    if (state == AppLifecycleState.resumed && mounted) {
      unawaited(_refreshCanPaste());
    }
  }

  @override
  void didUpdateWidget(covariant SettingGraphEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) _configureProject();
  }

  void _configureProject() {
    _controller.project.source = () async {
      final Map<String, Object?>? json =
          await SettingGraphStore.instance.readJson(widget.filePath);
      if (json == null) return null;
      return SettingGraphStore.instance.withCurrentViewport(json);
    };
    _controller.project.sink = (json) =>
        SettingGraphStore.instance.writeJson(widget.filePath, json);
  }

  @override
  void dispose() {
    _flushCardContentDirty();
    WidgetsBinding.instance.removeObserver(this);
    for (final GuideHandle handle in _guideHandles) {
      handle.dismiss();
    }
    if (_nodeEditActive) _controller.history.commitTransaction();
    _controller.history.onJump = null;
    _controller.removeListener(_handleGraphChanged);
    _collapseAnimation.dispose();
    _provider.removeListener(_syncSearchHitVisibility);
    SettingsService.instance.removeListener(_handleSettingsChanged);
    DragCursor.notifier.removeListener(_handleDragCursorChanged);
    _minimapController.dispose();
    _commentEditRequest.dispose();
    _searchHit.dispose();
    _selectionChange.dispose();
    _secondaryPanelVisible.dispose();
    _controller.dispose();
    super.dispose();
  }

  /// 抓取光标加载完成后刷新拖拽样式
  void _handleDragCursorChanged() {
    if (!mounted) return;
    setState(() => _dragCursor = DragCursor.current);
  }

  /// 设置变化后同步吸附状态并刷新画布
  void _handleSettingsChanged() {
    _controller.snapToGrid = SettingsService.instance.settingGraphSnapToGrid;
    if (mounted) setState(() {});
  }

  // ================= 对外入口 =================

  bool get canUndo => _controller.history.canUndo;

  bool get canRedo => _controller.history.canRedo;

  /// 图谱是否已载入完成
  bool get isReady => !_isLoading && _loadError == null;

  /// 图谱是否已载入结束（读取失败时同样为 true）
  bool get isLoadCompleted => !_isLoading;

  /// 定位并选中指定节点
  ///
  /// 节点 ID 失效时按标题兜底；找不到节点返回 false。
  bool revealNode(String nodeId, {String title = ''}) {
    if (!isReady) return false;
    final GraphNode? node = _findRevealNode(nodeId, title);
    if (node == null) return false;

    _controller.selection.selectNodes({node.id});
    _centerOnNode(node.id);
    return true;
  }

  /// 按 ID 查找节点，失败时按标题匹配
  GraphNode? _findRevealNode(String nodeId, String title) {
    final GraphNode? node = _controller.graph.nodes[nodeId];
    if (node != null) return node;

    final String target = title.trim();
    if (target.isEmpty) return null;
    for (final GraphNode candidate in _controller.graph.nodes.values) {
      if (settingGraphNodeTitle(candidate).trim() == target) return candidate;
    }
    return null;
  }

  /// 将视图移到节点上，画布尚未测量时等一帧
  void _centerOnNode(String nodeId) {
    if (_viewportSize.isEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _viewportSize.isEmpty) return;
        _controller.camera.centerOnNode(nodeId, _viewportSize);
      });
      return;
    }
    _controller.camera.centerOnNode(nodeId, _viewportSize);
  }

  /// 卡片内文本、样式、光标的撤销栈，与画布历史分开
  final SettingGraphTextUndoManager _textUndo = SettingGraphTextUndoManager();

  /// 待下发的文本恢复状态
  final Map<String, SettingGraphTextSnapshot> _textRestore = {};

  /// 弹窗编辑结束后待回显的预览位置
  final Map<String, int> _previewScrollOffsets = {};

  /// 预览定位请求版本号，递增即触发卡片重新定位
  int _previewScrollVersion = 0;

  /// 历史变化后递增，强制卡片内输入框同步节点数据
  int _historyVersion = 0;

  int get historyVersion => _historyVersion;

  void undo() {
    // 卡片内编辑的事务尚未提交，先收拢成一条记录再回退
    final bool wasEditing = _nodeEditActive;
    if (wasEditing) _endNodeEdit();
    if (_controller.history.canUndo) _controller.history.undo();
    if (wasEditing) _beginNodeEdit();
    _notifyHistoryState();
  }

  void redo() {
    final bool wasEditing = _nodeEditActive;
    if (wasEditing) _endNodeEdit();
    if (_controller.history.canRedo) _controller.history.redo();
    if (wasEditing) _beginNodeEdit();
    _notifyHistoryState();
  }

  /// 所有图谱历史跳转的统一后续处理，覆盖画布快捷键与右键菜单
  void _handleHistoryJump(NodeGraph before, NodeGraph after) {
    _selectChangedTargets(before, after);
    _afterHistoryJump();
  }

  /// 撤销/恢复后选中变动对象，让用户看到改动落点
  void _selectChangedTargets(NodeGraph before, NodeGraph after) {
    final Set<String> nodeIds = <String>{
      for (final MapEntry<String, GraphNode> entry in after.nodes.entries)
        if (before.nodes[entry.key] != entry.value) entry.key,
      for (final String id in before.nodes.keys)
        if (!after.nodes.containsKey(id)) id,
    };
    if (nodeIds.isNotEmpty) {
      _controller.selection.selectNodes(nodeIds);
      return;
    }

    // 只改了连线时选中连线本身，已移除的连线无需选中
    bool first = true;
    for (final MapEntry<String, NodeConnection> entry
        in after.connections.entries) {
      if (before.connections[entry.key] == entry.value) continue;
      _controller.selection.selectConnection(entry.key, additive: !first);
      first = false;
    }
  }

  /// 画布历史回退后，卡片内的文本历史已失效
  void _afterHistoryJump() {
    _textUndo.clearAll();
    _textRestore.clear();
    _historyVersion++;
    // 撤销/恢复可能改回卡片的显隐、颜色等状态，快捷栏需要重新读取
    _notifySelectionChanged();
    if (mounted) setState(() {});
  }

  void _handleTextUndo(String nodeId) {
    final SettingGraphTextSnapshot? state = _textUndo.undo(nodeId);
    if (state != null) _applyTextRestore(nodeId, state);
  }

  void _handleTextRedo(String nodeId) {
    final SettingGraphTextSnapshot? state = _textUndo.redo(nodeId);
    if (state != null) _applyTextRestore(nodeId, state);
  }

  void _applyTextRestore(String nodeId, SettingGraphTextSnapshot state) {
    final GraphNode? node = _controller.graph.nodes[nodeId];
    if (node == null) return;
    _updateTextContent(node, state.text);
    _textRestore[nodeId] = state;
    _historyVersion++;
    if (mounted) setState(() {});
    _notifyHistoryState();
  }

  void _notifyHistoryState() {
    if (!mounted) return;
    context.read<WorkspaceProvider>().notifyEditHistoryChanged();
  }

  /// 保存并在失败时给出提示
  Future<void> _handleSave() async {
    _saveError = null;
    final bool success = await (widget.onSave?.call() ?? saveNow());
    if (!mounted || success) return;
    SnackBarService.show(context, '保存失败：${_saveError ?? '未知错误'}');
  }

  /// 立即保存图谱，返回是否成功
  Future<bool> saveNow() async {
    _flushCardContentDirty();
    if (_isLoading) {
      _saveError = '图谱尚未载入完成';
      return false;
    }
    if (_loadError != null) {
      _saveError = _loadError;
      return false;
    }
    final bool success = await SettingGraphStore.instance.write(
      widget.filePath,
      GraphDocument(
        graph: _controller.graph,
        viewport: _controller.camera.viewport,
      ),
    );
    if (success) {
      _saveError = null;
      _controller.project.markSaved();
      await _cleanupImages();
    } else {
      _saveError = SettingGraphStore.instance.lastWriteError ?? '文件写入失败';
    }
    return success;
  }

  /// 清理保存后不再被引用、且无需撤销恢复的图片文件
  Future<void> _cleanupImages() async {
    if (_trackedImageFileNames.isEmpty) return;
    final Set<String> referenced = _referencedImageFileNames(_controller.graph);
    _trackedImageFileNames.addAll(referenced);
    final Set<String> unresolved = _trackedImageFileNames.difference(referenced);
    if (unresolved.isEmpty) return;

    final Set<String> retained = _retainedImageFileNames();
    final List<String> candidates = [
      for (final String name in unresolved)
        if (!retained.contains(name)) name,
    ];
    if (candidates.isEmpty) return;

    _trackedImageFileNames.removeAll(candidates);
    await SettingImageService.instance.deleteImages(
      settingItemFilePath: widget.filePath,
      imageFileNames: candidates,
    );
  }

  /// 收集图谱中节点引用的图片文件名
  Set<String> _referencedImageFileNames(NodeGraph graph) {
    final Set<String> result = {};
    for (final GraphNode node in graph.nodes.values) {
      final String name = settingGraphNodeImageFileName(node);
      if (name.isNotEmpty) result.add(name);
    }
    return result;
  }

  /// 收集撤销/重做历史快照中引用的图片文件名
  Set<String> _retainedImageFileNames() {
    final Set<String> result = {};
    for (final NodeGraph snapshot in _controller.history.snapshots) {
      result.addAll(_referencedImageFileNames(snapshot));
    }
    return result;
  }

  /// 重新从磁盘载入图谱（放弃本地修改，用于多窗口冲突处理）
  Future<void> reloadFromDisk() async {
    if (_nodeEditActive) _endNodeEdit();
    _textUndo.clearAll();
    _textRestore.clear();
    _historyVersion++;
    _controller.selection.clear();
    await _loadGraph();
    if (mounted) setState(() {});
  }

  // ================= 载入与保存 =================

  Future<void> _loadGraph() async {
    _clearSearchHit();
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final GraphDocument document = await SettingGraphStore.instance.read(
        widget.filePath,
      );
      String rawContent = '';
      try {
        final File file = File(widget.filePath);
        if (await file.exists()) rawContent = await file.readAsString();
      } catch (_) {}
      if (!mounted) return;
      final GraphDocument prepared = await _withImageAspectRatios(
        _withCommentWidths(document),
      );
      if (!mounted) return;

      _suppressDirty = true;
      _controller.project.open(prepared);
      _suppressDirty = false;
      _trackedImageFileNames
        ..clear()
        ..addAll(_referencedImageFileNames(prepared.graph));
      _lastContentRevision = _controller.revision;
      _notifyNodeCount();
      unawaited(_refreshSourcePreviews());

      setState(() {
        _isLoading = false;
        _needInitialFit = prepared.viewport == null;
      });
      _scheduleInitialFit();
      widget.onFileLoaded?.call(rawContent);
      widget.onContentLoaded?.call();
    } catch (e) {
      debugPrint('载入设定图谱失败: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = '图谱读取失败';
      });
    }
  }

  /// 载入时按注释字数收紧卡片宽度，不写入历史
  GraphDocument _withCommentWidths(GraphDocument document) {
    final List<GraphNode> updated = <GraphNode>[];
    for (final GraphNode node in document.graph.nodes.values) {
      if (!NodeComment.isComment(node)) continue;
      final double width = settingGraphCommentWidthForText(
        NodeComment.textOf(node),
      );
      if ((node.width - width).abs() <= 0.5) continue;
      updated.add(node.copyWith(width: width));
    }
    if (updated.isEmpty) return document;
    return document.copyWith(graph: document.graph.putNodes(updated));
  }

  /// 旧图谱的图片节点没有比例数据，载入时补齐，让卡片能跟随图片比例
  Future<GraphDocument> _withImageAspectRatios(GraphDocument document) async {
    final List<GraphNode> updated = [];
    for (final GraphNode node in document.graph.nodes.values) {
      if (SettingGraphNodeType.fromValue(node.type) !=
          SettingGraphNodeType.image) {
        continue;
      }
      if (settingGraphNodeImageAspectRatio(node) != null) continue;

      final String fileName = settingGraphNodeImageFileName(node);
      if (fileName.isEmpty) continue;
      final String? path = BookFolderService.settingImageFilePath(
        widget.filePath,
        fileName,
      );
      if (path == null) continue;

      final double? ratio = await _readImageAspectRatio(path);
      if (ratio != null) {
        updated.add(
          node.withData({'imageAspectRatio': ratio}).withMinHeight(null),
        );
      }
    }
    if (updated.isEmpty) return document;
    return document.copyWith(graph: document.graph.putNodes(updated));
  }

  /// 图谱有未保存修改时通知工作台
  void _handleGraphChanged() {
    _syncSelectionState();
    _notifyNodeCount();
    // 折叠过渡逐帧改写高度，结束后再统一通知内容变化
    if (_collapseAnimation.isAnimating) return;
    // 相机平移、缩放与选中态变化不改变修订号，不属于内容变化；
    // 忽略它们可避免拖动画布时反复触发查找刷新与自动保存而掉帧
    final int revision = _controller.revision;
    if (revision == _lastContentRevision) return;
    _lastContentRevision = revision;
    _trackedImageFileNames.addAll(_referencedImageFileNames(_controller.graph));
    _scheduleGuidesIfNeeded();
    if (_suppressDirty || _isLoading) return;
    if (_isDraggingCard) {
      _cardContentDirty = true;
      return;
    }
    if (_controller.project.isDirty) widget.onContentChanged?.call();
  }

  void _handleCardDragStart() {
    _isDraggingCard = true;
  }

  void _handleCardDragEnd() {
    if (!_isDraggingCard) return;
    _isDraggingCard = false;
    _flushCardContentDirty();
  }

  /// Ctrl/Cmd 拖动时复制原位副本，交还副本 ID 供画布继续拖动
  Set<String> _duplicateNodesForDrag(Set<String> ids) {
    final Set<String> copies = _controller.clipboard.copyNodes(ids);
    if (copies.isEmpty) return copies;
    _trackedImageFileNames.addAll(_referencedImageFileNames(_controller.graph));
    unawaited(_refreshSourcePreviews());
    _notifySelectionChanged();
    return copies;
  }

  void _flushCardContentDirty() {
    if (!_cardContentDirty) return;
    _cardContentDirty = false;
    if (_suppressDirty || _isLoading) return;
    if (_controller.project.isDirty) widget.onContentChanged?.call();
  }

  // ================= 一次性引导 =================

  /// 画布上出现卡片（或引入内容卡片）后准备对应引导
  void _scheduleGuidesIfNeeded() {
    if (_isLoading || _loadError != null || _preparingGuides) return;
    final Iterable<GraphNode> nodes = _controller.graph.nodes.values;
    final bool needBase = !_baseGuidesPrepared &&
        nodes.any((node) => node.type != NodeComment.type);
    final bool needImport = PlatformCapabilities.isMobile &&
        !_importGuidePrepared &&
        nodes.any(_isImportedCard);
    if (!needBase && !needImport) return;

    _preparingGuides = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) {
        _preparingGuides = false;
        return;
      }
      if (_canvasKey.currentContext?.findRenderObject() is! RenderBox) {
        _preparingGuides = false;
        return;
      }
      final GraphNode? guideCard = needBase ? _pickGuideCard() : null;
      final GraphNode? importCard = needImport ? _pickImportedCard() : null;
      if ((needBase && guideCard == null) ||
          (needImport && importCard == null)) {
        _preparingGuides = false;
        return;
      }
      final Rect? cardRect =
          guideCard == null ? null : _guideRectForCard(guideCard);
      final Rect? portRect =
          guideCard == null ? null : _guideRectForPort(guideCard);
      final Rect? importRect =
          importCard == null ? null : _guideRectForCard(importCard);
      if ((needBase && (cardRect == null || portRect == null)) ||
          (needImport && importRect == null)) {
        _preparingGuides = false;
        return;
      }
      setState(() {
        if (guideCard != null) {
          _cardGuideRect = cardRect;
          _headerGuideRect = _guideRectForHeader(guideCard);
          _portGuideRect = portRect;
          _guideCardHasHeader = _cardHasHeader(guideCard);
        }
        if (importRect != null) _importGuideRect = importRect;
      });
      // 等透明定位区完成布局后再入队，避免气泡找不到目标
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) {
          _preparingGuides = false;
          return;
        }
        if (needBase) {
          _baseGuidesPrepared = true;
          _showBaseGuides();
        }
        if (needImport) {
          _importGuidePrepared = true;
          _showImportGuide();
        }
        _preparingGuides = false;
      });
    });
  }

  GraphNode? _pickVisibleCard(Iterable<GraphNode> candidates) {
    final Rect visible =
        _controller.camera.viewport.visibleSceneRect(_viewportSize);
    for (final GraphNode node in candidates) {
      final Rect rect = node.position & _controller.layout.anchorSizeOf(node);
      if (rect.overlaps(visible)) return node;
    }
    return null;
  }

  GraphNode? _pickGuideCard() {
    final List<GraphNode> cards = _controller.graph.nodes.values
        .where((node) => node.type != NodeComment.type)
        .toList();
    if (cards.isEmpty) return null;
    GraphNode? picked = _pickVisibleCard(cards) ?? cards.first;
    if (PlatformCapabilities.isMobile && !_cardHasHeader(picked)) {
      picked = _pickVisibleCard(cards.where(_cardHasHeader)) ?? picked;
    }
    return picked;
  }

  GraphNode? _pickImportedCard() {
    final List<GraphNode> cards =
        _controller.graph.nodes.values.where(_isImportedCard).toList();
    if (cards.isEmpty) return null;
    return _pickVisibleCard(cards) ?? cards.first;
  }

  bool _cardHasHeader(GraphNode node) =>
      !settingGraphNodeChromeHidden(node) &&
      settingGraphNodeCardStyle(node) != SettingGraphCardStyle.minimal;

  bool _isImportedCard(GraphNode node) {
    final SettingGraphNodeType type = SettingGraphNodeType.fromValue(node.type);
    if (type == SettingGraphNodeType.text ||
        type == SettingGraphNodeType.image) {
      return false;
    }
    return settingGraphNodeSourceId(node).isNotEmpty;
  }

  /// 引导定位区都用画布局部坐标计算，卡片处于草图模式时同样可用
  Rect _guideRectForCard(GraphNode node) =>
      _controller.camera.viewport.sceneRectToScreen(
        node.position & _controller.layout.anchorSizeOf(node),
      );

  Rect _guideRectForHeader(GraphNode node) {
    final Rect card = node.position & _controller.layout.anchorSizeOf(node);
    final double height = _cardHasHeader(node)
        ? settingGraphCardHeaderHeight + settingGraphCardDividerHeight
        : settingGraphDragGripHeight;
    return _controller.camera.viewport.sceneRectToScreen(
      Rect.fromLTWH(card.left, card.top, card.width, height),
    );
  }

  Rect? _guideRectForPort(GraphNode node) {
    final Offset? scene = _controller.layout.portPosition(
      PortRef(node.id, settingGraphOutputPort),
    );
    if (scene == null) return null;
    final Offset center = _controller.camera.viewport.toScreen(scene);
    return Rect.fromCircle(center: center, radius: 14);
  }

  Widget _guideTarget(GlobalKey key, Rect rect) => Positioned.fromRect(
        rect: rect,
        child: KeyedSubtree(key: key, child: const SizedBox.expand()),
      );

  void _showBaseGuides() {
    final List<({String id, GlobalKey key, String message})> steps =
        PlatformCapabilities.isMobile
            ? [
                (
                  id: 'mobile_setting_graph_drag_card',
                  key: _guideCardHasHeader ? _guideHeaderKey : _guideCardKey,
                  message: _guideCardHasHeader
                      ? '按住标题栏可以拖动卡片。'
                      : '按住卡片顶部的拖动条可以拖动卡片。',
                ),
                (
                  id: 'mobile_setting_graph_connect_ports',
                  key: _guidePortKey,
                  message: '拖动锚点到另一张卡片的锚点，即可将两张卡片连线。',
                ),
                (
                  id: 'mobile_setting_graph_move_port',
                  key: _guidePortKey,
                  message: '长按锚点可以移动锚点的位置。',
                ),
              ]
            : [
                (
                  id: 'desktop_setting_graph_double_click',
                  key: _guideCardKey,
                  message: '双击卡片可进入编辑，或跳转到对应的内容。',
                ),
                (
                  id: 'desktop_setting_graph_alt_port',
                  key: _guidePortKey,
                  message: '按住 Alt 拖动锚点，可以移动锚点位置。',
                ),
                (
                  id: 'desktop_setting_graph_h_chrome',
                  key: _guideHeaderKey,
                  message: '选中卡片后按 H，可隐藏标题栏和底边栏。',
                ),
              ];
    for (final ({String id, GlobalKey key, String message}) step in steps) {
      final GuideHandle? handle = AppGuide.showOnce(
        context: context,
        id: step.id,
        targetKey: step.key,
        message: step.message,
        title: '设定图谱',
      );
      if (handle != null) _guideHandles.add(handle);
    }
  }

  void _showImportGuide() {
    final GuideHandle? handle = AppGuide.showOnce(
      context: context,
      id: 'mobile_setting_graph_imported_jump',
      targetKey: _importGuideCardKey,
      message: '双击卡片内容区域，可跳转到对应的内容。',
      title: '设定图谱',
    );
    if (handle != null) _guideHandles.add(handle);
  }

  /// 节点数变化时通知工作台，用于底部状态栏展示
  void _notifyNodeCount() {
    final int count = _controller.graph.nodes.length;
    if (count == _lastNodeCount) return;
    _lastNodeCount = count;
    widget.onNodeCountChanged?.call(count);
  }

  /// 选区变化时本地通知移动端快捷栏，不触发整个工作台重建
  void _notifySelectionChanged() {
    _selectionChange.value++;
  }

  /// 是否正在拖动卡片
  bool get isDraggingCard => _isDraggingCard;

  /// 是否正在编辑卡片或注释文本
  bool get isEditingTextCard => _nodeEditActive || _commentEditing;

  void _beginCommentEdit(String id) {
    _commentEditingId = id;
    // 编辑态恢复旧逻辑：注释始终占满默认宽度，不再随字数伸缩
    final GraphNode? node = _controller.graph.nodes[id];
    if (node != null && NodeComment.isComment(node)) {
      _controller.setCommentText(
        id,
        NodeComment.textOf(node),
        width: NodeComment.defaultWidth,
      );
    }
    if (_commentEditing) return;
    _commentEditing = true;
    _notifySelectionChanged();
    _provider.notifySettingGraphSelectionChanged();
  }

  void _endCommentEdit() {
    if (!_commentEditing) return;
    final String? id = _commentEditingId;
    if (id != null) {
      final GraphNode? node = _controller.graph.nodes[id];
      if (node != null && NodeComment.isComment(node)) {
        final String text = NodeComment.textOf(node);
        _controller.setCommentText(
          id,
          text,
          width: settingGraphCommentWidthForText(text),
        );
      }
    }
    _commentEditing = false;
    _commentEditingId = null;
    _notifySelectionChanged();
    _provider.notifySettingGraphSelectionChanged();
  }

  /// 打开文本卡片的弹窗编辑，关闭后统一提交为一条历史记录
  Future<void> _openTextEditDialog(GraphNode node, int sourceOffset) async {
    if (_editDialogOpen || _isBatchSelectionMode) return;
    _editDialogOpen = true;
    _controller.selection.selectNode(node.id);
    _beginNodeEdit();
    try {
      await showSettingGraphEditDialog(
        context: context,
        title: '编辑文本',
        initialText: settingGraphNodeContentMarkdown(node),
        initialOffset: sourceOffset,
        onClosed: (caret) => _requestPreviewScroll(node.id, caret),
        onChanged: (markdown) {
          final GraphNode? current = _controller.graph.nodes[node.id];
          if (current != null) _updateTextContent(current, markdown);
        },
      );
    } finally {
      _editDialogOpen = false;
      _endNodeEdit();
    }
  }

  /// 弹窗关闭后让卡片预览定位到结束编辑时的光标处
  void _requestPreviewScroll(String nodeId, int offset) {
    if (!mounted) return;
    _previewScrollOffsets[nodeId] = offset;
    _previewScrollVersion++;
    setState(() {});
  }

  /// 打开注释的弹窗编辑
  Future<void> _openCommentEditDialog(GraphNode node) async {
    if (_editDialogOpen || _isBatchSelectionMode) return;
    _editDialogOpen = true;
    _controller.selection.selectNode(node.id);
    _beginCommentEdit(node.id);
    try {
      await showSettingGraphEditDialog(
        context: context,
        title: '编辑注释',
        initialText: NodeComment.textOf(node),
        hintText: '输入注释…',
        markdown: false,
        onChanged: (text) => _controller.setCommentText(node.id, text),
      );
    } finally {
      _editDialogOpen = false;
      _endCommentEdit();
      _controller.endCommentEdit();
    }
  }

  /// 底部提示胶囊的实测高度
  double _bottomHintMeasuredHeight = 0;

  /// 非输入态胶囊是否占据画布底部
  bool get _graphCapsuleVisible =>
      PlatformCapabilities.isMobile &&
      !isEditingTextCard &&
      (_selectedPort != null || _controller.selection.isNotEmpty);

  /// 在当前卡片输入框的光标处插入文本
  void insertTextIntoTextCard(String text, {int caretOffset = 0}) {
    final EditableTextState? editable = FocusManager.instance.primaryFocus
        ?.context
        ?.findAncestorStateOfType<EditableTextState>();
    final TextEditingController? controller = editable?.widget.controller;
    if (controller == null || text.isEmpty) return;
    final TextSelection selection = controller.selection;
    final int start = selection.isValid ? selection.start : controller.text.length;
    final int end = selection.isValid ? selection.end : controller.text.length;
    final String next =
        controller.text.substring(0, start) + text + controller.text.substring(end);
    final int caret = (start + caretOffset).clamp(0, next.length);
    controller.value = controller.value.copyWith(
      text: next,
      selection: TextSelection.collapsed(offset: caret),
    );
    final String? commentId = _commentEditingId;
    if (commentId != null) _controller.setCommentText(commentId, next);
  }

  /// 结束卡片文本编辑，把焦点交还画布
  void finishTextCardEditing() {
    FocusManager.instance.primaryFocus?.unfocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _canvasKey.currentState?.requestCanvasFocus();
    });
  }

  /// 选区或锚点变化时刷新移动端快捷栏，并丢弃失效的锚点选中态
  void _syncSelectionState() {
    // 批量模式下画布手势产生的非卡片选区一律回落到批量选区
    if (_isBatchSelectionMode) {
      final NodeEditorSelection selection = _controller.selection;
      final bool sameNodes =
          selection.nodeIds.length == _batchSelectedIds.length &&
          selection.nodeIds.every(_batchSelectedIds.contains);
      if (!sameNodes ||
          selection.connectionIds.isNotEmpty ||
          selection.groupIds.isNotEmpty) {
        _controller.selection.selectNodes(_batchSelectedIds);
      }
    }

    bool changed = false;
    final int selectionRevision = _controller.selection.revision;
    if (selectionRevision != _lastSelectionRevision) {
      _lastSelectionRevision = selectionRevision;
      changed = true;
    }

    final PortRef? port = _selectedPort;
    if (port != null) {
      final GraphNode? node = _controller.graph.nodes[port.nodeId];
      // 选中其它对象或锚点已被删除时，锚点选中态不再有意义
      if (node == null ||
          node.portById(port.portId) == null ||
          _controller.selection.isNotEmpty) {
        _selectedPort = null;
        changed = true;
        if (mounted) setState(() {});
      }
    }

    if (changed) _notifySelectionChanged();
  }

  void _handleLayoutMeasured() {
    if (_needInitialFit) _scheduleInitialFit();
  }

  /// 没有保存过视口时，等节点尺寸测量完成后适应画布
  void _scheduleInitialFit() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_needInitialFit) return;
      if (_viewportSize.isEmpty || _controller.layout.hasUnmeasuredNodes) {
        return;
      }
      _needInitialFit = false;
      _controller.camera.fitToContent(_viewportSize);
    });
  }

  // ================= 添加内容 =================

  /// 移动端底部胶囊与浮层预留高度
  static const double _mobilePlacementBottomInset = 72;

  /// 按内容尺寸计算落点，移动端在可见视口内居中，桌面端保留错位
  Offset _nextPlacement({Size? contentSize}) {
    final double width = _viewportSize.width;
    final double height = _viewportSize.height;
    if (width <= 0 || height <= 0) return Offset.zero;

    final ViewportTransform viewport = _controller.camera.viewport;
    if (!PlatformCapabilities.isMobile) {
      final Offset center = viewport.toScene(
        Offset(width / 2 - 134, height / 2 - 90),
      );
      final int index = _placementSeed++ % 6;
      return center + Offset(index * 26, index * 26);
    }

    final Size size = contentSize ?? const Size(
      settingGraphDefaultWidth,
      settingGraphDefaultHeight,
    );
    final double reservedBottom = _secondaryPanelVisible.value
        ? 122
        : _mobilePlacementBottomInset;
    final Rect visible = Rect.fromLTWH(
      8,
      8,
      math.max(1, width - 16),
      math.max(1, height - 8 - reservedBottom),
    );
    final Offset screenCenter = visible.center;

    // 内容超出可见区域时缩小视图，保证新建或粘贴的内容尽量完整可见
    final double fitted = math.min(
      visible.width / math.max(size.width, 1),
      visible.height / math.max(size.height, 1),
    );
    if (fitted < viewport.scale) {
      _controller.camera.setScale(
        math.max(fitted, _controller.camera.minScale),
        focalScreenPoint: screenCenter,
      );
    }
    final Offset sceneCenter = _controller.camera.viewport.toScene(screenCenter);
    return sceneCenter - Offset(size.width / 2, size.height / 2);
  }

  /// 新建卡片的初始尺寸，与节点创建时的默认宽高保持一致
  Size _newNodeSize({
    required SettingGraphNodeType type,
    double? width,
    double? height,
    double? imageAspectRatio,
  }) {
    final double nodeWidth = width ?? settingGraphDefaultWidth;
    if (height != null) return Size(nodeWidth, height);
    if (type == SettingGraphNodeType.image &&
        imageAspectRatio != null &&
        imageAspectRatio > 0) {
      return Size(
        nodeWidth,
        math.min(
          settingGraphImageCardHeight(
            width: nodeWidth,
            aspectRatio: imageAspectRatio,
            hasSource: true,
          ),
          settingGraphNodeMaxHeight,
        ),
      );
    }
    return Size(
      nodeWidth,
      type == SettingGraphNodeType.image ? 220 : settingGraphDefaultHeight,
    );
  }

  /// 剪贴板内容的整体尺寸，多张卡片按其包围盒计算
  Size _clipboardContentSize([GraphFragment? fragment]) {
    final GraphFragment? target = fragment ?? _controller.clipboard.buffer;
    if (target == null || target.graph.nodes.isEmpty) {
      return const Size(settingGraphDefaultWidth, settingGraphDefaultHeight);
    }
    double left = double.infinity;
    double top = double.infinity;
    double right = -double.infinity;
    double bottom = -double.infinity;
    for (final GraphNode node in target.graph.nodes.values) {
      final Size size = _controller.layout.sizeOf(node);
      left = math.min(left, node.position.dx);
      top = math.min(top, node.position.dy);
      right = math.max(right, node.position.dx + size.width);
      bottom = math.max(bottom, node.position.dy + size.height);
    }
    return Size(math.max(right - left, 1), math.max(bottom - top, 1));
  }

  /// 在编组范围内寻找不与现有成员重叠的落点，优先使用右键位置
  Offset _groupPlacement(NodeGroup group, Size size, {Offset? scenePosition}) {
    final Rect? frame = _controller.layout.boundsOfGroup(group);
    if (frame == null) return _nextPlacement(contentSize: size);

    const double gap = 28;
    final double left = frame.left + NodeGroup.padding.left;
    final double top = frame.top + NodeGroup.padding.top;
    final double right = frame.right - NodeGroup.padding.right;
    final double bottom = frame.bottom - NodeGroup.padding.bottom;
    final List<Rect> occupied = [
      for (final String id in group.nodeIds)
        if (_controller.graph.nodes[id] case final GraphNode node)
          node.rect(_controller.layout.sizeOf(node)),
    ];
    bool overlaps(Offset position) {
      final Rect rect = Rect.fromLTWH(
        position.dx,
        position.dy,
        size.width,
        size.height,
      );
      return occupied.any(rect.overlaps);
    }

    final List<Offset> candidates = <Offset>[];
    if (scenePosition != null) {
      candidates.add(
        Offset(
          math.max(scenePosition.dx - size.width / 2, left),
          math.max(scenePosition.dy - size.height / 2, top),
        ),
      );
    }
    candidates.add(Offset(right + gap, top));
    candidates.add(Offset(left, bottom + gap));
    for (final Offset candidate in candidates) {
      if (!overlaps(candidate)) return candidate;
    }
    for (int row = 0; row < 12; row++) {
      for (int col = 0; col < 12; col++) {
        final Offset candidate = Offset(
          left + col * (size.width + gap),
          top + row * (size.height + gap),
        );
        if (!overlaps(candidate)) return candidate;
      }
    }
    return Offset(right + gap, top);
  }

  void _addNode({
    required SettingGraphNodeType type,
    required String title,
    String content = '',
    String sourceId = '',
    String sourceLabel = '',
    String sourceNodeId = '',
    String sourceNodePath = '',
    int sourceParagraphIndex = -1,
    int sourceParagraphCount = 0,
    String imageFileName = '',
    double? imageAspectRatio,
    Offset? position,
    double? width,
    double? height,
    String? groupId,
  }) {
    final String id = _controller.nextId('node');
    final bool grouped =
        groupId != null && _controller.graph.groups.containsKey(groupId);
    if (grouped) _controller.history.beginTransaction();
    _controller.addNode(
      createSettingGraphNode(
        id: id,
        type: type,
        position:
            position ??
            _nextPlacement(
              contentSize: _newNodeSize(
                type: type,
                width: width,
                height: height,
                imageAspectRatio: imageAspectRatio,
              ),
            ),
        title: title,
        content: content,
        sourceId: sourceId,
        sourceLabel: sourceLabel,
        sourceNodeId: sourceNodeId,
        sourceNodePath: sourceNodePath,
        sourceParagraphIndex: sourceParagraphIndex,
        sourceParagraphCount: sourceParagraphCount,
        imageFileName: imageFileName,
        imageAspectRatio: imageAspectRatio,
        width: width,
        height: height,
      ),
    );
    if (grouped) {
      _controller.addNodeToGroup(id, groupId);
      _controller.history.commitTransaction();
    }
    unawaited(_refreshSourcePreviews());
  }

  Future<void> _handleImport([Offset? position, NodeGroup? group]) async {
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    final SettingGraphImportResult? result = await showSettingGraphImportDialog(
      context: context,
      provider: provider,
      isNote: widget.isNote,
    );
    if (result == null || !mounted) return;

    final Size? size = await _autoSizeForImport(result);
    if (!mounted) return;
    final Offset? placement = group == null
        ? position
        : _groupPlacement(
            group,
            _newNodeSize(
              type: result.type,
              width: size?.width,
              height: size?.height,
            ),
            scenePosition: position,
          );

    _addNode(
      type: result.type,
      title: result.title,
      content: result.content,
      sourceId: result.sourceId,
      sourceLabel: result.sourceLabel,
      sourceNodeId: result.sourceNodeId,
      sourceNodePath: result.sourceNodePath,
      sourceParagraphIndex: result.sourceParagraphIndex,
      sourceParagraphCount: result.sourceParagraphCount,
      position: placement,
      width: size?.width,
      height: size?.height,
      groupId: group?.id,
    );
  }

  /// 按引入的内容计算卡片初始尺寸，仅影响引入这一次，用户后续可自由调整
  Future<Size?> _autoSizeForImport(SettingGraphImportResult result) async {
    switch (result.type) {
      case SettingGraphNodeType.chapter:
        // 与正文卡片一致的行高
        final TextStyle style = settingGraphTextStyle(
          (Theme.of(context).textTheme.bodySmall ?? const TextStyle()).copyWith(
            height: 1.55,
          ),
        );
        return settingGraphAutoSizeForText(style, result.content);
      case SettingGraphNodeType.setting:
      case SettingGraphNodeType.outline:
        final SettingGraphOutlineNode? preview = await _readImportOutline(
          result,
        );
        if (preview == null) return null;
        return settingGraphAutoSizeForOutline(
          preview,
          showSelfContent: result.type == SettingGraphNodeType.outline,
        );
      case SettingGraphNodeType.text:
      case SettingGraphNodeType.image:
        return null;
    }
  }

  /// 读取引入的设定或节点的大纲快照，用于计算卡片尺寸
  Future<SettingGraphOutlineNode?> _readImportOutline(
    SettingGraphImportResult result,
  ) async {
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    final item = (widget.isNote ? provider.noteItems : provider.settingItems)
        .where((item) => item.uuid == result.sourceId)
        .firstOrNull;
    if (item == null) return null;

    final String filePath = provider.getSettingItemFilePath(item);
    if (filePath.isEmpty) return null;
    final SettingGraphOutlineNode? document =
        await SettingGraphOutlineData.read(filePath);
    if (document == null) return null;
    if (result.type == SettingGraphNodeType.setting) return document;

    return SettingGraphOutlineNode.find(
      document,
      nodeId: result.sourceNodeId,
      nodePath: result.sourceNodePath,
      textFallback: result.title,
    );
  }

  void _handleAddText([Offset? position, NodeGroup? group]) {
    _addNode(
      type: SettingGraphNodeType.text,
      title: 'Markdown',
      content: '',
      sourceLabel: '文本',
      position: group == null
          ? position
          : _groupPlacement(
              group,
              _newNodeSize(type: SettingGraphNodeType.text),
              scenePosition: position,
            ),
      groupId: group?.id,
    );
  }

  void _handleAddComment([Offset? position, NodeGroup? group]) {
    final double width = settingGraphCommentWidthForText('');
    final Size size = Size(width, GraphNode.fallbackHeight);
    final bool grouped =
        group != null && _controller.graph.groups.containsKey(group.id);
    if (grouped) _controller.history.beginTransaction();
    final String id = _controller.addComment(
      position: group == null
          ? position ?? _nextPlacement(contentSize: size)
          : _groupPlacement(group, size, scenePosition: position),
      width: width,
    );
    if (grouped) {
      _controller.addNodeToGroup(id, group.id);
      _controller.history.commitTransaction();
    }
    _controller.selection.selectNode(id);
  }

  void _updateNodeTitle(GraphNode node, String title) {
    final String trimmed = title.trim();
    if (trimmed.isEmpty || trimmed == settingGraphNodeTitle(node)) return;
    _controller.updateNode(
      node.id,
      (current) => current.withData({'title': trimmed}),
    );
  }

  void _updateTextContent(GraphNode node, String markdown) {
    final String plainText = settingGraphMarkdownToPlainText(markdown);
    _controller.updateNode(
      node.id,
      (current) =>
          settingGraphNodeWithMarkdownContent(current, markdown, plainText),
    );
  }

  // ================= 查找替换 =================

  /// 查找替换目标，选区随编辑器常驻，供查找栏连续导航
  late final SettingGraphFindReplaceTarget _findReplaceTarget =
      SettingGraphFindReplaceTarget(this);

  SettingGraphFindReplaceTarget get findReplaceTarget => _findReplaceTarget;

  /// 批量替换事务是否已开启
  bool _searchReplaceActive = false;

  @override
  SettingGraphSearchContent buildSearchContent({
    bool includeImportedContent = true,
  }) {
    return buildSettingGraphSearchContent(
      graph: _controller.graph,
      sourcePreviews: _sourcePreviews,
      includeImportedContent: includeImportedContent,
    );
  }

  /// 只替换文本卡片与注释内容，标题与引入内容保持只读
  @override
  bool replaceSearchText(
    SettingGraphSearchSegment segment,
    int start,
    int end,
    String replacement,
  ) {
    final GraphNode? node = _controller.graph.nodes[segment.nodeId];
    if (node == null) return false;

    switch (segment.field) {
      case SettingGraphSearchField.textContent:
        // 直接替换 Markdown 源文本
        final String markdown = settingGraphNodeContentMarkdown(node);
        if (start < 0 || end > markdown.length || start > end) return false;
        final String newMarkdown = markdown.replaceRange(start, end, replacement);
        final String newPlain = settingGraphMarkdownToPlainText(newMarkdown);
        _controller.updateNode(
          node.id,
          (current) => settingGraphNodeWithMarkdownContent(
            current,
            newMarkdown,
            newPlain,
          ),
        );
        return true;
      case SettingGraphSearchField.comment:
        final String oldText = NodeComment.textOf(node);
        if (start < 0 || end > oldText.length) return false;
        final String newText = oldText.replaceRange(start, end, replacement);
        _controller.updateNode(
          node.id,
          (current) => NodeComment.withText(current, newText),
        );
        return true;
      case SettingGraphSearchField.title:
      case SettingGraphSearchField.importedContent:
        return false;
    }
  }

  @override
  bool revealSearchMatch(
    SettingGraphSearchHit hit,
    SettingGraphSearchHitSource source,
  ) {
    if (!revealNode(hit.nodeId)) return false;
    _searchHitSource = source;
    _searchHit.value = hit;
    return true;
  }

  void _clearSearchHit() {
    _searchHitSource = null;
    _searchHit.value = null;
  }

  /// 来源面板关闭或清空搜索后，清除卡片上的关键词高亮
  void _syncSearchHitVisibility() {
    final SettingGraphSearchHitSource? source = _searchHitSource;
    if (source == null) return;
    final bool active = switch (source) {
      SettingGraphSearchHitSource.findReplace =>
        _provider.isFindReplaceVisible && _provider.findText.isNotEmpty,
      SettingGraphSearchHitSource.globalSearch =>
        _provider.globalSearchQuery.isNotEmpty &&
            _provider.isRightSidebarExpanded &&
            _provider.rightSidebarType == RightSidebarType.search,
    };
    if (!active) _clearSearchHit();
  }

  @override
  void beginSearchReplaceBatch() {
    if (_searchReplaceActive) return;
    _searchReplaceActive = true;
    _controller.history.beginTransaction();
  }

  @override
  void endSearchReplaceBatch() {
    if (!_searchReplaceActive) return;
    _searchReplaceActive = false;
    _controller.history.commitTransaction();
  }

  /// 加载设定/节点卡片引用的大纲内容
  Future<void> _refreshSourcePreviews() async {
    final int request = ++_sourcePreviewRequest;
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    final Map<String, SettingGraphOutlineNode?> documents = {};
    final Map<String, SettingGraphOutlineNode> previews = {};

    for (final GraphNode node in _controller.graph.nodes.values) {
      final SettingGraphNodeType type = SettingGraphNodeType.fromValue(
        node.type,
      );
      if (type != SettingGraphNodeType.setting &&
          type != SettingGraphNodeType.outline) {
        continue;
      }
      final String sourceId = settingGraphNodeSourceId(node);
      final item = (widget.isNote ? provider.noteItems : provider.settingItems)
          .where((item) => item.uuid == sourceId)
          .firstOrNull;
      if (item == null) continue;

      final String filePath = provider.getSettingItemFilePath(item);
      if (filePath.isEmpty) continue;
      if (!documents.containsKey(filePath)) {
        documents[filePath] = await SettingGraphOutlineData.read(filePath);
      }
      final SettingGraphOutlineNode? document = documents[filePath];
      if (document == null) continue;

      final SettingGraphOutlineNode? preview =
          type == SettingGraphNodeType.setting
          ? document
          : SettingGraphOutlineNode.find(
              document,
              nodeId: settingGraphNodeSourceNodeId(node),
              nodePath: settingGraphNodeSourceNodePath(node),
              textFallback: settingGraphNodeTitle(node),
            );
      if (preview != null) previews[node.id] = preview;
    }

    if (!mounted || request != _sourcePreviewRequest) return;
    setState(() {
      _sourcePreviews
        ..clear()
        ..addAll(previews);
    });
    // 引入内容变化会影响查找范围，同步刷新已打开的查找结果
    context.read<WorkspaceProvider>().refreshFindIfVisible();
  }

  /// 双击卡片跳转到来源文件与节点
  Future<void> _handleNodeJump(GraphNode node) async {
    final SettingGraphNodeType type = SettingGraphNodeType.fromValue(node.type);
    if (type != SettingGraphNodeType.setting &&
        type != SettingGraphNodeType.outline &&
        type != SettingGraphNodeType.chapter) {
      return;
    }

    final String sourceId = settingGraphNodeSourceId(node);
    if (sourceId.isEmpty) {
      SnackBarService.show(context, '来源信息缺失，无法跳转');
      return;
    }

    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    final bool isChapter = type == SettingGraphNodeType.chapter;
    final bool found = await provider.navigateToSourceLocation(
      isChapter: isChapter,
      sourceUuid: sourceId,
      locateNode: type == SettingGraphNodeType.outline,
      nodeId: settingGraphNodeSourceNodeId(node),
      nodePath: settingGraphNodeSourceNodePath(node),
      anchorText: isChapter
          ? settingGraphNodeContent(node)
          : settingGraphNodeTitle(node),
      paragraphIndex: settingGraphNodeSourceParagraphIndex(node),
      paragraphCount: settingGraphNodeSourceParagraphCount(node),
      isNote: widget.isNote,
    );
    if (!mounted || found) return;
    SnackBarService.show(context, '找不到对应的来源内容');
  }

  void _beginNodeEdit() {
    // 开始编辑后搜索高亮已无意义，避免留下过期位置
    _clearSearchHit();
    if (_nodeEditActive) return;
    _nodeEditActive = true;
    _controller.history.beginTransaction();
    _notifySelectionChanged();
    _provider.notifySettingGraphSelectionChanged();
  }

  void _endNodeEdit() {
    if (!_nodeEditActive) return;
    _nodeEditActive = false;
    _controller.history.commitTransaction();
    _notifySelectionChanged();
    _provider.notifySettingGraphSelectionChanged();
  }

  /// 使用项目右键菜单展示图谱的全部菜单项
  Future<void> _showContextMenu(
    NodeMenuTarget target,
    Offset position,
  ) async {
    // 锁定卡片不弹出节点菜单
    if (target is NodeMenuNodeTarget && settingGraphNodeLocked(target.node)) {
      return;
    }
    await _refreshCanPaste();
    if (!mounted) return;
    // 在编组框内部右键时使用编组菜单，画布右键取消选择
    NodeMenuTarget effectiveTarget = target;
    if (target is NodeMenuCanvasTarget) {
      final NodeGroup? group = _groupAt(target.scenePosition);
      if (group != null) {
        _controller.selection.selectGroup(group.id);
        effectiveTarget = NodeMenuGroupTarget(group, target.scenePosition);
      } else {
        _controller.selection.clear();
      }
    }

    final NodeMenuRequest request = NodeMenuRequest(
      controller: _controller,
      target: effectiveTarget,
      viewportSize: _viewportSize,
      describeNode: _showNodeDescription,
      renameGroup: _renameGroup,
      newProject: _newProject,
      openProject: _openGraph,
      saveProject: _saveGraph,
      localizations: const ChineseNodeEditorLocalizations(),
    );
    final List<NodeMenuEntry> defaults = const NodeEditorMenus().defaultsFor(
      request,
    );
    final Color error = Theme.of(context).colorScheme.error;
    final List<ContextMenuItem> items = switch (effectiveTarget) {
      NodeMenuNodeTarget(:final node) => _nodeMenuItems(defaults, node),
      NodeMenuGroupTarget(:final group, :final scenePosition) =>
        _groupMenuEntries(defaults, group, scenePosition),
      NodeMenuCanvasTarget(:final scenePosition) => _toContextItems(
        _canvasMenuEntries(defaults, scenePosition),
      ),
      NodeMenuPortTarget(:final port) => [
        ..._toContextItems(defaults),
        const ContextMenuItem.divider(),
        ContextMenuItem(
          labelText: '删除锚点',
          labelColor: error,
          onTap: () => _removePort(port),
        ),
      ],
      NodeMenuConnectionTarget(:final connection) => _connectionMenuItems(
        defaults,
        connection,
      ),
    };

    ContextMenu.showMenuAt(
      context: context,
      position: position,
      showIcons: true,
      fontSize: 13,
      // 菜单外右键可穿透到画布，直接唤出新的菜单
      consumeOutsideClicks: false,
      onDismissed: _endOpacityEdit,
      menuItems: items,
    );
  }

  /// 连线右键菜单：标签与颜色在前，定位收进子菜单，并提供方向切换
  List<ContextMenuItem> _connectionMenuItems(
    List<NodeMenuEntry> defaults,
    NodeConnection connection,
  ) {
    final Map<NodeMenuEntryId, NodeMenuEntry> byId = _entriesById(defaults);
    final NodeMenuEntry? source = byId[NodeMenuEntryId.goToSource];
    final NodeMenuEntry? destination = byId[NodeMenuEntryId.goToDestination];
    return [
      ContextMenuItem(
        labelText: connection.label == null ? '添加标签' : '编辑标签',
        icon: Icons.label_outline,
        onTap: () => editConnectionLabel(connection),
      ),
      ContextMenuItem(
        labelText: '颜色',
        iconBuilder: (color) => OutlineColorPalette.buildColorBarIcon(
          Icons.format_color_fill_rounded,
          color,
          connection.color ?? Theme.of(context).colorScheme.outline,
        ),
        children: [
          ContextMenuItem(
            label: OutlineColorSwatchMenu(
              scene: CustomColorCacheService.sceneSettingGraphConnection,
              presetSwatches: settingGraphConnectionColorPresets,
              pickerInitialColor:
                  connection.color ?? Theme.of(context).colorScheme.outline,
              currentColor: connection.color,
              enabled: true,
              pickerTitle: '自定义连线颜色',
              onSelected: (color) => setConnectionColor(connection.id, color),
            ),
            labelPadding: outlineColorSwatchPadding,
            highlightOnHover: false,
            enabled: false,
          ),
        ],
      ),
      if (source != null || destination != null)
        ContextMenuItem(
          labelText: '定位',
          icon: Icons.my_location_outlined,
          children: [
            if (source != null) _toContextItem(source.copyWith(label: '起点')),
            if (destination != null)
              _toContextItem(destination.copyWith(label: '终点')),
          ],
        ),
      ContextMenuItem(
        labelText: '反向',
        icon: Icons.swap_horiz_outlined,
        onTap: () => _controller.reverseConnection(connection.id),
      ),
      const ContextMenuItem.divider(),
      if (byId[NodeMenuEntryId.removeWaypoint] != null)
        _toContextItem(byId[NodeMenuEntryId.removeWaypoint]!)
      else if (byId[NodeMenuEntryId.addWaypointHere] != null)
        _toContextItem(byId[NodeMenuEntryId.addWaypointHere]!),
      if (byId[NodeMenuEntryId.clearWaypoints] != null)
        _toContextItem(byId[NodeMenuEntryId.clearWaypoints]!),
      const ContextMenuItem.divider(),
      if (byId[NodeMenuEntryId.deleteLink] != null)
        _toContextItem(byId[NodeMenuEntryId.deleteLink]!),
    ];
  }

  /// 编组手柄的颜色下拉菜单
  void _showGroupColorMenu(NodeGroup group, Rect anchorRect) {
    ContextMenu.showMenuAt(
      context: context,
      position: anchorRect.topLeft,
      anchorSize: anchorRect.size,
      type: ContextMenuType.dropdown,
      showIcons: true,
      fontSize: 13,
      menuItems: _groupColorMenuItems(group),
    );
  }

  List<ContextMenuItem> _groupColorMenuItems(NodeGroup group) => [
    _groupColorItem(group, '灰色', NodeGroup.neutralColor, null),
    for (int i = 0; i < NodeGroup.palette.length; i++)
      _groupColorItem(
        group,
        settingGraphGroupColorNames[i],
        NodeGroup.palette[i],
        NodeGroup.palette[i],
      ),
  ];

  ContextMenuItem _groupColorItem(
    NodeGroup group,
    String label,
    Color swatch,
    Color? value,
  ) {
    final ColorScheme colors = Theme.of(context).colorScheme;
    final bool selected = group.color == value;
    return ContextMenuItem(
      labelText: label,
      labelColor: selected ? colors.primary : null,
      labelBold: selected,
      iconBuilder: (_) => Container(
        width: 14,
        height: 14,
        decoration: BoxDecoration(
          color: swatch,
          borderRadius: BorderRadius.circular(3),
          border: Border.all(color: colors.outlineVariant),
        ),
      ),
      onTap: () => _controller.setGroupColor(group.id, value),
    );
  }

  /// 图谱导航设置菜单
  void _showMinimapSettingsMenu(Rect anchorRect, VoidCallback onClosed) {
    // 已有菜单占用时不会再弹出，及时收起面板的菜单态
    if (ContextMenu.isMenuShowing()) {
      onClosed();
      return;
    }
    const ChineseNodeEditorLocalizations words =
        ChineseNodeEditorLocalizations();
    final MinimapController minimap = _minimapController;
    ContextMenu.showMenuAt(
      context: context,
      position: anchorRect.topLeft,
      anchorSize: anchorRect.size,
      type: ContextMenuType.dropdown,
      showIcons: true,
      fontSize: 13,
      onDismissed: onClosed,
      menuItems: [
        ContextMenuItem(
          labelText: words.minimapZoomCap,
          children: [
            for (final (_, scale) in MinimapConfig.zoomCapPresets)
              _checkMenuItem(
                words.minimapZoomCapLabel(scale),
                minimap.maxScale == scale,
                () => minimap.maxScale = scale,
              ),
          ],
        ),
        ContextMenuItem(
          labelText: words.minimapSize,
          children: [
            for (final (_, size) in MinimapConfig.defaultSizePresets)
              _checkMenuItem(
                words.minimapSizePresetLabel(size),
                minimap.size == size,
                () => minimap.size = size,
              ),
          ],
        ),
        ContextMenuItem(
          labelText: words.minimapShow,
          children: [
            _checkMenuItem(
              words.minimapConnections,
              minimap.showConnections,
              () => minimap.showConnections = !minimap.showConnections,
            ),
            _checkMenuItem(
              words.minimapGroupFrames,
              minimap.showGroups,
              () => minimap.showGroups = !minimap.showGroups,
            ),
            _checkMenuItem(
              words.minimapComments,
              minimap.showComments,
              () => minimap.showComments = !minimap.showComments,
            ),
          ],
        ),
        ContextMenuItem(
          labelText: words.minimapWhenIdle,
          children: [
            for (final (_, opacity) in MinimapConfig.opacityPresets)
              _checkMenuItem(
                words.minimapIdleOpacityLabel(opacity),
                minimap.idleOpacity == opacity,
                () => minimap.idleOpacity = opacity,
              ),
          ],
        ),
      ],
    );
  }

  /// 带勾选标记的菜单项
  ContextMenuItem _checkMenuItem(
    String label,
    bool selected,
    VoidCallback onTap,
  ) {
    return ContextMenuItem(
      labelText: label,
      iconBuilder: (Color color) => Icon(
        Icons.check,
        size: 16,
        color: selected ? color : Colors.transparent,
      ),
      onTap: onTap,
    );
  }

  Map<NodeMenuEntryId, NodeMenuEntry> _entriesById(
    List<NodeMenuEntry> entries,
  ) {
    return {
      for (final entry in entries)
        if (entry.id != null) entry.id!: entry,
    };
  }

  List<ContextMenuItem> _nodeMenuItems(
    List<NodeMenuEntry> defaults,
    GraphNode node,
  ) {
    final Map<NodeMenuEntryId, NodeMenuEntry> byId = _entriesById(defaults);
    return [
      // 编组、锚点与锁定同组，卡片外观设置另起一组
      if (byId[NodeMenuEntryId.group] != null)
        _toContextItem(byId[NodeMenuEntryId.group]!),
      _toContextItem(
        NodeMenuEntry(
          label: '添加锚点',
          icon: MaterialIcons.conversion_path,
          children: [
            for (final option in settingGraphPortSideOptions)
              NodeMenuEntry(
                label: option.label,
                onSelected: () => _addPort(node, option.side),
              ),
          ],
        ),
      ),
      _nodeLockMenuItem(node),
      const ContextMenuItem.divider(),
      _nodeColorMenuItem(node),
      // 注释不支持卡片风格
      if (!NodeComment.isComment(node)) _nodeCardStyleMenuItem(node),
      _nodeOpacityMenuItem(node),
      const ContextMenuItem.divider(),
      ..._toContextItems([
        if (byId[NodeMenuEntryId.cut] != null) byId[NodeMenuEntryId.cut]!,
        if (byId[NodeMenuEntryId.copy] != null) byId[NodeMenuEntryId.copy]!,
        if (byId[NodeMenuEntryId.delete] != null) byId[NodeMenuEntryId.delete]!,
      ]),
    ];
  }

  ContextMenuItem _toContextItem(NodeMenuEntry entry) =>
      _toContextItems([entry]).single;

  /// 卡片颜色子菜单，色块面板与大纲编辑器一致
  ContextMenuItem _nodeColorMenuItem(GraphNode node) {
    final Color? current = settingGraphNodeCardColor(node);
    return ContextMenuItem(
      labelText: '卡片颜色',
      iconBuilder: (color) => OutlineColorPalette.buildColorBarIcon(
        Icons.format_color_fill_rounded,
        color,
        current ??
            settingGraphNodeAccent(SettingGraphNodeType.fromValue(node.type)),
      ),
      children: [
        ContextMenuItem(
          label: OutlineColorSwatchMenu(
            scene: CustomColorCacheService.sceneSettingGraphCard,
            presetSwatches: settingGraphCardColorPresets,
            pickerInitialColor:
                current ?? Theme.of(context).colorScheme.surface,
            currentColor: current,
            enabled: true,
            pickerTitle: '自定义卡片颜色',
            onSelected: (color) => _setNodeCardColor(node.id, color),
          ),
          labelPadding: outlineColorSwatchPadding,
          highlightOnHover: false,
          enabled: false,
        ),
      ],
    );
  }

  /// 卡片风格子菜单
  ContextMenuItem _nodeCardStyleMenuItem(GraphNode node) {
    final SettingGraphCardStyle current = settingGraphNodeCardStyle(node);
    return ContextMenuItem(
      labelText: '卡片风格',
      icon: Icons.style_outlined,
      children: [
        for (final style in SettingGraphCardStyle.values)
          _checkMenuItem(
            style.label,
            style == current,
            () => _setNodeCardStyle(node.id, style),
          ),
      ],
    );
  }

  /// 透明度子菜单，仅含拉条
  ContextMenuItem _nodeOpacityMenuItem(GraphNode node) {
    final String nodeId = node.id;
    return ContextMenuItem(
      labelText: '透明度',
      icon: Icons.opacity_outlined,
      children: [
        ContextMenuItem(
          label: _SettingGraphOpacitySlider(
            readValue: () => settingGraphNodeOpacity(
              _controller.graph.nodes[nodeId] ?? node,
            ),
            onChanged: (value) => _setNodeOpacity(nodeId, value),
            onChangeStart: _beginOpacityEdit,
            onChangeEnd: _endOpacityEdit,
          ),
          labelPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
          highlightOnHover: false,
          enabled: false,
        ),
      ],
    );
  }

  /// 锁定选中卡片
  ContextMenuItem _nodeLockMenuItem(GraphNode node) {
    return ContextMenuItem(
      labelText: '锁定',
      icon: Icons.lock_outline_rounded,
      onTap: () {
        final Set<String> ids = _controller.selection.nodeIds.contains(node.id)
            ? {..._controller.selection.nodeIds}
            : <String>{node.id};
        _setNodesLocked(ids, true);
      },
    );
  }

  /// 设置锁定状态，锁定后移出选区
  void _setNodesLocked(Iterable<String> ids, bool locked) {
    final List<String> targets = [
      for (final String id in ids)
        if (_controller.graph.nodes[id] case final GraphNode node
            when settingGraphNodeLocked(node) != locked)
          id,
    ];
    if (targets.isEmpty) return;

    if (locked) {
      _endNodeEdit();
      _endCommentEdit();
    }
    _controller.history.beginTransaction();
    for (final String id in targets) {
      _controller.updateNode(
        id,
        (node) => settingGraphNodeWithLocked(node, locked),
      );
    }
    _controller.history.commitTransaction();

    if (locked) {
      _batchSelectedIds.removeWhere(targets.contains);
      _controller.selection.selectNodes([
        for (final String id in _controller.selection.nodeIds)
          if (!targets.contains(id)) id,
      ]);
      _notifySelectionChanged();
    }
    if (mounted) setState(() {});
  }

  void _setNodeCardColor(String nodeId, Color? color) {
    _controller.updateNode(
      nodeId,
      (current) => settingGraphNodeWithCardColor(current, color),
    );
  }

  void _setNodeCardStyle(String nodeId, SettingGraphCardStyle style) {
    _controller.updateNode(
      nodeId,
      (current) => settingGraphNodeWithCardStyle(current, style),
    );
  }

  /// 收起或展开卡片，高度带动画过渡
  void _toggleNodeCollapsed(GraphNode node) => _collapseAnimation.toggle(node);

  void _beginOpacityEdit() {
    if (_opacityEditActive) return;
    _opacityEditActive = true;
    _controller.history.beginTransaction();
  }

  void _endOpacityEdit() {
    if (!_opacityEditActive) return;
    _opacityEditActive = false;
    _controller.history.commitTransaction();
  }

  void _setNodeOpacity(String nodeId, double value) {
    _controller.updateNode(
      nodeId,
      (current) => settingGraphNodeWithOpacity(current, value),
    );
  }

  List<ContextMenuItem> _groupMenuEntries(
    List<NodeMenuEntry> defaults,
    NodeGroup group,
    Offset scenePosition,
  ) {
    final Map<NodeMenuEntryId, NodeMenuEntry> byId = _entriesById(defaults);
    return [
      ContextMenuItem(
        labelText: '添加',
        icon: Icons.library_add_outlined,
        children: [
          ContextMenuItem(
            labelText: '添加文本',
            icon: MaterialIcons.markdown_document,
            onTap: () => _handleAddText(scenePosition, group),
          ),
          ContextMenuItem(
            labelText: '添加图片',
            icon: Icons.image_outlined,
            onTap: () => unawaited(_handleAddImage(scenePosition, group)),
          ),
          ContextMenuItem(
            labelText: '引入内容',
            icon: MaterialIcons.note_stack_add,
            onTap: () => unawaited(_handleImport(scenePosition, group)),
          ),
          ContextMenuItem(
            labelText: '添加注释',
            icon: Icons.sticky_note_2_outlined,
            onTap: () => _handleAddComment(scenePosition, group),
          ),
        ],
      ),
      if (byId[NodeMenuEntryId.disband] != null)
        _toContextItem(byId[NodeMenuEntryId.disband]!.copyWith(label: '解散')),
      ContextMenuItem(
        labelText: '颜色',
        iconBuilder: (color) => OutlineColorPalette.buildColorBarIcon(
          Icons.format_color_fill_rounded,
          color,
          group.effectiveColor,
        ),
        children: _groupColorMenuItems(group),
      ),
      ..._toContextItems([
        const NodeMenuEntry.separator(),
        if (byId[NodeMenuEntryId.cut] != null) byId[NodeMenuEntryId.cut]!,
        if (byId[NodeMenuEntryId.copy] != null) byId[NodeMenuEntryId.copy]!,
        if (byId[NodeMenuEntryId.deleteWithContents] != null)
          byId[NodeMenuEntryId.deleteWithContents]!.copyWith(label: '删除'),
      ]),
    ];
  }

  List<NodeMenuEntry> _canvasMenuEntries(
    List<NodeMenuEntry> defaults,
    Offset scenePosition,
  ) {
    final Map<NodeMenuEntryId, NodeMenuEntry> byId = _entriesById(defaults);
    final NodeMenuEntry? project = byId[NodeMenuEntryId.project];
    NodeMenuEntry? undo;
    NodeMenuEntry? redo;
    for (final entry in project?.children ?? const <NodeMenuEntry>[]) {
      if (entry.id == NodeMenuEntryId.undo) undo = entry;
      if (entry.id == NodeMenuEntryId.redo) {
        redo = entry.copyWith(label: '恢复');
      }
    }

    return [
      NodeMenuEntry(
        label: '添加文本',
        icon: MaterialIcons.markdown_document,
        onSelected: () => _handleAddText(scenePosition),
      ),
      NodeMenuEntry(
        label: '添加图片',
        icon: Icons.image_outlined,
        onSelected: () => _handleAddImage(scenePosition),
      ),
      NodeMenuEntry(
        label: '引入内容',
        icon: MaterialIcons.note_stack_add,
        onSelected: () => _handleImport(scenePosition),
      ),
      if (byId[NodeMenuEntryId.addComment] != null)
        byId[NodeMenuEntryId.addComment]!,
      const NodeMenuEntry.separator(),
      NodeMenuEntry(
        id: NodeMenuEntryId.paste,
        label: byId[NodeMenuEntryId.paste]?.label ?? '粘贴',
        icon: byId[NodeMenuEntryId.paste]?.icon ?? Icons.paste_outlined,
        shortcut: byId[NodeMenuEntryId.paste]?.shortcut ??
            const SingleActivator(LogicalKeyboardKey.keyV, control: true),
        onSelected: _canPasteNow
            ? () =>
                unawaited(_pasteFromSystemClipboard(scenePosition: scenePosition))
            : null,
      ),
      const NodeMenuEntry.separator(),
      ?undo,
      ?redo,
    ];
  }

  NodeGroup? _groupAt(Offset scenePosition) {
    NodeGroup? result;
    double smallestArea = double.infinity;
    for (final NodeGroup group in _controller.graph.groups.values) {
      final Rect? frame = _controller.layout.boundsOfGroup(group);
      if (frame == null || !frame.contains(scenePosition)) continue;
      final double area = frame.width * frame.height;
      if (area >= smallestArea) continue;
      smallestArea = area;
      result = group;
    }
    return result;
  }

  /// 将库菜单项转换为项目右键菜单项
  List<ContextMenuItem> _toContextItems(List<NodeMenuEntry> entries) {
    final Color error = Theme.of(context).colorScheme.error;
    return [
      for (final entry in entries)
        if (entry.isSeparator)
          const ContextMenuItem.divider()
        else
          ContextMenuItem(
            labelText: entry.label,
            icon: entry.icon,
            labelColor: _isDangerEntry(entry.id) ? error : null,
            enabled: entry.isEnabled,
            children: entry.isSubmenu ? _toContextItems(entry.children) : null,
            onTap: entry.isSubmenu ? null : entry.onSelected,
          ),
    ];
  }

  bool _isDangerEntry(NodeMenuEntryId? id) {
    return id == NodeMenuEntryId.delete ||
        id == NodeMenuEntryId.deleteLink ||
        id == NodeMenuEntryId.deleteWithContents ||
        id == NodeMenuEntryId.cutLinks;
  }

  void _showNodeDescription(GraphNode node, String description) {
    showDialogBase(
      context: context,
      title: settingGraphNodeTitle(node),
      width: 420,
      height: 300,
      adaptiveHeight: true,
      content: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
        child: SingleChildScrollView(child: SelectableText(description)),
      ),
    );
  }

  void _renameGroup(NodeGroup group) {
    showInputDialog(
      context: context,
      title: '重命名编组',
      hintText: '请输入编组名称',
      initialValue: group.name,
      confirmText: '确定',
      cancelText: '取消',
      onConfirm: (name) async {
        final String trimmed = name.trim();
        if (trimmed.isEmpty) return '请输入编组名称';
        _controller.renameGroup(group.id, trimmed);
        return null;
      },
    );
  }

  Future<void> _newProject() async {
    final bool confirmed = await showConfirmDialog(
      context: context,
      title: '新建图谱',
      description: '当前图谱内容将被清空，此操作无法撤销。',
      type: ConfirmType.warning,
      confirmText: '新建',
      cancelText: '取消',
    );
    if (!confirmed || !mounted) return;

    _controller.project.reset();
    setState(() => _needInitialFit = true);
    await _handleSave();
  }

  void _openGraph() {
    _loadGraph();
  }

  void _saveGraph() {
    _handleSave();
  }

  void _addPort(GraphNode node, PortSide side) {
    _controller.updateNode(
      node.id,
      (current) => current.copyWith(
        ports: [
          ...current.ports,
          NodePort.input(id: _controller.nextId('port'), side: side),
        ],
      ),
    );
  }

  void _disconnectPort(PortRef port) {
    final List<String> connectionIds = [
      for (final connection in _controller.graph.connections.values)
        if (connection.from == port || connection.to == port) connection.id,
    ];
    if (connectionIds.isNotEmpty) {
      _controller.removeConnections(connectionIds);
    }
  }

  void _removePort(PortRef port) {
    final GraphNode? node = _controller.graph.nodes[port.nodeId];
    if (node == null) return;

    _disconnectPort(port);
    _controller.updateNode(
      node.id,
      (current) => current.copyWith(
        ports: [
          for (final candidate in current.ports)
            if (candidate.id != port.portId) candidate,
        ],
      ),
    );
  }

  Future<void> _handleAddImage([Offset? position, NodeGroup? group]) async {
    final FilePickerResult? picked = await FilePicker.platform.pickFiles(
      type: FileType.image,
      dialogTitle: '选择图片',
    );
    final String? sourcePath = picked?.files.single.path;
    if (sourcePath == null || !mounted) return;

    try {
      final String? imageDir = BookFolderService.settingImageDirectory(
        widget.filePath,
      );
      if (imageDir == null) return;
      await Directory(imageDir).create(recursive: true);

      final String extension = p.extension(sourcePath);
      final String fileName = 'graph_${const Uuid().v4()}$extension';
      await File(sourcePath).copy(p.join(imageDir, fileName));
      _trackedImageFileNames.add(fileName);
      if (!mounted) return;

      final double? aspectRatio = await _readImageAspectRatio(sourcePath);
      final Offset? placement = group == null
          ? position
          : _groupPlacement(
              group,
              _newNodeSize(
                type: SettingGraphNodeType.image,
                imageAspectRatio: aspectRatio,
              ),
              scenePosition: position,
            );
      _addNode(
        type: SettingGraphNodeType.image,
        title: p.basenameWithoutExtension(sourcePath),
        imageFileName: fileName,
        imageAspectRatio: aspectRatio,
        sourceLabel: '图片',
        position: placement,
        groupId: group?.id,
      );
    } catch (e) {
      debugPrint('添加图片失败: $e');
      if (!mounted) return;
      SnackBarService.show(context, '图片添加失败');
    }
  }

  /// 读取图片宽高比，失败时为 null
  Future<double?> _readImageAspectRatio(String path) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(path);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      final double ratio = descriptor.width / descriptor.height;
      return ratio.isFinite && ratio > 0 ? ratio : null;
    } catch (e) {
      debugPrint('读取图片宽高比失败: $e');
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  // ================= 快捷键 =================

  /// Ctrl/Cmd+L 锁定选中卡片，卡片内输入时不触发
  void _handleLockShortcut() {
    if (_isEditingText) return;
    lockSelectedNodes();
  }

  /// 画布快捷键：空格编辑注释，H 显隐卡片标题与底部区，Alt+方向键添加锚点
  KeyEventResult _handleGraphKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    // 卡片内输入框聚焦时不拦截单键
    if (_isEditingText) return KeyEventResult.ignored;

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final LogicalKeyboardKey key = event.logicalKey;

    // Alt+方向键：在对应方向添加锚点
    if (keyboard.isAltPressed) {
      if (keyboard.isControlPressed || keyboard.isMetaPressed) {
        return KeyEventResult.ignored;
      }
      final PortSide? side = _portSideForKey(key);
      if (side == null) return KeyEventResult.ignored;
      return _addPortsForSelected(side)
          ? KeyEventResult.handled
          : KeyEventResult.ignored;
    }

    if (keyboard.isControlPressed || keyboard.isMetaPressed) {
      return KeyEventResult.ignored;
    }

    switch (key) {
      case LogicalKeyboardKey.space:
        final String? commentId = _selectedCommentId;
        if (commentId == null) return KeyEventResult.ignored;
        _commentEditRequest.request(commentId);
        return KeyEventResult.handled;
      case LogicalKeyboardKey.keyH:
        return _toggleSelectedNodeChrome()
            ? KeyEventResult.handled
            : KeyEventResult.ignored;
    }
    return KeyEventResult.ignored;
  }

  /// 方向键对应的锚点方向
  PortSide? _portSideForKey(LogicalKeyboardKey key) {
    return switch (key) {
      LogicalKeyboardKey.arrowUp => PortSide.top,
      LogicalKeyboardKey.arrowDown => PortSide.bottom,
      LogicalKeyboardKey.arrowLeft => PortSide.left,
      LogicalKeyboardKey.arrowRight => PortSide.right,
      _ => null,
    };
  }

  /// 为选中的卡片在 [side] 方向添加锚点
  bool _addPortsForSelected(PortSide side) => _addPortsTo(selectedCards, side);

  /// 为给定节点在 [side] 方向添加锚点
  bool _addPortsTo(Iterable<GraphNode> nodes, PortSide side) {
    final List<GraphNode> targets = nodes.toList();
    if (targets.isEmpty) return false;
    _controller.history.beginTransaction();
    for (final GraphNode node in targets) {
      _addPort(node, side);
    }
    _controller.history.commitTransaction();
    return true;
  }

  /// 选中的非注释卡片
  List<GraphNode> get selectedCards => [
    for (final id in _controller.selection.nodeIds)
      if (_controller.graph.nodes[id] case final GraphNode node
          when !NodeComment.isComment(node))
        node,
  ];

  /// 当前焦点是否在卡片内的文本输入框
  bool get _isEditingText {
    final BuildContext? focusContext =
        FocusManager.instance.primaryFocus?.context;
    return focusContext?.findAncestorStateOfType<EditableTextState>() != null;
  }

  /// 唯一选中的注释节点 ID
  String? get _selectedCommentId {
    final Set<String> ids = _controller.selection.nodeIds;
    if (ids.length != 1) return null;
    final GraphNode? node = _controller.graph.nodes[ids.first];
    return node != null && NodeComment.isComment(node) ? node.id : null;
  }

  /// 切换选中卡片的标题栏与底部来源栏，返回是否处理
  bool _toggleSelectedNodeChrome() {
    final List<GraphNode> nodes = selectedCards;
    if (nodes.isEmpty) return false;

    // 有任一卡片可见时全部隐藏，否则全部显示
    final bool hide = nodes.any((node) => !settingGraphNodeChromeHidden(node));
    _controller.history.beginTransaction();
    for (final GraphNode node in nodes) {
      _controller.updateNode(
        node.id,
        (current) => settingGraphNodeWithChromeHidden(current, hide),
      );
    }
    _controller.history.commitTransaction();
    return true;
  }

  // ================= 批量选择模式 =================

  /// 是否处于批量选择模式
  bool get isBatchSelectionMode => _isBatchSelectionMode;

  /// 当前图谱中的可选卡片，含注释卡片
  Iterable<GraphNode> get _batchSelectableNodes =>
      _controller.graph.nodes.values.where((node) => node.selectable);

  bool get isAllCardsSelected {
    final Set<String> ids = _batchSelectableNodes.map((node) => node.id).toSet();
    return ids.isNotEmpty && ids.every(_batchSelectedIds.contains);
  }

  bool get isPartialCardsSelected {
    final Set<String> ids = _batchSelectableNodes.map((node) => node.id).toSet();
    final int count = ids.where(_batchSelectedIds.contains).length;
    return count > 0 && count < ids.length;
  }

  void _setBatchSelectionMode(bool enabled) {
    if (_isBatchSelectionMode == enabled) return;
    // 进入时沿用已有节点选区，连线、编组与锚点不带入
    final Set<String> initialIds = enabled
        ? selectedNodes.map((node) => node.id).toSet()
        : <String>{};
    _isBatchSelectionMode = enabled;
    FocusManager.instance.primaryFocus?.unfocus();
    _endNodeEdit();
    _endCommentEdit();
    clearSelectedPort();
    _batchSelectedIds
      ..clear()
      ..addAll(initialIds);
    _controller.selection.clear();
    _applyBatchSelection();
    setState(() {});
    _notifySelectionChanged();
  }

  /// 进入批量选择模式（移动端顶部操作栏入口）
  void enterBatchSelectionMode() => _setBatchSelectionMode(true);

  /// 退出批量选择模式
  void exitBatchSelectionMode() => _setBatchSelectionMode(false);

  /// 全选或取消全选卡片
  void toggleSelectAllCards() {
    if (isAllCardsSelected) {
      _batchSelectedIds.clear();
    } else {
      _batchSelectedIds
        ..clear()
        ..addAll(_batchSelectableNodes.map((node) => node.id));
    }
    _applyBatchSelection();
  }

  /// 批量模式下点按卡片或注释：切换其选中状态
  void toggleBatchCard(String nodeId) {
    final GraphNode? node = _controller.graph.nodes[nodeId];
    if (node == null || !node.selectable) return;
    if (!_batchSelectedIds.remove(nodeId)) _batchSelectedIds.add(nodeId);
    _applyBatchSelection();
  }

  void _applyBatchSelection() {
    _batchSelectedIds.removeWhere((id) {
      final GraphNode? node = _controller.graph.nodes[id];
      return node == null || !node.selectable;
    });
    _controller.selection.selectNodes(_batchSelectedIds);
  }

  // ================= 移动端快捷栏 =================

  /// 选中态变化通知，供移动端底部快捷栏刷新
  ValueListenable<int> get selectionChange => _selectionChange;

  /// 二级快捷栏展开状态
  ValueListenable<bool> get secondaryPanelVisible => _secondaryPanelVisible;

  void setSecondaryPanelVisible(bool value) {
    if (_secondaryPanelVisible.value == value) return;
    // 构建期通知会触发画布浮层重建，延迟到帧末再改值
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _secondaryPanelVisible.value = value;
      });
      return;
    }
    _secondaryPanelVisible.value = value;
  }

  /// 当前选中的锚点
  PortRef? get selectedPort => _selectedPort;

  /// 选中锚点，再次点按同一锚点则取消
  void toggleSelectedPort(PortRef port) {
    final bool deselect = _selectedPort == port;
    _controller.selection.clear();
    _selectedPort = deselect ? null : port;
    _notifySelectionChanged();
    if (mounted) setState(() {});
  }

  /// 取消锚点选中
  void clearSelectedPort() {
    if (_selectedPort == null) return;
    _selectedPort = null;
    _notifySelectionChanged();
    if (mounted) setState(() {});
  }

  /// 选中的节点（含注释）
  List<GraphNode> get selectedNodes => [
    for (final id in _controller.selection.nodeIds)
      if (_controller.graph.nodes[id] case final GraphNode node) node,
  ];

  /// 选中的连线，恰好一条时返回
  NodeConnection? get selectedConnection {
    final Set<String> ids = _controller.selection.connectionIds;
    return ids.length == 1 ? _controller.graph.connections[ids.first] : null;
  }

  /// 选中的编组，恰好一个时返回
  NodeGroup? get selectedGroup {
    final Set<String> ids = _controller.selection.groupIds;
    return ids.length == 1 ? _controller.graph.groups[ids.first] : null;
  }

  /// 选中锚点所属卡片
  GraphNode? get selectedPortNode {
    final PortRef? port = _selectedPort;
    return port == null ? null : _controller.graph.nodes[port.nodeId];
  }

  /// 选中锚点上的连线数量
  int get selectedPortWireCount {
    final PortRef? port = _selectedPort;
    return port == null ? 0 : _controller.graph.connectionsAt(port).length;
  }

  /// 选中卡片是否全部隐藏了标题栏与底部区域
  bool get selectedCardsChromeHidden =>
      selectedCards.isNotEmpty &&
      selectedCards.every(settingGraphNodeChromeHidden);

  /// 锁定选中节点
  void lockSelectedNodes() {
    final List<GraphNode> nodes = selectedNodes;
    if (nodes.isEmpty) return;
    _setNodesLocked(nodes.map((node) => node.id), true);
  }

  /// 切换选中卡片的标题栏与底部区域
  bool toggleSelectedNodeChrome() => _toggleSelectedNodeChrome();

  /// 在选中节点（含注释）的指定方向添加锚点
  bool addPortsForSelected(PortSide side) => _addPortsTo(selectedNodes, side);

  /// 设置选中节点的底色
  void setSelectedNodesColor(Color? color) =>
      _updateSelectedNodes((node) => settingGraphNodeWithCardColor(node, color));

  /// 设置选中卡片的风格
  void setSelectedCardsStyle(SettingGraphCardStyle style) =>
      _updateSelectedNodes((node) => settingGraphNodeWithCardStyle(node, style));

  /// 开始选中节点的透明度编辑事务
  void beginSelectedCardsOpacityEdit() => _beginOpacityEdit();

  /// 结束选中节点的透明度编辑事务
  void endSelectedCardsOpacityEdit() => _endOpacityEdit();

  /// 设置选中节点的透明度
  void setSelectedNodesOpacity(double value) {
    for (final GraphNode node in selectedNodes) {
      _setNodeOpacity(node.id, value);
    }
  }

  /// 对选中节点批量执行同一种修改，合并为一条撤销记录
  void _updateSelectedNodes(GraphNode Function(GraphNode) update) {
    final List<GraphNode> nodes = selectedNodes;
    if (nodes.isEmpty) return;
    _controller.history.beginTransaction();
    for (final GraphNode node in nodes) {
      _controller.updateNode(node.id, update);
    }
    _controller.history.commitTransaction();
  }

  /// 当前选中是否可以编组
  bool get canGroupSelection {
    final NodeEditorSelection selection = _controller.selection;
    if (selection.groupIds.length > 1) return false;
    final String? target = selection.groupIds.isEmpty
        ? null
        : selection.groupIds.first;
    final List<String> loose = [
      for (final id in selection.nodeIds)
        if (_controller.graph.nodes.containsKey(id)) id,
    ];
    if (loose.isEmpty) return false;
    for (final String id in loose) {
      final NodeGroup? owner = _controller.graph.groupOf(id);
      if (owner != null && owner.id != target) return false;
    }
    return true;
  }

  /// 将选中卡片编为一组
  String? groupSelection() => _controller.groupSelection();

  /// 设置选中编组的颜色
  void setSelectedGroupColor(Color? color) {
    final NodeGroup? group = selectedGroup;
    if (group != null) _controller.setGroupColor(group.id, color);
  }

  /// 重命名选中编组
  void renameSelectedGroup() {
    final NodeGroup? group = selectedGroup;
    if (group != null) _renameGroup(group);
  }

  /// 解散选中编组
  void disbandSelectedGroup() {
    final NodeGroup? group = selectedGroup;
    if (group != null) _controller.disbandGroups(<String>[group.id]);
  }

  /// 在选中编组内新建内容
  void addTextToSelectedGroup() {
    final NodeGroup? group = selectedGroup;
    if (group != null) _handleAddText(null, group);
  }

  void addImageToSelectedGroup() {
    final NodeGroup? group = selectedGroup;
    if (group != null) unawaited(_handleAddImage(null, group));
  }

  void importToSelectedGroup() {
    final NodeGroup? group = selectedGroup;
    if (group != null) unawaited(_handleImport(null, group));
  }

  void addCommentToSelectedGroup() {
    final NodeGroup? group = selectedGroup;
    if (group != null) _handleAddComment(null, group);
  }

  /// 复制选中内容
  bool copySelection() => _controller.clipboard.copy();

  /// 剪切选中内容
  void cutSelection() => _controller.clipboard.cut();

  /// 删除选中内容
  void deleteSelection() => _controller.selection.deleteSelected();

  /// 编辑连线标签，留空即移除
  void editConnectionLabel(NodeConnection connection) {
    showInputDialog(
      context: context,
      title: '连线标签',
      hintText: '留空则移除标签',
      initialValue: connection.label ?? '',
      confirmText: '保存',
      onConfirm: (label) async {
        _controller.setConnectionLabel(connection.id, label.trim());
        _notifySelectionChanged();
        return null;
      },
    );
  }

  /// 修改连线颜色，null 表示恢复默认
  void setConnectionColor(String id, Color? color) {
    _controller.setConnectionColor(id, color);
    _notifySelectionChanged();
  }

  /// 反向选中的连线
  void reverseSelectedConnection() {
    final NodeConnection? connection = selectedConnection;
    if (connection != null) _controller.reverseConnection(connection.id);
  }

  /// 定位到选中连线的起点或终点
  void goToSelectedConnectionEndpoint({required bool source}) {
    final NodeConnection? connection = selectedConnection;
    if (connection == null) return;
    final String nodeId = source ? connection.from.nodeId : connection.to.nodeId;
    _controller.selection.selectNode(nodeId);
    _centerOnNode(nodeId);
  }

  /// 在选中连线的中点添加控制点
  void addWaypointToSelectedConnection() {
    final NodeConnection? connection = selectedConnection;
    if (connection == null) return;
    final Offset? from = _controller.layout.portPosition(connection.from);
    final Offset? to = _controller.layout.portPosition(connection.to);
    if (from == null || to == null) return;
    _controller.insertWaypoint(
      connection.id,
      connection.waypoints.length,
      (from + to) / 2,
    );
  }

  /// 清除选中连线的控制点
  void clearSelectedConnectionWaypoints() {
    final NodeConnection? connection = selectedConnection;
    if (connection != null) {
      _controller.setConnectionWaypoints(connection.id, const <Offset>[]);
    }
  }

  /// 删除选中连线
  void deleteSelectedConnection() {
    final NodeConnection? connection = selectedConnection;
    if (connection != null) {
      _controller.removeConnections(<String>[connection.id]);
    }
  }

  /// 断开选中锚点上的所有连线
  void disconnectSelectedPort() {
    final PortRef? port = _selectedPort;
    if (port != null) _disconnectPort(port);
  }

  /// 删除选中锚点
  void deleteSelectedPort() {
    final PortRef? port = _selectedPort;
    if (port == null) return;
    _removePort(port);
    clearSelectedPort();
  }

  // ================= 界面 =================

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyL, control: true):
            _handleLockShortcut,
        const SingleActivator(LogicalKeyboardKey.keyL, meta: true):
            _handleLockShortcut,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          context.read<WorkspaceProvider>().openFindReplace();
        },
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
          context.read<WorkspaceProvider>().openFindReplace();
        },
        // Ctrl+H：打开查找替换
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () {
          context.read<WorkspaceProvider>().openFindReplace(showReplace: true);
        },
        // Cmd+Option+F：打开查找替换（仅 macOS 的 Command 组合命中）
        const SingleActivator(
          LogicalKeyboardKey.keyF,
          meta: true,
          alt: true,
        ): () {
          context.read<WorkspaceProvider>().openFindReplace(showReplace: true);
        },
        const SingleActivator(LogicalKeyboardKey.escape): () {
          final provider = context.read<WorkspaceProvider>();
          if (provider.isFindReplaceVisible) provider.closeFindReplace();
        },
      },
      child: Column(
        children: [
          _buildTopBar(context),
          Expanded(
            child: Focus(
              canRequestFocus: false,
              skipTraversal: true,
              onKeyEvent: _handleGraphKeyEvent,
              child: _buildCanvas(context),
            ),
          ),
        ],
      ),
    );
  }

  /// 在顶部工具栏的齿轮按钮下方弹出设置卡片
  Future<void> _showSettingsCard() async {
    final RenderBox? buttonBox =
        _settingsButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (buttonBox == null) return;

    final Rect anchorRect =
        buttonBox.localToGlobal(Offset.zero) & buttonBox.size;
    final RenderBox? editorBox = context.findRenderObject() as RenderBox?;
    final double editorLeft =
        editorBox?.localToGlobal(Offset.zero).dx ?? anchorRect.left;

    setState(() => _isSettingsCardVisible = true);
    await SettingGraphSettingsCard.show(
      context: context,
      anchorRect: anchorRect,
      editorLeft: editorLeft,
    );
    if (!mounted) return;
    setState(() => _isSettingsCardVisible = false);
  }

  /// 切换快捷键侧边栏
  void _toggleShortcutPanel() {
    setState(() => _isShortcutPanelVisible = !_isShortcutPanelVisible);
  }

  /// 构建快捷键侧边栏，作为图谱导航下方的浮层
  Widget _buildShortcutPanel(ColorScheme colorScheme, Color canvasColor) {
    return Align(
      alignment: Alignment.centerRight,
      child: EditorShortcutPanel(
        colorScheme: colorScheme,
        canvasColor: canvasColor,
        width: _shortcutPanelWidth,
        groups: settingGraphShortcutGroups,
        onClose: _toggleShortcutPanel,
      ),
    );
  }

  Widget _buildTopBarDivider(ColorScheme colorScheme) {
    return Container(
      width: 1,
      height: 20,
      color: colorScheme.outlineVariant.withValues(alpha: 0.5),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return EditorTopBar(
      backgroundColor: ColorUtils.getEditorBackgroundColorForTheme(context),
      icon: MaterialIcons.graph_3,
      iconColor: colorScheme.primary,
      title: Row(
        children: [
          Text(
            '设定图谱',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          ),
          const SizedBox(width: 2),
          EditorTopBarIconButton(
            key: _settingsButtonKey,
            icon: Icons.settings_outlined,
            tooltip: '设置',
            onTap: _showSettingsCard,
            isSelected: _isSettingsCardVisible,
            showSelectedBackground: false,
          ),
        ],
      ),
      actions: [
        if (_isBatchSelectionMode) ...[
          EditorTopBarIconButton(
            icon: isAllCardsSelected
                ? Icons.check_box_rounded
                : isPartialCardsSelected
                ? Icons.indeterminate_check_box_rounded
                : Icons.check_box_outline_blank_rounded,
            tooltip: isAllCardsSelected ? '取消全选' : '全选',
            onTap: toggleSelectAllCards,
            isSelected: isAllCardsSelected || isPartialCardsSelected,
            showSelectedBackground: false,
          ),
          const SizedBox(width: 4),
          EditorTopBarIconButton(
            icon: Icons.close_rounded,
            tooltip: '退出批量选择',
            onTap: exitBatchSelectionMode,
          ),
        ] else ...[
          if (PlatformCapabilities.supportsKeyboardShortcuts) ...[
            EditorTopBarIconButton(
              icon: Icons.keyboard_outlined,
              tooltip: '快捷键',
              onTap: _toggleShortcutPanel,
              isSelected: _isShortcutPanelVisible,
            ),
            const SizedBox(width: 6),
            _buildTopBarDivider(colorScheme),
            const SizedBox(width: 6),
          ],
          if (PlatformCapabilities.isMobile) ...[
            EditorTopBarIconButton(
              icon: Icons.checklist_rounded,
              tooltip: '批量选择',
              onTap: enterBatchSelectionMode,
            ),
            const SizedBox(width: 6),
          ],
          EditorTopBarIconButton(
            icon: MaterialIcons.markdown_document,
            tooltip: '添加文本（Markdown）',
            onTap: _handleAddText,
          ),
          EditorTopBarIconButton(
            icon: Icons.image_outlined,
            tooltip: '添加图片',
            onTap: _handleAddImage,
          ),
          EditorTopBarIconButton(
            icon: MaterialIcons.note_stack_add,
            tooltip: '引入内容',
            onTap: _handleImport,
          ),
          EditorTopBarIconButton(
            icon: Icons.sticky_note_2_outlined,
            tooltip: '添加注释',
            onTap: _handleAddComment,
          ),
        ],
      ],
    );
  }

  Widget _buildCanvas(BuildContext context) {
    final SettingsService settings = SettingsService.instance;
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color canvasColor = ColorUtils.getEditorBackgroundColorForTheme(
      context,
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final Size size = Size(constraints.maxWidth, constraints.maxHeight);
        if (size != _viewportSize) {
          _viewportSize = size;
          _scheduleInitialFit();
        }
        _scheduleGuidesIfNeeded();

        return Stack(
          fit: StackFit.expand,
          children: [
            NodeEditor(
              key: _canvasKey,
              controller: _controller,
              theme: _buildTheme(context),
              nodeBuilder: _buildNode,
              commentBuilder: _buildComment,
              // 低缩放下用草图替代整卡构建，保证适应画布视图的流畅度
              sketches: _resolveSketches(context),
              // 左键拖动画布，Shift+左键框选；中键、右键也能拖动画布
              canvasDragBehavior: CanvasDragBehavior.pan,
              // 拖动热区由卡片自身标出，文本区不参与拖动
              useHostDragHandles: true,
              dragCursor: _dragCursor,
              // 缩放手柄跟随卡片强调色
              resizeGripColor: settingGraphNodeResizeGripColor,
              // 移动端放大缩放手柄的感应热区
              resizeGripHitSize: PlatformCapabilities.isMobile ? 32 : null,
              // 移动端未选中卡片不拦截画布手势，方便从卡片内容区平移画布
              unselectedNodeTranslucent: PlatformCapabilities.isMobile,
              // 移动端放大锚点点击与长按的感应热区
              portHitRadius: PlatformCapabilities.isMobile ? 22 : null,
              // 移动端靠选中卡片展开未连线的锚点
              revealPortsOnSelection: PlatformCapabilities.isMobile,
              onNodeDragStart: _handleCardDragStart,
              onNodeDragEnd: _handleCardDragEnd,
              onNodeDragCopy: _duplicateNodesForDrag,
              // 触摸长按锚点进入移动的等待时间
              portLongPressDuration: const Duration(milliseconds: 300),
              // 右下角留给缩放控件，导航面板移到右上角
              minimap: settings.settingGraphMinimapEnabled
                  ? const MinimapConfig(
                      title: '图谱导航',
                      alignment: Alignment.topRight,
                    )
                  : null,
              minimapController: _minimapController,
              overlay: _isShortcutPanelVisible
                  ? _buildShortcutPanel(colorScheme, canvasColor)
                  : null,
              onGroupColorMenu: _showGroupColorMenu,
              onMinimapSettingsMenu: _showMinimapSettingsMenu,
              contextMenus: null,
              onContextMenu: _showContextMenu,
              onPasteRequest: (scenePosition) => unawaited(
                _pasteFromSystemClipboard(scenePosition: scenePosition),
              ),
              // 移动端点按卡片后立即刷新底部快捷栏；批量模式下切换卡片选区
              onNodeTap: PlatformCapabilities.isMobile
                  ? (node) {
                      if (_isBatchSelectionMode) {
                        toggleBatchCard(node.id);
                      } else {
                        _notifySelectionChanged();
                        if (mounted) setState(() {});
                      }
                    }
                  : null,
              onConnectionTap: PlatformCapabilities.isMobile
                  ? (_) => _notifySelectionChanged()
                  : null,
              // 批量模式下锚点不参与选择
              onPortTap: PlatformCapabilities.isMobile
                  ? (port) {
                      if (_isBatchSelectionMode) return;
                      toggleSelectedPort(port);
                    }
                  : null,
              selectedPort: PlatformCapabilities.isMobile && !_isBatchSelectionMode
                  ? _selectedPort
                  : null,
              onCanvasTap: PlatformCapabilities.isMobile
                  ? (_) => clearSelectedPort()
                  : null,
            ),
            if (_cardGuideRect != null)
              _guideTarget(_guideCardKey, _cardGuideRect!),
            if (_headerGuideRect != null)
              _guideTarget(_guideHeaderKey, _headerGuideRect!),
            if (_portGuideRect != null)
              _guideTarget(_guidePortKey, _portGuideRect!),
            if (_importGuideRect != null)
              _guideTarget(_importGuideCardKey, _importGuideRect!),
            // 顶部操作栏投在画布上的渐隐阴影
            const Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: EditorTopBarShadow(),
            ),
            if (_isLoading) AbsorbPointer(child: _buildLoadingOverlay(context)),
            if (!_isLoading && _loadError != null)
              AbsorbPointer(child: _buildErrorOverlay(context)),
            if (!_isLoading &&
                _loadError == null &&
                _controller.graph.nodes.isEmpty)
              _buildEmptyHint(context),
            if (!_isLoading &&
                !PlatformCapabilities.isMobile &&
                _controller.graph.nodes.isNotEmpty &&
                settings.settingGraphBottomHintEnabled)
              EditorBottomHintOverlay(
                colorScheme: colorScheme,
                onClose: () => settings.updateSettingGraphBottomHintEnabled(false),
                onHeightChanged: (height) {
                  if (mounted && height > 0 && height != _bottomHintMeasuredHeight) {
                    setState(() => _bottomHintMeasuredHeight = height);
                  }
                },
                hints: const [
                  '{双击}卡片编辑或跳转',
                  '{右键}管理锚点与连接线',
                  '{Ctrl+拖动}复制卡片',
                  '{Alt}拖拽锚点移动',
                  '{H}隐藏卡片标题与底边',
                ],
              ),
            // 快捷键侧边栏占据右侧时隐藏右下角浮层，避免重叠
            if (!_isLoading && _loadError == null && !_isShortcutPanelVisible)
              Positioned.fill(
                child: ListenableBuilder(
                  listenable: Listenable.merge([
                    _selectionChange,
                    _secondaryPanelVisible,
                  ]),
                  builder: (context, _) {
                    final bool isMobile = PlatformCapabilities.isMobile;
                    final double occupancy = CanvasControlLayout.occupancy(
                      isMobile: isMobile,
                      showDesktopHint:
                          !isMobile && settings.settingGraphBottomHintEnabled,
                      desktopHintOccupancy: _bottomHintMeasuredHeight > 0
                          ? EditorBottomHint.reservedHeightFor(
                              _bottomHintMeasuredHeight)
                          : EditorBottomHint.reservedHeight,
                      secondaryPanelVisible:
                          isMobile && _secondaryPanelVisible.value,
                      mobileBarVisible: _graphCapsuleVisible,
                    );
                    return ValueListenableBuilder<int>(
                      valueListenable: _controller.clipboard.changes,
                      builder: (context, _, _) => CanvasControlStack(
                        colorScheme: colorScheme,
                        bottomOccupancy: occupancy,
                        pasteVisible: isMobile && _controller.clipboard.canPaste,
                        onPaste: _pasteFromClipboard,
                        pasteTooltip: '粘贴',
                        onZoomOut: () => _zoomBy(1 / 1.2),
                        onZoomIn: () => _zoomBy(1.2),
                        onReset: _resetToOriginalScale,
                        onFit: _fitToContent,
                      ),
                    );
                  },
                ),
              ),
          ],
        );
      },
    );
  }

  Widget _buildNode(
    BuildContext context,
    GraphNode node,
    NodeRenderState state,
  ) {
    final SettingGraphNodeType type = SettingGraphNodeType.fromValue(node.type);
    final String imageFileName = settingGraphNodeImageFileName(node);
    final String? imagePath = imageFileName.isEmpty
        ? null
        : BookFolderService.settingImageFilePath(
            widget.filePath,
            imageFileName,
          );

    return ValueListenableBuilder<SettingGraphSearchHit?>(
      valueListenable: _searchHit,
      builder: (context, hit, _) => SettingGraphNodeCard(
        node: node,
        state: state,
        editable: !_isBatchSelectionMode && !settingGraphNodeLocked(node),
        imageFilePath: imagePath,
        sourcePreview: _sourcePreviews[node.id],
        searchHit: hit?.nodeId == node.id ? hit : null,
        onTitleChanged: (title) => _updateNodeTitle(node, title),
        onTextContentChanged: (markdown) => _updateTextContent(node, markdown),
        onContentDoubleTap:
            type == SettingGraphNodeType.text ||
                type == SettingGraphNodeType.image
            ? null
            : () => unawaited(_handleNodeJump(node)),
        onEditBegin: () {
          // 移动端进入编辑即视为选中该卡片，快捷栏才有明确的操作对象
          if (PlatformCapabilities.isMobile) {
            _controller.selection.selectNode(node.id);
          }
          _beginNodeEdit();
        },
        onEditEnd: _endNodeEdit,
        onUndo: () => _handleTextUndo(node.id),
        onRedo: () => _handleTextRedo(node.id),
        onRecordSnapshot: (before, after) =>
            _textUndo.record(node.id, before: before, after: after),
        restoreState: _textRestore[node.id],
        historyVersion: _historyVersion,
        editInDialog:
            PlatformCapabilities.isMobile &&
            SettingsService.instance.settingGraphEditInDialog,
        onEditInDialog: (offset) => unawaited(_openTextEditDialog(node, offset)),
        previewScrollOffset: _previewScrollOffsets[node.id],
        previewScrollVersion: _previewScrollVersion,
        onUnlock: () => _setNodesLocked(<String>[node.id], false),
        onToggleCollapsed: () => _toggleNodeCollapsed(node),
      ),
    );
  }

  Widget _buildComment(BuildContext _, GraphNode node, NodeRenderState state) {
    return ValueListenableBuilder<SettingGraphSearchHit?>(
      valueListenable: _searchHit,
      builder: (context, hit, _) => SettingGraphCommentView(
        node: node,
        controller: _controller,
        editRequest: _commentEditRequest,
        editable: !_isBatchSelectionMode && !settingGraphNodeLocked(node),
        isSelected: state.isSelected,
        isHovered: state.isHovered,
        searchHit: hit?.nodeId == node.id ? hit : null,
        onEditBegin: () => _beginCommentEdit(node.id),
        onEditEnd: _endCommentEdit,
        editInDialog:
            PlatformCapabilities.isMobile &&
            SettingsService.instance.settingGraphEditInDialog,
        onEditInDialog: () => unawaited(_openCommentEditDialog(node)),
        onUnlock: () => _setNodesLocked(<String>[node.id], false),
      ),
    );
  }

  /// 低缩放下的卡片草图配置
  ///
  /// 缩放低于阈值时由画布批量绘制草图，不再构建整卡控件，是「适应画布」
  /// 视图下掉帧的主要优化点。配置按配色与字号缓存，保证草图的缓存键稳定。
  NodeSketches _resolveSketches(BuildContext context) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final SettingsService settings = SettingsService.instance;
    final (ColorScheme, String, double) key = (
      scheme,
      settings.settingGraphFontFamily,
      settings.settingGraphFontSize,
    );
    final NodeSketches? cached = _sketches;
    if (cached != null && _sketchesKey == key) return cached;
    _sketchesKey = key;
    return _sketches = NodeSketches(
      // 该缩放以下文字已难以辨读，改由草图批量绘制；移动端更晚切换
      below: PlatformCapabilities.isMobile ? 0.25 : 0.40,
      // 不做抖动过渡：过渡区间会同时构建卡片并叠加草图，既难看又更卡
      dither: 0,
      // 每帧最多建 2 张实卡，其余先用草图顶上：单帧构建成本可控，不会整屏一起卡
      mountsPerFrame: 2,
      sketch: (node, size) => settingGraphNodeSketch(node, size, scheme),
    );
  }

  NodeEditorTheme _buildTheme(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color background = ColorUtils.getEditorBackgroundColorForTheme(
      context,
    );

    return NodeEditorTheme(
      background: background,
      showGrid: SettingsService.instance.settingGraphShowGrid,
      showConnectionArrows: SettingsService.instance.settingGraphShowArrows,
      connectionStyle:
          SettingsService.instance.settingGraphConnectionStyle ==
              AppSettings.settingGraphConnectionOrthogonal
          ? ConnectionStyle.orthogonal
          : ConnectionStyle.curved,
      gridLine: colorScheme.onSurface.withValues(alpha: 0.06),
      gridLineMajor: colorScheme.onSurface.withValues(alpha: 0.1),
      connectionColor: colorScheme.outline.withValues(alpha: 0.9),
      selectedConnectionColor: colorScheme.primary,
      hoveredConnectionColor: colorScheme.onSurfaceVariant,
      pendingConnectionColor: colorScheme.primary,
      invalidConnectionColor: colorScheme.error,
      portColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.8),
      portHoverColor: colorScheme.primary,
      portBorderColor: background,
      selectionColor: colorScheme.primary,
      // 选框留在卡片外侧并保持缝隙，圆角随外扩同步放大以与卡片同心
      selectionInset: 3,
      selectionRadius: const Radius.circular(15),
      selectionRadiusFor: _selectionRadiusFor,
      marqueeColor: colorScheme.primary,
    );
  }

  /// 注释卡片圆角为 8、普通卡片为 12，选框圆角各外扩 3 才能同心
  static Radius _selectionRadiusFor(GraphNode node) => Radius.circular(
    NodeComment.isComment(node) ? 11 : 15,
  );

  Widget _buildLoadingOverlay(BuildContext context) {
    return ColoredBox(
      color: ColorUtils.getEditorBackgroundColorForTheme(context),
      child: const Center(child: CircularProgressIndicator(strokeWidth: 2.4)),
    );
  }

  Widget _buildErrorOverlay(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return ColoredBox(
      color: ColorUtils.getEditorBackgroundColorForTheme(context),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.error_outline_rounded,
              size: 34,
              color: colorScheme.error,
            ),
            const SizedBox(height: 10),
            Text(
              _loadError!,
              style: context.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            TextButton.icon(
              onPressed: _loadGraph,
              icon: const Icon(Icons.refresh, size: 18),
              label: const Text('重试'),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildEmptyHint(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Center(
      child: Padding(
        padding: EdgeInsets.symmetric(
          horizontal: PlatformCapabilities.isMobile ? 16 : 0,
        ),
        child: Container(
          constraints: const BoxConstraints(maxWidth: 420),
          padding: const EdgeInsets.fromLTRB(28, 30, 28, 26),
          decoration: BoxDecoration(
            color: colorScheme.surface.withValues(alpha: 0.94),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: colorScheme.outlineVariant.withValues(alpha: 0.5),
            ),
            boxShadow: [
              BoxShadow(
                color: Colors.black.withValues(alpha: 0.06),
                blurRadius: 24,
                offset: const Offset(0, 10),
              ),
            ],
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 52,
                height: 52,
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Icon(
                  MaterialIcons.scatter_plot,
                  size: 26,
                  color: colorScheme.primary,
                ),
              ),
              const SizedBox(height: 16),
              Text(
                '开始绘制设定图谱',
                style: context.titleMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                '引入大纲、节点或正文，也可以添加 Markdown 文档和图片，\n拖动卡片锚点即可建立连接。',
                textAlign: TextAlign.center,
                style: context.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                  height: 1.6,
                ),
              ),
              const SizedBox(height: 20),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  FilledButton.icon(
                    onPressed: _handleImport,
                    icon: const Icon(Icons.library_add_outlined, size: 18),
                    label: const Text('引入内容'),
                  ),
                  const SizedBox(width: 10),
                  OutlinedButton.icon(
                    onPressed: _handleAddText,
                    icon: const Icon(MaterialIcons.markdown_document, size: 18),
                    label: const Text('添加文本'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _pasteFromClipboard() {
    unawaited(_pasteFromSystemClipboard());
  }

  void _handleFragmentCopied(GraphFragment fragment) {
    _canPasteNow = true;
    ClipboardStateCache.markHasContent();
    SettingGraphClipboardBridge.writeCopied(
      fragment: fragment,
      sourceFilePath: widget.filePath,
      bookUuid: widget.isNote ? null : _provider.currentBook?.uuid,
      isNote: widget.isNote,
    );
  }

  Future<void> _refreshCanPaste() async {
    if (_isCheckingPaste) return;
    _isCheckingPaste = true;
    try {
      final bool value = await SettingGraphClipboardBridge.canPaste();
      if (!mounted) return;
      if (_canPasteNow != value) {
        _canPasteNow = value;
        _controller.clipboard.changes.value++;
      }
    } finally {
      _isCheckingPaste = false;
    }
  }

  Future<void> _pasteFromSystemClipboard({Offset? scenePosition}) async {
    try {
      final SettingGraphClipboardRead read =
          await SettingGraphClipboardBridge.read();
      if (!mounted) return;

      final SettingGraphClipboardPayload? payload = read.payload;
      if (payload != null && payload.fragment.isNotEmpty) {
        GraphFragment fragment = _sanitizeClipboardSources(
          payload.fragment,
          sourceBookUuid: payload.bookUuid,
          sourceIsNote: payload.isNote,
        );
        fragment = await _copyClipboardImages(fragment, payload.sourceFilePath);
        if (!mounted || fragment.isEmpty) return;
        final Offset base = scenePosition ??
            _nextPlacement(contentSize: _clipboardContentSize(fragment));
        final Set<String> ids = _controller.clipboard.pasteFragment(
          fragment,
          scenePosition: base,
          remember: true,
        );
        if (ids.isNotEmpty) _notifySelectionChanged();
        return;
      }

      // 剪贴板已不属于当前私有片段，立即丢弃本实例残留的内部缓冲，防止旧卡片回放
      if (_controller.clipboard.buffer != null) {
        _controller.clipboard.clear();
      }

      // 带实质文字的 HTML 富文本（网页/Word 图文选区）优先转换为 Markdown 卡片
      final String? html = read.html;
      if (html != null && html.trim().isNotEmpty) {
        final HtmlMarkdownResult htmlResult = HtmlToMarkdown.convert(
          html,
          sourceUrl: read.sourceUrl,
        );
        if (htmlResult.hasTextOutsideImages &&
            htmlResult.markdown.isNotEmpty) {
          final GraphFragment htmlFragment =
              SettingGraphClipboardBridge.fragmentFromMarkdown(htmlResult.markdown);
          final Offset base = scenePosition ??
              _nextPlacement(contentSize: _clipboardContentSize(htmlFragment));
          final Set<String> ids = _controller.clipboard.pasteFragment(
            htmlFragment,
            scenePosition: base,
            remember: false,
          );
          if (ids.isNotEmpty) {
            _notifySelectionChanged();
            return;
          }
        }
      }

      // 文件列表中的原图优先于位图缩略图，保证清晰度与原格式
      if (read.imageFilePaths.isNotEmpty) {
        final bool pasted = await _pasteImageFilesFromClipboard(
          read.imageFilePaths,
          scenePosition: scenePosition,
        );
        if (pasted || !mounted) return;
      }

      if (read.hasImage) {
        final bool pasted = await _pasteBitmapImageFromClipboard(
          scenePosition: scenePosition,
        );
        if (pasted || !mounted) return;
      }

      final String? plainText = read.plainText;
      if (plainText != null && plainText.trim().isNotEmpty) {
        final GraphFragment textFragment =
            SettingGraphClipboardBridge.fragmentFromPlainText(plainText);
        final Offset base = scenePosition ??
            _nextPlacement(contentSize: _clipboardContentSize(textFragment));
        final Set<String> ids = _controller.clipboard.pasteFragment(
          textFragment,
          scenePosition: base,
          remember: false,
        );
        if (ids.isNotEmpty) _notifySelectionChanged();
      }
    } catch (error, stack) {
      FlutterError.reportError(FlutterErrorDetails(
        exception: error,
        stack: stack,
        context: ErrorDescription('pasting setting graph clipboard'),
      ));
    }
  }

  Future<bool> _pasteImageFilesFromClipboard(
    List<String> paths, {
    Offset? scenePosition,
  }) async {
    final List<GraphNode> nodes = <GraphNode>[];
    for (final path in paths) {
      final File file = File(path);
      if (!await file.exists()) continue;
      final Uint8List bytes = await file.readAsBytes();
      final Size? size = await _imagePixelSize(bytes);
      if (size == null || size.width <= 0 || size.height <= 0) continue;
      final String ext = p.extension(path).isEmpty
          ? _imageExtensionOf(bytes)
          : p.extension(path);
      final String? fileName = await _writeImageToTargetDir(
        bytes,
        extension: ext,
        sourceFilePath: file.path,
      );
      if (fileName == null) continue;
      final String title = p.basenameWithoutExtension(path).trim();
      nodes.add(_buildClipboardImageNode(
        title: title.isEmpty ? '图片' : title,
        imageFileName: fileName,
        aspectRatio: size.width / size.height,
      ));
    }
    if (nodes.isEmpty || !mounted) return false;
    return _insertImageNodes(nodes, scenePosition: scenePosition);
  }

  Future<bool> _pasteBitmapImageFromClipboard({Offset? scenePosition}) async {
    Uint8List? bytes;
    try {
      bytes = await RichClipboard.readImageBytes();
    } catch (_) {
      return false;
    }
    if (bytes == null || bytes.isEmpty || !mounted) return false;
    final Size? size = await _imagePixelSize(bytes);
    if (size == null || size.width <= 0 || size.height <= 0 || !mounted) {
      return false;
    }
    final String? fileName = await _writeImageToTargetDir(
      bytes,
      extension: _imageExtensionOf(bytes),
    );
    if (fileName == null || !mounted) return false;
    final GraphNode node = _buildClipboardImageNode(
      title: '图片',
      imageFileName: fileName,
      aspectRatio: size.width / size.height,
    );
    return _insertImageNodes(<GraphNode>[node], scenePosition: scenePosition);
  }

  static GraphNode _buildClipboardImageNode({
    required String title,
    required String imageFileName,
    required double aspectRatio,
  }) {
    const double width = settingGraphDefaultWidth;
    final double height = settingGraphImageCardHeight(
      width: width,
      aspectRatio: aspectRatio,
      hasSource: false,
    );
    return createSettingGraphNode(
      id: 'clipboard_image_${const Uuid().v4()}',
      type: SettingGraphNodeType.image,
      position: Offset.zero,
      title: title,
      imageFileName: imageFileName,
      imageAspectRatio: aspectRatio,
      width: width,
      height: math.min(height, settingGraphNodeMaxHeight),
    );
  }

  bool _insertImageNodes(List<GraphNode> nodes, {Offset? scenePosition}) {
    final List<GraphNode> positioned = <GraphNode>[
      for (int i = 0; i < nodes.length; i++)
        nodes[i].copyWith(position: Offset(i * 28.0, i * 28.0)),
    ];
    final GraphFragment fragment = GraphFragment(
      graph: NodeGraph(nodes: positioned),
      origin: Offset.zero,
    );
    final Offset base =
        scenePosition ?? _nextPlacement(contentSize: _clipboardContentSize(fragment));
    final Set<String> ids = _controller.clipboard.pasteFragment(
      fragment,
      scenePosition: base,
      remember: false,
    );
    if (ids.isNotEmpty) _notifySelectionChanged();
    return ids.isNotEmpty;
  }

  static Future<Size?> _imagePixelSize(Uint8List bytes) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    try {
      buffer = await ui.ImmutableBuffer.fromUint8List(bytes);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      if (descriptor.width <= 0 || descriptor.height <= 0) return null;
      return Size(descriptor.width.toDouble(), descriptor.height.toDouble());
    } catch (_) {
      return null;
    } finally {
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  static String _imageExtensionOf(Uint8List bytes) {
    if (bytes.length >= 4 &&
        bytes[0] == 0x89 &&
        bytes[1] == 0x50 &&
        bytes[2] == 0x4E &&
        bytes[3] == 0x47) {
      return '.png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return '.jpg';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0x47 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46) {
      return '.gif';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 &&
        bytes[1] == 0x49 &&
        bytes[2] == 0x46 &&
        bytes[3] == 0x46 &&
        bytes[8] == 0x57 &&
        bytes[9] == 0x45) {
      return '.webp';
    }
    if (bytes.length >= 2 && bytes[0] == 0x42 && bytes[1] == 0x4D) {
      return '.bmp';
    }
    return '.png';
  }

  Future<String?> _writeImageToTargetDir(
    Uint8List bytes, {
    required String extension,
    String? sourceFilePath,
  }) async {
    final String? targetImageDir = BookFolderService.settingImageDirectory(
      widget.filePath,
    );
    if (targetImageDir == null) return null;

    if (sourceFilePath != null && sourceFilePath.isNotEmpty) {
      final String normalizedDir = p.normalize(targetImageDir);
      final String normalizedSourceDir = p.normalize(
        File(sourceFilePath).parent.path,
      );
      if (normalizedDir == normalizedSourceDir) {
        final String existingName = p.basename(sourceFilePath);
        _trackedImageFileNames.add(existingName);
        return existingName;
      }
    }

    await Directory(targetImageDir).create(recursive: true);
    final String fileName = 'graph_${const Uuid().v4()}$extension';
    await File(p.join(targetImageDir, fileName)).writeAsBytes(bytes);
    _trackedImageFileNames.add(fileName);
    return fileName;
  }

  /// 跨书或来源已不存在时清空卡片的来源定位信息，同书且来源存在则保留
  GraphFragment _sanitizeClipboardSources(
    GraphFragment fragment, {
    required String? sourceBookUuid,
    required bool sourceIsNote,
  }) {
    final String? currentBookUuid =
        widget.isNote ? null : _provider.currentBook?.uuid;
    final bool sameLibrary = sourceIsNote == widget.isNote &&
        (sourceIsNote ||
            (sourceBookUuid != null &&
                currentBookUuid != null &&
                sourceBookUuid == currentBookUuid));

    bool sourceExists(GraphNode node, String sourceId) {
      final SettingGraphNodeType type = SettingGraphNodeType.fromValue(node.type);
      if (type == SettingGraphNodeType.chapter) {
        return !widget.isNote &&
            _provider.chapters.any((chapter) => chapter.uuid == sourceId);
      }
      if (widget.isNote) {
        return _provider.noteItems.any((item) => item.uuid == sourceId);
      }
      return _provider.settingItems.any((item) => item.uuid == sourceId);
    }

    bool changed = false;
    final List<GraphNode> nextNodes = <GraphNode>[
      for (final node in fragment.graph.nodes.values)
        _sanitizeNodeSource(node, sameLibrary, sourceExists, onChanged: () {
          changed = true;
        }),
    ];
    if (!changed) return fragment;
    return GraphFragment(
      graph: fragment.graph.putNodes(nextNodes),
      origin: fragment.origin,
    );
  }

  static GraphNode _sanitizeNodeSource(
    GraphNode node,
    bool sameLibrary,
    bool Function(GraphNode, String) sourceExists, {
    required VoidCallback onChanged,
  }) {
    final String sourceId = settingGraphNodeSourceId(node);
    if (sourceId.isEmpty) return node;
    if (sameLibrary && sourceExists(node, sourceId)) return node;
    onChanged();
    final Map<String, Object?> data = Map<String, Object?>.of(node.data)
      ..['sourceId'] = ''
      ..['sourceLabel'] = ''
      ..['sourceNodeId'] = ''
      ..['sourceNodePath'] = ''
      ..remove('sourceParagraphIndex')
      ..remove('sourceParagraphCount');
    return node.copyWith(data: data);
  }

  /// 跨目录粘贴时把引用的图片复制到当前图谱的 image 目录并改写引用名
  Future<GraphFragment> _copyClipboardImages(
    GraphFragment fragment,
    String sourceFilePath,
  ) async {
    final String? targetImageDir = BookFolderService.settingImageDirectory(
      widget.filePath,
    );
    if (targetImageDir == null) return fragment;
    final String? sourceImageDir = BookFolderService.settingImageDirectory(
      sourceFilePath,
    );
    final bool sameDir = sourceImageDir != null &&
        p.normalize(sourceImageDir) == p.normalize(targetImageDir);

    final Set<String> names = <String>{
      for (final node in fragment.graph.nodes.values)
        if (settingGraphNodeImageFileName(node).isNotEmpty)
          settingGraphNodeImageFileName(node),
    };
    if (names.isEmpty) return fragment;

    final Map<String, String> mappedNames = <String, String>{};
    for (final rawName in names) {
      final String safeName = rawName.split(RegExp(r'[\\/]')).last.trim();
      if (safeName.isEmpty) continue;
      if (sameDir) {
        _trackedImageFileNames.add(safeName);
        mappedNames[rawName] = safeName;
        continue;
      }

      final File? sourceFile = sourceImageDir == null
          ? null
          : File(p.join(sourceImageDir, safeName));
      if (sourceFile == null || !await sourceFile.exists()) continue;

      await Directory(targetImageDir).create(recursive: true);
      String targetName = safeName;
      File targetFile = File(p.join(targetImageDir, targetName));
      if (await targetFile.exists() &&
          !await _filesHaveSameBytes(sourceFile, targetFile)) {
        final String hash = _shortHashOfBytes(await sourceFile.readAsBytes());
        final String stem = p.basenameWithoutExtension(safeName);
        targetName = '${stem}_$hash${p.extension(safeName)}';
        targetFile = File(p.join(targetImageDir, targetName));
      }
      if (!await targetFile.exists()) {
        await sourceFile.copy(targetFile.path);
      }
      mappedNames[rawName] = targetName;
      _trackedImageFileNames.add(targetName);
    }

    final List<GraphNode> nextNodes = <GraphNode>[
      for (final node in fragment.graph.nodes.values)
        _replaceNodeImageName(node, mappedNames),
    ];
    return GraphFragment(
      graph: fragment.graph.putNodes(nextNodes),
      origin: fragment.origin,
    );
  }

  static GraphNode _replaceNodeImageName(
    GraphNode node,
    Map<String, String> mappedNames,
  ) {
    final String name = settingGraphNodeImageFileName(node);
    final String? mapped = mappedNames[name];
    if (name.isEmpty || mapped == null || mapped == name) return node;
    final Map<String, Object?> data = Map<String, Object?>.of(node.data)
      ..['imageFileName'] = mapped;
    return node.copyWith(data: data);
  }

  static Future<bool> _filesHaveSameBytes(File a, File b) async {
    final List<int> first = await a.readAsBytes();
    final List<int> second = await b.readAsBytes();
    if (first.length != second.length) return false;
    for (int i = 0; i < first.length; i++) {
      if (first[i] != second[i]) return false;
    }
    return true;
  }

  static String _shortHashOfBytes(List<int> bytes) {
    int hash = 0xcbf29ce484222325;
    for (final byte in bytes) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0xFFFFFFFFFFFFFFFF;
    }
    return hash.toRadixString(16);
  }

  void _zoomBy(double factor) {
    if (_viewportSize.isEmpty) return;
    _controller.camera.zoomBy(
      factor,
      focalScreenPoint: Offset(
        _viewportSize.width / 2,
        _viewportSize.height / 2,
      ),
    );
  }

  void _resetToOriginalScale() {
    if (_viewportSize.isEmpty) return;
    _controller.camera.setScale(
      1.0,
      focalScreenPoint: Offset(
        _viewportSize.width / 2,
        _viewportSize.height / 2,
      ),
    );
  }

  void _fitToContent() {
    if (_viewportSize.isEmpty) return;
    _controller.camera.fitToContent(_viewportSize);
  }
}

/// 右键子菜单中的卡片透明度拉条
class _SettingGraphOpacitySlider extends StatefulWidget {
  const _SettingGraphOpacitySlider({
    required this.readValue,
    required this.onChanged,
    required this.onChangeStart,
    required this.onChangeEnd,
  });

  /// 实时读取节点透明度，避免子菜单重开时回退到旧值
  final double Function() readValue;
  final ValueChanged<double> onChanged;
  final VoidCallback onChangeStart;
  final VoidCallback onChangeEnd;

  @override
  State<_SettingGraphOpacitySlider> createState() =>
      _SettingGraphOpacitySliderState();
}

class _SettingGraphOpacitySliderState
    extends State<_SettingGraphOpacitySlider> {
  late double _value = widget.readValue();
  bool _dragging = false;

  @override
  void didUpdateWidget(covariant _SettingGraphOpacitySlider oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_dragging) _value = widget.readValue();
  }

  @override
  Widget build(BuildContext context) {
    if (!_dragging) _value = widget.readValue();
    final ColorScheme colors = Theme.of(context).colorScheme;
    return SliderTheme(
      data: SliderThemeData(
        trackHeight: 3,
        thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
        overlayShape: const RoundSliderOverlayShape(overlayRadius: 12),
        activeTrackColor: colors.primary,
        inactiveTrackColor: colors.surfaceContainerHighest,
        thumbColor: colors.primary,
        overlayColor: colors.primary.withValues(alpha: 0.12),
      ),
      child: SizedBox(
        width: 180,
        child: Slider(
          value: _value,
          min: settingGraphNodeMinOpacity,
          max: 1,
          divisions: 16,
          onChanged: (value) {
            setState(() => _value = value);
            widget.onChanged(value);
          },
          onChangeStart: (_) {
            _dragging = true;
            widget.onChangeStart();
          },
          onChangeEnd: (_) {
            _dragging = false;
            widget.onChangeEnd();
          },
        ),
      ),
    );
  }
}
