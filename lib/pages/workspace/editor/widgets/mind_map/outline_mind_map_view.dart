import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/models/outline_mind_map_theme.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/clipboard_state_cache.dart';
import 'package:quick_write/core/utils/edge_pan_velocity.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import 'package:quick_write/shared/widgets/app_guide.dart';
import 'package:quick_write/shared/widgets/context_menu.dart';
import '../../utils/drag_cursor.dart';
import '../../utils/outline_text_style.dart';
import '../outline_editor_widgets.dart';
import '../outline_node_attachment.dart';
import '../outline_node_text_field.dart';
import 'outline_mind_map_attachment.dart';
import 'outline_mind_map_delegate.dart';
import 'outline_mind_map_layout.dart';
import 'outline_mind_map_painter.dart';
import 'outline_mind_map_text.dart';

/// 思维导图视图：自动布局、平移缩放、框选、折叠与导图内编辑
class OutlineMindMapView extends StatefulWidget {
  final ColorScheme colorScheme;
  final Color backgroundColor;
  final String title;
  final List<OutlineNode> roots;
  final String Function(OutlineNode node) textOf;
  final OutlineMindMapDelegate delegate;

  /// 外部控制器：用于在菜单关闭等场景恢复画布焦点
  final OutlineMindMapController? controller;

  /// 当前进入的主题节点 ID，切换主题时重新适应画布
  final String? rootNodeId;

  /// 新建主题的节点 ID：重排后把该节点摆到参考主题旧位置的下方并保证可见
  final String? revealNodeId;

  /// 选中节点集合，由编辑器持有：新建节点、撤销恢复等场景选框需要跟随焦点
  final Set<String> selectedNodeIds;

  /// 当前文件的导图主题配置
  final OutlineMindMapTheme theme;
  final bool loading;

  /// 批量选择模式：点击主题切换选中状态，不进入编辑
  final bool batchMode;

  const OutlineMindMapView({
    super.key,
    required this.colorScheme,
    required this.backgroundColor,
    required this.title,
    required this.roots,
    required this.textOf,
    required this.delegate,
    this.controller,
    this.rootNodeId,
    this.revealNodeId,
    this.selectedNodeIds = const <String>{},
    this.theme = OutlineMindMapTheme.defaults,
    this.loading = false,
    this.batchMode = false,
  });

  @override
  State<OutlineMindMapView> createState() => _OutlineMindMapViewState();
}

/// 一次拖拽的完整状态：被拖主题、指针位移与当前落点
///
/// 拖动期间只有被拖主题的「影子卡片」跟着指针走，原位的主题与子主题
/// 留在布局位置做半透明残影，整张导图不重排。
class _DragSession {
  _DragSession({
    required this.node,
    required this.startScene,
    required this.subtree,
  });

  /// 起手时被拖节点的布局，用于绘制跟手的影子卡片
  final MindMapNodeLayout node;

  /// 起手时指针在画布坐标系中的位置，用于保持抓取偏移
  final Offset startScene;

  /// 被拖节点及其全部可见后代，绘制残影与淡出连线时使用
  final Map<String, MindMapNodeLayout> subtree;

  String get nodeId => node.id;

  Offset delta = Offset.zero;
  MindMapDropTarget? target;
}

/// 一次折叠/展开的过渡快照：整张导图按同一进度在旧布局与新布局间插值
class _ToggleTransition {
  const _ToggleTransition({
    required this.previous,
    required this.layout,
    this.anchorNode,
    this.exitingEdges = const [],
    this.exitingCards = const [],
  });

  /// 变化前的布局，卡片与连线都从这里的矩形出发
  final MindMapLayout previous;

  /// 变化后的布局，卡片与连线滑向这里的矩形
  final MindMapLayout layout;

  /// 本次切换的主题，收起时子卡片收进它的折叠按钮
  final MindMapNodeLayout? anchorNode;

  /// 收起时消失的连线
  final List<MindMapEdge> exitingEdges;

  /// 收起时淡出的卡片快照
  final List<({Rect rect, Widget child})> exitingCards;
}

