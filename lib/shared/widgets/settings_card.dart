import 'dart:math' as math;
import 'package:flutter/material.dart';

/// 弹出式设置卡片通用外壳
///
/// 统一卡片底色、阴影、圆角、宽度与高度约束，以及分组标签、分隔线和常用设置行样式。
class SettingsCard extends StatelessWidget {
  /// 卡片圆角
  static const double radius = 12;

  /// 卡片最大宽度
  static const double maxWidth = 240;

  /// 卡片与屏幕左右边缘的最小留白
  static const double screenMargin = 16;

  /// 卡片内容默认内边距
  static const double padding = 16;

  /// 分组标签与设置项之间的间距
  static const double labelSpacing = 12;

  /// 设置项之间的间距
  static const double rowSpacing = 10;

  /// 卡片宽度，为空时按屏幕宽度自适应
  final double? width;

  /// 卡片最大高度，超出时内容内部纵向滚动
  final double? maxHeight;

  /// 内容内边距
  final EdgeInsetsGeometry contentPadding;

  /// 卡片内容的兜底鼠标样式
  ///
  /// 弹出菜单默认给整块内容设置点击光标，这里统一兜底为系统样式；
  /// 内部可点击控件会在此基础上显示自己的光标。
  final MouseCursor cursor;

  /// 卡片内容
  final Widget child;

  const SettingsCard({
    super.key,
    this.width,
    this.maxHeight,
    this.contentPadding = const EdgeInsets.all(padding),
    this.cursor = SystemMouseCursors.basic,
    required this.child,
  });

  /// 按屏幕宽度计算卡片宽度，避免贴近屏幕边缘
  static double widthForScreen(BuildContext context) => math.min(
    maxWidth,
    math.max(0.0, MediaQuery.sizeOf(context).width - screenMargin * 2),
  );

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    Widget content = Padding(padding: contentPadding, child: child);
    if (maxHeight != null) {
      content = ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight!),
        child: SingleChildScrollView(child: content),
      );
    }
    return Material(
      color: colorScheme.surface,
      elevation: 8,
      borderRadius: BorderRadius.circular(radius),
      clipBehavior: Clip.antiAlias,
      child: MouseRegion(
        cursor: cursor,
        child: SizedBox(width: width ?? widthForScreen(context), child: content),
      ),
    );
  }

  /// 分组标签（主色竖条 + 名称），可在右侧附加重置图标
  static Widget groupLabel(
    BuildContext context,
    String text, {
    VoidCallback? onReset,
    String resetTooltip = '恢复默认设置',
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: onReset == null ? MainAxisSize.min : MainAxisSize.max,
      children: [
        Container(
          width: 3,
          height: 14,
          decoration: BoxDecoration(
            color: colorScheme.primary,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 8),
        Text(
          text,
          style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: colorScheme.onSurface,
                fontWeight: FontWeight.w600,
              ),
        ),
        if (onReset != null) ...[
          const Spacer(),
          Tooltip(
            message: resetTooltip,
            child: Material(
              color: Colors.transparent,
              child: InkWell(
                onTap: onReset,
                mouseCursor: SystemMouseCursors.click,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  width: 20,
                  height: 20,
                  decoration: BoxDecoration(borderRadius: BorderRadius.circular(20)),
                  child: Icon(Icons.refresh_rounded, size: 18, color: colorScheme.onSurfaceVariant),
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }

  /// 分组之间的分隔线
  static Widget divider(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 14),
      child: Divider(height: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.4)),
    );
  }

  /// 设置行（行首图标 + 名称，行尾控件）
  static Widget settingRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required Widget control,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
          ],
        ),
        control,
      ],
    );
  }

  /// 滑块设置项：图标、名称与当前数值占一行，滑块独占下一行
  static Widget sliderRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required double value,
    required String unit,
    required double min,
    required double max,
    required int divisions,
    required ValueChanged<double> onChanged,
    int decimals = 1,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
            const SizedBox(width: 6),
            Text(
              label,
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: colorScheme.onSurfaceVariant,
                  ),
            ),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.5),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                '${value.toStringAsFixed(decimals)}$unit',
                style: Theme.of(context).textTheme.bodySmall?.copyWith(
                      color: colorScheme.primary,
                      fontWeight: FontWeight.w500,
                    ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        SliderTheme(
          data: SliderThemeData(
            trackHeight: 2,
            thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
            overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
            activeTrackColor: colorScheme.primary,
            inactiveTrackColor: colorScheme.surfaceContainerHighest,
            thumbColor: colorScheme.primary,
            overlayColor: colorScheme.primary.withValues(alpha: 0.12),
          ),
          child: Slider(
            value: value,
            min: min,
            max: max,
            divisions: divisions,
            onChanged: onChanged,
          ),
        ),
      ],
    );
  }
}
