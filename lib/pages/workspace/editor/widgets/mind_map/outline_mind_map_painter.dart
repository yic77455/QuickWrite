import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 一条连接线的绘制数据
///
/// 拖拽过程中节点位置不再来自布局结果，因此直接给出两端的矩形。
class MindMapEdgePaint {
  final Rect parentRect;
  final Rect childRect;
  final bool isLeft;
  final Color color;
  final double width;

  /// 虚线：用于「即将建立但尚未建立」的连接
  final bool dashed;

  /// 光晕：突出拖拽中跟随节点的活动连接线
  final bool halo;

  const MindMapEdgePaint({
    required this.parentRect,
    required this.childRect,
    required this.isLeft,
    required this.color,
    this.width = 1.4,
    this.dashed = false,
    this.halo = false,
  });
}

/// 思维导图连接线绘制器
///
/// 右侧节点的线从父节点右边缘连到子节点左边缘，左侧节点反向连接。
class MindMapConnectionPainter extends CustomPainter {
  final List<MindMapEdgePaint> edges;

  MindMapConnectionPainter({required this.edges});

  @override
  void paint(Canvas canvas, Size size) {
    for (final edge in edges) {
      final Path path = _buildPath(edge);

      if (edge.halo) {
        canvas.drawPath(
          path,
          Paint()
            ..color = edge.color.withValues(alpha: 0.16)
            ..style = PaintingStyle.stroke
            ..strokeWidth = edge.width * 4
            ..strokeCap = StrokeCap.round
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 3),
        );
      }

      final Paint paint = Paint()
        ..color = edge.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = edge.width
        ..strokeCap = StrokeCap.round;

      if (edge.dashed) {
        _drawDashed(canvas, path, paint);
      } else {
        canvas.drawPath(path, paint);
      }
    }
  }

  Path _buildPath(MindMapEdgePaint edge) {
    final Offset start = edge.isLeft
        ? Offset(edge.parentRect.left, edge.parentRect.center.dy)
        : Offset(edge.parentRect.right, edge.parentRect.center.dy);
    final Offset end = edge.isLeft
        ? Offset(edge.childRect.right, edge.childRect.center.dy)
        : Offset(edge.childRect.left, edge.childRect.center.dy);

    final double controlOffset = (end.dx - start.dx).abs() * 0.5;
    final double direction = edge.isLeft ? -1 : 1;
    return Path()
      ..moveTo(start.dx, start.dy)
      ..cubicTo(
        start.dx + controlOffset * direction,
        start.dy,
        end.dx - controlOffset * direction,
        end.dy,
        end.dx,
        end.dy,
      );
  }

  void _drawDashed(Canvas canvas, Path path, Paint paint) {
    const double dash = 7;
    const double gap = 5;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final double next = math.min(distance + dash, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant MindMapConnectionPainter oldDelegate) =>
      !identical(oldDelegate.edges, edges);
}

/// 拖拽落点占位框：虚线圆角矩形
class MindMapDropSlotPainter extends CustomPainter {
  final Color color;

  MindMapDropSlotPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final RRect rect = RRect.fromRectAndRadius(
      Rect.fromLTWH(0.5, 0.5, size.width - 1, size.height - 1),
      const Radius.circular(10),
    );
    canvas.drawRRect(rect, Paint()..color = color.withValues(alpha: 0.06));

    final Path path = Path()..addRRect(rect);
    final Paint paint = Paint()
      ..color = color.withValues(alpha: 0.4)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    const double dash = 6;
    const double gap = 4;
    for (final metric in path.computeMetrics()) {
      double distance = 0;
      while (distance < metric.length) {
        final double next = math.min(distance + dash, metric.length);
        canvas.drawPath(metric.extractPath(distance, next), paint);
        distance = next + gap;
      }
    }
  }

  @override
  bool shouldRepaint(covariant MindMapDropSlotPainter oldDelegate) =>
      oldDelegate.color != color;
}
