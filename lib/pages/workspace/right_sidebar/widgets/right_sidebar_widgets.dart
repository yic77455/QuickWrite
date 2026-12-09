import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/color_swatch_option.dart';
import 'package:quick_write/shared/widgets/qw_switch.dart';
import 'package:quick_write/shared/widgets/settings_card.dart';

/// 右侧边栏设置分组容器
/// 
/// 用于将相关的设置项组织在一起，显示标题和图标
class SettingsSection extends StatelessWidget {
  /// 分组标题
  final String title;
  
  /// 分组图标
  final IconData icon;
  
  /// 分组内的子组件列表
  final List<Widget> children;

  const SettingsSection({
    super.key,
    required this.title,
    required this.icon,
    required this.children,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 分组标题行：图标 + 文字标题
        Row(
          children: [
            Icon(icon, size: 16, color: colorScheme.primary),
            const SizedBox(width: 6),
            Text(
              title,
              style: context.bodySmall?.copyWith(
                fontWeight: FontWeight.w600,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        // 设置项容器：圆角背景 + 子组件列表
        Container(
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Column(children: children),
        ),
      ],
    );
  }
}

/// 开关类型的设置项
/// 
/// 显示图标、标签和 Switch 控件
class SwitchSettingItem extends StatelessWidget {
  /// 设置项图标
  final IconData icon;
  
  /// 设置项标签文字
  final String label;
  
  /// 当前开关状态
  final bool value;
  
  /// 是否可用（默认为 true）
  final bool enabled;
  
  /// 状态改变回调
  final ValueChanged<bool> onChanged;

  const SwitchSettingItem({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    this.enabled = true,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      child: Row(
        children: [
          // 左侧图标（根据 enabled 状态调整透明度）
          Icon(
            icon,
            size: 18,
            color: enabled 
                ? colorScheme.onSurfaceVariant 
                : colorScheme.onSurfaceVariant.withValues(alpha: 0.38),
          ),
          const SizedBox(width: 10),
          // 中间标签文字（自动填充剩余空间）
          Expanded(
            child: Text(
              label,
              style: context.titleSmall?.copyWith(
                color: enabled 
                    ? colorScheme.onSurface 
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          // 右侧开关控件
          QwSwitch(
            value: value,
            onChanged: enabled ? onChanged : null,
          ),
        ],
      ),
    );
  }
}

/// 滑块类型的设置项
/// 
/// 显示图标、标签、当前数值和 Slider 控件
class SliderSettingItem extends StatelessWidget {
  /// 设置项图标
  final IconData icon;
  
  /// 设置项标签文字
  final String label;
  
  /// 当前滑块值
  final double value;
  
  /// 最小值
  final double min;
  
  /// 最大值
  final double max;
  
  /// 刻度间隔数
  final int divisions;
  
  /// 数值单位（如 'px'、'倍'、'字符'）
  final String unit;
  
  /// 小数位数（默认为 1）
  final int decimalPlaces;
  
  /// 值改变回调
  final ValueChanged<double> onChanged;

  const SliderSettingItem({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.unit,
    this.decimalPlaces = 1,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 第一行：图标 + 标签 + 当前数值显示
          Row(
            children: [
              Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
              const SizedBox(width: 10),
              Text(
                label,
                style: context.titleSmall?.copyWith(color: colorScheme.onSurface),
              ),
              const Spacer(),
              // 当前数值标签（带背景色）
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: colorScheme.primaryContainer.withValues(alpha: 0.5),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '${value.toStringAsFixed(decimalPlaces)}$unit',
                  style: context.bodySmall?.copyWith(
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          // 第二行：滑块控件（自定义主题样式）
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
      ),
    );
  }
}

/// 颜色设置行
///
/// 统一「图标 + 名称 + 行尾色块」的外观：点击色块打开取色器，
/// 色块悬停放大，与右键颜色面板、关键词颜色弹窗保持一致。
class ColorSettingRow extends StatelessWidget {
  /// 行首图标
  final IconData icon;

  /// 自定义行首图标，用于带颜色指示条的图标
  final Widget? iconWidget;

  /// 设置名称
  final String label;

  /// 当前颜色
  final Color color;

  /// 点击色块回调
  final VoidCallback onTap;

  /// 行内边距，外壳已提供留白时保持为 0
  final EdgeInsetsGeometry padding;

  const ColorSettingRow({
    super.key,
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
    this.iconWidget,
    this.padding = EdgeInsets.zero,
  });

  @override
  Widget build(BuildContext context) {
    final Widget control = ColorSwatchOption(
      color: color,
      selected: false,
      onTap: onTap,
      size: 24,
      innerSize: 22,
      showInnerBorder: true,
      tooltip: '点击修改颜色',
    );
    if (iconWidget == null) {
      return Padding(
        padding: padding,
        child: SettingsCard.settingRow(
          context,
          icon: icon,
          label: label,
          control: control,
        ),
      );
    }
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: padding,
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              iconWidget!,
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
      ),
    );
  }
}

/// 设置项之间的分隔线
/// 
/// 用于在同一个 SettingsGroup 内部区分不同的设置项
class SettingDivider extends StatelessWidget {
  const SettingDivider({super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      height: 1,
      margin: const EdgeInsets.symmetric(horizontal: 12),
      color: colorScheme.outlineVariant.withValues(alpha: 0.3),
    );
  }
}

/// 基于 InkWell 的通用可点击设置项
///
/// 自带 Material 悬停水波效果，支持两种用法：
/// - 三段结构：传入 [icon]、[label]、[trailing] 自动组合为「图标 + 文字 + 右侧内容」
/// - 框架模式：传入 [child] 完全自定义内部内容
class InkWellSettingItem extends StatelessWidget {
  /// 左侧图标（三段结构模式，可选）
  final IconData? icon;

  /// 标签文字（三段结构模式，可选）
  final String? label;

  /// 右侧内容（三段结构模式，可选）
  final Widget? trailing;

  /// 自定义子组件（传入时忽略 icon/label/trailing）
  final Widget? child;

  /// 点击回调
  final VoidCallback? onTap;

  /// 内边距
  final EdgeInsetsGeometry padding;

  const InkWellSettingItem({
    super.key,
    this.icon,
    this.label,
    this.trailing,
    this.child,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Material(
      color: Colors.transparent,
      borderRadius: BorderRadius.circular(6),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(
          padding: padding,
          child: child ??
              Row(
                children: [
                  if (icon != null) ...[
                    Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
                    const SizedBox(width: 10),
                  ],
                  if (label != null)
                    Expanded(
                      child: Text(
                        label!,
                        style: context.titleSmall?.copyWith(color: colorScheme.onSurface),
                      ),
                    ),
                  ?trailing,
                ],
              ),
        ),
      ),
    );
  }
}

/// 带悬停效果的备份记录项
///
/// 鼠标悬停时显示高亮背景，点击时打开预览窗口
/// 当鼠标悬停在按钮区域时，取消记录项的悬停效果
class HoverableBackupItem extends StatefulWidget {
  /// 点击时打开预览
  final VoidCallback onPreview;

  /// 是否被选中
  final bool isSelected;

  /// 子组件
  final Widget child;

  const HoverableBackupItem({required this.onPreview, this.isSelected = false, required this.child, super.key});

  @override
  State<HoverableBackupItem> createState() => _HoverableBackupItemState();
}

class _HoverableBackupItemState extends State<HoverableBackupItem> {
  /// 是否处于悬停状态
  bool _isHovered = false;

  /// 鼠标是否在按钮区域
  bool _isOnButtonArea = false;

  /// 记录项是否应该显示悬停效果
  bool get _shouldShowHover => _isHovered && !_isOnButtonArea;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 确定背景色：选中 > 悬停 > 默认
    Color bgColor;
    if (widget.isSelected) {
      bgColor = colorScheme.primary.withValues(alpha: 0.12);
    } else if (_shouldShowHover) {
      bgColor = colorScheme.surfaceContainerHighest.withValues(alpha: 0.6);
    } else {
      bgColor = colorScheme.surfaceContainerHighest.withValues(alpha: 0.3);
    }

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      cursor: SystemMouseCursors.basic,
      child: GestureDetector(
        onTap: widget.onPreview,
        behavior: HitTestBehavior.translucent,
        child: Container(
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(6),
          ),
          child: NotificationListener<ButtonHoverNotification>(
            onNotification: (notification) {
              setState(() => _isOnButtonArea = notification.isHovered);
              return true;
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 按钮悬停状态通知
///
/// 当鼠标进入/离开按钮区域时发送，通知父级取消记录项的悬停效果
class ButtonHoverNotification extends Notification {
  /// 是否处于悬停状态
  final bool isHovered;

  ButtonHoverNotification(this.isHovered);
}

/// 带悬停效果的操作按钮
///
/// 悬停时显示背景高亮，同时通过通知机制告知父级取消记录项的悬停效果
class HoverableActionButton extends StatefulWidget {
  /// 按钮颜色
  final Color color;

  /// 点击回调
  final VoidCallback onTap;

  /// 子组件
  final Widget child;

  const HoverableActionButton({required this.color, required this.onTap, required this.child, super.key});

  @override
  State<HoverableActionButton> createState() => _HoverableActionButtonState();
}

class _HoverableActionButtonState extends State<HoverableActionButton> {
  /// 是否处于悬停状态
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _isHovered = true);
        ButtonHoverNotification(true).dispatch(context);
      },
      onExit: (_) {
        setState(() => _isHovered = false);
        ButtonHoverNotification(false).dispatch(context);
      },
      cursor: SystemMouseCursors.click,
      child: GestureDetector(
        onTap: widget.onTap,
        child: Container(
          decoration: BoxDecoration(
            color: _isHovered ? widget.color.withValues(alpha: 0.1) : Colors.transparent,
            borderRadius: BorderRadius.circular(4),
          ),
          child: widget.child,
        ),
      ),
    );
  }
}
