import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:file_picker/file_picker.dart';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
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
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/workspace/editor/utils/drag_cursor.dart';
import 'package:quick_write/pages/workspace/editor/utils/shortcut_catalog.dart';
import 'package:quick_write/pages/workspace/editor/widgets/editor_shortcut_panel.dart';
import 'package:quick_write/pages/workspace/editor/widgets/editor_top_bar.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_palette.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_swatch_menu.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'setting_graph_auto_size.dart';
import 'setting_graph_comment_view.dart';
import 'setting_graph_import_dialog.dart';
import 'setting_graph_localizations.dart';
import 'setting_graph_node.dart';
import 'setting_graph_node_card.dart';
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
    this.onContentChanged,
    this.onContentLoaded,
    this.onNodeCountChanged,
    this.onSave,
  });

  /// 图谱数据文件绝对路径
  final String filePath;

  /// 图谱名称（标签页标题）
  final String title;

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
    implements SettingGraphSearchHost {
  late final NodeEditorController _controller;

  Size _viewportSize = Size.zero;
  bool _isLoading = true;
  String? _loadError;

  /// 载入图谱期间抑制「已修改」标记
  bool _suppressDirty = true;
  bool _needInitialFit = false;

  /// 新建节点的错位序号，避免连续添加时完全重叠
  int _placementSeed = 0;

  /// 是否处于节点内联编辑事务中
  bool _nodeEditActive = false;

  /// 是否处于透明度拉条事务中
  bool _opacityEditActive = false;

  /// 上一次上报的节点数，避免拖动时反复通知状态栏
  int _lastNodeCount = -1;

  /// 上一次处理通知时的图谱修订号，用于识别真正的内容变化
  int _lastContentRevision = -1;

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
    _controller.snapToGrid = SettingsService.instance.settingGraphSnapToGrid;
    _minimapController = MinimapController();
    _controller.layout.onMeasured = _handleLayoutMeasured;
    _controller.history.onJump = _handleHistoryJump;
    _controller.addListener(_handleGraphChanged);
    _provider = context.read<WorkspaceProvider>();
    _provider.addListener(_syncSearchHitVisibility);
    SettingsService.instance.addListener(_handleSettingsChanged);
    DragCursor.notifier.addListener(_handleDragCursorChanged);
    unawaited(DragCursor.load());
    _configureProject();
    _loadGraph();
  }

  @override
  void didUpdateWidget(covariant SettingGraphEditor oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.filePath != widget.filePath) _configureProject();
  }

  void _configureProject() {
    _controller.project.source = () =>
        SettingGraphStore.instance.readJson(widget.filePath);
    _controller.project.sink = (json) =>
        SettingGraphStore.instance.writeJson(widget.filePath, json);
  }

  @override
  void dispose() {
    if (_nodeEditActive) _controller.history.commitTransaction();
    _controller.history.onJump = null;
    _controller.removeListener(_handleGraphChanged);
    _provider.removeListener(_syncSearchHitVisibility);
    SettingsService.instance.removeListener(_handleSettingsChanged);
    DragCursor.notifier.removeListener(_handleDragCursorChanged);
    _minimapController.dispose();
    _commentEditRequest.dispose();
    _searchHit.dispose();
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

  /// 保存并给出结果提示
  Future<void> _handleSave() async {
    final bool success = await (widget.onSave?.call() ?? saveNow());
    if (!mounted) return;
    SnackBarService.show(context, success ? '图谱已保存' : '保存失败');
  }

  /// 立即保存图谱，返回是否成功
  Future<bool> saveNow() async {
    if (_isLoading || _loadError != null) return false;
    final bool success = await SettingGraphStore.instance.write(
      widget.filePath,
      GraphDocument(
        graph: _controller.graph,
        viewport: _controller.camera.viewport,
      ),
    );
    if (success) _controller.project.markSaved();
    return success;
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
      if (!mounted) return;
      final GraphDocument prepared = await _withImageAspectRatios(document);
      if (!mounted) return;

      _suppressDirty = true;
      _controller.project.open(prepared);
      _suppressDirty = false;
      _notifyNodeCount();
      unawaited(_refreshSourcePreviews());

      setState(() {
        _isLoading = false;
        _needInitialFit = prepared.viewport == null;
      });
      _scheduleInitialFit();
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
    _notifyNodeCount();
    // 相机平移、缩放与选中态变化不改变修订号，不属于内容变化；
    // 忽略它们可避免拖动画布时反复触发查找刷新与自动保存而掉帧
    final int revision = _controller.revision;
    if (revision == _lastContentRevision) return;
    _lastContentRevision = revision;
    if (_suppressDirty || _isLoading) return;
    if (_controller.project.isDirty) widget.onContentChanged?.call();
  }

  /// 节点数变化时通知工作台，用于底部状态栏展示
  void _notifyNodeCount() {
    final int count = _controller.graph.nodes.length;
    if (count == _lastNodeCount) return;
    _lastNodeCount = count;
    widget.onNodeCountChanged?.call(count);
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

  Offset _nextPlacement() {
    final double width = _viewportSize.width;
    final double height = _viewportSize.height;
    if (width <= 0 || height <= 0) return Offset.zero;

    final Offset center = _controller.camera.viewport.toScene(
      Offset(width / 2 - 134, height / 2 - 90),
    );
    final int index = _placementSeed++ % 6;
    return center + Offset(index * 26, index * 26);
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
  }) {
    _controller.addNode(
      createSettingGraphNode(
        id: _controller.nextId('node'),
        type: type,
        position: position ?? _nextPlacement(),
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
    unawaited(_refreshSourcePreviews());
  }

  Future<void> _handleImport([Offset? position]) async {
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    final SettingGraphImportResult? result = await showSettingGraphImportDialog(
      context: context,
      provider: provider,
    );
    if (result == null || !mounted) return;

    final Size? size = await _autoSizeForImport(result);
    if (!mounted) return;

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
      position: position,
      width: size?.width,
      height: size?.height,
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
    final item = provider.settingItems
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

  void _handleAddText([Offset? position]) {
    _addNode(
      type: SettingGraphNodeType.text,
      title: 'Markdown',
      content: '',
      sourceLabel: '文本',
      position: position,
    );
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
      final item = provider.settingItems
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
  }

  void _endNodeEdit() {
    if (!_nodeEditActive) return;
    _nodeEditActive = false;
    _controller.history.commitTransaction();
  }

  /// 使用项目右键菜单展示图谱的全部菜单项
  void _showContextMenu(NodeMenuTarget target, Offset position) {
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
      NodeMenuGroupTarget(:final group) => _groupMenuEntries(defaults, group),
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

  /// 连线右键菜单：定位收进子菜单，并提供方向切换
  List<ContextMenuItem> _connectionMenuItems(
    List<NodeMenuEntry> defaults,
    NodeConnection connection,
  ) {
    final Map<NodeMenuEntryId, NodeMenuEntry> byId = _entriesById(defaults);
    final NodeMenuEntry? source = byId[NodeMenuEntryId.goToSource];
    final NodeMenuEntry? destination = byId[NodeMenuEntryId.goToDestination];
    return [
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

  /// 编组颜色名，与 NodeGroup.palette 同序
  static const List<String> _groupColorNames = [
    '蓝色',
    '青色',
    '绿色',
    '琥珀色',
    '砖红色',
    '紫色',
  ];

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
        _groupColorNames[i],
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
      // 编组与锚点同组，卡片外观设置另起一组
      if (byId[NodeMenuEntryId.group] != null)
        _toContextItem(byId[NodeMenuEntryId.group]!),
      _toContextItem(
        NodeMenuEntry(
          label: '添加锚点',
          icon: Icons.add_link_rounded,
          children: [
            for (final option in _portSideOptions)
              NodeMenuEntry(
                label: option.label,
                onSelected: () => _addPort(node, option.side),
              ),
          ],
        ),
      ),
      const ContextMenuItem.divider(),
      _nodeColorMenuItem(node),
      _nodeCardStyleMenuItem(node),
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
        Icons.format_color_fill,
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
  ) {
    final Map<NodeMenuEntryId, NodeMenuEntry> byId = _entriesById(defaults);
    return [
      ContextMenuItem(
        labelText: '颜色',
        icon: Icons.palette_outlined,
        children: _groupColorMenuItems(group),
      ),
      ..._toContextItems([
        if (byId[NodeMenuEntryId.disband] != null)
          byId[NodeMenuEntryId.disband]!.copyWith(label: '解散'),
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
        icon: MaterialIcons.docs_add_on,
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
      if (byId[NodeMenuEntryId.paste] != null) byId[NodeMenuEntryId.paste]!,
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

  static const List<({String label, PortSide side})> _portSideOptions = [
    (label: '上方', side: PortSide.top),
    (label: '下方', side: PortSide.bottom),
    (label: '左侧', side: PortSide.left),
    (label: '右侧', side: PortSide.right),
  ];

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

  Future<void> _handleAddImage([Offset? position]) async {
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
      if (!mounted) return;

      _addNode(
        type: SettingGraphNodeType.image,
        title: p.basenameWithoutExtension(sourcePath),
        imageFileName: fileName,
        imageAspectRatio: await _readImageAspectRatio(sourcePath),
        sourceLabel: '图片',
        position: position,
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
  bool _addPortsForSelected(PortSide side) {
    final List<GraphNode> nodes = _selectedCards;
    if (nodes.isEmpty) return false;
    _controller.history.beginTransaction();
    for (final GraphNode node in nodes) {
      _addPort(node, side);
    }
    _controller.history.commitTransaction();
    return true;
  }

  /// 选中的非注释卡片
  List<GraphNode> get _selectedCards => [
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
    final List<GraphNode> nodes = _selectedCards;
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

  // ================= 界面 =================

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            _handleSave,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _handleSave,
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () {
          context.read<WorkspaceProvider>().openFindReplace();
        },
        const SingleActivator(LogicalKeyboardKey.keyF, meta: true): () {
          context.read<WorkspaceProvider>().openFindReplace();
        },
        // Ctrl+H：打开查找替换（Windows 习惯）
        const SingleActivator(LogicalKeyboardKey.keyH, control: true): () {
          context.read<WorkspaceProvider>().openFindReplace(showReplace: true);
        },
        // Cmd+Option+F：打开查找替换（macOS 习惯）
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
        EditorTopBarIconButton(
          icon: Icons.keyboard_outlined,
          tooltip: '快捷键',
          onTap: _toggleShortcutPanel,
          isSelected: _isShortcutPanelVisible,
        ),
        const SizedBox(width: 6),
        _buildTopBarDivider(colorScheme),
        const SizedBox(width: 6),
        EditorTopBarIconButton(
          icon: MaterialIcons.docs_add_on,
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

        return Stack(
          fit: StackFit.expand,
          children: [
            NodeEditor(
              controller: _controller,
              theme: _buildTheme(context),
              nodeBuilder: _buildNode,
              commentBuilder: _buildComment,
              // 左键拖动画布，Shift+左键框选；中键、右键也能拖动画布
              canvasDragBehavior: CanvasDragBehavior.pan,
              // 拖动热区由卡片自身标出，文本区不参与拖动
              useHostDragHandles: true,
              dragCursor: _dragCursor,
              // 缩放手柄跟随卡片强调色
              resizeGripColor: settingGraphNodeResizeGripColor,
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
            ),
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
                _controller.graph.nodes.isNotEmpty &&
                settings.settingGraphBottomHintEnabled)
              Positioned(left: 14, bottom: 14, child: _buildUsageHint(context)),
            // 快捷键侧边栏占据右侧时隐藏缩放控件，避免重叠
            if (!_isLoading && _loadError == null && !_isShortcutPanelVisible)
              Positioned(
                right: 16,
                bottom: 16,
                child: _buildZoomControls(context),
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
        onEditBegin: _beginNodeEdit,
        onEditEnd: _endNodeEdit,
        onUndo: () => _handleTextUndo(node.id),
        onRedo: () => _handleTextRedo(node.id),
        onRecordSnapshot: (before, after) =>
            _textUndo.record(node.id, before: before, after: after),
        restoreState: _textRestore[node.id],
        historyVersion: _historyVersion,
      ),
    );
  }

  Widget _buildComment(BuildContext _, GraphNode node, NodeRenderState _) {
    return ValueListenableBuilder<SettingGraphSearchHit?>(
      valueListenable: _searchHit,
      builder: (context, hit, _) => SettingGraphCommentView(
        node: node,
        controller: _controller,
        editRequest: _commentEditRequest,
        searchHit: hit?.nodeId == node.id ? hit : null,
      ),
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
      marqueeColor: colorScheme.primary,
    );
  }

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
              style: context.titleMedium?.copyWith(fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 8),
            Text(
              '引入大纲、节点或正文，也可以添加文本和图片，\n拖动卡片锚点即可建立连接。',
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
                  icon: const Icon(Icons.notes_rounded, size: 18),
                  label: const Text('添加文本'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildUsageHint(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.only(left: 10, right: 4, top: 2, bottom: 2),
      decoration: BoxDecoration(
        color: colorScheme.surface.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: colorScheme.outlineVariant.withValues(alpha: 0.4),
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            '双击卡片跳转 · 右键管理锚点与连接线 · 按住 Alt 拖拽锚点移动 · H 隐藏卡片标题与底部区域',
            style: context.labelSmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(width: 4),
          Tooltip(
            message: '关闭提示',
            child: MouseRegion(
              cursor: SystemMouseCursors.click,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => SettingsService.instance
                    .updateSettingGraphBottomHintEnabled(false),
                child: Padding(
                  padding: const EdgeInsets.all(4),
                  child: Icon(
                    Icons.close_rounded,
                    size: 13,
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 右下角缩放控件，样式参考思维导图
  Widget _buildZoomControls(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: colorScheme.surface,
      elevation: 4,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildZoomButton(
              context,
              Icons.remove_rounded,
              '缩小',
              () => _zoomBy(1 / 1.2),
            ),
            _buildZoomButton(
              context,
              Icons.add_rounded,
              '放大',
              () => _zoomBy(1.2),
            ),
            _buildZoomButton(
              context,
              MaterialIcons.view_real_size,
              '原始比例',
              _resetToOriginalScale,
            ),
            _buildZoomButton(
              context,
              Icons.center_focus_strong_outlined,
              '适应画布',
              _fitToContent,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildZoomButton(
    BuildContext context,
    IconData icon,
    String tooltip,
    VoidCallback onTap,
  ) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(
            icon,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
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
