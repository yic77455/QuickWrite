import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../model/graph_node.dart';
import '../theme/node_editor_theme.dart';
import 'corner_grip.dart';
import 'node_box.dart';

/// Every device but a trackpad, for the recognisers that drag things on the
/// canvas.
///
/// A two-finger swipe arrives as `PointerPanZoom*`, and a drag recogniser
/// takes those as a drag of whatever is under the cursor — so a swipe over a
/// card moved the card while the canvas panned, and over a handle pulled a
/// wire out of it. A trackpad's swipe and pinch are the camera's alone
/// (`NodeEditorState._handlePanZoom*`); its press is reported as a mouse, so
/// a click or a click-and-drag on the pad still reaches these.
const Set<PointerDeviceKind> canvasDragDevices = <PointerDeviceKind>{
  PointerDeviceKind.mouse,
  PointerDeviceKind.touch,
  PointerDeviceKind.stylus,
  PointerDeviceKind.invertedStylus,
  PointerDeviceKind.unknown,
};

/// 画布上是否有锚点被悬停。
///
/// 锚点有半边落在卡片内，拖动热区不交出光标的话，卡片内那半边永远显示不了
/// 画布层的十字光标。
class NodePortHoverScope extends InheritedWidget {
  const NodePortHoverScope({
    super.key,
    required this.hovered,
    required super.child,
  });

  final bool hovered;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NodePortHoverScope>()?.hovered ??
      false;

  @override
  bool updateShouldNotify(NodePortHoverScope oldWidget) =>
      hovered != oldWidget.hovered;
}

/// 由宿主标出的节点拖动热区。
///
/// 只有包在 [NodeDragHandle] 里的区域才会启动节点拖动；其余区域不参与
/// 拖动竞技场，文本选择和滚动照常工作。需要 [NodeEditor.useHostDragHandles]。
class NodeDragHandle extends StatelessWidget {
  const NodeDragHandle({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final NodeDragScope? scope = NodeDragScope.maybeOf(context);
    assert(
      scope != null,
      'NodeDragHandle must be placed inside a node body built by NodeEditor',
    );
    final NodeDragScope drag = scope ?? NodeDragScope.noop;
    return MouseRegion(
      // 锚点悬停时让出光标，由画布显示十字
      cursor: NodePortHoverScope.of(context)
          ? MouseCursor.defer
          : SystemMouseCursors.grab,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        supportedDevices: canvasDragDevices,
        onPanStart: (details) {
          final keyboard = HardwareKeyboard.instance;
          drag.startDrag(
            details.globalPosition,
            keyboard.isShiftPressed ||
                keyboard.isControlPressed ||
                keyboard.isMetaPressed,
          );
        },
        onPanUpdate: (details) => drag.updateDrag(details.globalPosition),
        onPanEnd: (_) => drag.endDrag(),
        onPanCancel: drag.endDrag,
        child: child,
      ),
    );
  }
}

/// 把节点拖动回调传给卡片内的 [NodeDragHandle]。
class NodeDragScope extends InheritedWidget {
  const NodeDragScope({
    super.key,
    required this.startDrag,
    required this.updateDrag,
    required this.endDrag,
    required super.child,
  });

  final void Function(Offset globalPosition, bool additive) startDrag;
  final void Function(Offset globalPosition) updateDrag;
  final VoidCallback endDrag;

  static NodeDragScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<NodeDragScope>();

  static const NodeDragScope noop = NodeDragScope(
    startDrag: _noopStart,
    updateDrag: _noopUpdate,
    endDrag: _noopEnd,
    child: SizedBox.shrink(),
  );

  static void _noopStart(Offset position, bool additive) {}
  static void _noopUpdate(Offset position) {}
  static void _noopEnd() {}

  @override
  bool updateShouldNotify(NodeDragScope oldWidget) => false;
}

/// 宿主接管拖动后，缩放手柄仍需自己的拖动识别。
class _NodeResizeHandle extends StatelessWidget {
  const _NodeResizeHandle({
    required this.onStart,
    required this.onUpdate,
    required this.onEnd,
    required this.child,
  });

  final void Function(Offset globalPosition) onStart;
  final void Function(Offset globalPosition) onUpdate;
  final VoidCallback onEnd;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.grab,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        dragStartBehavior: DragStartBehavior.down,
        supportedDevices: canvasDragDevices,
        onPanStart: (details) => onStart(details.globalPosition),
        onPanUpdate: (details) => onUpdate(details.globalPosition),
        onPanEnd: (_) => onEnd(),
        onPanCancel: onEnd,
        child: child,
      ),
    );
  }
}

