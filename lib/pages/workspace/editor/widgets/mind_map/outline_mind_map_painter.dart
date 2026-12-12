import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 时间轴连线的三种线型
enum MindMapTimelineEdgeStyle { spine, trunk, deep }

/// 一条连接线的绘制数据
class MindMapEdgePaint {
  final Rect parentRect;
  final Rect childRect;
  final bool isLeft;
  final Color color;
  final double width;

  /// Xmind 式圆角折线，用于二级及更深主题
  final bool elbow;

  /// 共用同一条主干的连线分组（同一父节点）
  final String? groupKey;

  /// 非空时按时间轴线型绘制
  final MindMapTimelineEdgeStyle? timelineStyle;

  const MindMapEdgePaint({
    required this.parentRect,
    required this.childRect,
    required this.isLeft,
    required this.color,
    this.width = 1.4,
    this.elbow = false,
    this.groupKey,
    this.timelineStyle,
  });
}

/// 思维导图连接线绘制器
///
/// 右侧节点的线从父节点右边缘连到子节点左边缘，左侧节点反向连接。
/// 同一父节点的折线共用一条主干，因此同一分组内的连线必须是同一种颜色。
class MindMapConnectionPainter extends CustomPainter {
  final List<MindMapEdgePaint> edges;

  MindMapConnectionPainter({required this.edges});

  @override
  void paint(Canvas canvas, Size size) {
    final Map<String, List<MindMapEdgePaint>> elbowGroups = {};
    final Map<String, List<MindMapEdgePaint>> timelineTrunks = {};
    for (final edge in edges) {
      if (edge.timelineStyle == MindMapTimelineEdgeStyle.trunk) {
        final String key = edge.groupKey ?? 'trunk-${edge.hashCode}';
        timelineTrunks.putIfAbsent(key, () => []).add(edge);
      } else if (edge.timelineStyle != null) {
        _drawEdge(canvas, edge, _buildTimelinePath(edge));
      } else if (edge.elbow) {
        final String key = edge.groupKey ?? 'edge-${edge.hashCode}';
        elbowGroups.putIfAbsent(key, () => []).add(edge);
      } else {
        _drawEdge(canvas, edge, _buildPath(edge));
      }
    }
    for (final group in elbowGroups.values) {
      _drawEdge(canvas, group.first, _buildGroupedElbowPath(group));
    }
    for (final group in timelineTrunks.values) {
      _drawEdge(canvas, group.first, _buildTimelineTrunkPath(group));
    }
  }

  /// 时间轴主线为水平直线，深层主题为向右的圆角折线
  Path _buildTimelinePath(MindMapEdgePaint edge) {
    final Offset start = Offset(edge.parentRect.right, edge.parentRect.center.dy);
    final Offset end = Offset(edge.childRect.left, edge.childRect.center.dy);
    if (edge.timelineStyle == MindMapTimelineEdgeStyle.spine ||
        (end.dy - start.dy).abs() < 1) {
      return Path()..moveTo(start.dx, start.dy)..lineTo(end.dx, end.dy);
    }
    final double junction = (start.dx + end.dx) / 2;
    final Path path = Path();
    _appendRoundedPolyline(
      path,
      [start, Offset(junction, start.dy), Offset(junction, end.dy), end],
      8,
    );
    return path;
  }

  /// 一级主题的多个子主题共用一条竖直主干，支线圆角拐向右侧子主题
  Path _buildTimelineTrunkPath(List<MindMapEdgePaint> group) {
    final MindMapEdgePaint first = group.first;
    final double trunkX = first.parentRect.center.dx;
    final double startY = first.childRect.center.dy < first.parentRect.center.dy
        ? first.parentRect.top
        : first.parentRect.bottom;
    final bool above = startY == first.parentRect.top;
    double trunkEnd = startY;
    final List<(double, double, double)> arms = [];
    for (final edge in group) {
      final double childY = edge.childRect.center.dy;
      final double childX = edge.childRect.left;
      final double radius = math.min(
        8.0,
        math.min((childY - startY).abs() / 2, (childX - trunkX).abs() / 2),
      );
      final double sign = childY >= startY ? 1 : -1;
      final double armStart = childY - sign * radius * 2;
      trunkEnd = above ? math.min(trunkEnd, armStart) : math.max(trunkEnd, armStart);
      arms.add((armStart, childY, childX));
    }

    final Path path = Path()
      ..moveTo(trunkX, startY)
      ..lineTo(trunkX, trunkEnd);
    for (final arm in arms) {
      final double armStart = arm.$1;
      final double childY = arm.$2;
      final double childX = arm.$3;
      final double radius = math.min(
        8.0,
        math.min((childY - startY).abs() / 2, (childX - trunkX).abs() / 2),
      );
      if ((childY - startY).abs() < 1) {
        path
          ..moveTo(trunkX, childY)
          ..lineTo(childX, childY);
        continue;
      }
      _appendRoundedPolyline(
        path,
        [Offset(trunkX, armStart), Offset(trunkX, childY), Offset(childX, childY)],
        radius,
      );
    }
    return path;
  }

  void _drawEdge(Canvas canvas, MindMapEdgePaint edge, Path path) {
    canvas.drawPath(
      path,
      Paint()
        ..color = edge.color
        ..style = PaintingStyle.stroke
        ..strokeWidth = edge.width
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round,
    );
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

  @override
  bool shouldRepaint(covariant MindMapConnectionPainter oldDelegate) =>
      !identical(oldDelegate.edges, edges);
}

/// 拖拽落点指示器
class MindMapDropIndicatorPainter extends CustomPainter {
  final Rect card;
  final Color color;

  /// 主题卡片圆角，落点小卡片取其 0.6 倍并保持不超过自身高度的一半
  final double radius;

  const MindMapDropIndicatorPainter({
    required this.card,
    required this.color,
    required this.radius,
  });

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        card,
        Radius.circular(math.min(card.height / 2, radius * 0.6)),
      ),
      Paint()..color = color,
    );
  }

  @override
  bool shouldRepaint(covariant MindMapDropIndicatorPainter oldDelegate) =>
      oldDelegate.card != card ||
      oldDelegate.color != color ||
      oldDelegate.radius != radius;
}
