import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:provider/provider.dart';
import 'package:uuid/uuid.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/workspace/book_folder_service.dart';
import 'package:quick_write/core/services/workspace/setting_graph_store.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'setting_graph_import_dialog.dart';
import 'setting_graph_node.dart';
import 'setting_graph_node_card.dart';

/// 设定图谱编辑器
class SettingGraphEditor extends StatefulWidget {
  const SettingGraphEditor({
    super.key,
    required this.filePath,
    required this.title,
    this.onContentChanged,
    this.onSave,
  });

  /// 图谱数据文件绝对路径
  final String filePath;

  /// 图谱名称（标签页标题）
  final String title;

  /// 图谱内容变化回调
  final VoidCallback? onContentChanged;

  /// 保存回调，由工作台保存当前标签页
  final Future<bool> Function()? onSave;

  @override
  State<SettingGraphEditor> createState() => SettingGraphEditorState();
}

/// 图谱编辑器状态，对外提供保存与撤销重做入口
class SettingGraphEditorState extends State<SettingGraphEditor> {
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

  @override
  void initState() {
    super.initState();
    _controller = NodeEditorController(definitions: settingGraphDefinitions);
    _controller.layout.onMeasured = _handleLayoutMeasured;
    _controller.addListener(_handleGraphChanged);
    _loadGraph();
  }

  @override
  void dispose() {
    if (_nodeEditActive) _controller.history.commitTransaction();
    _controller.removeListener(_handleGraphChanged);
    _controller.dispose();
    super.dispose();
  }

  // ================= 对外入口 =================

  bool get canUndo => _controller.history.canUndo;

  bool get canRedo => _controller.history.canRedo;

  void undo() {
    if (_controller.history.canUndo) _controller.history.undo();
  }