/// Interaction state handed to the host's node builder.
@immutable
class NodeRenderState {
  const NodeRenderState({
    required this.isSelected,
    required this.isHovered,
    required this.isDragging,
    required this.isConnectionTarget,
    this.connectedPorts = const <String>{},
  });

  final bool isSelected;
  final bool isHovered;
  final bool isDragging;

  /// A connection being dragged is currently hovering this node.
  final bool isConnectionTarget;

  /// Which of this node's ports have a wire on them right now, inputs and
  /// outputs together.
  ///
  /// A body that draws an editor for a value a wire could also supply needs
  /// this: without it the card has to show the editor unconditionally and
  /// hope the reader knows the wire wins. The editor comes at no cost to the
  /// reuse the whole node layer rests on — the set handed in is the *same*
  /// instance frame after frame for as long as this node's wiring is
  /// unchanged, so a wire drawn anywhere else on the canvas rebuilds nothing
  /// here.
  final Set<String> connectedPorts;

  /// Whether [portId] has at least one wire on it.
  bool isWired(String portId) => connectedPorts.contains(portId);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is NodeRenderState &&
          other.isSelected == isSelected &&
          other.isHovered == isHovered &&
          other.isDragging == isDragging &&
          other.isConnectionTarget == isConnectionTarget &&
          setEquals(other.connectedPorts, connectedPorts);

  @override
  int get hashCode => Object.hash(
    isSelected,
    isHovered,
    isDragging,
    isConnectionTarget,
    // Order-independent and cheap: a set of port ids is a handful of short
    // strings, and hashing the whole of it on every comparison is not.
    connectedPorts.length,
  );
}

/// Builds the body of a node. The editor supplies the frame, ports, hit
/// testing and dragging; this decides what the box looks like.
typedef NodeWidgetBuilder =
    Widget Function(
      BuildContext context,
      GraphNode node,
      NodeRenderState state,
    );

/// One node on the canvas: the host-built body and its selection outline.
///
/// Port handles are deliberately not here. They are painted by
/// [PortsPainter] above the node layer and picked geometrically, which keeps a
/// four-port node from carrying forty render objects and lets them be dropped
/// at low zoom without rebuilding anything.
class NodeView extends StatefulWidget {
  const NodeView({
    super.key,
    required this.node,
    required this.theme,
    required this.builder,
    required this.isSelected,
    required this.isDragging,
    required this.isConnectionTarget,
    required this.connectedPorts,
    required this.onContentSized,
    required this.onTap,
    required this.onDoubleTap,
    required this.onSecondaryTap,
    required this.onDragStart,
    required this.onDragUpdate,
    required this.onDragEnd,
    this.draggingCursor = SystemMouseCursors.grabbing,
    this.resizable = false,
    this.useHostDragHandles = false,
    this.resizeGripColor,
    this.resizeGripHitSize,
    this.passthrough = false,
    this.onResizeStart,
    this.onResizeUpdate,
    this.onResizeEnd,
  });

  /// The square in the bottom-right corner that resizes rather than moves —
  /// the minimap's grip, drawn the same so a person who has found one knows
  /// the other.
  static const double resizeGripSize = CornerGrip.size;

  /// How far the grip sits from the bottom-right corner.
  static const double resizeGripInset = 2;

  final GraphNode node;
  final NodeEditorTheme theme;
  final NodeWidgetBuilder builder;

  final bool isSelected;
  final bool isDragging;
  final bool isConnectionTarget;

  /// Passed straight to [NodeRenderState.connectedPorts].
  final Set<String> connectedPorts;

  final ValueChanged<Size> onContentSized;

  final void Function(bool additive) onTap;

  /// Left null when the host has no double-tap handler: registering one
  /// unconditionally would make every plain tap wait out the double-tap
  /// timeout before selection lands.
  final VoidCallback? onDoubleTap;

  final void Function(Offset globalPosition)? onSecondaryTap;

  final void Function(Offset globalPosition, bool additive) onDragStart;
  final void Function(Offset globalPosition) onDragUpdate;
  final VoidCallback onDragEnd;

  /// Cursor shown while the node is being dragged.
  final MouseCursor draggingCursor;

  /// Whether the bottom-right corner is a resize grip; see [resizeGripSize].
  final bool resizable;

  /// Let the host's [NodeDragHandle] regions decide where a drag starts.
  final bool useHostDragHandles;

  /// Colour of the resize grip, or the theme's selection colour when null.
  final Color Function(GraphNode node)? resizeGripColor;

  /// 缩放手柄的感应热区边长，null 表示与视觉尺寸一致。
  final double? resizeGripHitSize;

  /// 为 true 时卡片不再拦截其下方画布的手势，用于未选中卡片的穿透平移。
  final bool passthrough;