class _OutlineMindMapViewState extends State<OutlineMindMapView>
    with TickerProviderStateMixin {
  /// 导图底部快捷键提示内容，{按键} 渲染为按键徽标
  static const List<String> _bottomHints = [
    '{F2 / 空格}编辑选中主题',
    '{Enter}新建同级主题',
    '{Tab}新建子主题',
    '{Delete / X}删除选中主题',
    '按住 {Shift} + {鼠标左键} 拖动选区',
  ];

  static const double _minScale = 0.2;
  static const double _maxScale = 2.5;
  static const double _autoPanEdge = 56;
  static const double _autoPanSpeed = 600;
  static const Duration _reflowDuration = Duration(milliseconds: 150);
  static const Curve _reflowCurve = Curves.easeOutCubic;

  /// 展开时新卡片从折叠按钮处缩放到最终大小的起始比例
  static const double _enterScaleFrom = 0.2;

  /// 收起时子卡片收进折叠按钮时缩到的比例
  static const double _exitScaleFrom = 0.1;

  /// 原位残影的不透明度
  static const double _ghostOpacity = 0.3;

  /// 残影连线的不透明度
  static const double _ghostEdgeOpacity = 0.22;

  /// 跟手卡片压住落点横条时的不透明度
  static const double _previewObscuredOpacity = 0.7;

  /// 指针与最近主题的最大判定距离，超出后视为落在空白处
  static const double _dropReach = 200;

  /// 换行滞后距离：上一落点所在行不比新行差太多时保持不动
  static const double _dropRowBias = 16;

  /// 半区判定的滞后距离：上下/左右分界线上停留时不会来回抖动
  static const double _dropSplitHysteresis = 4;

  /// 卡片上贴近枝丫、判定为「成为子主题」的横向宽度占比，其余按上下半区插到前后
  static const double _dropInsideEdgeRatio = 0.3;

  /// 落点小卡片的固定尺寸，不随落点附近卡片大小变化
  static const Size _dropIndicatorSize = Size(50, 20);

  /// 重排时让新节点完整露出的视口留白
  static const double _revealMargin = 32;

  /// 移动端进入编辑时放大到的缩放比例，1.0 为原始字号尺寸
  static const double _editFocusScale = 1.0;

  /// 编辑聚焦时卡片两侧保留的视口留白
  static const double _editFocusMargin = 24;

  /// 视口裁剪外扩距离（画布坐标），避免边缘节点在平移时闪烁
  static const double _cullMargin = 480;

  /// 底部提示胶囊的实测高度
  double _bottomHintMeasuredHeight = 0;

  double _scale = 1.0;
  Offset _offset = Offset.zero;
  Size _viewportSize = Size.zero;
  bool _hasFitted = false;
  bool _focusRequested = false;

  MindMapLayout? _lastLayout;
  final GlobalKey _canvasKey = GlobalKey();

  /// 节点测量缓存：文本未变化时跳过文本测量
  final MindMapMeasureCache _measureCache = MindMapMeasureCache();

  /// 上次布局的内容签名与测量树，内容未变化时直接复用布局
  int? _layoutSignature;
  MindMapMeasuredTree? _layoutTree;

  /// 内容版本号：结构、文本、设置或附加高度变化时递增，用于跳过重复的签名计算
  int _contentRevision = 0;
  int? _layoutRevision;

  /// 画布补正动画：与节点位置动画同曲线同时长，使锚点节点在重排中纹丝不动
  late final AnimationController _offsetController;
  Offset _offsetFrom = Offset.zero;
  Offset _offsetTo = Offset.zero;
  double _scaleFrom = 1.0;
  double _scaleTo = 1.0;

  /// 下一次布局变化时优先保持屏幕位置的节点（如刚点开的折叠按钮）
  String? _anchorOverrideId;

  /// 正在播放的折叠/展开动效，动画结束后清空
  _ToggleTransition? _toggleTransition;

  late final AnimationController _toggleController;

  /// 等待下一次布局变化定位的新建节点
  String? _pendingRevealNodeId;

  /// 下一次布局丢弃旧的左右分配，按两侧高度重新平衡一级主题
  bool _rebalanceRequested = false;

  /// 中心主题引导的透明定位区与句柄
  final GlobalKey _titleGuideKey = GlobalKey();
  GuideHandle? _titleGuideHandle;
  bool _titleGuidePrepared = false;

  bool _isPanning = false;
  bool _isSelecting = false;
  Offset _selectionStart = Offset.zero;
  Offset _selectionPointerViewport = Offset.zero;
  Rect? _selectionRect;
  String? _pointerDownNodeId;

  /// 框选是否已经拖开，避免收尾落在节点上被当成点击
  bool _marqueeDragged = false;

  /// 拖拽时使用的收起手光标
  MouseCursor _dragCursor = DragCursor.current;

  Set<String> _selectedNodeIds = {};

  /// 悬停的节点与折叠按钮：折叠按钮只在悬停时出现
  String? _hoveredNodeId;
  String? _hoveredToggleNodeId;

  _DragSession? _drag;

  /// 松手落位：让被拖主题从松手处滑进目标位置，而不是弹回原位
  String? _landingNodeId;
  Rect? _landingRect;

  Offset _dragPointerViewport = Offset.zero;
  Offset _autoPanVelocity = Offset.zero;
  Duration _autoPanElapsed = Duration.zero;
  late final Ticker _autoPanTicker;

  final Map<String, TextEditingController> _textControllers = {};
  final Map<String, VoidCallback> _textListeners = {};
  final Map<String, String> _textSnapshots = {};

  int? _dragPointerId;
  Offset? _dragStartGlobal;

  /// 按下时输入框是否已聚焦：编辑态下不启动节点拖拽
  bool _pressOnFocusedEditor = false;

  /// 导图节点输入框的锚点 Key，供链接命中检测使用
  final Map<String, GlobalKey> _fieldKeys = {};

  /// 节点附加内容（关键词、图片、备注、表格）的 Key，用于拖拽起始位置命中检测
  final Map<String, GlobalKey> _attachmentKeys = {};

  /// 节点表格区域的 Key，用于判断右键是否落在表格上
  final Map<String, GlobalKey> _tableKeys = {};

  /// 附加内容实测高度（节点 ID → 高度），供布局精确计算卡片高度
  final Map<String, double> _extraHeights = {};

  /// 正在拖动调整图片尺寸的节点 ID（调整期间关闭重排的位置动画）
  String? _imageResizeNodeId;

  /// 按下是否落在节点附加内容上：落在附加内容上时不启动节点拖拽
  bool _pressOnAttachment = false;

  /// 拖拽落定后延迟恢复输入框，避开落位动画
  Timer? _restoreEditorTimer;

  /// 拖拽刚结束时抑制误判为点击
  DateTime? _lastDragEndAt;

  double _gestureStartScale = 1.0;
  Offset _lastFocalPoint = Offset.zero;
  final FocusNode _focusNode = FocusNode();

  /// 当前编辑主题的输入框焦点
  String? _editingFocusNodeId;
  FocusNode? _editingFocusNode;

  @override
  void initState() {
    super.initState();
    _autoPanTicker = createTicker(_onAutoPanTick);
    _offsetController = AnimationController(vsync: this, duration: _reflowDuration)
      ..addListener(_onOffsetTick)
      ..addStatusListener(_onOffsetStatus);
    _toggleController = AnimationController(vsync: this, duration: _reflowDuration)
      ..addStatusListener(_onToggleStatus);
    _selectedNodeIds = Set.of(widget.selectedNodeIds);
    _syncTextListeners();
    _syncEditingFocusNode();
    widget.controller?.bind(
      requestFocus: _requestFocus,
      rebalanceLayout: _rebalanceLayout,
      revealNode: _revealNode,
    );
    SettingsService.instance.addListener(_onSettingsChanged);
    // 抓取光标加载完成后刷新拖拽时的鼠标样式
    DragCursor.notifier.addListener(_onDragCursorChanged);
    unawaited(DragCursor.load());
  }

  @override
  void didUpdateWidget(covariant OutlineMindMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 父级重建可能修改了节点内容，交给签名比较确认是否真的需要重排
    _contentRevision++;
    if (widget.loading && !oldWidget.loading) _hasFitted = false;
    // 进入或退出主题后整张图已换掉，重新适应画布
    if (widget.rootNodeId != oldWidget.rootNodeId) {
      _hasFitted = false;
      _clearToggleTransition();
    }
    // 结构与平衡方式改变会重排一级主题：丢弃旧左右分配并重新适应画布
    if (widget.theme != oldWidget.theme) {
      _rebalanceRequested = true;
      if (widget.theme.structure != oldWidget.theme.structure ||
          widget.theme.balance != oldWidget.theme.balance) {
        _hasFitted = false;
        _clearToggleTransition();
      }
    }
    if (!identical(widget.controller, oldWidget.controller)) {
      oldWidget.controller?.unbind();
      widget.controller?.bind(
        requestFocus: _requestFocus,
        rebalanceLayout: _rebalanceLayout,
        revealNode: _revealNode,
      );
    }
    // 编辑器侧的选区变化（新建节点、撤销恢复）同步到视图，选框跟随焦点节点
    // 与视图自身选区比较：编辑器侧的旧 widget 可能带着未重建的脏值
    if (!setEquals(_selectedNodeIds, widget.selectedNodeIds)) {
      _selectedNodeIds = Set.of(widget.selectedNodeIds);
    }
    // 新建主题时记录节点，重排后把它摆到参考主题旧位置的下方
    if (widget.revealNodeId != null && widget.revealNodeId != oldWidget.revealNodeId) {
      _pendingRevealNodeId = widget.revealNodeId;
    }
    _pruneExtraHeights();
    _syncTextListeners();
    _syncEditingFocusNode();
  }

  @override
  void dispose() {
    _titleGuideHandle?.dismiss();
    widget.controller?.unbind();
    SettingsService.instance.removeListener(_onSettingsChanged);
    DragCursor.notifier.removeListener(_onDragCursorChanged);
    _restoreEditorTimer?.cancel();
    _editingFocusNode?.removeListener(_onEditingFocusChanged);
    _clearTextListeners();
    _autoPanTicker.dispose();
    _offsetController.dispose();
    _toggleController.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  /// 字号或字体变化后重新测量节点宽度
  void _onSettingsChanged() {
    if (!mounted) return;
    _contentRevision++;
    setState(() {});
  }

  /// 抓取光标加载完成，切换到自定义光标
  void _onDragCursorChanged() {
    if (!mounted) return;
    setState(() => _dragCursor = DragCursor.current);
  }

  /// 把键盘焦点交还画布
  void _requestFocus() {
    if (mounted) _focusNode.requestFocus();
  }

  /// 画布补正动画的每帧偏移：只在 Transform 内重建，不触发整棵树重排
  void _onOffsetTick() {
    final double t = _reflowCurve.transform(_offsetController.value);
    _offset = Offset.lerp(_offsetFrom, _offsetTo, t)!;
    _scale = _scaleFrom + (_scaleTo - _scaleFrom) * t;
  }

  /// 补正动画结束后按最终偏移刷新视口裁剪范围
  void _onOffsetStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted) setState(() {});
  }

  /// 折叠/展开动效结束后清空动效层
  void _onToggleStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && _toggleTransition != null && mounted) {
      setState(() => _toggleTransition = null);
    }
  }

  /// 平移画布到目标偏移，带与节点重排一致的回弹动画；[scale] 非空时同时缩放
  void _animateOffsetTo(Offset target, {double? scale}) {
    // 动画途中以目标值为基准，避免连续重排时把同一目标当成新目标重启
    final bool animating = _offsetController.isAnimating;
    final Offset reference = animating ? _offsetTo : _offset;
    final double targetScale = scale ?? (animating ? _scaleTo : _scale);
    if ((target - reference).distance < 0.5 &&
        (targetScale - (animating ? _scaleTo : _scale)).abs() < 0.0001) {
      return;
    }
    _offsetFrom = _offset;
    _offsetTo = target;
    _scaleFrom = _scale;
    _scaleTo = targetScale;
    _offsetController.forward(from: 0);
  }

  /// 用户主动平移、缩放时立即接管画布，中断进行中的补正动画
  void _stopOffsetAnimation() {
    if (_offsetController.isAnimating) _offsetController.stop();
  }

  void _unlistenTextController(String id) {
    final controller = _textControllers.remove(id);
    final listener = _textListeners.remove(id);
    if (controller != null && listener != null) controller.removeListener(listener);
    _textSnapshots.remove(id);
  }

  void _clearTextListeners() {
    for (final id in _textControllers.keys.toList()) {
      _unlistenTextController(id);
    }
  }

  void _syncTextListeners() {
    final Set<String> ids = {};
    void collect(OutlineNode node) {
      ids.add(node.id);
      for (final child in node.children) {
        collect(child);
      }
    }
    for (final root in widget.roots) {
      collect(root);
    }
    for (final id in _textControllers.keys.toList()) {
      if (!ids.contains(id)) _unlistenTextController(id);
    }
    for (final id in ids) {
      final controller = widget.delegate.controllerFor(id);
      if (controller == null) {
        _unlistenTextController(id);
        continue;
      }
      if (identical(_textControllers[id], controller)) continue;
      _unlistenTextController(id);
      void listener() => _onControllerTextChanged(id);
      controller.addListener(listener);
      _textControllers[id] = controller;
      _textListeners[id] = listener;
      _textSnapshots[id] = controller.text;
    }
  }

  void _onControllerTextChanged(String id) {
    final controller = _textControllers[id];
    if (controller == null || controller.text == _textSnapshots[id]) return;
    _textSnapshots[id] = controller.text;
    _contentRevision++;
    if (mounted) setState(() {});
  }

  /// 测量导图树，复用测量缓存与附加内容实测高度
  MindMapMeasuredTree? _measureTree({Map<String, bool>? previousSides}) => measureMindMap(
    roots: widget.roots,
    title: widget.title,
    textOf: widget.textOf,
    colorScheme: widget.colorScheme,
    previousSides: previousSides,
    extraHeights: _extraHeights,
    cache: _measureCache,
    theme: widget.theme,
  );

  /// 解析当前布局：内容未变化时复用上一次的测量树与布局
  ({MindMapLayout? layout, MindMapLayout? previous}) _resolveLayout() {
    final MindMapLayout? previous = _lastLayout;
    final int revision = _contentRevision;
    final bool revisionChanged = revision != _layoutRevision;
    // 平移、缩放、悬停等不改变内容，跳过签名计算直接复用布局
    final int signature = revisionChanged ? _layoutContentSignature() : (_layoutSignature ?? 0);
    final bool reusable = !_rebalanceRequested &&
        _layoutTree != null &&
        previous != null &&
        (!revisionChanged || signature == _layoutSignature);
    if (reusable) {
      _layoutRevision = revision;
      return (layout: previous, previous: previous);
    }

    // 文本变化重排时沿用上次的左右分配，避免节点跳侧；重新平衡时丢弃旧分配
    Map<String, bool>? previousSides;
    if (!_rebalanceRequested) {
      previousSides = {
        for (final item in previous?.nodes ?? const <MindMapNodeLayout>[]) item.id: item.isLeft,
      };
    }
    // 新建一级主题时沿用参考主题所在的侧，否则均衡分配可能把它甩到标题另一侧
    final String? revealId = _pendingRevealNodeId;
    if (previousSides != null && previous != null && revealId != null) {
      final String? anchorId = widget.delegate.editingNodeId ??
          (_selectedNodeIds.length == 1 ? _selectedNodeIds.first : null);
      final MindMapNodeLayout? anchor = anchorId == null ? null : previous.byId[anchorId];
      if (anchor != null) previousSides[revealId] = anchor.isLeft;
    }

    final MindMapMeasuredTree? tree = _measureTree(previousSides: previousSides);
    final MindMapLayout? layout = tree == null
        ? null
        : placeMindMap(
            tree,
            balance: widget.theme.balance,
            structure: widget.theme.structure,
          );
    _layoutTree = tree;
    _layoutSignature = signature;
    _layoutRevision = revision;
    _lastLayout = layout;
    return (layout: layout, previous: previous);
  }

  /// 布局输入签名：内容、设置或附加内容高度变化时才重新测量与排版
  int _layoutContentSignature() {
    final SettingsService settings = SettingsService.instance;
    int hash = Object.hash(
      widget.title,
      widget.theme,
      settings.outlineFontFamily,
      settings.outlineFontSize,
      settings.mindMapTopicWidth,
    );
    for (final entry in _extraHeights.entries) {
      hash = Object.hash(hash, entry.key, entry.value);
    }
    void visit(OutlineNode node) {
      hash = Object.hash(
        hash,
        node.id,
        widget.textOf(node),
        node.isExpanded,
        node.children.length,
        outlineNodeContentHash(node),
      );
      for (final child in node.children) {
        visit(child);
      }
    }

    for (final root in widget.roots) {
      visit(root);
    }
    return hash;
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return Container(color: widget.backgroundColor, child: _buildLoading());
    }

    final List<Color> branchColors =
        mindMapBranchColors(widget.colorScheme, theme: widget.theme);
    final ({MindMapLayout? layout, MindMapLayout? previous}) resolved = _resolveLayout();
    final MindMapLayout? layout = resolved.layout;
    // 平衡已生效，后续重排继续沿用这次的分配
    _rebalanceRequested = false;
    _prepareToggleTransition(resolved.previous, layout, branchColors);

    return Container(
      key: _canvasKey,
      color: widget.backgroundColor,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final Size viewport = constraints.biggest;
          final bool viewportChanged = viewport != _viewportSize;
          _viewportSize = viewport;

          if (layout == null || layout.isEmpty) return _buildEmpty();

          bool viewAdjusted = false;
          if (!_hasFitted) {
            _hasFitted = true;
            _applyFit(layout, viewport);
            viewAdjusted = true;
          }
          // 内容重排后把正在操作的节点留在原处，避免用户到画布别处寻找工作区
          if (!viewAdjusted) {
            _applyViewportAnchor(resolved.previous, layout);
            // 视口变化时重新居中编辑中的主题
            if (viewportChanged && (_editingFocusNode?.hasFocus ?? false)) {
              _scheduleEditingNodeFocus(zoom: false);
            }
          }

          if (!_focusRequested) {
            _focusRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _focusNode.requestFocus();
            });
          }

          final MindMapNodeLayout? titleLayout =
              layout.byId[MindMapLayoutConfig.titleNodeId];
          final Rect? titleGuideRect = titleLayout == null
              ? null
              : Rect.fromPoints(
                  titleLayout.rect.topLeft * _scale + _offset,
                  titleLayout.rect.bottomRight * _scale + _offset,
                );
          if (titleGuideRect != null && widget.delegate.onTitleTap != null) {
            _scheduleTitleGuide();
          }

          final _DragSession? drag = _drag;
          // 视口裁剪范围：只构建与绘制可见范围内的节点与连线
          final Rect? visibleScene = _visibleSceneRect();
          final bool showBottomHint = !PlatformCapabilities.isMobile &&
              SettingsService.instance.mindMapBottomHintEnabled;

          return Focus(
            focusNode: _focusNode,
            autofocus: true,
            onKeyEvent: _onKeyEvent,
            child: MouseRegion(
              cursor: _isPanning || drag != null ? _dragCursor : SystemMouseCursors.basic,
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _onPointerDown,
                // 拖动期间被拖主题只剩残影，指针事件由画布继续接管
                onPointerMove: _onCanvasPointerMove,
                onPointerUp: _onCanvasPointerUp,
                onPointerCancel: _onCanvasPointerCancel,
                onPointerSignal: _onPointerSignal,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: _onTapUp,
                  onSecondaryTapUp: _onSecondaryTapUp,
                  child: RawGestureDetector(
                    behavior: HitTestBehavior.opaque,
                    gestures: <Type, GestureRecognizerFactory>{
                      _MindMapScaleGestureRecognizer:
                          GestureRecognizerFactoryWithHandlers<_MindMapScaleGestureRecognizer>(
                            () => _MindMapScaleGestureRecognizer(debugOwner: this),
                            (_MindMapScaleGestureRecognizer instance) {
                              instance
                                ..shouldSkipPointer = _shouldSkipCanvasGesture
                                ..onStart = _onScaleStart
                                ..onUpdate = _onScaleUpdate
                                ..onEnd = _onScaleEnd;
                            },
                          ),
                    },
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: ClipRect(
                            child: OverflowBox(
                              alignment: Alignment.topLeft,
                              minWidth: 0,
                              maxWidth: double.infinity,
                              minHeight: 0,
                              maxHeight: double.infinity,
                              child: AnimatedBuilder(
                                animation: _offsetController,
                                builder: (context, child) {
                                  final Matrix4 matrix = Matrix4.identity()
                                    ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
                                    ..scaleByDouble(_scale, _scale, 1, 1);
                                  return Transform(
                                    transform: matrix,
                                    alignment: Alignment.topLeft,
                                    child: child,
                                  );
                                },
                                child: SizedBox(
                                  width: layout.size.width,
                                  height: layout.size.height,
                                  child: Stack(
                                    clipBehavior: Clip.none,
                                    children: [
                                      if (_toggleTransition != null && drag == null) ...[
                                        _buildTransitionEdges(layout, branchColors, visibleScene),
                                        _buildTransitionGhosts(),
                                        ..._buildTransitionNodes(layout, branchColors, visibleScene),
                                        ..._buildTransitionToggles(layout, visibleScene),
                                      ] else ...[
                                        Positioned.fill(
                                          child: CustomPaint(
                                            painter: MindMapConnectionPainter(
                                              edges: _buildEdgePaints(
                                                layout,
                                                drag,
                                                branchColors,
                                                visibleScene,
                                              ),
                                            ),
                                          ),
                                        ),
                                        ..._buildNodeWidgets(layout, drag, branchColors, visibleScene),
                                      ],
                                      // 指示器压在跟手卡片之下：卡片挡住小卡片时自己变半透明，
                                      // 指示器不反过来盖到卡片上
                                      if (drag != null) _buildDropIndicator(drag, layout),
                                      if (drag != null)
                                        _buildDragPreview(
                                          drag,
                                          branchColors,
                                          _indicatorCard(drag, layout),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (_selectionRect != null)
                          Positioned.fromRect(
                            rect: _selectionRect!,
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  color: widget.colorScheme.primary.withValues(alpha: 0.08),
                                  border: Border.all(color: widget.colorScheme.primary),
                                ),
                              ),
                            ),
                          ),
                        // 底部快捷键提示：三处编辑器共用同一浮动胶囊
                        if (showBottomHint)
                          EditorBottomHintOverlay(
                            colorScheme: widget.colorScheme,
                            onClose: () => SettingsService.instance
                                .updateMindMapBottomHintEnabled(false),
                            onHeightChanged: (height) {
                              if (mounted &&
                                  height > 0 &&
                                  height != _bottomHintMeasuredHeight) {
                                setState(() => _bottomHintMeasuredHeight = height);
                              }
                            },
                            hints: _bottomHints,
                          ),
                        if (titleGuideRect != null)
                          Positioned.fromRect(
                            rect: titleGuideRect,
                            child: IgnorePointer(
                              key: _titleGuideKey,
                              child: const SizedBox.expand(),
                            ),
                          ),
                        ListenableBuilder(
                          listenable: Listenable.merge([
                            if (widget.delegate.bottomCapsuleVisible != null)
                              widget.delegate.bottomCapsuleVisible!,
                            if (widget.delegate.secondaryPanelVisible != null)
                              widget.delegate.secondaryPanelVisible!,
                          ]),
                          builder: (context, _) {
                            final bool isMobile = PlatformCapabilities.isMobile;
                            final double occupancy = CanvasControlLayout.occupancy(
                              isMobile: isMobile,
                              showDesktopHint: showBottomHint,
                              desktopHintOccupancy: _bottomHintMeasuredHeight > 0
                                  ? EditorBottomHint.reservedHeightFor(
                                      _bottomHintMeasuredHeight)
                                  : EditorBottomHint.reservedHeight,
                              secondaryPanelVisible: isMobile &&
                                  (widget.delegate.secondaryPanelVisible?.value ??
                                      false),
                              mobileBarVisible:
                                  widget.delegate.isBottomCapsuleActive?.call() ??
                                      false,
                            );
                            return ValueListenableBuilder<bool>(
                              valueListenable:
                                  ClipboardStateCache.mindMapNodesCopied,
                              builder: (context, copied, _) => CanvasControlStack(
                                colorScheme: widget.colorScheme,
                                bottomOccupancy: occupancy,
                                pasteVisible: isMobile &&
                                    copied &&
                                    widget.delegate.onPaste != null,
                                onPaste: widget.delegate.onPaste,
                                pasteTooltip: '粘贴主题',
                                onZoomOut: () =>
                                    _zoomAt(_viewportCenter, 0.8),
                                onZoomIn: () =>
                                    _zoomAt(_viewportCenter, 1.25),
                                onReset: _resetToOriginalScale,
                                onFit: () =>
                                    setState(() => _applyFit(layout, _viewportSize)),
                              ),
                            );
                          },
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 节点位置随布局变化滑动过渡；被拖子树留在原位做半透明残影
  List<Widget> _buildNodeWidgets(
    MindMapLayout layout,
    _DragSession? drag,
    List<Color> branchColors,
    Rect? visibleScene,
  ) {
    final List<Widget> widgets = [];
    for (final item in layout.nodes) {
      if (!_isNodeOnScreen(item, visibleScene)) continue;
      final bool ghost = drag != null && drag.subtree.containsKey(item.id);
      widgets.add(_positionedNode(item, item.rect, branchColors, ghost: ghost));
    }
    // 折叠按钮压在卡片边框上，需排在节点之后才能盖住边框与连接线
    if (drag == null) {
      for (final item in layout.nodes) {
        if (!_isNodeOnScreen(item, visibleScene)) continue;
        if (_isToggleVisible(item)) widgets.add(_positionedToggle(item));
      }
    }
    return widgets;
  }

  /// 节点是否参与本帧构建：编辑中的节点即使移出视口也保持挂载，避免输入框被回收
  bool _isNodeOnScreen(MindMapNodeLayout item, Rect? visibleScene) =>
      visibleScene == null ||
      visibleScene.overlaps(item.rect) ||
      item.id == widget.delegate.editingNodeId;

  /// 视口在画布坐标系中的范围，四周外扩避免平移时边缘节点闪烁
  ///
  /// 画布补正动画期间不做裁剪：动画只重建 Transform，裁剪范围不会随之更新。
  Rect? _visibleSceneRect() {
    if (_viewportSize.isEmpty || _offsetController.isAnimating) return null;
    final Rect visible = Rect.fromLTWH(
      -_offset.dx / _scale,
      -_offset.dy / _scale,
      _viewportSize.width / _scale,
      _viewportSize.height / _scale,
    );
    return visible.inflate(_cullMargin);
  }

  /// 折叠按钮是否显示：展开图标常显，折叠图标只在选中该主题后出现（桌面端悬停也显示）
  bool _isToggleVisible(MindMapNodeLayout item) {
    if (!item.hasChildren || item.isTitle) return false;
    // 折叠态：展开图标常显，提示这里还有被收起的子主题
    if (!item.isExpanded) return true;
    if (_selectedNodeIds.contains(item.id)) return true;
    if (PlatformCapabilities.isMobile) return false;
    return _hoveredNodeId == item.id || _hoveredToggleNodeId == item.id;
  }

  void _setHoveredNode(String? id) {
    if (_hoveredNodeId == id) return;
    setState(() => _hoveredNodeId = id);
  }

  void _setHoveredToggle(String? id) {
    if (_hoveredToggleNodeId == id) return;
    setState(() => _hoveredToggleNodeId = id);
  }

  /// 折叠按钮居中压在节点朝外一侧的边框上
  Widget _positionedToggle(MindMapNodeLayout item) {
    const double hit = MindMapLayoutConfig.collapseButtonHitSize;
    final double centerX = item.isLeft ? item.rect.left : item.rect.right;
    final double centerY =
        item.rect.top + item.textRect.top + item.textRect.height / 2;
    return AnimatedPositioned(
      key: ValueKey<String>('__toggle_${item.id}__'),
      duration: _reflowDuration,
      curve: Curves.easeOutCubic,
      left: centerX - hit / 2,
      top: centerY - hit / 2,
      width: hit,
      height: hit,
      child: _buildCollapseButton(item),
    );
  }

  Widget _positionedNode(
    MindMapNodeLayout item,
    Rect rect,
    List<Color> branchColors, {
    bool ghost = false,
  }) {
    // 松手落位：先落在松手处，下一帧再滑向目标位置
    final Rect target = _landingNodeId == item.id ? (_landingRect ?? rect) : rect;
    final bool landing = _landingNodeId == item.id;
    return _AnimatedNodePosition(
      key: ValueKey<String>(item.id),
      left: target.left,
      top: target.top,
      width: target.width,
      duration: landing || _imageResizeNodeId != null ? Duration.zero : _reflowDuration,
      curve: _reflowCurve,
      child: _buildNode(item, branchColors, ghost: ghost),
    );
  }

  /// 跟随指针的拖拽卡片：只保留文本与关键词，不重复挂载附加内容
  Widget _buildDragPreview(_DragSession drag, List<Color> branchColors, Rect? dropCard) {
    final MindMapNodeLayout item = drag.node;
    final Offset origin = item.rect.topLeft + drag.delta;
    // 卡片压住落点小卡片时变半透明，让它透出来
    final bool obscured =
        dropCard != null &&
        Rect.fromLTWH(origin.dx, origin.dy, item.rect.width, _previewCardHeight(item))
            .overlaps(dropCard.inflate(1));
    return Positioned(
      left: origin.dx,
      top: origin.dy,
      width: item.rect.width,
      child: IgnorePointer(
        child: Opacity(
          opacity: obscured ? _previewObscuredOpacity : 1,
          child: _buildPreviewCard(item, branchColors),
        ),
      ),
    );
  }

  /// 拖拽卡片的实际高度：只含文本与关键词，不含图片、备注、表格
  double _previewCardHeight(MindMapNodeLayout item) {
    final double bottomInset =
        MindMapLayoutConfig.nodeBorderReserve +
        MindMapLayoutConfig.verticalPadding(item.depth) +
        item.textOpticalShift;
    double height = item.textRect.bottom + bottomInset;
    // 关键词行：与 mindMapAttachmentEstimate 保持同一基准
    if (item.node?.keywords.isNotEmpty ?? false) height += 4 + 21;
    return height;
  }

  /// 拖拽卡片外观：与卡片同底色、同圆角、同内边距，附上抬起的投影
  Widget _buildPreviewCard(MindMapNodeLayout item, List<Color> branchColors) {
    final Color branchColor = item.isTitle
        ? widget.colorScheme.primary
        : branchColors[item.branchIndex % branchColors.length];
    final Color background = item.isTitle
        ? (mindMapRootColor(theme: widget.theme) ?? widget.colorScheme.inverseSurface)
        : item.depth == 1
        ? mindMapCardColor(widget.colorScheme, branchColor, subdued: false)
        : item.depth == 2
        ? mindMapCardColor(widget.colorScheme, branchColor, subdued: true)
        // 深层主题平时没有底色，拿起时补一层，避免只浮着一行字
        : widget.colorScheme.surface;
    final double borderWidth = MindMapLayoutConfig.nodeBorderWidth;
    final Rect textRect = item.textRect;
    final double rightPadding = math.max(0, item.rect.width - textRect.left - textRect.width);
    final double bottomInset =
        MindMapLayoutConfig.nodeBorderReserve +
        MindMapLayoutConfig.verticalPadding(item.depth) +
        item.textOpticalShift;
    final OutlineNode? node = item.node;

    return Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SettingsService.instance.mindMapCardRadius),
        border: Border.all(
          color: item.depth >= 3 ? branchColor.withValues(alpha: 0.45) : Colors.transparent,
          width: borderWidth,
        ),
        boxShadow: [
          BoxShadow(
            color: widget.colorScheme.shadow.withValues(alpha: 0.22),
            blurRadius: 22,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Padding(
        padding: EdgeInsets.only(
          left: math.max(0, textRect.left - borderWidth),
          right: math.max(0, rightPadding - borderWidth),
          top: math.max(0, textRect.top - borderWidth),
          bottom: math.max(0, bottomInset - borderWidth),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: textRect.width,
              height: textRect.height,
              child: Text.rich(
                item.textSpan,
                maxLines: item.lineCount,
                overflow: TextOverflow.ellipsis,
                textDirection: TextDirection.ltr,
                strutStyle: StrutStyle.fromTextStyle(
                  item.textSpan.style ?? const TextStyle(),
                  forceStrutHeight: true,
                ),
              ),
            ),
            if (node != null && node.keywords.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(top: 4),
                child: MindMapKeywordChips(node: node, colorScheme: widget.colorScheme),
              ),
          ],
        ),
      ),
    );
  }

  /// 落点指示器：一张主题色的小卡片，代表松手后新主题落在这里
  Widget _buildDropIndicator(_DragSession drag, MindMapLayout layout) {
    final Rect? card = _indicatorCard(drag, layout);
    if (card == null) return const SizedBox.shrink();
    return Positioned.fill(
      child: IgnorePointer(
        child: CustomPaint(
          painter: MindMapDropIndicatorPainter(
            card: card,
            color: widget.colorScheme.primary,
            radius: SettingsService.instance.mindMapCardRadius,
          ),
        ),
      ),
    );
  }

  /// 落点小卡片的位置，供绘制、落点连线与「卡片是否挡住它」共用
  ///
  /// 同级插入落在目标所在列的间隙里，成为子主题落在子主题那一列，
  /// 与将来真正生成的主题卡片同一对齐方式。
  Rect? _indicatorCard(_DragSession? drag, MindMapLayout? layout) {
    final MindMapDropTarget? target = drag?.target;
    if (drag == null || target == null || layout == null) return null;
    final MindMapNodeLayout? node = layout.byId[target.targetNodeId];
    if (node == null) return null;

    final double width = _dropIndicatorSize.width;
    final double height = _dropIndicatorSize.height;
    final double centerY = node.rect.top + node.textRect.center.dy;

    // 中心主题没有固定朝向：按指针所在的一侧摆
    if (node.isTitle) {
      final bool right = (drag.startScene + drag.delta).dx >= node.rect.center.dx;
      final double left = right
          ? node.rect.right + MindMapLayoutConfig.horizontalGap
          : node.rect.left - MindMapLayoutConfig.horizontalGap - width;
      return Rect.fromLTWH(left, centerY - height / 2, width, height);
    }

    if (_isTimeline && target.placement == MindMapDropPlacement.inside) {
      if (node.depth == 1) {
        // 子主题挂在主线上下方
        final double left = node.rect.center.dx + MindMapLayoutConfig.timelineChildInset;
        final double top = node.siblingIndex.isEven
            ? node.rect.top - MindMapLayoutConfig.timelineTrunkGap - height
            : node.rect.bottom + MindMapLayoutConfig.timelineTrunkGap;
        return Rect.fromLTWH(left, top, width, height);
      }
      return Rect.fromLTWH(
        node.rect.right + MindMapLayoutConfig.horizontalGap,
        centerY - height / 2,
        width,
        height,
      );
    }

    if (_isTimeline && node.depth == 1) {
      // 同级插入落在卡片左右间隙
      final double left = target.placement == MindMapDropPlacement.before
          ? node.rect.left - MindMapLayoutConfig.timelineGap / 2 - width / 2
          : node.rect.right + MindMapLayoutConfig.timelineGap / 2 - width / 2;
      return Rect.fromLTWH(left, centerY - height / 2, width, height);
    }

    if (target.placement == MindMapDropPlacement.inside) {
      final double left = node.isLeft
          ? node.rect.left - MindMapLayoutConfig.horizontalGap - width
          : node.rect.right + MindMapLayoutConfig.horizontalGap;
      return Rect.fromLTWH(left, centerY - height / 2, width, height);
    }

    // 同级插入：与目标同列，居中于与相邻主题之间的间隙
    final double gapCenterY = target.placement == MindMapDropPlacement.before
        ? node.rect.top - MindMapLayoutConfig.verticalGap / 2
        : node.rect.bottom + MindMapLayoutConfig.verticalGap / 2;
    final double left = node.isLeft ? node.rect.right - width : node.rect.left;
    return Rect.fromLTWH(left, gapCenterY - height / 2, width, height);
  }

  /// 构建单个导图节点
  ///
  /// [ghost] 为拖拽中的原位残影：只保留外观，不可交互。
  Widget _buildNode(MindMapNodeLayout item, List<Color> branchColors, {bool ghost = false}) {
    final bool selected = !ghost && _selectedNodeIds.contains(item.id);
    final bool isFirstLevel = !item.isTitle && item.depth == 1;
    final bool isSecondLevel = !item.isTitle && item.depth == 2;
    final bool editing = !ghost && !item.isTitle && widget.delegate.editingNodeId == item.id;
    final Color branchColor = item.isTitle
        ? widget.colorScheme.primary
        : branchColors[item.branchIndex % branchColors.length];

    final Color background = item.isTitle
        ? (mindMapRootColor(theme: widget.theme) ?? widget.colorScheme.inverseSurface)
        : isFirstLevel
        ? mindMapCardColor(widget.colorScheme, branchColor, subdued: false)
        : isSecondLevel
        ? mindMapCardColor(widget.colorScheme, branchColor, subdued: true)
        : Colors.transparent;
    // 卡片本身不描边，落点由指示器表达
    final Color borderColor = Colors.transparent;

    // 编辑态补回输入框的光标预留宽度，使换行位置与预览一致
    final Rect textRect = editing
        ? Rect.fromLTRB(
            item.textRect.left,
            item.textRect.top,
            item.textRect.right + MindMapLayoutConfig.textEditingCaretMargin,
            item.textRect.bottom,
          )
        : item.textRect;

    // 深层主题没有卡片底色，编辑时光标按画布底色取对比色
    final Color cursorBackground = background == Colors.transparent ? widget.backgroundColor : background;
    // 批量选择时文本与附加内容不响应自身手势，点击统一由节点勾选接管
    final Widget? rawExtra = _buildNodeExtra(item, cursorBackground);
    final Widget? extra = rawExtra == null
        ? null
        : AbsorbPointer(absorbing: widget.batchMode, child: rawExtra);
    final Widget textContent = AbsorbPointer(
      absorbing: widget.batchMode,
      child: _buildNodeContent(item, editing, cursorBackground),
    );
    final double borderWidth = MindMapLayoutConfig.nodeBorderWidth;
    // 文本区右侧留白由卡片宽度与文本矩形反推，编辑态补回的光标宽度也能被吸收
    final double cardRightPadding = math.max(0, item.rect.width - textRect.left - textRect.width);
    // 边框会被 Container 并入内边距，需从内边距中扣除，卡片高度才与布局矩形一致
    final double textBottomInset =
        MindMapLayoutConfig.nodeBorderReserve +
        MindMapLayoutConfig.verticalPadding(item.depth) +
        item.textOpticalShift;

    final Widget cardBody = Container(
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(SettingsService.instance.mindMapCardRadius),
        border: Border.all(color: borderColor, width: borderWidth),
      ),
      // 文本与附加内容纵向排列，卡片高度由内容实际尺寸决定
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Padding(
            padding: EdgeInsets.only(
              left: math.max(0, textRect.left - borderWidth),
              right: math.max(0, cardRightPadding - borderWidth),
              top: math.max(0, textRect.top - borderWidth),
              bottom: math.max(0, textBottomInset - borderWidth),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: textRect.width,
                  height: textRect.height,
                  child: textContent,
                ),
                if (extra != null)
                  MeasureSize(
                    key: _attachmentKeyFor(item.id),
                    onSizeChanged: (size) => _onExtraMeasured(item.id, size.height),
                    child: extra,
                  ),
              ],
            ),
          ),
        ],
      ),
    );

    // 右键菜单覆盖整张卡片，卡片边缘的留白也能唤出菜单
    final Widget card = item.isTitle || ghost || widget.delegate.onSecondaryTap == null
        ? cardBody
        : SecondaryTapRegion(
            shouldHandle: (position) => _shouldHandleNodeSecondaryTap(item.id, position),
            onSecondaryTapDown: (position) {
              _updateSelection(_selectionForContextTap(item.id));
              widget.delegate.onSecondaryTap!.call(item.id, position);
            },
            child: cardBody,
          );

    // 编辑态（输入框已聚焦）在拖动时判定，见 onPointerMove
    // 批量选择模式下只勾选，不拖动主题
    final bool canDrag = !item.isTitle && !widget.delegate.readOnly && !widget.batchMode;
    // 移动端点按：批量选择时同样需要点击切换勾选；批量模式下桌面端也走点按
    final bool tapEnabled = !item.isTitle &&
        !widget.delegate.readOnly &&
        (PlatformCapabilities.isMobile || widget.batchMode);
    final bool dragByLongPress = canDrag && PlatformCapabilities.isMobile;
    final bool dragByPan = canDrag && !PlatformCapabilities.isMobile;

    // 独立光栅化，使缩放时预览与输入框的抗锯齿条件一致
    final Widget nodeContent = RepaintBoundary(
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          if (selected)
            Positioned(
              left: -2,
              top: -2,
              right: -2,
              bottom: -2,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      SettingsService.instance.mindMapCardRadius + 2,
                    ),
                    border: Border.all(
                      color: widget.colorScheme.primary.withValues(alpha: 0.6),
                      width: 2,
                    ),
                  ),
                ),
              ),
            ),
          card,
        ],
      ),
    );

    if (ghost) {
      return IgnorePointer(child: Opacity(opacity: _ghostOpacity, child: nodeContent));
    }

    return MouseRegion(
      // 平移与拖动期间指针滑到节点上，仍保持抓取光标
      cursor: _isPanning || _drag != null
          ? _dragCursor
          : widget.delegate.readOnly
          ? SystemMouseCursors.basic
          : SystemMouseCursors.click,
      // 悬停时浮出折叠按钮；标题节点与拖动期间不参与
      onEnter: _drag != null || item.isTitle ? null : (_) => _setHoveredNode(item.id),
      onExit: _drag != null || item.isTitle ? null : (_) => _setHoveredNode(null),
      child: Listener(
        behavior: HitTestBehavior.translucent,
        // 桌面端用原始指针事件做小阈值拖拽，避免与画布手势识别器争抢竞技场
        onPointerDown: dragByPan
            ? (event) {
                if (event.buttons != kPrimaryButton) return;
                _dragPointerId = event.pointer;
                _dragStartGlobal = event.position;
                // 在输入框自己抢焦点之前记录编辑态，避免按下后才聚焦导致判定漂移
                _pressOnFocusedEditor = widget.delegate.focusNodeFor(item.id)?.hasFocus ?? false;
                // 附加内容（图片、备注、表格）有自己的拖拽与选择手势，不从其上发起节点拖动
                _pressOnAttachment = _isPointerOnAttachment(item.id, event.position);
              }
            : null,
        onPointerMove: dragByPan
            ? (event) {
                // 起拖之后指针事件统一由画布接管，节点本身不再处理
                if (event.pointer != _dragPointerId || _drag != null) return;
                final Offset? start = _dragStartGlobal;
                if (start == null) return;
                if ((event.position - start).distance < 4) return;
                // 编辑态或附加内容上：不做节点拖拽，把拖动留给文字/内容自身
                if (_pressOnFocusedEditor || _pressOnAttachment) return;
                // Shift 拖拽用于框选，不在节点上起拖动
                if (HardwareKeyboard.instance.isShiftPressed) return;
                _startNodeDrag(item.id, event.position);
              }
            : null,
        onPointerUp: (event) {
          // 移动端点击由 GestureDetector 的 tap 判定，拖动平移画布后松手不会选中主题
          if (!dragByPan) return;
          final bool wasDragging = _drag?.nodeId == item.id;
          // 附加内容（图片、备注、表格）自行处理点击与焦点，不由节点抢占
          final bool onAttachment =
              _pressOnAttachment || _isPointerOnAttachment(item.id, event.position);
          if (event.pointer != _dragPointerId) return;
          _dragPointerId = null;
          _dragStartGlobal = null;
          _pressOnFocusedEditor = false;
          _pressOnAttachment = false;
          if (wasDragging) _endNodeDrag();
          if (onAttachment) return;
          if (wasDragging || item.isTitle || editing || widget.delegate.readOnly) return;
          if (_marqueeDragged) return;
          if (_lastDragEndAt != null &&
              DateTime.now().difference(_lastDragEndAt!).inMilliseconds < 200) {
            return;
          }
          // 单击选中节点；选中后输入框已挂载，再次点击由输入框定位光标
          _onNodeTapUp(item.id);
        },
        onPointerCancel: dragByPan
            ? (event) {
                if (event.pointer != _dragPointerId) return;
                _dragPointerId = null;
                _dragStartGlobal = null;
                _pressOnFocusedEditor = false;
                _pressOnAttachment = false;
                if (_drag?.nodeId == item.id) _cancelNodeDrag();
              }
            : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          // 移动端只有真正的点按才选中：拖动平移画布时 tap 会被取消，不会误选落指处的主题
          onTapUp: tapEnabled
              ? (details) {
                  if (widget.delegate.readOnly || item.isTitle || editing) return;
                  if (_drag != null) return;
                  if (!widget.batchMode &&
                      _isPointerOnAttachment(item.id, details.globalPosition)) {
                    return;
                  }
                  final DateTime? dragEndAt = _lastDragEndAt;
                  if (dragEndAt != null &&
                      DateTime.now().difference(dragEndAt).inMilliseconds < 200) {
                    return;
                  }
                  _onNodeTapUp(item.id);
                }
              : null,
          // 移动端用长按区分节点拖拽与画布平移
          onLongPressStart: dragByLongPress
              ? (details) {
                  if (widget.delegate.focusNodeFor(item.id)?.hasFocus ?? false) return;
                  if (_isPointerOnAttachment(item.id, details.globalPosition)) return;
                  _startNodeDrag(item.id, details.globalPosition);
                }
              : null,
          onLongPressMoveUpdate: dragByLongPress
              ? (details) => _updateDragFromGlobal(details.globalPosition)
              : null,
          onLongPressEnd: dragByLongPress ? (_) => _endNodeDrag() : null,
          onLongPressCancel: dragByLongPress ? _cancelNodeDrag : null,
          child: nodeContent,
        ),
      ),
    );
  }

  GlobalKey _fieldKeyFor(String nodeId) =>
      _fieldKeys.putIfAbsent(nodeId, () => GlobalKey());

  /// 节点文本：未选中用轻量 Text.rich，选中后仅该节点挂载输入框
  Widget _buildNodeContent(MindMapNodeLayout item, bool editing, Color background) {
    final Color? cardTextColor = mindMapNodeTextColor(
      colorScheme: widget.colorScheme,
      node: item.node,
      depth: item.depth,
      branchIndex: item.branchIndex,
      theme: widget.theme,
    );
    if (item.isTitle) {
      return Text.rich(
        item.textSpan,
        maxLines: MindMapLayoutConfig.maxTextLines,
        overflow: TextOverflow.ellipsis,
        strutStyle: StrutStyle.fromTextStyle(
          mindMapNodeTextStyle(
            colorScheme: widget.colorScheme,
            isTitle: true,
            theme: widget.theme,
          ),
          forceStrutHeight: true,
        ),
      );
    }
    if (editing && item.node != null) {
      final controller = widget.delegate.controllerFor(item.id);
      final focusNode = widget.delegate.focusNodeFor(item.id);
      if (controller != null && focusNode != null) {
        final TextStyle style = mindMapNodeTextStyle(
          colorScheme: widget.colorScheme,
          node: item.node,
          textColor: cardTextColor,
          depth: item.depth,
          theme: widget.theme,
        );
        // 复用大纲行输入框，样式与行数与预览一致
        return OutlineNodeTextField(
          edgeToEdge: true,
          node: item.node!,
          controller: controller,
          focusNode: focusNode,
          colorScheme: widget.colorScheme,
          cursorBackgroundColor: background,
          fontSize: style.fontSize ?? 14,
          lineHeightFactor: style.height ?? 1.4,
          readOnly: widget.delegate.readOnly,
          ignorePointer: false,
          onChanged: (text) => widget.delegate.onTextChanged(item.id, text),
          onImeNewline: widget.delegate.readOnly ? null : widget.delegate.onExitEdit,
          fieldKey: _fieldKeyFor(item.id),
          onLinkTap: widget.delegate.onLinkTap,
          // 右键菜单显示期间保留文字选区，供剪切、复制与关联使用
          persistSelectionOnFocusLoss: () =>
              widget.delegate.shouldPersistSelectionOnFocusLoss?.call(item.id) ?? false,
          textStyle: style,
          strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
          maxLines: item.lineCount,
          minLines: item.lineCount,
        );
      }
    }
    final TextStyle style = mindMapNodeTextStyle(
      colorScheme: widget.colorScheme,
      node: item.node,
      textColor: cardTextColor,
      depth: item.depth,
      theme: widget.theme,
    );
    final OutlineNode node = item.node!;
    final TextEditingController? controller = widget.delegate.controllerFor(item.id);
    final String text = controller?.text ?? node.text;
    // 富文本预览由区间样式直接构建，保留字底颜色等字符底纹
    TextSpan span = buildMindMapNodeTextSpan(
      node: node,
      text: text,
      baseStyle: style,
      linkColor: cardTextColor ?? widget.colorScheme.primary,
    );
    // 叠加查找匹配底色：编辑态由输入框的绘制器负责，此处处理非编辑态
    if (controller is RichTextEditingController) {
      span = highlightMindMapFindMatches(
        base: span,
        matches: controller.findMatches,
        currentMatchIndex: controller.currentMatchIndex,
        matchColor: FindMatchHighlighter.getMatchColor(context),
        currentMatchColor: FindMatchHighlighter.getCurrentMatchColor(context),
      );
    }
    // 与 EditableText 内部的重绘边界对齐，避免缩放时半像素取整差异
    return RepaintBoundary(
      child: RichText(
        text: span,
        maxLines: item.lineCount,
        overflow: TextOverflow.ellipsis,
        textDirection: TextDirection.ltr,
        textScaler: MediaQuery.textScalerOf(context),
        // 与布局测量、EditableText 使用同一行高基准
        strutStyle: StrutStyle.fromTextStyle(style, forceStrutHeight: true),
      ),
    );
  }

  /// 节点附加内容：关键词标签 + 复用大纲的图片、备注、表格区域
  Widget? _buildNodeExtra(MindMapNodeLayout item, Color background) {
    final OutlineNode? node = item.node;
    if (node == null) return null;

    final OutlineMindMapAttachmentDelegate? attachments = widget.delegate.attachments;
    final bool hasKeywords = node.keywords.isNotEmpty;
    final bool isNoteEditing = attachments?.isNoteEditing(item.id) ?? false;
    final bool hasAttachment =
        attachments != null &&
        (node.note.isNotEmpty || node.imageFileName.isNotEmpty || node.table != null || isNoteEditing);
    if (!hasKeywords && !hasAttachment) return null;

    final ValueChanged<String>? onKeywordTap = widget.delegate.onKeywordTap;
    final double noteFontSize = outlineNoteFontSize();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (hasKeywords)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: MindMapKeywordChips(
              node: node,
              colorScheme: widget.colorScheme,
              onTap: onKeywordTap == null ? null : () => onKeywordTap(item.id),
            ),
          ),
        if (hasAttachment)
          OutlineNodeAttachment(
            note: node.note,
            imagePath: attachments.imagePathFor(item.id),
            imageWidth: attachments.imageWidthFor(item.id),
            onImageResizeStart: () {
              if (mounted && _imageResizeNodeId != item.id) {
                setState(() => _imageResizeNodeId = item.id);
              }
              attachments.onImageResizeStart(item.id);
            },
            onImageWidthChanged: (width) => attachments.onImageWidthChanged(item.id, width),
            onImageResizeEnd: () {
              attachments.onImageResizeEnd(item.id);
              if (mounted && _imageResizeNodeId != null) {
                setState(() => _imageResizeNodeId = null);
              }
            },
            // 卡片宽度随图片撑开，上限取卡片最大内容宽度，拖动不会被当前宽度反复截断
            maxImageWidth: math.max(
              1,
              MindMapLayoutConfig.contentWidth(
                    node.table != null
                        ? MindMapLayoutConfig.tableMaxNodeWidth
                        : MindMapLayoutConfig.maxNodeWidth,
                    depth: item.depth,
                  ) -
                  OutlineNodeAttachment.thumbnailFrameWidth,
            ),
            colorScheme: widget.colorScheme,
            backgroundColor: background,
            noteFontSize: noteFontSize,
            // 导图卡片没有输入框装饰内边距，备注与图片直接与文本左对齐
            textLeftInset: 0,
            readOnly: widget.delegate.readOnly,
            isEditingNote: isNoteEditing,
            onNoteChanged: (note) => attachments.onNoteChanged(item.id, note),
            onStartNoteEdit: () => attachments.onStartNoteEdit(item.id),
            onStopNoteEdit: () => attachments.onStopNoteEdit(item.id),
            onDeleteImage: () => attachments.onDeleteImage(item.id),
            table: node.table,
            tableKey: _tableKeyFor(item.id),
            onTableChanged: () => attachments.onTableChanged(item.id),
            onTableWillChange: attachments.onTableWillChange,
            onDeleteTable: () => attachments.onDeleteTable(item.id),
          ),
      ],
    );
  }

  /// 附加内容测量完成：高度变化时刷新布局，使连线与下方节点随之对齐
  void _onExtraMeasured(String nodeId, double height) {
    if (!mounted) return;
    final double? previous = _extraHeights[nodeId];
    if (previous != null && (previous - height).abs() < 0.5) return;
    _contentRevision++;
    setState(() => _extraHeights[nodeId] = height);
  }

  /// 清理已不存在的附加内容高度缓存
  ///
  /// 表格、备注或图片被删除后，附加区域不再挂载，不会再有测量回调，
  /// 需要主动丢弃缓存，否则布局会保留多余高度形成空白。
  void _pruneExtraHeights() {
    if (_extraHeights.isEmpty) return;
    final Set<String> keep = {};
    void walk(OutlineNode node) {
      final bool noteEditing = widget.delegate.attachments?.isNoteEditing(node.id) ?? false;
      if (noteEditing || mindMapNodeHasExtra(node)) keep.add(node.id);
      for (final child in node.children) {
        walk(child);
      }
    }

    for (final root in widget.roots) {
      walk(root);
    }
    _extraHeights.removeWhere((id, _) => !keep.contains(id));
  }

  GlobalKey _attachmentKeyFor(String nodeId) =>
      _attachmentKeys.putIfAbsent(nodeId, () => GlobalKey());

  GlobalKey _tableKeyFor(String nodeId) => _tableKeys.putIfAbsent(nodeId, () => GlobalKey());

  /// 节点右键菜单是否接管该位置：备注输入框与表格单元格有自己的右键菜单
  bool _shouldHandleNodeSecondaryTap(String nodeId, Offset globalPosition) {
    final OutlineMindMapAttachmentDelegate? attachments = widget.delegate.attachments;
    final bool editingNote = attachments?.isNoteEditing(nodeId) ?? false;
    if (editingNote && _isPointerOnAttachment(nodeId, globalPosition)) return false;
    return !_isPointerOnTable(nodeId, globalPosition);
  }

  /// 指针是否落在节点的表格上（表格有自己的单元格右键菜单）
  bool _isPointerOnTable(String nodeId, Offset globalPosition) {
    final RenderBox? box = _tableKeys[nodeId]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return false;
    return (Offset.zero & box.size).contains(box.globalToLocal(globalPosition));
  }

  /// 指针是否落在节点的附加内容上（附加内容有自己的拖拽与选择手势）
  bool _isPointerOnAttachment(String nodeId, Offset globalPosition) {
    final RenderBox? box = _attachmentKeys[nodeId]?.currentContext?.findRenderObject() as RenderBox?;
    if (box == null || !box.attached) return false;
    return (Offset.zero & box.size).contains(box.globalToLocal(globalPosition));
  }

  /// 折叠按钮：圆形图标压在节点朝外一侧的边框线上，点击区域比图标略大
  Widget _buildCollapseButton(MindMapNodeLayout item) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => _setHoveredToggle(item.id),
      onExit: (_) => _setHoveredToggle(null),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          // 折叠或展开后被点击的节点留在原处，不让重排把它带走
          _anchorOverrideId = item.id;
          widget.delegate.perform(MindMapNodeAction.toggleExpand, item.id);
        },
        child: Center(
          child: TweenAnimationBuilder<double>(
            tween: Tween<double>(begin: 0, end: 1),
            duration: const Duration(milliseconds: 90),
            builder: (context, value, child) => Opacity(opacity: value, child: child),
            child: Container(
              width: MindMapLayoutConfig.collapseButtonSize,
              height: MindMapLayoutConfig.collapseButtonSize,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: widget.colorScheme.surface,
                shape: BoxShape.circle,
                border: Border.all(color: widget.colorScheme.outlineVariant),
              ),
              child: Icon(
                item.isExpanded ? Icons.remove_rounded : Icons.add_rounded,
                size: 11,
                color: widget.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 布局变化时识别单个主题的展开/收起，生成整张导图的过渡快照
  void _prepareToggleTransition(
    MindMapLayout? previous,
    MindMapLayout? layout,
    List<Color> branchColors,
  ) {
    if (previous == null || layout == null || identical(previous, layout)) return;

    // 只处理单个主题的切换；整体展开/收起等批量变化不做逐个动效
    ({String nodeId, bool expanding})? toggle;
    for (final item in layout.nodes) {
      final MindMapNodeLayout? before = previous.byId[item.id];
      if (before == null || before.isExpanded == item.isExpanded) continue;
      if (toggle != null) return;
      toggle = (nodeId: item.id, expanding: item.isExpanded);
    }
    if (toggle == null) return;

    List<MindMapNodeLayout> exiting = const [];
    if (!toggle.expanding) {
      exiting = [
        for (final item in previous.nodes)
          if (!layout.byId.containsKey(item.id) &&
              _isInSubtree(item, toggle.nodeId, previous.byId))
            item,
      ];
      if (exiting.isEmpty) return;
    }
    final Set<String> exitingIds = {for (final item in exiting) item.id};

    _startToggleTransition(
      _ToggleTransition(
        previous: previous,
        layout: layout,
        anchorNode: layout.byId[toggle.nodeId],
        exitingEdges: [
          for (final edge in previous.edges)
            if (exitingIds.contains(edge.child.id)) edge,
        ],
        exitingCards: [
          for (final item in exiting)
            (
              rect: item.rect,
              // 有附加内容的卡片按原高度撑住，收起时轮廓不跳变
              child: SizedBox(
                height: item.rect.height,
                child: _buildPreviewCard(item, branchColors),
              ),
            ),
        ],
      ),
    );
  }

  void _startToggleTransition(_ToggleTransition transition) {
    _toggleTransition = transition;
    _toggleController.forward(from: 0);
  }

  /// 中断并清空折叠/展开动效
  void _clearToggleTransition() {
    if (_toggleTransition == null) return;
    _toggleController.stop();
    _toggleTransition = null;
  }

  /// 节点在进度 [p] 时的矩形：旧节点在布局间插值，新节点从旧布局的折叠按钮处展开
  Rect _transitionRect(MindMapNodeLayout item, double p) {
    final _ToggleTransition? transition = _toggleTransition;
    if (transition == null) return item.rect;
    final MindMapNodeLayout? before = transition.previous.byId[item.id];
    if (before != null) return Rect.lerp(before.rect, item.rect, p)!;
    final Rect start = _smallRectAt(
      _toggleAnchorIn(transition.previous),
      item.rect,
      _enterScaleFrom,
    );
    return Rect.lerp(start, item.rect, p)!;
  }

  /// 收起中的节点在进度 [p] 时的矩形：从原位缩向新布局的折叠按钮
  Rect _exitRect(Rect rect, double p) {
    final Rect end = _smallRectAt(
      _toggleAnchorIn(_toggleTransition!.layout),
      rect,
      _exitScaleFrom,
    );
    return Rect.lerp(rect, end, p)!;
  }

  /// 切换主题在指定布局中的折叠按钮圆心
  Offset _toggleAnchorIn(MindMapLayout layout) {
    final MindMapNodeLayout? anchorNode = _toggleTransition?.anchorNode;
    final MindMapNodeLayout? node = anchorNode == null ? null : layout.byId[anchorNode.id];
    return node == null ? Offset.zero : _toggleAnchor(node);
  }

  /// 以 [anchor] 为中心、按 [scale] 缩小的矩形
  Rect _smallRectAt(Offset anchor, Rect target, double scale) => Rect.fromCenter(
    center: anchor,
    width: target.width * scale,
    height: target.height * scale,
  );

  /// 折叠按钮圆心：卡片朝外一侧边缘、文字垂直居中处
  Offset _toggleAnchor(MindMapNodeLayout node) => Offset(
    node.isLeft ? node.rect.left : node.rect.right,
    node.rect.top + node.textRect.top + node.textRect.height / 2,
  );

  /// 卡片保持布局尺寸，只按 [visual] 平移缩放，避免动画中文字重排
  Widget _transitionVisual(Rect base, Rect visual, Widget child) {
    if (base.width <= 0) return child;
    return Transform.translate(
      offset: visual.topLeft - base.topLeft,
      child: Transform.scale(
        scale: visual.width / base.width,
        alignment: null,
        origin: Offset.zero,
        child: child,
      ),
    );
  }

  /// 节点是否位于 [ancestorId] 的子树内
  bool _isInSubtree(
    MindMapNodeLayout item,
    String ancestorId,
    Map<String, MindMapNodeLayout> byId,
  ) {
    String current = item.parentId;
    while (current.isNotEmpty) {
      if (current == ancestorId) return true;
      final MindMapNodeLayout? parent = byId[current];
      if (parent == null) return false;
      current = parent.parentId;
    }
    return false;
  }

  /// 动效中的卡片：已存在的节点滑动补位，新节点围绕父主题的折叠按钮缩放展开
  List<Widget> _buildTransitionNodes(
    MindMapLayout layout,
    List<Color> branchColors,
    Rect? visibleScene,
  ) {
    final _ToggleTransition transition = _toggleTransition!;
    final List<Widget> widgets = [];
    for (final item in layout.nodes) {
      if (!_isNodeOnScreen(item, visibleScene)) continue;
      final bool entering = !transition.previous.byId.containsKey(item.id);
      widgets.add(
        _AnimatedNodePosition(
          key: ValueKey<String>(item.id),
          left: item.rect.left,
          top: item.rect.top,
          width: item.rect.width,
          duration: _reflowDuration,
          curve: _reflowCurve,
          driver: _toggleController,
          rectAt: entering ? (_) => item.rect : (p) => _transitionRect(item, p),
          visualAt: entering ? (p) => _transitionRect(item, p) : null,
          fadeIn: entering,
          child: _buildNode(item, branchColors),
        ),
      );
    }
    return widgets;
  }

  /// 动效中的连线：与卡片共用同一进度，两端同时插值
  Widget _buildTransitionEdges(
    MindMapLayout layout,
    List<Color> branchColors,
    Rect? visibleScene,
  ) {
    return Positioned.fill(
      child: AnimatedBuilder(
        animation: _toggleController,
        builder: (context, _) => CustomPaint(
          painter: MindMapConnectionPainter(
            edges: _buildTransitionEdgePaints(
              layout,
              branchColors,
              _reflowCurve.transform(_toggleController.value),
              visibleScene,
            ),
          ),
        ),
      ),
    );
  }

  /// 收起时子卡片连同连线一起收进折叠按钮并淡出
  Widget _buildTransitionGhosts() {
    final _ToggleTransition transition = _toggleTransition!;
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedBuilder(
          animation: _toggleController,
          builder: (context, _) {
            final double t = _reflowCurve.transform(_toggleController.value);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                for (final card in transition.exitingCards)
                  Positioned(
                    left: card.rect.left,
                    top: card.rect.top,
                    width: card.rect.width,
                    child: Opacity(
                      opacity: 1 - t,
                      child: _transitionVisual(
                        card.rect,
                        _exitRect(card.rect, t),
                        card.child,
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ),
    );
  }

  /// 动效期间的折叠按钮：新节点浮现后再出现，其余按钮随卡片平移
  List<Widget> _buildTransitionToggles(MindMapLayout layout, Rect? visibleScene) {
    final _ToggleTransition transition = _toggleTransition!;
    return [
      for (final item in layout.nodes)
        if (_isNodeOnScreen(item, visibleScene) &&
            transition.previous.byId.containsKey(item.id) &&
            _isToggleVisible(item))
          _positionedToggle(item),
    ];
  }

  /// 动效连线：两端按同一进度插值，收起中的旧连线同步淡出
  List<MindMapEdgePaint> _buildTransitionEdgePaints(
    MindMapLayout layout,
    List<Color> colors,
    double p,
    Rect? visibleScene,
  ) {
    final _ToggleTransition transition = _toggleTransition!;
    final List<MindMapEdgePaint> result = [];
    final List<MindMapEdge> painted = _isTimeline
        ? [...layout.edges.where((edge) => !edge.parent.isTitle), ...layout.spineEdges]
        : layout.edges;
    for (final edge in painted) {
      if (visibleScene != null &&
          !edge.parent.rect.expandToInclude(edge.child.rect).overlaps(visibleScene)) {
        continue;
      }
      final Color color = colors[edge.child.branchIndex % colors.length];
      // 新连线随卡片一起从折叠按钮处淡入，避免起点先以一段实线闪现
      final bool entering = !transition.previous.byId.containsKey(edge.child.id);
      final MindMapTimelineEdgeStyle? style =
          _isTimeline ? _timelineEdgeStyle(edge) : null;
      result.add(
        MindMapEdgePaint(
          parentRect: _transitionRect(edge.parent, p),
          childRect: _transitionRect(edge.child, p),
          isLeft: edge.child.isLeft,
          color: entering ? color.withValues(alpha: p) : color,
          width: style == MindMapTimelineEdgeStyle.spine ? 2.2 : 1.4,
          elbow: style == null && _useElbow(edge.child.depth),
          groupKey: 'p-${edge.parent.id}-${edge.child.isLeft ? 'l' : 'r'}',
          timelineStyle: style,
        ),
      );
    }
    for (final edge in transition.exitingEdges) {
      final MindMapNodeLayout? parent = layout.byId[edge.parent.id];
      final MindMapTimelineEdgeStyle? style =
          _isTimeline ? _timelineEdgeStyle(edge) : null;
      result.add(
        MindMapEdgePaint(
          parentRect: parent != null ? _transitionRect(parent, p) : _exitRect(edge.parent.rect, p),
          childRect: _exitRect(edge.child.rect, p),
          isLeft: edge.child.isLeft,
          color: colors[edge.child.branchIndex % colors.length].withValues(alpha: 1 - p),
          width: style == MindMapTimelineEdgeStyle.spine ? 2.2 : 1.4,
          elbow: style == null && _useElbow(edge.child.depth),
          groupKey: 'exit-${edge.parent.id}-${edge.child.isLeft ? 'l' : 'r'}',
          timelineStyle: style,
        ),
      );
    }
    return result;
  }

  Widget _buildEmpty() {
    return Center(
      child: Text(
        '没有可展示的节点',
        style: TextStyle(color: widget.colorScheme.onSurfaceVariant),
      ),
    );
  }

  Widget _buildLoading() {
    return Center(child: CircularProgressIndicator(color: widget.colorScheme.primary));
  }

  Offset get _viewportCenter => Offset(_viewportSize.width / 2, _viewportSize.height / 2);

  Offset _toScene(Offset viewportPoint) => (viewportPoint - _offset) / _scale;

  /// 按在正在编辑的节点上时，画布手势不参与竞技场，把拖动让给输入框选字
  bool _shouldSkipCanvasGesture(Offset globalPosition) {
    // 移动端依赖画布手势做双指缩放，长按选字不受影响
    if (PlatformCapabilities.isMobile) return false;
    final String? editingId = widget.delegate.editingNodeId;
    if (editingId == null) return false;
    final MindMapLayout? layout = _lastLayout;
    final RenderBox? box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (layout == null || box == null) return false;
    return _hitTestNode(box.globalToLocal(globalPosition), layout) == editingId;
  }

  void _onPointerDown(PointerDownEvent event) {
    final MindMapLayout? layout = _lastLayout;
    if (layout == null) return;
    _marqueeDragged = false;
    _pointerDownNodeId = _hitTestNode(event.localPosition, layout);
  }

  /// 拖动中指针移动：跟手卡片与落点指示器都按这里的位置更新
  void _onCanvasPointerMove(PointerMoveEvent event) {
    if (_drag == null) return;
    _updateDragFromGlobal(event.position);
  }

  void _onCanvasPointerUp(PointerUpEvent event) {
    if (_drag == null) return;
    _dragPointerId = null;
    _dragStartGlobal = null;
    _pressOnFocusedEditor = false;
    _pressOnAttachment = false;
    _endNodeDrag();
  }

  void _onCanvasPointerCancel(PointerCancelEvent event) {
    if (_drag == null) return;
    _dragPointerId = null;
    _dragStartGlobal = null;
    _pressOnFocusedEditor = false;
    _pressOnAttachment = false;
    _cancelNodeDrag();
  }

  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (_drag != null) {
      if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
        _cancelNodeDrag();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    // 批量选择模式下画布快捷键不响应，避免创建或编辑主题
    if (widget.batchMode) return KeyEventResult.ignored;

    // 焦点在输入框（节点文本、备注、表格单元格）时不处理画布快捷键
    if (!_focusNode.hasPrimaryFocus) return KeyEventResult.ignored;

    // 备注输入框聚焦时按键交给输入框，避免空格、Tab 等误触发导图操作
    if (widget.delegate.noteEditingActive) return KeyEventResult.ignored;

    // 输入框聚焦时按键交给输入框，避免退格删掉整个节点
    final String? editingId = widget.delegate.editingNodeId;
    if (editingId != null && (widget.delegate.focusNodeFor(editingId)?.hasFocus ?? false)) {
      return KeyEventResult.ignored;
    }

    // 方向键只在选中态切换选中节点，其余情况吞掉按键，避免焦点被带出画布
    if (_isArrowKey(event.logicalKey)) return _handleArrowKey(event);

    if (event is! KeyDownEvent) return KeyEventResult.ignored;
    final bool isShift = HardwareKeyboard.instance.isShiftPressed;
    final bool isAlt = HardwareKeyboard.instance.isAltPressed;
    final bool isCommand =
        HardwareKeyboard.instance.isControlPressed || HardwareKeyboard.instance.isMetaPressed;
    if (event.logicalKey == LogicalKeyboardKey.escape && !isShift && !isAlt && !isCommand) {
      _updateSelection({});
      return KeyEventResult.handled;
    }
    if (widget.delegate.readOnly || _selectedNodeIds.length != 1) return KeyEventResult.ignored;
    final String nodeId = _selectedNodeIds.first;
    if (isCommand) return KeyEventResult.ignored;

    // 带修饰键的 Enter 留给编辑器处理（Shift+Enter 备注、Alt+Enter 图片等）
    if (event.logicalKey == LogicalKeyboardKey.enter) {
      if (isShift || isAlt) return KeyEventResult.ignored;
      widget.delegate.perform(MindMapNodeAction.createSibling, nodeId);
      return KeyEventResult.handled;
    }
    // Tab：新建子主题；Shift+Tab 不再调整层级，直接吞掉
    if (event.logicalKey == LogicalKeyboardKey.tab) {
      if (!isShift) widget.delegate.perform(MindMapNodeAction.createChild, nodeId);
      return KeyEventResult.handled;
    }
    // Delete / X：删除选中主题；退格键仅在编辑态处理，选中态不响应
    if ((event.logicalKey == LogicalKeyboardKey.delete ||
            event.logicalKey == LogicalKeyboardKey.keyX) &&
        !isShift &&
        !isAlt) {
      widget.delegate.perform(MindMapNodeAction.delete, nodeId);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.f2) {
      _startEditing(nodeId);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.space) {
      _startEditing(nodeId);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  static bool _isArrowKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;

  /// 方向键切换选中节点
  ///
  /// 未选中节点或带修饰键时不做任何处理，但同样吞掉按键，
  /// 否则按键会冒泡到上层被当作焦点切换，把焦点移出画布。
  KeyEventResult _handleArrowKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return KeyEventResult.handled;
    if (_selectedNodeIds.length != 1) return KeyEventResult.handled;
    if (HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed ||
        HardwareKeyboard.instance.isAltPressed) {
      return KeyEventResult.handled;
    }
    final String? next = _neighborNodeId(_selectedNodeIds.first, event.logicalKey);
    if (next == null) return KeyEventResult.handled;
    _focusNode.requestFocus();
    _updateSelection({next});
    _ensureNodeVisible(next);
    return KeyEventResult.handled;
  }

  /// 按方向找相邻节点
  ///
  /// 上下取同侧同层（同一列）中纵向最近的节点，兄弟节点自然优先；
  /// 左右向外取子节点、向内取父节点，父节点是中心主题时不再移动。
  String? _neighborNodeId(String fromId, LogicalKeyboardKey key) {
    final MindMapLayout? layout = _lastLayout;
    final MindMapNodeLayout? from = layout?.byId[fromId];
    if (layout == null || from == null || from.isTitle) return null;

    if (key == LogicalKeyboardKey.arrowUp || key == LogicalKeyboardKey.arrowDown) {
      final bool upward = key == LogicalKeyboardKey.arrowUp;
      MindMapNodeLayout? nearest;
      double nearestDistance = double.infinity;
      for (final node in layout.nodes) {
        if (node.isTitle || node.id == from.id) continue;
        if (node.depth != from.depth || node.isLeft != from.isLeft) continue;
        final double distance = upward
            ? from.rect.center.dy - node.rect.center.dy
            : node.rect.center.dy - from.rect.center.dy;
        if (distance <= 0 || distance >= nearestDistance) continue;
        nearest = node;
        nearestDistance = distance;
      }
      return nearest?.id;
    }

    final bool outward =
        key == (from.isLeft ? LogicalKeyboardKey.arrowLeft : LogicalKeyboardKey.arrowRight);
    if (outward) {
      MindMapNodeLayout? nearest;
      double nearestDistance = double.infinity;
      for (final node in layout.nodes) {
        if (node.parentId != from.id) continue;
        final double distance = (node.rect.center.dy - from.rect.center.dy).abs();
        if (distance >= nearestDistance) continue;
        nearest = node;
        nearestDistance = distance;
      }
      return nearest?.id;
    }

    final MindMapNodeLayout? parent = layout.byId[from.parentId];
    return parent == null || parent.isTitle ? null : parent.id;
  }

  /// 选中节点不在视口内时平移画布，使其完整可见
  void _ensureNodeVisible(String nodeId) {
    final MindMapNodeLayout? node = _lastLayout?.byId[nodeId];
    final Size viewport = _viewportSize;
    if (node == null || viewport.isEmpty) return;
    const double margin = 32;
    final Rect rect = Rect.fromLTRB(
      node.rect.left * _scale + _offset.dx,
      node.rect.top * _scale + _offset.dy,
      node.rect.right * _scale + _offset.dx,
      node.rect.bottom * _scale + _offset.dy,
    );
    double dx = 0;
    double dy = 0;
    if (rect.left < margin) {
      dx = margin - rect.left;
    } else if (rect.right > viewport.width - margin) {
      dx = viewport.width - margin - rect.right;
    }
    if (rect.top < margin) {
      dy = margin - rect.top;
    } else if (rect.bottom > viewport.height - margin) {
      dy = viewport.height - margin - rect.bottom;
    }
    if (dx == 0 && dy == 0) return;
    _stopOffsetAnimation();
    setState(() => _offset += Offset(dx, dy));
  }

  /// 滚轮缩放是否让位：编辑节点或右键菜单打开时，滚轮交给输入框与菜单
  bool get _scrollZoomBlocked {
    if (widget.delegate.noteEditingActive || ContextMenu.isMenuShowing()) return true;
    final String? editingId = widget.delegate.editingNodeId;
    if (editingId == null) return false;
    return widget.delegate.focusNodeFor(editingId)?.hasFocus ?? false;
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    if (_scrollZoomBlocked) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (PointerSignalEvent resolved) {
      if (resolved is! PointerScrollEvent) return;
      if (_scrollZoomBlocked) return;
      _focusNode.requestFocus();
      _zoomAt(resolved.localPosition, resolved.scrollDelta.dy > 0 ? 0.9 : 1.1);
    });
  }

  void _startEditing(String nodeId) {
    // 批量选择模式下只能勾选与批量操作，不进入编辑
    if (widget.batchMode) return;
    _updateSelection({nodeId});
    widget.delegate.perform(MindMapNodeAction.edit, nodeId);
  }

  /// 节点单击：按住 Ctrl/Shift 点击增减多选，否则单选
  void _onNodeTapUp(String nodeId) {
    if (_drag != null) return;
    _focusNode.requestFocus();
    // 批量选择模式：点击主题切换其选中状态
    if (widget.batchMode) {
      final Set<String> ids = Set<String>.of(_selectedNodeIds);
      if (!ids.add(nodeId)) ids.remove(nodeId);
      _updateSelection(ids);
      return;
    }
    final bool isMultiSelect =
        HardwareKeyboard.instance.isShiftPressed ||
        HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
    if (!isMultiSelect) {
      _updateSelection({nodeId});
      return;
    }
    final Set<String> ids = Set<String>.of(_selectedNodeIds);
    if (!ids.add(nodeId)) ids.remove(nodeId);
    _updateSelection(ids);
  }

  /// 画布空白处单击：清除选中并接管键盘焦点；点到中心主题则打开文件主题设置
  void _onTapUp(TapUpDetails details) {
    if (_drag != null) return;
    final MindMapLayout? layout = _lastLayout;
    if (layout == null) return;
    if (_hitTestNode(details.localPosition, layout) != null) return;
    final MindMapNodeLayout? title = layout.byId[MindMapLayoutConfig.titleNodeId];
    if (title != null && title.rect.contains(_toScene(details.localPosition))) {
      _onTitleTap(title);
      return;
    }
    widget.delegate.onExitEdit();
    _focusNode.requestFocus();
    _updateSelection({});
  }

  /// 中心主题点击：换算卡片在屏幕上的矩形，供桌面端气泡卡片定位
  void _onTitleTap(MindMapNodeLayout item) {
    final RenderBox? box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    final Offset topLeft = box.localToGlobal(item.rect.topLeft * _scale + _offset);
    final Offset bottomRight = box.localToGlobal(item.rect.bottomRight * _scale + _offset);
    widget.delegate.onTitleTap?.call(Rect.fromPoints(topLeft, bottomRight));
  }

  /// 首次进入导图时提示可点击中心主题配置文件级主题设置
  void _scheduleTitleGuide() {
    if (_titleGuidePrepared) return;
    _titleGuidePrepared = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _titleGuideHandle = AppGuide.showOnce(
        context: context,
        id: PlatformCapabilities.isMobile
            ? 'mobile_mind_map_title_theme'
            : 'desktop_mind_map_title_theme',
        targetKey: _titleGuideKey,
        title: '思维导图',
        message: '点击中心主题，可设置导图结构、平衡模式、配色方案和根主题颜色。',
      );
    });
  }

  void _onSecondaryTapUp(TapUpDetails details) {
    final MindMapLayout? layout = _lastLayout;
    if (layout == null) return;
    final String? id = _hitTestNode(details.localPosition, layout);
    if (id != null) _updateSelection(_selectionForContextTap(id));
  }

  /// 右键已选中的节点时保留多选，供批量删除使用
  Set<String> _selectionForContextTap(String nodeId) =>
      _selectedNodeIds.contains(nodeId) ? Set<String>.of(_selectedNodeIds) : <String>{nodeId};

  void _updateSelection(Set<String> ids) {
    if (_selectedNodeIds.length == ids.length && _selectedNodeIds.containsAll(ids)) return;
    setState(() => _selectedNodeIds = ids);
    widget.delegate.onSelectionChanged(ids);
  }

  void _onScaleStart(ScaleStartDetails details) {
    _gestureStartScale = _scale;
    _lastFocalPoint = details.localFocalPoint;
    if (_drag != null) return;
    _stopAutoPan();
    if (PlatformCapabilities.isMobile) {
      // 移动端手势同时承担平移与缩放，触摸即接管画布
      _stopOffsetAnimation();
      return;
    }

    // Shift + 左键拉框选节点
    if (HardwareKeyboard.instance.isShiftPressed) {
      _focusNode.requestFocus();
      _isSelecting = true;
      _selectionStart = details.localFocalPoint;
      _selectionPointerViewport = details.localFocalPoint;
      setState(() => _selectionRect = Rect.fromPoints(_selectionStart, _selectionStart));
      return;
    }
    // 按在节点上时不抢焦点，否则会打断输入框里的文字选取
    if (_pointerDownNodeId != null) return;
    _focusNode.requestFocus();

    setState(() => _isPanning = true);
  }

  void _onScaleUpdate(ScaleUpdateDetails details) {
    if (_drag != null) return;
    final Offset focal = details.localFocalPoint;
    if (_isPanning) {
      final Offset delta = focal - _lastFocalPoint;
      _lastFocalPoint = focal;
      _stopOffsetAnimation();
      setState(() => _offset += delta);
      return;
    }
    if (_isSelecting) {
      _selectionPointerViewport = focal;
      _applySelectionPointer(focal);
      _updateAutoPan(focal);
      return;
    }
    if (PlatformCapabilities.isMobile) {
      final Offset delta = focal - _lastFocalPoint;
      _lastFocalPoint = focal;
      final double nextScale = (_gestureStartScale * details.scale).clamp(_minScale, _maxScale).toDouble();
      final Offset scenePoint = (focal - delta - _offset) / _scale;
      setState(() {
        _scale = nextScale;
        _offset = focal - scenePoint * _scale;
      });
    }
  }

  void _onScaleEnd(ScaleEndDetails details) {
    _stopAutoPan();
    if (_isPanning) {
      setState(() => _isPanning = false);
      return;
    }
    if (!_isSelecting) return;

    final Rect? rect = _selectionRect;
    _isSelecting = false;
    setState(() => _selectionRect = null);

    if (rect == null || !_isSelectionMeaningful(rect)) return;
    _updateSelection(_hitNodesInRect(rect));
  }

  /// 按指针位置刷新选框并实时命中节点
  void _applySelectionPointer(Offset viewportPoint) {
    if (!_isSelecting) return;
    final Rect rect = Rect.fromPoints(_selectionStart, viewportPoint);
    if (_selectionRect != rect) setState(() => _selectionRect = rect);
    if (!_isSelectionMeaningful(rect)) return;
    _marqueeDragged = true;
    _updateSelection(_hitNodesInRect(rect));
  }

  /// 选框小到只是点击抖动时不改变选中
  bool _isSelectionMeaningful(Rect rect) => rect.width >= 4 || rect.height >= 4;

  /// 选框命中的节点：标题节点不参与框选
  Set<String> _hitNodesInRect(Rect rect) {
    final MindMapLayout? layout = _lastLayout;
    if (layout == null) return const <String>{};
    final Rect sceneRect = Rect.fromPoints(_toScene(rect.topLeft), _toScene(rect.bottomRight));
    final Set<String> selected = {};
    for (final node in layout.nodes) {
      if (node.isTitle) continue;
      if (node.rect.overlaps(sceneRect)) selected.add(node.id);
    }
    return selected;
  }

  String? _hitTestNode(Offset viewportPoint, MindMapLayout layout) {
    final Offset scenePoint = _toScene(viewportPoint);
    for (int i = layout.nodes.length - 1; i >= 0; i--) {
      final MindMapNodeLayout node = layout.nodes[i];
      if (node.isTitle) continue;
      if (node.rect.contains(scenePoint)) return node.id;
    }
    return null;
  }

  // ================= 节点拖拽 =================

  void _startNodeDrag(String nodeId, Offset globalPosition) {
    if (widget.delegate.readOnly || _drag != null) return;
    final MindMapLayout? layout = _lastLayout;
    final RenderBox? box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    final MindMapNodeLayout? node = layout?.byId[nodeId];
    if (layout == null || box == null || node == null) return;

    _restoreEditorTimer?.cancel();
    _stopOffsetAnimation();
    _clearToggleTransition();
    final Offset viewportPoint = box.globalToLocal(globalPosition);
    final Set<String> ids = _descendantIds(nodeId, layout)..add(nodeId);

    _updateSelection({nodeId});
    // 防御：万一仍挂着输入框，先退出再拖
    widget.delegate.onExitEdit();
    _focusNode.requestFocus();

    setState(() {
      _landingNodeId = null;
      _landingRect = null;
      _drag = _DragSession(
        node: node,
        startScene: _toScene(viewportPoint),
        subtree: {
          for (final item in layout.nodes)
            if (ids.contains(item.id)) item.id: item,
        },
      );
    });
    // 指针移出画布时也保持抓取光标
    if (PlatformCapabilities.isMobile) HapticFeedback.mediumImpact();
    _applyDragPointer(viewportPoint);
  }

  void _updateDragFromGlobal(Offset globalPosition) {
    final RenderBox? box = _canvasKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    _applyDragPointer(box.globalToLocal(globalPosition));
  }

  /// 按指针位置刷新跟手卡片与落点指示器
  void _applyDragPointer(Offset viewportPoint) {
    final _DragSession? drag = _drag;
    final MindMapLayout? layout = _lastLayout;
    if (drag == null || layout == null) return;

    _dragPointerViewport = viewportPoint;
    final Offset scenePoint = _toScene(viewportPoint);
    final Offset delta = scenePoint - drag.startScene;

    // 刚起手时不判定落点，避免按下瞬间就出现指示器
    final MindMapDropTarget? candidate = delta.distance < 4
        ? null
        : _resolveDropTarget(scenePoint, drag, layout);
    final MindMapDropTarget? target =
        candidate != null && widget.delegate.canDrop(drag.nodeId, candidate) ? candidate : null;

    if (drag.delta != delta || drag.target != target) {
      setState(() {
        drag.delta = delta;
        drag.target = target;
      });
    }
    _updateAutoPan(viewportPoint);
  }

  /// 指针靠近视口边缘时持续平移画布
  void _updateAutoPan(Offset viewportPoint) {
    // 辅助函数返回朝边缘的速度，内容要反向移动
    _autoPanVelocity = -edgePanVelocity(
      viewportPoint,
      _viewportSize,
      margin: _autoPanEdge,
      speed: _autoPanSpeed,
    );
    if (_autoPanVelocity == Offset.zero) {
      if (_autoPanTicker.isActive) _autoPanTicker.stop();
    } else if (!_autoPanTicker.isActive) {
      _autoPanElapsed = Duration.zero;
      _autoPanTicker.start();
    }
  }

  void _onAutoPanTick(Duration elapsed) {
    if (_drag == null && !_isSelecting) {
      _stopAutoPan();
      return;
    }
    if (_autoPanVelocity == Offset.zero) return;
    final double seconds =
        (elapsed - _autoPanElapsed).inMicroseconds / Duration.microsecondsPerSecond;
    _autoPanElapsed = elapsed;
    // 卡顿时最多按 50 毫秒推进，避免视图突然跳很远
    final double step = math.min(seconds, 1 / 20);
    if (step <= 0) return;
    setState(() => _offset += _autoPanVelocity * step);
    if (_drag != null) {
      _applyDragPointer(_dragPointerViewport);
    } else {
      _applySelectionPointer(_selectionPointerViewport);
    }
  }

  void _stopAutoPan() {
    if (_autoPanTicker.isActive) _autoPanTicker.stop();
    _autoPanVelocity = Offset.zero;
  }

  /// 解析落点：先就近选行，再按指针落在卡片上的位置决定插入方式
  ///
  /// 卡片上先看横向：只有贴近枝丫（子主题）一侧 30% 的窄条算成为子主题，
  /// 其余 70% 按上下半区插到该主题前/后；卡片之外的间隙按纵向位置插到前后，
  /// 越过卡片朝外一侧的空白同样算成为子主题。以指针而不是卡片中心判定，
  /// 抓取点在卡片边角时也能给出符合预期的落点。
  MindMapDropTarget? _resolveDropTarget(
    Offset scenePoint,
    _DragSession drag,
    MindMapLayout layout,
  ) {
    // 指针还停在自己的原位残影上：没有落点，避免原地放下被误判成换父
    for (final item in drag.subtree.values) {
      if (item.rect.contains(scenePoint)) return null;
    }

    MindMapNodeLayout? row;
    double rowCost = double.infinity;
    for (final node in layout.nodes) {
      if (drag.subtree.containsKey(node.id)) continue;
      final double cost = _rowCost(node, scenePoint);
      if (cost < rowCost) {
        row = node;
        rowCost = cost;
      }
    }
    if (row == null) return null;

    // 上一落点所在行不比最近行差太多时保持不动，避免在两行之间反复横跳
    final MindMapDropTarget? previous = drag.target;
    final MindMapNodeLayout? previousRow =
        previous == null ? null : layout.byId[previous.targetNodeId];
    if (previousRow != null &&
        !drag.subtree.containsKey(previousRow.id) &&
        !identical(previousRow, row)) {
      final double previousCost = _rowCost(previousRow, scenePoint);
      if (previousCost <= rowCost + _dropRowBias) {
        row = previousRow;
        rowCost = previousCost;
      }
    }
    // 指针离所有主题都很远：视为落在空白处，松手不做任何事
    if (rowCost > _dropReach) return null;

    if (row.isTitle) return _titleTarget(row, layout);

    // 卡片间隙按前后插入
    if (_isTimeline && row.depth == 1 && !row.rect.contains(scenePoint)) {
      return _siblingTarget(row, before: scenePoint.dx < row.rect.center.dx);
    }

    // 指针越过卡片朝外一侧：整片空白都属于子主题区域
    final double outward = row.isLeft ? row.rect.left - scenePoint.dx : scenePoint.dx - row.rect.right;
    if (outward > 0) return _insideTarget(row);

    final bool sameRow = previous?.targetNodeId == row.id;
    final bool wasInside = sameRow && previous?.placement == MindMapDropPlacement.inside;
    final bool wasBefore = sameRow && previous?.placement == MindMapDropPlacement.before;
    final bool wasAfter = sameRow && previous?.placement == MindMapDropPlacement.after;

    // 卡片上：只有贴近枝丫的一小段（30%）算成为子主题，其余 70% 按上下半区定前后
    if (row.rect.contains(scenePoint)) {
      final double band = row.rect.width * _dropInsideEdgeRatio;
      final double bias = wasInside ? _dropSplitHysteresis : 0;
      final bool childSide = row.isLeft
          ? scenePoint.dx < row.rect.left + band + bias
          : scenePoint.dx > row.rect.right - band - bias;
      if (childSide) return _insideTarget(row);
      if (_isTimeline && row.depth == 1) {
        return _siblingTarget(row, before: scenePoint.dx < row.rect.center.dx);
      }
    }

    return _splitSibling(row, scenePoint.dy, wasBefore: wasBefore, wasAfter: wasAfter);
  }

  /// 按指针在卡片的上下半区决定插到该主题前还是后
  MindMapDropTarget _splitSibling(
    MindMapNodeLayout row,
    double pointerY, {
    required bool wasBefore,
    required bool wasAfter,
  }) {
    // 停在原来那一侧时略微放宽，避免在分界线上来回抖动
    final double bias = wasBefore
        ? _dropSplitHysteresis
        : wasAfter
        ? -_dropSplitHysteresis
        : 0;
    return _siblingTarget(row, before: pointerY - row.rect.center.dy < bias);
  }

  /// 指针到主题的判定代价：横向权重更高，同列上下相邻主题优先于隔壁列
  double _rowCost(MindMapNodeLayout node, Offset point) {
    final double dx = math.max(
      0,
      math.max(node.rect.left - point.dx, point.dx - node.rect.right),
    ).toDouble();
    final double dy = math.max(
      0,
      math.max(node.rect.top - point.dy, point.dy - node.rect.bottom),
    ).toDouble();
    return dx * 1.35 + dy;
  }

  /// 落到中心主题：提升为当前视图的一级分支，排在最后
  MindMapDropTarget _titleTarget(MindMapNodeLayout title, MindMapLayout layout) =>
      MindMapDropTarget(
        targetNodeId: title.id,
        placement: MindMapDropPlacement.inside,
        depth: 1,
        insertIndex: layout.nodes.where((item) => item.parentId == title.id).length,
      );

  MindMapDropTarget _insideTarget(MindMapNodeLayout node) => MindMapDropTarget(
    targetNodeId: node.id,
    placement: MindMapDropPlacement.inside,
    depth: node.depth + 1,
    insertIndex: node.node?.children.length ?? 0,
  );

  MindMapDropTarget _siblingTarget(MindMapNodeLayout node, {required bool before}) =>
      MindMapDropTarget(
        targetNodeId: node.id,
        placement: before ? MindMapDropPlacement.before : MindMapDropPlacement.after,
        depth: node.depth,
        insertIndex: node.siblingIndex + (before ? 0 : 1),
      );

  Set<String> _descendantIds(String nodeId, MindMapLayout layout) {
    final Set<String> result = {};
    final List<String> queue = [nodeId];
    while (queue.isNotEmpty) {
      final String current = queue.removeLast();
      for (final edge in layout.edges) {
        if (edge.parent.id == current && result.add(edge.child.id)) {
          queue.add(edge.child.id);
        }
      }
    }
    return result;
  }

  void _endNodeDrag({bool commit = true}) {
    final _DragSession? drag = _drag;
    if (drag == null) return;
    final MindMapDropTarget? target = commit ? drag.target : null;
    _stopAutoPan();
    _lastDragEndAt = DateTime.now();

    setState(() {
      _drag = null;
      // 松手处先顶住卡片，下一帧再滑进目标位置，避免卡片瞬间弹回原位
      _landingNodeId = target == null ? null : drag.nodeId;
      _landingRect = target == null ? null : drag.node.rect.shift(drag.delta);
    });
    if (target != null) widget.delegate.moveNode(drag.nodeId, target);
    if (_landingNodeId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _landingNodeId == null) return;
        setState(() {
          _landingNodeId = null;
          _landingRect = null;
        });
      });
    }

    // 落位动画结束后再挂回输入框，避免输入框把节点尺寸动画打断
    _restoreEditorTimer?.cancel();
    _restoreEditorTimer = Timer(const Duration(milliseconds: 160), () {
      if (!mounted || _drag != null) return;
      if (!_selectedNodeIds.contains(drag.nodeId)) return;
      widget.delegate.onSelectionChanged({drag.nodeId});
    });
  }

  void _cancelNodeDrag() => _endNodeDrag(commit: false);

  /// 逻辑图各层级统一用折线，思维导图仅二级及更深主题用折线
  bool _useElbow(int depth) =>
      widget.theme.structure == MindMapStructure.logic || depth >= 2;

  bool get _isTimeline => widget.theme.structure == MindMapStructure.timeline;

  /// 时间轴连线线型：主干直线、一级子主题共用竖线、更深层向右展开
  MindMapTimelineEdgeStyle _timelineEdgeStyle(MindMapEdge edge) {
    if (edge.parent.isTitle || edge.child.depth == 1) {
      return MindMapTimelineEdgeStyle.spine;
    }
    return edge.child.depth == 2
        ? MindMapTimelineEdgeStyle.trunk
        : MindMapTimelineEdgeStyle.deep;
  }

  /// 连接线：被拖子树留在原位淡出，其余连线保持不动
  List<MindMapEdgePaint> _buildEdgePaints(
    MindMapLayout layout,
    _DragSession? drag,
    List<Color> colors,
    Rect? visibleScene,
  ) {
    final List<MindMapEdgePaint> result = [];

    for (final MindMapEdge edge in layout.edges) {
      // 主线单独绘制，跳过父子线
      if (_isTimeline && edge.parent.isTitle) continue;
      // 视口裁剪：两端都在视口外的连线不绘制
      if (visibleScene != null &&
          !edge.parent.rect.expandToInclude(edge.child.rect).overlaps(visibleScene)) {
        continue;
      }
      final Color color = colors[edge.child.branchIndex % colors.length];
      // 残影连线单独分组：折线分组共用一条主干，同一分组必须是同一种颜色，
      // 否则拖走第一个子主题时会把该父主题其余连线一起带淡
      final bool ghost = drag != null && drag.subtree.containsKey(edge.child.id);
      final MindMapTimelineEdgeStyle? style =
          _isTimeline ? _timelineEdgeStyle(edge) : null;
      result.add(
        MindMapEdgePaint(
          parentRect: edge.parent.rect,
          childRect: edge.child.rect,
          isLeft: edge.child.isLeft,
          color: ghost ? color.withValues(alpha: _ghostEdgeOpacity) : color,
          width: style == MindMapTimelineEdgeStyle.spine ? 2.2 : 1.4,
          elbow: style == null && _useElbow(edge.child.depth),
          groupKey: '${ghost ? 'g' : 'p'}-${edge.parent.id}-${edge.child.isLeft ? 'l' : 'r'}',
          timelineStyle: style,
        ),
      );
    }

    if (_isTimeline) {
      for (final edge in layout.spineEdges) {
        if (visibleScene != null &&
            !edge.parent.rect.expandToInclude(edge.child.rect).overlaps(visibleScene)) {
          continue;
        }
        result.add(
          MindMapEdgePaint(
            parentRect: edge.parent.rect,
            childRect: edge.child.rect,
            isLeft: false,
            color: colors[edge.child.branchIndex % colors.length],
            width: 2.2,
            timelineStyle: MindMapTimelineEdgeStyle.spine,
          ),
        );
      }
    }

    // 落点小卡片的连线：从它将来挂靠的父主题连过去，线型与它所在层级一致
    final Rect? dropCard = _indicatorCard(drag, layout);
    final MindMapDropTarget? target = drag?.target;
    if (dropCard != null && target != null) {
      final MindMapNodeLayout? node = layout.byId[target.targetNodeId];
      final bool inside = target.placement == MindMapDropPlacement.inside;
      final MindMapNodeLayout? parent = node == null
          ? null
          : inside
          ? node
          : layout.byId[node.parentId];
      if (parent != null) {
        // 落点主题将来所处的层级：成为子主题比目标深一层
        final int depth = node!.isTitle ? 1 : (inside ? node.depth + 1 : node.depth);
        final MindMapTimelineEdgeStyle? timelineStyle = _isTimeline
            ? depth == 1
                ? MindMapTimelineEdgeStyle.spine
                : depth == 2
                ? MindMapTimelineEdgeStyle.trunk
                : MindMapTimelineEdgeStyle.deep
            : null;
        result.add(
          MindMapEdgePaint(
            parentRect: parent.rect,
            childRect: dropCard,
            isLeft: dropCard.center.dx < parent.rect.center.dx,
            color: widget.colorScheme.primary,
            width: timelineStyle == MindMapTimelineEdgeStyle.spine ? 2.2 : 1.4,
            elbow: timelineStyle == null && _useElbow(depth),
            timelineStyle: timelineStyle,
            groupKey: 'drop',
          ),
        );
      }
    }
    return result;
  }

  void _resetToOriginalScale() => _zoomAt(_viewportCenter, 1 / _scale);

  void _zoomAt(Offset focal, double factor) {
    final double nextScale = (_scale * factor).clamp(_minScale, _maxScale).toDouble();
    if ((nextScale - _scale).abs() < 0.0001) return;
    final Offset scenePoint = (focal - _offset) / _scale;
    _stopOffsetAnimation();
    setState(() {
      _scale = nextScale;
      _offset = focal - scenePoint * nextScale;
    });
  }

  void _applyFit(MindMapLayout layout, Size viewport) {
    if (layout.isEmpty || viewport.isEmpty) return;
    const double margin = 56;
    final double availableWidth = math.max(1.0, viewport.width - margin * 2);
    final double availableHeight = math.max(1.0, viewport.height - margin * 2);
    final double scale = math
        .min(
          1.0,
          math.min(availableWidth / layout.size.width, availableHeight / layout.size.height),
        )
        .clamp(_minScale, _maxScale)
        .toDouble();
    _stopOffsetAnimation();
    _scale = scale;
    _offset = Offset(
      (viewport.width - layout.size.width * scale) / 2,
      (viewport.height - layout.size.height * scale) / 2,
    );
  }

  void _centerOnNode(MindMapLayout layout, String nodeId, Size viewport) {
    final MindMapNodeLayout? node = layout.byId[nodeId];
    if (node == null || viewport.isEmpty) return;
    final Offset center = node.rect.center;
    _stopOffsetAnimation();
    _offset = Offset(
      viewport.width / 2 - center.dx * _scale,
      viewport.height / 2 - center.dy * _scale,
    );
  }

  /// 监听当前编辑主题的输入框焦点
  void _syncEditingFocusNode() {
    final String? id = PlatformCapabilities.isMobile ? widget.delegate.editingNodeId : null;
    final FocusNode? node = id == null ? null : widget.delegate.focusNodeFor(id);
    if (id == _editingFocusNodeId && identical(node, _editingFocusNode)) return;
    _editingFocusNode?.removeListener(_onEditingFocusChanged);
    _editingFocusNodeId = id;
    _editingFocusNode = node;
    _editingFocusNode?.addListener(_onEditingFocusChanged);
    if (_editingFocusNode?.hasFocus ?? false) _scheduleEditingNodeFocus();
  }

  void _onEditingFocusChanged() {
    if (_editingFocusNode?.hasFocus ?? false) _scheduleEditingNodeFocus();
  }

  /// 在下一帧执行聚焦定位
  void _scheduleEditingNodeFocus({bool zoom = true}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusEditingNode(zoom: zoom);
    });
  }

  /// 把正在编辑的主题放大并居中到当前可见区域
  void _focusEditingNode({required bool zoom}) {
    final String? id = widget.delegate.editingNodeId;
    final MindMapNodeLayout? node = id == null ? null : _lastLayout?.byId[id];
    final Size viewport = _viewportSize;
    if (node == null || viewport.isEmpty) return;
    // 失焦后不再移动画布
    if (!(_editingFocusNode?.hasFocus ?? false)) return;

    // 动画进行中取目标比例，否则取当前比例
    double scale = _offsetController.isAnimating ? _scaleTo : _scale;
    double? targetScale;
    if (zoom && scale < _editFocusScale) {
      // 卡片过宽时按视口宽度收住
      final double fitWidth = (viewport.width - _editFocusMargin * 2) / node.rect.width;
      scale = math.min(_editFocusScale, math.max(scale, fitWidth));
      targetScale = scale;
    }
    final Offset offset = Offset(
      viewport.width / 2 - node.rect.center.dx * scale,
      viewport.height / 2 - node.rect.center.dy * scale,
    );
    _animateOffsetTo(offset, scale: targetScale);
  }

  /// 把画布居中到指定节点（查找替换与全文搜索定位）
  ///
  /// 节点被折叠隐藏时先由编辑器展开祖先，本方法只在当前布局中居中。
  void _revealNode(String nodeId) {
    final MindMapLayout? layout = _lastLayout;
    final Size viewport = _viewportSize;
    if (layout == null || viewport.isEmpty || layout.byId[nodeId] == null) return;
    setState(() => _centerOnNode(layout, nodeId, viewport));
  }

  /// 按两侧高度重新分配一级主题
  void _rebalanceLayout() {
    if (_lastLayout == null) return;
    // 平衡时让中心主题留在原处，避免整张图被平移出视野
    _anchorOverrideId = kMindMapTitleNodeId;
    setState(() => _rebalanceRequested = true);
  }

  /// 重排后把正在操作的节点留在原屏幕位置
  ///
  /// 新建主题时再把新节点拉回视口，使它落在参考主题旧位置的下方。
  void _applyViewportAnchor(MindMapLayout? previous, MindMapLayout layout) {
    if (previous == null || previous.isEmpty) return;
    if (_viewportSize.isEmpty) return;
    // 拖拽期间与刚落位时节点应停在落点，不跟随旧位置
    if (_drag != null) return;
    final DateTime? dragEndAt = _lastDragEndAt;
    if (dragEndAt != null && DateTime.now().difference(dragEndAt).inMilliseconds < 260) return;

    final String? overrideId = _anchorOverrideId;
    _anchorOverrideId = null;
    final String? revealId = _pendingRevealNodeId;
    _pendingRevealNodeId = null;

    Offset shift = Offset.zero;
    final String? anchorId = overrideId ?? _anchorNodeId(layout);
    final MindMapNodeLayout? before = anchorId == null ? null : previous.byId[anchorId];
    final MindMapNodeLayout? after = anchorId == null ? null : layout.byId[anchorId];
    if (before != null && after != null) {
      // 缩进、提升等主动改层级的操作要让节点真的挪到新位置，只保证仍然可见
      if (before.depth != after.depth || before.parentId != after.parentId) {
        final Offset reveal = _revealShift(after, _offset);
        if (reveal.distance >= 0.5) _animateOffsetTo(_offset + reveal);
        return;
      }
      // 左置节点靠向标题的是右边缘，右置节点是左边缘，按这一侧对齐更稳定
      final bool isLeft = after.isLeft;
      final Offset beforePoint = isLeft ? before.rect.topRight : before.rect.topLeft;
      final Offset afterPoint = isLeft ? after.rect.topRight : after.rect.topLeft;
      shift = (beforePoint - afterPoint) * _scale;
    }

    final MindMapNodeLayout? reveal = revealId == null ? null : layout.byId[revealId];
    if (reveal != null) shift += _revealShift(reveal, _offset + shift);

    if (shift.distance < 0.5) return;
    _animateOffsetTo(_offset + shift);
  }

  /// 锚点节点：优先正在编辑的节点，其次单选节点
  String? _anchorNodeId(MindMapLayout layout) {
    final String? editing = widget.delegate.editingNodeId;
    if (editing != null && layout.byId.containsKey(editing)) return editing;
    if (_selectedNodeIds.length == 1) {
      final String id = _selectedNodeIds.first;
      if (layout.byId.containsKey(id)) return id;
    }
    return null;
  }

  /// 新节点超出视口时需要的额外平移量，优先保证节点完整可见
  Offset _revealShift(MindMapNodeLayout node, Offset offset) {
    final Size viewport = _viewportSize;
    final double left = node.rect.left * _scale + offset.dx;
    final double top = node.rect.top * _scale + offset.dy;
    final double right = left + node.rect.width * _scale;
    final double bottom = top + node.rect.height * _scale;

    double dx = 0;
    double dy = 0;
    if (left < _revealMargin) {
      dx = _revealMargin - left;
    } else if (right > viewport.width - _revealMargin) {
      dx = viewport.width - _revealMargin - right;
      if (left + dx < _revealMargin) dx = _revealMargin - left;
    }
    if (top < _revealMargin) {
      dy = _revealMargin - top;
    } else if (bottom > viewport.height - _revealMargin) {
      dy = viewport.height - _revealMargin - bottom;
      if (top + dy < _revealMargin) dy = _revealMargin - top;
    }
    return Offset(dx, dy);
  }

}

