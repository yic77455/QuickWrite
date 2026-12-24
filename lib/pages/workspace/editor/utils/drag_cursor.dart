import 'package:custom_mouse_cursor/custom_mouse_cursor.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// 拖拽抓取光标：悬停为张开手 grab，拖拽中为收起手 grabbing
///
/// Windows 端系统 grab 光标会回退成普通箭头，因此用 Chrome 自带的一对光标生成自定义光标；
/// 全局只创建一次，创建完成前与创建失败时使用系统光标。
class DragCursor {
  DragCursor._();

  /// 悬停可抓取时的张开手光标
  static final ValueNotifier<MouseCursor> grabNotifier =
      ValueNotifier<MouseCursor>(SystemMouseCursors.grab);

  /// 拖拽中的收起手光标（保留原名兼容现有拖拽使用点）
  static final ValueNotifier<MouseCursor> notifier =
      ValueNotifier<MouseCursor>(SystemMouseCursors.grabbing);

  /// 是否正在进行拖拽
  ///
  /// 拖拽过程中指针可能移出被拖动的控件，编辑器据此在整个编辑区覆盖抓取光标，
  /// 避免指针在控件之外变回普通光标。
  static final ValueNotifier<bool> isDragging = ValueNotifier<bool>(false);

  /// 光标创建任务（重复调用复用同一次创建）
  static Future<MouseCursor>? _loading;

  /// 当前可用的收起手光标
  static MouseCursor get current => notifier.value;

  /// 当前可用的张开手光标
  static MouseCursor get grab => grabNotifier.value;

  /// 加载一对抓取光标
  ///
  /// 多次调用不会重复创建，返回同一个收起手光标对象。
  static Future<MouseCursor> load() => _loading ??= _create();

  /// 按 1 倍图原尺寸创建光标
  ///
  /// 两张图热点一致（13,13），与 Chrome 原生光标相同，切换手形时不会相对指针跳动。
  static Future<MouseCursor> _create() async {
    try {
      grabNotifier.value = await CustomMouseCursor.exactAsset(
        'assets/cursors/Grab.png',
        hotX: 13,
        hotY: 13,
        nativeDevicePixelRatio: 1.0,
      );
      notifier.value = await CustomMouseCursor.exactAsset(
        'assets/cursors/Grabbing.png',
        hotX: 13,
        hotY: 13,
        nativeDevicePixelRatio: 1.0,
      );
    } catch (_) {
      // 创建失败时保持系统光标，不影响拖拽功能
    }
    return notifier.value;
  }
}
