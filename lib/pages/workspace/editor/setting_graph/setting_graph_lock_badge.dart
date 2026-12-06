import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 移动端触发后小锁的停留时长
const Duration settingGraphLockBadgeLinger = Duration(seconds: 1);

/// 卡片右上角小锁，点击解除锁定
class SettingGraphLockBadge extends StatefulWidget {
  const SettingGraphLockBadge({
    super.key,
    required this.onUnlock,
    required this.color,
    required this.visible,
  });

  final VoidCallback? onUnlock;

  /// 小锁颜色，按锁下方颜色取黑或白
  final Color color;

  /// 是否显示；隐藏时先播渐隐动画，动画结束隐藏
  final bool visible;

  @override
  State<SettingGraphLockBadge> createState() => _SettingGraphLockBadgeState();
}

class _SettingGraphLockBadgeState extends State<SettingGraphLockBadge> {
  bool _hovered = false;
  bool _pressed = false;

  /// 渐隐动画是否已结束
  bool _fadeDone = true;

  @override
  void initState() {
    super.initState();
    _fadeDone = !widget.visible;
  }

  @override
  void didUpdateWidget(covariant SettingGraphLockBadge oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.visible != oldWidget.visible) _fadeDone = false;
  }

  void _setHovered(bool value) {
    if (_hovered == value) return;
    setState(() => _hovered = value);
  }

  void _setPressed(bool value) {
    if (_pressed == value) return;
    setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    final bool isMobile = PlatformCapabilities.isMobile;
    return IgnorePointer(
      ignoring: !widget.visible && _fadeDone,
      child: MouseRegion(
        onEnter: (_) => _setHovered(true),
        onExit: (_) => _setHovered(false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTapDown: (_) => _setPressed(true),
          onTapUp: (_) => _setPressed(false),
          onTapCancel: () => _setPressed(false),
          onTap: widget.onUnlock,
          child: AnimatedOpacity(
            opacity: widget.visible ? 1 : 0,
            duration: const Duration(milliseconds: 200),
            onEnd: () {
              if (mounted && !widget.visible && !_fadeDone) {
                setState(() => _fadeDone = true);
              }
            },
            child: SizedBox.square(
              dimension: isMobile ? 40 : 26,
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: EdgeInsets.all(isMobile ? 6 : 5),
                  child: AnimatedScale(
                    scale: _pressed ? 0.82 : 1,
                    duration: const Duration(milliseconds: 90),
                    child: AnimatedOpacity(
                      opacity: _hovered ? 0.65 : 0.4,
                      duration: const Duration(milliseconds: 120),
                      child: Icon(
                        Icons.lock_rounded,
                        size: 13,
                        color: widget.color,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