/// 画布缩放/平移手势
///
/// 按在正在编辑的节点上时不进入竞技场，否则会把输入框的选区拖拽判负。
class _MindMapScaleGestureRecognizer extends ScaleGestureRecognizer {
  _MindMapScaleGestureRecognizer({super.debugOwner});

  bool Function(Offset globalPosition)? shouldSkipPointer;

  @override
  bool isPointerAllowed(PointerDownEvent event) {
    if (shouldSkipPointer?.call(event.position) ?? false) return false;
    return super.isPointerAllowed(event);
  }
}

/// 节点位置动画：只对左上角做隐式动画，宽度立即生效
///
/// 位置动画与画布补正同曲线同时长，重排时锚点节点在屏幕上保持不动。
/// [driver] 非空时位置改由共享进度驱动，用于折叠/展开时整张导图的统一过渡。
class _AnimatedNodePosition extends StatefulWidget {
  final double left;
  final double top;
  final double width;
  final Duration duration;
  final Curve curve;
  final Animation<double>? driver;
  final Rect Function(double progress)? rectAt;

  /// 过渡中卡片的实际绘制矩形（相对 [rectAt] 平移缩放），用于新节点从折叠按钮展开
  final Rect Function(double progress)? visualAt;

  /// 过渡中作为新出现的节点淡入
  final bool fadeIn;
  final Widget child;