  /// The resize gesture, reported in global pixels the way a drag is.
  ///
  /// It is the node's own pan recogniser that reports it, decided by where
  /// the press landed: a second recogniser on a strip over the edge would
  /// contest the arena with the one underneath, and which of two pans wins a
  /// press is a rule nobody should have to remember.
  final void Function(Offset globalPosition)? onResizeStart;
  final void Function(Offset globalPosition)? onResizeUpdate;
  final VoidCallback? onResizeEnd;

  @override
  State<NodeView> createState() => _NodeViewState();
}

class _NodeViewState extends State<NodeView> {
  bool _hovered = false;
  DateTime? _lastTapAt;

  /// True while the pan that is in flight is a resize, decided at its start.
  bool _resizing = false;

  /// What the content measured, for finding the corner of a node whose
  /// height is its content's.
  Size? _measured;

  bool get _resizable => widget.resizable && widget.onResizeStart != null;

  /// The box as drawn: the declared or measured height, or the floor somebody
  /// dragged it to, whichever is taller.
  double? get _boxHeight {
    final natural = widget.node.height ?? _measured?.height;
    if (natural == null) return null;
    final floor = widget.node.minHeight;
    return floor == null || floor < natural ? natural : floor;
  }

  bool _onGrip(Offset localPosition) {
    if (!_resizable) return false;
    final height = _boxHeight;
    if (height == null) return false;
    return localPosition.dx >=
            widget.node.width -
                NodeView.resizeGripInset -
                NodeView.resizeGripSize &&
        localPosition.dy >=
            height - NodeView.resizeGripInset - NodeView.resizeGripSize;
  }

  void _onContentSized(Size size) {
    _measured = size;
    widget.onContentSized(size);
  }

  void _handlePanStart(DragStartDetails details) {
    if (_onGrip(details.localPosition)) {
      _resizing = true;
      widget.onResizeStart!(details.globalPosition);
      return;
    }
    if (!widget.node.draggable) return;
    widget.onDragStart(details.globalPosition, _additivePressed);
  }

  void _handlePanUpdate(DragUpdateDetails details) {
    if (_resizing) {
      widget.onResizeUpdate?.call(details.globalPosition);
      return;
    }
    if (!widget.node.draggable) return;
    widget.onDragUpdate(details.globalPosition);
  }

  void _handlePanEnd() {
    if (_resizing) {
      _resizing = false;
      widget.onResizeEnd?.call();
      return;
    }
    if (!widget.node.draggable) return;
    widget.onDragEnd();
  }

  /// Selects on the first tap, and synthesises the double tap itself.
  ///
  /// Handing `onDoubleTap` to the [GestureDetector] instead would put a
  /// [DoubleTapGestureRecognizer] in the arena, which holds every single tap
  /// for the double-tap timeout before releasing it — so selecting a node
  /// would visibly lag, while dragging one (which the pan recogniser claims
  /// immediately) would not.
  void _handleTap() {
    widget.onTap(_additivePressed);

    final onDoubleTap = widget.onDoubleTap;
    if (onDoubleTap == null) return;

    final now = DateTime.now();
    final previous = _lastTapAt;
    if (previous != null && now.difference(previous) <= kDoubleTapTimeout) {
      _lastTapAt = null;
      onDoubleTap();
    } else {
      _lastTapAt = now;
    }
  }

  bool get _additivePressed {
    final keyboard = HardwareKeyboard.instance;
    return keyboard.isShiftPressed ||
        keyboard.isControlPressed ||
        keyboard.isMetaPressed;
  }

  @override
  Widget build(BuildContext context) {
    final node = widget.node;
    final state = NodeRenderState(
      isSelected: widget.isSelected,
      isHovered: _hovered,
      isDragging: widget.isDragging,
      isConnectionTarget: widget.isConnectionTarget,
      connectedPorts: widget.connectedPorts,
    );

    return NodeBox(
      onContentSized: _onContentSized,
      child: _buildContent(context, node, state),
    );
  }

  Widget _buildResizeGrip(NodeRenderState state) {
    final Widget grip = MouseRegion(
      cursor: SystemMouseCursors.resizeUpLeftDownRight,
      hitTestBehavior: HitTestBehavior.translucent,
      child: state.isHovered || state.isSelected
          ? CornerGrip(
              color:
                  widget.resizeGripColor?.call(widget.node) ??
                  widget.theme.selectionColor,
            )
          : const SizedBox.square(dimension: NodeView.resizeGripSize),
    );
    if (!widget.useHostDragHandles) return grip;
    // 热区大于视觉尺寸时向左上扩展，绘制位置仍贴着右下角
    final double hitSize = widget.resizeGripHitSize ?? NodeView.resizeGripSize;
    final Widget target = hitSize > NodeView.resizeGripSize
        ? SizedBox(
            width: hitSize,
            height: hitSize,
            child: Align(alignment: Alignment.bottomRight, child: grip),
          )
        : grip;
    return _NodeResizeHandle(
      onStart: (at) => widget.onResizeStart?.call(at),
      onUpdate: (at) => widget.onResizeUpdate?.call(at),
      onEnd: () => widget.onResizeEnd?.call(),
      child: target,
    );
  }

