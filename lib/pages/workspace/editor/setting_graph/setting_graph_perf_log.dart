import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// 设定图谱调试期性能日志（仅 debug 运行记录，发布版无开销）
///
/// 记录超长帧的构建/光栅耗时，以及卡片的挂载与卸载事件。卡顿帧之前紧挨着的
/// `card+`/`card-` 事件，就是这次卡顿正在加载或销毁的卡片。
class SettingGraphPerfLog {
  SettingGraphPerfLog._();

  static bool get enabled => kDebugMode || kProfileMode;

  /// 超过这个时长的帧记为可疑
  static const int frameThresholdMs = 24;

  static bool _attached = false;

  static void attach() {
    if (!enabled || _attached) return;
    _attached = true;
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
    debugPrint('[PERF] attached');
  }

  static void detach() {
    if (!_attached) return;
    _attached = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  static void _onTimings(List<FrameTiming> timings) {
    for (final FrameTiming timing in timings) {
      final int total = timing.totalSpan.inMilliseconds;
      if (total < frameThresholdMs) continue;
      debugPrint(
        '[PERF] frame ${total}ms '
        'build=${timing.buildDuration.inMilliseconds}ms '
        'raster=${timing.rasterDuration.inMilliseconds}ms',
      );
    }
  }

  static void event(String label) {
    if (!enabled) return;
    debugPrint('[PERF] $label');
  }
}