  const _AnimatedNodePosition({
    super.key,
    required this.left,
    required this.top,
    required this.width,
    required this.duration,
    required this.curve,
    this.driver,
    this.rectAt,
    this.visualAt,
    this.fadeIn = false,
    required this.child,
  });

  @override
  State<_AnimatedNodePosition> createState() => _AnimatedNodePositionState();
}

class _AnimatedNodePositionState extends State<_AnimatedNodePosition>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;
  Offset _from = Offset.zero;
  Offset _to = Offset.zero;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(vsync: this, duration: widget.duration);
    _to = Offset(widget.left, widget.top);
    _from = _to;
  }

  @override
  void didUpdateWidget(covariant _AnimatedNodePosition oldWidget) {
    super.didUpdateWidget(oldWidget);
    _controller.duration = widget.duration;
    final Offset target = Offset(widget.left, widget.top);
    // 整图过渡期间位置由共享进度决定，隐式动画停在终态，结束后无缝衔接
    if (widget.driver != null) {
      _controller.stop();
      _from = target;
      _to = target;
      return;
    }
    if (target == _to) return;
    if (widget.duration == Duration.zero) {
      _controller.stop();
      _from = target;
      _to = target;
      return;
    }
    _from = _current;
    _to = target;
    _controller.forward(from: 0);
  }

  Offset get _current => _controller.isAnimating
      ? Offset.lerp(_from, _to, widget.curve.transform(_controller.value))!
      : _to;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final Animation<double>? driver = widget.driver;
    if (driver != null) {
      return AnimatedBuilder(
        animation: driver,
        builder: (context, child) {
          final double t = widget.curve.transform(driver.value);
          final Rect rect = widget.rectAt!(t);
          Widget content = child!;
          final Rect? visual = widget.visualAt?.call(t);
          if (visual != null && rect.width > 0) {
            // 布局矩形保持不变，只把绘制结果平移缩放到动效位置，避免文字重排
            content = Transform.translate(
              offset: visual.topLeft - rect.topLeft,
              child: Transform.scale(
                scale: visual.width / rect.width,
                alignment: null,
                origin: Offset.zero,
                child: content,
              ),
            );
          }
          if (widget.fadeIn) content = Opacity(opacity: t, child: content);
          return Positioned(
            left: rect.left,
            top: rect.top,
            width: rect.width,
            child: content,
          );
        },
        child: widget.child,
      );
    }
    return AnimatedBuilder(
      animation: _controller,
      builder: (context, child) => Positioned(
        left: _current.dx,
        top: _current.dy,
        width: widget.width,
        child: child!,
      ),
      child: widget.child,
    );
  }
}
