import 'dart:math' as math;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'outline_mind_map_layout.dart';
import 'outline_mind_map_painter.dart';

/// 思维导图视图
///
/// 以文档标题为唯一根节点自动布局，支持平移缩放、框选节点与折叠；
/// 节点编辑在后续阶段接入。
class OutlineMindMapView extends StatefulWidget {
  /// 颜色方案
  final ColorScheme colorScheme;

  /// 画布背景色（与编辑器背景保持一致）
  final Color backgroundColor;

  /// 文档标题
  final String title;

  /// 根节点列表
  final List<OutlineNode> roots;

  /// 取节点展示文本（优先使用输入框中的实时内容）
  final String Function(OutlineNode node) textOf;

  /// 切换节点展开状态回调
  final void Function(String nodeId) onToggleExpand;

  /// 内容是否仍在载入
  final bool loading;

  const OutlineMindMapView({
    super.key,
    required this.colorScheme,
    required this.backgroundColor,
    required this.title,
    required this.roots,
    required this.textOf,
    required this.onToggleExpand,
    this.loading = false,
  });

  @override
  State<OutlineMindMapView> createState() => _OutlineMindMapViewState();
}

class _OutlineMindMapViewState extends State<OutlineMindMapView> {
  /// 画布缩放与平移
  double _scale = 1.0;
  Offset _offset = Offset.zero;

  /// 最近一次布局的视口尺寸
  Size _viewportSize = Size.zero;

  /// 是否已完成首次自动适应画布
  bool _hasFitted = false;

  /// 是否已请求过键盘焦点
  bool _focusRequested = false;

  /// 最近一次布局结果，供点击命中与框选使用
  MindMapLayout? _lastLayout;

  /// 是否按住空格（桌面端平移模式）
  bool _isSpacePressed = false;

  /// 是否正在平移
  bool _isPanning = false;

  /// 是否正在框选
  bool _isSelecting = false;

  /// 框选起点与当前点（视口坐标）
  Offset _selectionStart = Offset.zero;
  Offset _selectionCurrent = Offset.zero;
  Rect? _selectionRect;

  /// 当前选中的节点 ID
  Set<String> _selectedNodeIds = {};

  /// 手势开始时的缩放倍数与焦点
  double _gestureStartScale = 1.0;
  Offset _lastFocalPoint = Offset.zero;

  /// 键盘焦点，用于接收空格键
  final FocusNode _focusNode = FocusNode();

  @override
  void didUpdateWidget(covariant OutlineMindMapView oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 重新载入内容时重置适应标记，加载完成后重新适配
    if (widget.loading && !oldWidget.loading) {
      _hasFitted = false;
    }
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return Container(color: widget.backgroundColor, child: _buildLoading());
    }

    final MindMapLayout layout = buildMindMapLayout(
      roots: widget.roots,
      title: widget.title,
      textOf: widget.textOf,
      colorScheme: widget.colorScheme,
    );
    _lastLayout = layout;

