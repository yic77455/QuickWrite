import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 编辑器顶部工具栏外壳
///
/// 统一各编辑器顶部栏的高度、留白与标题、操作区布局。
class EditorTopBar extends StatelessWidget {
  /// 工具栏高度（上下 padding 8*2 + 图标按钮 32）
  static const double height = 48.0;

  /// 工具栏背景色
  final Color backgroundColor;

  /// 标题前的图标
  final IconData icon;

  /// 标题图标颜色
  final Color iconColor;

  /// 标题区域，占据剩余宽度
  final Widget title;

  /// 右侧操作按钮
  final List<Widget> actions;

  const EditorTopBar({
    super.key,
    required this.backgroundColor,
    required this.icon,
    required this.iconColor,
    required this.title,
    this.actions = const [],
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      // 移动端取消右侧留白，让操作图标贴近屏幕右边缘
      padding: PlatformCapabilities.isMobile
          ? const EdgeInsets.fromLTRB(12, 8, 2, 8)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      color: backgroundColor,
      child: Row(
        children: [
          Icon(icon, size: 18, color: iconColor),
          const SizedBox(width: 8),
          Expanded(child: title),
          ...actions,
        ],
      ),
    );
  }
}

/// 顶部工具栏投在下方画布上的渐隐阴影
class EditorTopBarShadow extends StatelessWidget {
  const EditorTopBarShadow({super.key});

  /// 阴影高度
  static const double height = 14;

  @override
  Widget build(BuildContext context) {
    final double alpha = Theme.of(context).brightness == Brightness.dark
        ? 0.18
        : 0.08;

    return IgnorePointer(
      child: Container(
        height: height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Colors.black.withValues(alpha: alpha),
              Colors.black.withValues(alpha: alpha * 0.15),
              Colors.black.withValues(alpha: 0),
            ],
            stops: const [0, 0.45, 1],
          ),
        ),
      ),
    );
  }
}

/// 顶部工具栏图标按钮
///
/// [isSelected] 为 true 时图标着主题色，适用于开关式按钮；
/// [showSelectedBackground] 控制选中态是否额外绘制主题色底衬。
class EditorTopBarIconButton extends StatelessWidget {
  /// 按钮图标
  final IconData icon;

  /// 悬停提示
  final String tooltip;

  /// 点击回调
  final VoidCallback onTap;

  /// 是否可用
  final bool enabled;

  /// 是否处于选中态
  final bool isSelected;

  /// 选中态是否绘制底衬
  final bool showSelectedBackground;

  const EditorTopBarIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onTap,
    this.enabled = true,
    this.isSelected = false,
    this.showSelectedBackground = true,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color iconColor = !enabled
        ? colorScheme.onSurfaceVariant.withValues(alpha: 0.3)
        : isSelected
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant;

    return SizedBox(
      width: 32,
      height: 32,
      child: Material(
        color: isSelected && showSelectedBackground
            ? colorScheme.primary.withValues(alpha: 0.12)
            : Colors.transparent,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(6),
          hoverColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
          child: Tooltip(
            message: tooltip,
            child: Icon(icon, size: 18, color: iconColor),
          ),
        ),
      ),
    );
  }
}
