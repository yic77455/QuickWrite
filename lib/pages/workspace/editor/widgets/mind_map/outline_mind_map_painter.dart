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

  /// Xmind 式圆角折线，用于二级及更深主题
  final bool elbow;

  /// 共用同一条主干的连线分组（同一父节点）
  final String? groupKey;

  const MindMapEdgePaint({
    required this.parentRect,
    required this.childRect,
    required this.isLeft,
    required this.color,
    this.width = 1.4,
    this.dashed = false,
    this.halo = false,
    this.elbow = false,
    this.groupKey,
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
    final Map<String, List<MindMapEdgePaint>> elbowGroups = {};
    for (final edge in edges) {
      if (edge.elbow) {
        final String key = edge.groupKey ?? 'edge-${edge.hashCode}';
        elbowGroups.putIfAbsent(key, () => []).add(edge);
      } else {
        _drawEdge(canvas, edge, _buildPath(edge));
      }
    }
    for (final group in elbowGroups.values) {
      _drawEdge(canvas, group.first, _buildGroupedElbowPath(group));
    }
  }

  void _drawEdge(Canvas canvas, MindMapEdgePaint edge, Path path) {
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
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;

    if (edge.dashed) {
      _drawDashed(canvas, path, paint);
    } else {
      canvas.drawPath(path, paint);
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

  /// 通用圆角折线：把每个拐点替换为半径 r 的二次贝塞尔，端点保持不变
  void _appendRoundedPolyline(Path path, List<Offset> points, double radius) {
    path.moveTo(points.first.dx, points.first.dy);
    for (int i = 1; i < points.length - 1; i++) {
      final Offset prev = points[i - 1];
      final Offset curr = points[i];
      final Offset next = points[i + 1];
      final double inLength = (curr - prev).distance;
      final double outLength = (next - curr).distance;
      final double r = math.min(radius, math.min(inLength, outLength) / 2);
      if (r < 0.5) {
        path.lineTo(curr.dx, curr.dy);
        continue;
      }
      path
        ..lineTo(
          curr.dx + (prev.dx - curr.dx) / inLength * r,
          curr.dy + (prev.dy - curr.dy) / inLength * r,
        )
        ..quadraticBezierTo(
          curr.dx,
          curr.dy,
          curr.dx + (next.dx - curr.dx) / outLength * r,
          curr.dy + (next.dy - curr.dy) / outLength * r,
        );
    }
    path.lineTo(points.last.dx, points.last.dy);
  }

  /// 同一父节点的子线共用一条主干，每条分支都是一段带圆角的正交折线
  Path _buildGroupedElbowPath(List<MindMapEdgePaint> group) {
    final MindMapEdgePaint first = group.first;
    final double direction = first.isLeft ? -1 : 1;
    final double parentX = first.isLeft ? first.parentRect.left : first.parentRect.right;
    final double parentY = first.parentRect.center.dy;

    double shortestSpan = double.infinity;
    for (final edge in group) {
      final double childX = edge.isLeft ? edge.childRect.right : edge.childRect.left;
      shortestSpan = math.min(shortestSpan, (childX - parentX).abs());
    }
    final double junctionX = parentX + math.min(9.0, shortestSpan * 0.3) * direction;
    // 父节点中心已在布局层对齐到中间子节点，横臂直接用父节点中心
    final double connectY = parentY;

    double trunkTop = connectY;
    double trunkBottom = connectY;
    final List<(double, double, double)> branches = [];
    for (final edge in group) {
      final double childX = edge.isLeft ? edge.childRect.right : edge.childRect.left;
      final double childY = edge.childRect.center.dy;
      final double dy = childY - connectY;
      final double radius = math.min(8.0, math.min(dy.abs() / 2, (childX - junctionX).abs() / 2));
      final double sign = dy > 0 ? 1 : -1;
      final double arcStart = childY - sign * radius * 2;
      trunkTop = math.min(trunkTop, arcStart);
      trunkBottom = math.max(trunkBottom, arcStart);
      branches.add((childY, childX, radius));
    }

    final Path path = Path()
      ..moveTo(parentX, connectY)
      ..lineTo(junctionX, connectY);
    if (trunkBottom - trunkTop > 0.5) {
      path
        ..moveTo(junctionX, trunkTop)
        ..lineTo(junctionX, trunkBottom);
    }
    for (final branch in branches) {
      final double childY = branch.$1;
      final double childX = branch.$2;
      final double radius = branch.$3;
      final double dy = childY - connectY;
      if (dy.abs() < 1) {
        path
          ..moveTo(junctionX, childY)
          ..lineTo(childX, childY);
        continue;
      }
      final double sign = dy > 0 ? 1 : -1;
      _appendRoundedPolyline(
        path,
        [
          Offset(junctionX, childY - sign * radius * 2),
          Offset(junctionX, childY),
          Offset(childX, childY),
        ],
        radius,
      );
    }
    return path;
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