  Widget _buildContent(
    BuildContext context,
    GraphNode node,
    NodeRenderState state,
  ) {
    // 锁定节点手势穿透给画布
    final bool locked = !node.draggable && !node.selectable;
    // Host drag handles own the gesture; otherwise the whole card is the pan
    // area and the handlers decide from where the press landed.
    final pans = (node.draggable || _resizable) && !widget.useHostDragHandles;
    final floor = node.minHeight;
    // A declared height is stretched to the floor outright, so the host's
    // body is built to the whole box and can fill it. A measured one is
    // given the floor as a constraint instead: its content still decides,
    // and only gets more room than it asked for.
    final declared = node.height;
    final height = declared == null
        ? null
        : (floor == null || floor < declared ? declared : floor);
    Widget body = SizedBox(
      width: node.width,
      height: height,
      child: CustomPaint(
        foregroundPainter: state.isSelected
            ? _SelectionPainter(
                widget.theme,
                widget.theme.selectionRadiusFor?.call(node) ??
                    widget.theme.selectionRadius,
              )
            : null,
        child: widget.builder(context, node, state),
      ),
    );
    if (declared == null && floor != null) {
      body = ConstrainedBox(
        constraints: BoxConstraints(minHeight: floor),
        child: body,
      );
    }
    if (widget.useHostDragHandles) {
      body = NodeDragScope(
        startDrag: (at, additive) {
          if (widget.node.draggable) widget.onDragStart(at, additive);
        },
        updateDrag: widget.onDragUpdate,
        endDrag: widget.onDragEnd,
        child: body,
      );
    }

    return MouseRegion(
      // 穿透模式下整张卡片不阻挡下层画布接收手势
      hitTestBehavior: widget.passthrough
          ? HitTestBehavior.translucent
          : HitTestBehavior.opaque,
      // 卡片不抢光标：锚点有半边落在卡片内，交给画布层按锚点显示十字
      cursor: widget.isDragging
          ? widget.draggingCursor
          : widget.useHostDragHandles || !node.draggable
          ? MouseCursor.defer
          : SystemMouseCursors.grab,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: widget.passthrough
            ? HitTestBehavior.translucent
            : HitTestBehavior.opaque,
        // Report the drag from where the pointer went down, so the grabbed
        // point stays pinned under the cursor instead of trailing it by the
        // touch slop.
        dragStartBehavior: DragStartBehavior.down,
        supportedDevices: canvasDragDevices,
        onTap: locked ? null : _handleTap,
        onSecondaryTapUp: widget.onSecondaryTap == null || locked
            ? null
            : (details) => widget.onSecondaryTap!(details.globalPosition),
        onPanStart: pans ? _handlePanStart : null,
        onPanUpdate: pans ? _handlePanUpdate : null,
        onPanEnd: pans ? (_) => _handlePanEnd() : null,
        onPanCancel: pans ? _handlePanEnd : null,
        child: _resizable
            ? Stack(
                children: <Widget>[
                  body,
                  // The grip takes no gesture of its own — see
                  // [NodeView.onResizeStart] — so this is a cursor and a
                  // drawing, and `hitTestBehavior` keeps it from being an
                  // opaque box over the corner of a host control. Drawn only
                  // while the node is hovered or selected: a mark on every
                  // card is noise, a mark on the one under the pointer is a
                  // hint.
                  Positioned(
                    right: NodeView.resizeGripInset,
                    bottom: NodeView.resizeGripInset,
                    child: _buildResizeGrip(state),
                  ),
                ],
              )
            : body,
      ),
    );
  }
}

/// Draws the selection outline just outside the node's bounds.
///
/// A foreground painter is used rather than a border so the outline does not
/// change the node's measured size.
class _SelectionPainter extends CustomPainter {
  const _SelectionPainter(this.theme, this.radius);

  final NodeEditorTheme theme;
  final Radius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = (Offset.zero & size).inflate(theme.selectionInset);
    canvas.drawRRect(
      RRect.fromRectAndRadius(rect, radius),
      Paint()
        ..color = theme.selectionColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = theme.selectionWidth,
    );
  }

  @override
  bool shouldRepaint(_SelectionPainter oldDelegate) =>
      oldDelegate.theme != theme || oldDelegate.radius != radius;
}