  void redo() {
    if (_controller.history.canRedo) _controller.history.redo();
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
    setState(() {
      _isLoading = true;
      _loadError = null;
    });

    try {
      final GraphDocument document = await SettingGraphStore.instance.read(
        widget.filePath,
      );
      if (!mounted) return;

      _suppressDirty = true;
      _controller.project.open(document);
      _suppressDirty = false;

      setState(() {
        _isLoading = false;
        _needInitialFit = document.viewport == null;
      });
      _scheduleInitialFit();
    } catch (e) {
      debugPrint('载入设定图谱失败: $e');
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _loadError = '图谱读取失败';
      });
    }
  }

  /// 图谱有未保存修改时通知工作台
  void _handleGraphChanged() {
    if (_suppressDirty || _isLoading) return;
    if (_controller.project.isDirty) widget.onContentChanged?.call();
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
    String imageFileName = '',
  }) {
    _controller.addNode(
      createSettingGraphNode(
        id: _controller.nextId('node'),
        type: type,
        position: _nextPlacement(),
        title: title,
        content: content,
        sourceId: sourceId,
        sourceLabel: sourceLabel,
        imageFileName: imageFileName,
      ),
    );
  }

  Future<void> _handleImport() async {
    final WorkspaceProvider provider = context.read<WorkspaceProvider>();
    final SettingGraphImportResult? result = await showSettingGraphImportDialog(
      context: context,
      provider: provider,
    );
    if (result == null || !mounted) return;

    _addNode(
      type: result.type,
      title: result.title,
      content: result.content,
      sourceId: result.sourceId,
      sourceLabel: result.sourceLabel,
    );
  }

  void _handleAddText() {
    _addNode(
      type: SettingGraphNodeType.text,
      title: '未命名文本',
      content: '',
      sourceLabel: '文本',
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

  void _updateNodeContent(GraphNode node, String content) {
    _controller.updateNode(
      node.id,
      (current) => current.withData({'content': content}),
    );
  }

  void _beginNodeEdit() {
    if (_nodeEditActive) return;
    _nodeEditActive = true;
    _controller.history.beginTransaction();
  }

  void _endNodeEdit() {
    if (!_nodeEditActive) return;
    _nodeEditActive = false;
    _controller.history.commitTransaction();
  }

  Future<void> _handleAddImage() async {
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
        sourceLabel: '图片',
      );
    } catch (e) {
      debugPrint('添加图片失败: $e');
      if (!mounted) return;
      SnackBarService.show(context, '图片添加失败');
    }
  }

  // ================= 界面 =================

  @override
  Widget build(BuildContext context) {
    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.keyS, control: true):
            _handleSave,
        const SingleActivator(LogicalKeyboardKey.keyS, meta: true): _handleSave,
      },
      child: Column(
        children: [
          _buildTopBar(context),
          Expanded(child: _buildCanvas(context)),
        ],
      ),
    );
  }

  Widget _buildTopBar(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: colorScheme.surface,
        border: Border(
          bottom: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
      ),
      child: Row(
        children: [
          Icon(MaterialIcons.flowchart, size: 18, color: colorScheme.primary),
          const SizedBox(width: 8),
          Expanded(
            child: Row(
              children: [
                Flexible(
                  child: Text(
                    widget.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: context.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                ListenableBuilder(
                  listenable: _controller,
                  builder: (context, _) => Text(
                    '${_controller.graph.nodes.length} 个节点',
                    style: context.labelSmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ),
          ),
          Flexible(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ListenableBuilder(
                listenable: _controller,
                builder: (context, _) => Row(
                  children: [
                    SmallToolbarButton(
                      icon: Icons.library_add_outlined,
                      tooltip: '导入设定 / 大纲节点 / 正文',
                      onPressed: _handleImport,
                    ),
                    SmallToolbarButton(
                      icon: Icons.notes_rounded,
                      tooltip: '添加文本',
                      onPressed: _handleAddText,
                    ),
                    SmallToolbarButton(
                      icon: Icons.image_outlined,
                      tooltip: '添加图片',
                      onPressed: _handleAddImage,
                    ),
                    SmallToolbarButton(
                      icon: Icons.save_outlined,
                      tooltip: '保存（Ctrl+S）',
                      onPressed: _handleSave,
                    ),
                    _buildDivider(colorScheme),
                    SmallToolbarButton(
                      icon: Icons.undo_rounded,
                      tooltip: '撤销',
                      iconColor: _controller.history.canUndo
                          ? null
                          : colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
                      onPressed: _controller.history.canUndo ? undo : null,
                    ),
                    SmallToolbarButton(
                      icon: Icons.redo_rounded,
                      tooltip: '重做',
                      iconColor: _controller.history.canRedo
                          ? null
                          : colorScheme.onSurfaceVariant.withValues(alpha: 0.3),
                      onPressed: _controller.history.canRedo ? redo : null,
                    ),
                    _buildDivider(colorScheme),
                    SmallToolbarButton(
                      icon: Icons.center_focus_strong_outlined,
                      tooltip: '适应画布',
                      onPressed: _fitToContent,
                    ),
                    SmallToolbarButton(
                      icon: Icons.zoom_in_rounded,
                      tooltip: '放大',
                      onPressed: () => _controller.camera.zoomBy(
                        1.2,
                        focalScreenPoint: Offset(
                          _viewportSize.width / 2,
                          _viewportSize.height / 2,
                        ),
                      ),
                    ),
                    SmallToolbarButton(
                      icon: Icons.zoom_out_rounded,
                      tooltip: '缩小',
                      onPressed: () => _controller.camera.zoomBy(
                        1 / 1.2,
                        focalScreenPoint: Offset(
                          _viewportSize.width / 2,
                          _viewportSize.height / 2,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDivider(ColorScheme colorScheme) {
    return Container(
      width: 1,
      height: 18,
      margin: const EdgeInsets.symmetric(horizontal: 6),
      color: colorScheme.outlineVariant.withValues(alpha: 0.5),
    );
  }

  Widget _buildCanvas(BuildContext context) {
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
              minimap: const MinimapConfig(title: '图谱导航'),
              contextMenus: NodeEditorMenus(
                showProjectMenu: false,
                build: (request, defaults) => [
                  for (final entry in defaults)
                    if (entry.id != NodeMenuEntryId.create) entry,
                ],
              ),
            ),
            if (_isLoading) AbsorbPointer(child: _buildLoadingOverlay(context)),
            if (!_isLoading && _loadError != null)
              AbsorbPointer(child: _buildErrorOverlay(context)),
            if (!_isLoading &&
                _loadError == null &&
                _controller.graph.nodes.isEmpty)
              _buildEmptyHint(context),
            if (!_isLoading && _controller.graph.nodes.isNotEmpty)
              Positioned(left: 14, bottom: 14, child: _buildUsageHint(context)),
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
    final String imageFileName = settingGraphNodeImageFileName(node);
    final String? imagePath = imageFileName.isEmpty
        ? null
        : BookFolderService.settingImageFilePath(
            widget.filePath,
            imageFileName,
          );

    return SettingGraphNodeCard(
      node: node,
      state: state,
      imageFilePath: imagePath,
      onTitleChanged: (title) => _updateNodeTitle(node, title),
      onContentChanged: (content) => _updateNodeContent(node, content),
      onEditBegin: _beginNodeEdit,
      onEditEnd: _endNodeEdit,
    );
  }

  NodeEditorTheme _buildTheme(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color background = ColorUtils.getEditorBackgroundColorForTheme(
      context,
    );

    return NodeEditorTheme(
      background: background,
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
                MaterialIcons.flowchart,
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
              '导入设定文件、大纲节点或正文，也可以添加文本和图片，\n拖动节点端口即可建立关联。',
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
                  label: const Text('导入内容'),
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

    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: colorScheme.surface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: colorScheme.outlineVariant.withValues(alpha: 0.4),
          ),
        ),
        child: Text(
          '双击标题编辑 · 拖右下角调整大小 · 文本卡片可直接输入',
          style: context.labelSmall?.copyWith(
            color: colorScheme.onSurfaceVariant,
          ),
        ),
      ),
    );
  }

  void _fitToContent() {
    if (_viewportSize.isEmpty) return;
    _controller.camera.fitToContent(_viewportSize);
  }
}