    return Container(
      color: widget.backgroundColor,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final Size viewport = constraints.biggest;
          _viewportSize = viewport;

          // 首次拿到非空布局时直接计算适应画布，避免多一帧空白
          if (!_hasFitted && !layout.isEmpty) {
            _hasFitted = true;
            _applyFit(layout, viewport);
          }

          if (layout.isEmpty) return _buildEmpty();

          // Focus 首次进入舞台后主动接管焦点，避免空格被顶部工具栏按钮截获
          if (!_focusRequested) {
            _focusRequested = true;
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) _focusNode.requestFocus();
            });
          }

          final List<Color> branchColors = _branchColors();
          final Matrix4 matrix = Matrix4.identity()
            ..translateByDouble(_offset.dx, _offset.dy, 0, 1)
            ..scaleByDouble(_scale, _scale, 1, 1);

          return Focus(
            focusNode: _focusNode,
            autofocus: true,
            onFocusChange: (hasFocus) {
              if (!hasFocus && _isSpacePressed) {
                setState(() => _isSpacePressed = false);
              }
            },
            onKeyEvent: _onKeyEvent,
            child: MouseRegion(
              cursor: _isPanning
                  ? SystemMouseCursors.grabbing
                  : _isSpacePressed
                  ? SystemMouseCursors.grab
                  : SystemMouseCursors.basic,
              child: Listener(
                onPointerSignal: _onPointerSignal,
                child: GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTapUp: _onTapUp,
                  onScaleStart: _onScaleStart,
                  onScaleUpdate: _onScaleUpdate,
                  onScaleEnd: _onScaleEnd,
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
                            child: Transform(
                              transform: matrix,
                              alignment: Alignment.topLeft,
                              child: SizedBox(
                                width: layout.size.width,
                                height: layout.size.height,
                                child: Stack(
                                  clipBehavior: Clip.none,
                                  children: [
                                    Positioned.fill(
                                      child: CustomPaint(
                                        painter: MindMapConnectionPainter(
                                          layout: layout,
                                          branchColors: branchColors,
                                        ),
                                      ),
                                    ),
                                    for (final item in layout.nodes)
                                      Positioned.fromRect(
                                        rect: item.rect,
                                        child: _buildNode(item),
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
                      Positioned(left: 16, top: 16, child: _buildHint()),
                      Positioned(right: 16, bottom: 16, child: _buildControls(layout)),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  /// 构建单个节点
  Widget _buildNode(MindMapNodeLayout item) {
    final bool selected = _selectedNodeIds.contains(item.id);
    final bool canToggle = item.hasChildren && !item.isTitle;
    final bool isTopLevel = !item.isTitle && (item.depth == 1 || item.depth == 2);

    // 一级、二级节点使用浅底与边框，更深节点保持无底色
    final Color background = item.isTitle
        ? widget.colorScheme.inverseSurface
        : isTopLevel
        ? widget.colorScheme.primary.withValues(alpha: 0.08)
        : Colors.transparent;
    final Color borderColor = item.isTitle
        ? widget.colorScheme.onInverseSurface.withValues(alpha: 0.2)
        : isTopLevel
        ? widget.colorScheme.primary
        : Colors.transparent;

    final Widget card = Container(
      width: item.rect.width,
      height: item.rect.height,
      padding: const EdgeInsets.symmetric(
        horizontal: MindMapLayoutConfig.nodePaddingH,
        vertical: MindMapLayoutConfig.nodePaddingV,
      ),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: borderColor,
          width: MindMapLayoutConfig.nodeBorderWidth,
        ),
      ),
      child: Row(
        children: [
          if (canToggle && item.isLeft) ...[
            _buildCollapseButton(item),
            const SizedBox(width: 4),
          ],
          Flexible(
            child: Text.rich(
              item.textSpan,
              maxLines: MindMapLayoutConfig.maxTextLines,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          if (canToggle && !item.isLeft) ...[
            const SizedBox(width: 4),
            _buildCollapseButton(item),
          ],
        ],
      ),
    );

    return MouseRegion(
      cursor: _isPanning
          ? SystemMouseCursors.grabbing
          : _isSpacePressed
          ? SystemMouseCursors.grab
          : SystemMouseCursors.click,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          // 选中态：半透明外框
          if (selected)
            Positioned(
              left: -4,
              top: -4,
              right: -4,
              bottom: -4,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: widget.colorScheme.primary.withValues(alpha: 0.35),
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
  }

  /// 节点折叠按钮
  Widget _buildCollapseButton(MindMapNodeLayout item) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () => widget.onToggleExpand(item.id),
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: 16,
          height: 16,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: widget.colorScheme.surfaceContainerHighest,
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
    );
  }

  /// 顶部操作提示
  Widget _buildHint() {
    final String text = PlatformCapabilities.isMobile
        ? '拖拽平移 · 双指缩放'
        : '空格 + 拖拽平移 · 滚轮缩放 · 拖拽框选';
    return IgnorePointer(
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(
          color: widget.colorScheme.surface.withValues(alpha: 0.85),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: widget.colorScheme.outlineVariant.withValues(alpha: 0.5),
          ),
        ),
        child: Text(
          text,
          style: TextStyle(fontSize: 12, color: widget.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }

  /// 右下角缩放控制
  Widget _buildControls(MindMapLayout layout) {
    return Material(
      color: widget.colorScheme.surface,
      elevation: 4,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 2),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildControlButton(Icons.remove_rounded, '缩小', () => _zoomAt(_viewportCenter, 0.8)),
            _buildControlButton(Icons.add_rounded, '放大', () => _zoomAt(_viewportCenter, 1.25)),
            _buildControlButton(
              Icons.center_focus_strong_outlined,
              '适应画布',
              () => setState(() => _applyFit(layout, _viewportSize)),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建单个控制按钮
  Widget _buildControlButton(IconData icon, String tooltip, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        canRequestFocus: false,
        borderRadius: BorderRadius.circular(8),
        child: Padding(
          padding: const EdgeInsets.all(7),
          child: Icon(icon, size: 18, color: widget.colorScheme.onSurfaceVariant),
        ),
      ),
    );
  }

  /// 空内容占位
  Widget _buildEmpty() {
    return Center(
      child: Text(
        '没有可展示的节点',
        style: TextStyle(color: widget.colorScheme.onSurfaceVariant),
      ),
    );
  }

  /// 内容载入中占位
  Widget _buildLoading() {
    return Center(
      child: CircularProgressIndicator(color: widget.colorScheme.primary),
    );
  }

  /// 视口中心
  Offset get _viewportCenter => Offset(_viewportSize.width / 2, _viewportSize.height / 2);

  /// 视口坐标转换为画布坐标
  Offset _toScene(Offset viewportPoint) => (viewportPoint - _offset) / _scale;

  /// 键盘事件：空格进入临时平移模式
  KeyEventResult _onKeyEvent(FocusNode node, KeyEvent event) {
    if (event.logicalKey != LogicalKeyboardKey.space) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      if (!_isSpacePressed) setState(() => _isSpacePressed = true);
      return KeyEventResult.handled;
    }
    if (event is KeyUpEvent) {
      if (_isSpacePressed) setState(() => _isSpacePressed = false);
      return KeyEventResult.handled;
    }
    return KeyEventResult.handled;
  }

  /// 滚轮缩放
  void _onPointerSignal(PointerSignalEvent event) {
    if (event is! PointerScrollEvent) return;
    GestureBinding.instance.pointerSignalResolver.register(event, (PointerSignalEvent resolved) {
      if (resolved is! PointerScrollEvent) return;
      _focusNode.requestFocus();
      final double factor = resolved.scrollDelta.dy > 0 ? 0.9 : 1.1;
      _zoomAt(resolved.localPosition, factor);
    });
  }

  /// 点击节点：选中单个节点或清除选中
  void _onTapUp(TapUpDetails details) {
    _focusNode.requestFocus();
    final MindMapLayout? layout = _lastLayout;
    if (layout == null) return;
    final String? id = _hitTestNode(details.localPosition, layout);
    setState(() {
      _selectedNodeIds = id == null ? {} : {id};
    });
  }

  /// 手势开始：桌面端空格为平移，否则为框选；移动端为平移缩放
  void _onScaleStart(ScaleStartDetails details) {
    _focusNode.requestFocus();
    _gestureStartScale = _scale;
    _lastFocalPoint = details.localFocalPoint;

    if (PlatformCapabilities.isMobile) return;

    if (_isSpacePressed) {
      setState(() => _isPanning = true);
      return;
    }

    _isSelecting = true;
    _selectionStart = details.localFocalPoint;
    _selectionCurrent = details.localFocalPoint;
    setState(() {
      _selectionRect = Rect.fromPoints(_selectionStart, _selectionCurrent);
    });
  }

  /// 手势更新
  void _onScaleUpdate(ScaleUpdateDetails details) {
    final Offset focal = details.localFocalPoint;

    if (_isPanning) {
      final Offset delta = focal - _lastFocalPoint;
      _lastFocalPoint = focal;
      setState(() => _offset += delta);
      return;
    }

    if (_isSelecting) {
      setState(() {
        _selectionCurrent = focal;
        _selectionRect = Rect.fromPoints(_selectionStart, _selectionCurrent);
      });
      return;
    }

    // 移动端：单指平移，双指缩放
    final Offset delta = focal - _lastFocalPoint;
    _lastFocalPoint = focal;
    final double nextScale = (_gestureStartScale * details.scale).clamp(0.2, 2.5).toDouble();
    final Offset scenePoint = (focal - delta - _offset) / _scale;
    setState(() {
      _scale = nextScale;
      _offset = focal - scenePoint * _scale;
    });
  }

  /// 手势结束：完成框选
  void _onScaleEnd(ScaleEndDetails details) {
    if (_isPanning) {
      setState(() => _isPanning = false);
      return;
    }
    if (!_isSelecting) return;

    final Rect? rect = _selectionRect;
    _isSelecting = false;
    setState(() => _selectionRect = null);

    final MindMapLayout? layout = _lastLayout;
    if (rect == null || layout == null) return;
    if (rect.width < 4 && rect.height < 4) return;

    final Rect sceneRect = Rect.fromPoints(
      _toScene(rect.topLeft),
      _toScene(rect.bottomRight),
    );
    final Set<String> selected = {};
    for (final node in layout.nodes) {
      // 标题不参与选中
      if (node.isTitle) continue;
      if (node.rect.overlaps(sceneRect)) selected.add(node.id);
    }
    setState(() => _selectedNodeIds = selected);
  }

  /// 命中测试：返回视口坐标下最上层的可选中节点
  String? _hitTestNode(Offset viewportPoint, MindMapLayout layout) {
    final Offset scenePoint = _toScene(viewportPoint);
    for (int i = layout.nodes.length - 1; i >= 0; i--) {
      final MindMapNodeLayout node = layout.nodes[i];
      // 标题不参与选中
      if (node.isTitle) continue;
      if (node.rect.contains(scenePoint)) return node.id;
    }
    return null;
  }

  /// 围绕焦点缩放
  void _zoomAt(Offset focal, double factor) {
    final double nextScale = (_scale * factor).clamp(0.2, 2.5).toDouble();
    if ((nextScale - _scale).abs() < 0.0001) return;

    final Offset scenePoint = (focal - _offset) / _scale;
    setState(() {
      _scale = nextScale;
      _offset = focal - scenePoint * nextScale;
    });
  }

  /// 让整张画布适配视口
  void _applyFit(MindMapLayout layout, Size viewport) {
    if (layout.isEmpty || viewport.isEmpty) return;

    const double margin = 56;
    final double availableWidth = math.max(1.0, viewport.width - margin * 2);
    final double availableHeight = math.max(1.0, viewport.height - margin * 2);
    final double scale = math
        .min(
          1.0,
          math.min(
            availableWidth / layout.size.width,
            availableHeight / layout.size.height,
          ),
        )
        .clamp(0.2, 2.5)
        .toDouble();

    _scale = scale;
    _offset = Offset(
      (viewport.width - layout.size.width * scale) / 2,
      (viewport.height - layout.size.height * scale) / 2,
    );
  }

  /// 一级分支配色
  List<Color> _branchColors() {
    final HSLColor base = HSLColor.fromColor(widget.colorScheme.primary);
    return [
      base.toColor(),
      base.withHue((base.hue + 48) % 360).toColor(),
      base.withHue((base.hue + 110) % 360).toColor(),
      base.withHue((base.hue + 180) % 360).toColor(),
      base.withHue((base.hue + 250) % 360).toColor(),
    ];
  }
}
