import 'package:flutter/material.dart';
import 'outline_mind_map_layout.dart';

/// 思维导图连接线绘制器
///
/// 右侧节点的线从父节点右边缘连到子节点左边缘，
/// 左侧节点反向连接；颜色取自所属一级分支，深度越高线条越细。
class MindMapConnectionPainter extends CustomPainter {
  /// 当前布局
  final MindMapLayout layout;

  /// 一级分支配色
  final List<Color> branchColors;

  MindMapConnectionPainter({required this.layout, required this.branchColors});

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in layout.edges) {
      final MindMapNodeLayout parent = edge.parent;
      final MindMapNodeLayout child = edge.child;

      final Color color = branchColors[child.branchIndex % branchColors.length];
      final Paint paint = Paint()
        ..color = color.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = parent.depth == 0 ? 2.0 : 1.4
        ..strokeCap = StrokeCap.round;

      final bool isLeft = child.isLeft;
      final Offset start = isLeft
          ? Offset(parent.rect.left, parent.rect.center.dy)
          : Offset(parent.rect.right, parent.rect.center.dy);
      final Offset end = isLeft
          ? Offset(child.rect.right, child.rect.center.dy)
          : Offset(child.rect.left, child.rect.center.dy);

      final double controlOffset = (end.dx - start.dx).abs() * 0.5;
      final double direction = isLeft ? -1 : 1;
      final Path path = Path()
        ..moveTo(start.dx, start.dy)
        ..cubicTo(
          start.dx + controlOffset * direction,
          start.dy,
          end.dx - controlOffset * direction,
          end.dy,
          end.dx,
          end.dy,
        );
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(covariant MindMapConnectionPainter oldDelegate) =>
      oldDelegate.layout != layout || oldDelegate.branchColors != branchColors;
}
