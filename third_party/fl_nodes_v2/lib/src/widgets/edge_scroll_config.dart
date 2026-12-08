import 'dart:ui';

import 'package:flutter/foundation.dart';

/// 边缘滚动速度：边缘内线性加速，越出边缘后平滑爬升到 1.8 倍。
Offset _velocityAt(
  Offset localPosition,
  Size viewportSize,
  double margin,
  double speed,
) {
  if (speed == 0 || viewportSize.isEmpty || margin <= 0) return Offset.zero;
  double pull(double distance) {
    if (distance <= 0) return 0;
    if (distance <= 1) return distance;
    final double outside = (distance - 1) * margin;
    return 1 + 0.8 * outside / (outside + margin);
  }
  double axis(double position, double extent) =>
      pull((position - (extent - margin)) / margin) -
      pull((margin - position) / margin);
  return Offset(
    axis(localPosition.dx, viewportSize.width) * speed,
    axis(localPosition.dy, viewportSize.height) * speed,
  );
}

/// How the canvas scrolls itself when a drag reaches its edge.
///
/// Holding a wire, a node or a selection rectangle against the side of the viewport pans the camera
/// toward that side, so a target off screen can be reached without letting go
/// to zoom out first. The pointer never has to move for it: parking it in the
/// margin keeps the canvas going until it leaves.
///
/// Everything here is in *screen* pixels, deliberately. The feel of the edge
/// should not change with the zoom — a margin that shrank as you zoomed in
/// would be hardest to hit exactly when the graph is largest on screen.
@immutable
class EdgeScrollConfig {
  const EdgeScrollConfig({this.margin = 40, this.speed = 800})
    : assert(margin > 0, 'margin must be positive'),
      assert(speed >= 0, 'speed cannot be negative');

  /// How far in from each edge of the canvas the scroll zone reaches.
  final double margin;

  /// How fast the canvas moves at the edge, in screen pixels per second.
  ///
  /// The speed ramps linearly from nothing at the inner boundary of the
  /// [margin] to this at the edge, then keeps rising smoothly toward 1.8x
  /// as the pointer is pushed further out.
  final double speed;

  /// The scroll velocity a pointer at [localPosition] asks for, in screen
  /// pixels per second, pointing toward the edge it is near.
  ///
  /// [Offset.zero] anywhere outside the margins. A canvas narrower than two
  /// margins has zones that overlap, and the two pulls simply cancel where
  /// they do — nothing sensible can be meant on a canvas that small.
  Offset velocityAt(Offset localPosition, Size viewportSize) =>
      _velocityAt(localPosition, viewportSize, margin, speed);

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is EdgeScrollConfig &&
          other.margin == margin &&
          other.speed == speed;

  @override
  int get hashCode => Object.hash(margin, speed);
}
