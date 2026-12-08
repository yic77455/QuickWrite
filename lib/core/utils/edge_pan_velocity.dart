import 'dart:ui' show Offset, Size;

/// 边缘自动滚动速度（屏幕像素/秒）
///
/// 边缘内线性加速，越出边缘后按离开距离平滑爬升到 1.8 倍。
Offset edgePanVelocity(
  Offset localPosition,
  Size viewportSize, {
  required double margin,
  required double speed,
}) {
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
