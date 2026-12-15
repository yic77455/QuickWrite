import 'dart:ui' show lerpDouble;

import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';

import 'setting_graph_node.dart';

/// 卡片折叠与展开时的高度过渡
///
/// 折叠状态在过渡开始时写入，高度逐帧过渡，卡片、锚点与选框一起收放。
class SettingGraphCollapseAnimation {
  SettingGraphCollapseAnimation({
    required TickerProvider vsync,
    required NodeEditorController controller,
  })  : _vsync = vsync,
        _controller = controller;

  /// 高度过渡时长
  static const Duration duration = Duration(milliseconds: 180);

  final TickerProvider _vsync;
  final NodeEditorController _controller;

  /// 卡片 ID → 进行中的过渡
  final Map<String, _CollapseRun> _runs = <String, _CollapseRun>{};

  /// 是否有卡片正在过渡
  bool get isAnimating => _runs.isNotEmpty;

  /// 切换卡片的折叠状态
  void toggle(GraphNode node) {
    final _CollapseRun? running = _runs[node.id];
    if (running != null) {
      // 同一卡片再次点击时先落位，再按落位后的状态反向过渡
      _finish(running);
      final GraphNode? settled = _controller.graph.nodes[node.id];
      if (settled != null) toggle(settled);
      return;
    }

    final bool collapsing = !settingGraphNodeCollapsed(node);
    final double from = node.height ?? settingGraphCardHeaderHeight;
    final GraphNode target = settingGraphNodeWithCollapsed(node, collapsing);
    final double to = target.height ?? settingGraphCardHeaderHeight;
    if (from == to) {
      _controller.updateNode(node.id, (_) => target);
      return;
    }

    _controller.history.beginTransaction();
    // 折叠标记立即生效，高度从原值过渡到目标值，内容随高度一起收拢
    _controller.updateNode(
      node.id,
      (current) => settingGraphNodeWithCollapsed(current, collapsing)
          .withData(<String, Object?>{settingGraphCollapseAnimatingKey: true})
          .withHeight(from),
    );

    final AnimationController controller = AnimationController(
      vsync: _vsync,
      duration: duration,
    );
    final _CollapseRun run = _CollapseRun(
      nodeId: node.id,
      to: to,
      controller: controller,
    );
    _runs[node.id] = run;
    controller.addListener(() {
      final double progress = Curves.easeInOut.transform(controller.value);
      _controller.updateNode(
        node.id,
        (current) => current.withHeight(lerpDouble(from, to, progress)!),
      );
    });
    controller.addStatusListener((AnimationStatus status) {
      if (status == AnimationStatus.completed) _finish(run);
    });
    controller.forward();
  }

  /// 结束过渡，去掉逐帧高度标记并落到目标高度
  void _finish(_CollapseRun run) {
    if (_runs[run.nodeId] != run) return;
    _runs.remove(run.nodeId);
    run.controller.dispose();

    _controller.updateNode(
      run.nodeId,
      (current) => current
          .copyWith(
            data: Map<String, Object?>.of(current.data)
              ..remove(settingGraphCollapseAnimatingKey),
          )
          .withHeight(run.to),
    );
    _controller.history.commitTransaction();
  }

  /// 释放进行中的过渡
  void dispose() {
    for (final _CollapseRun run in _runs.values) {
      run.controller.dispose();
    }
    _runs.clear();
  }
}

/// 一次卡片高度过渡
class _CollapseRun {
  _CollapseRun({
    required this.nodeId,
    required this.to,
    required this.controller,
  });

  final String nodeId;

  /// 过渡结束后的高度
  final double to;

  final AnimationController controller;
}
