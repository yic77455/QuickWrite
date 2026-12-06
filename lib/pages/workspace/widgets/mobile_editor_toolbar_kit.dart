import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_swatch_menu.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 移动端快捷栏高度
const double mobileToolbarHeight = 42;

/// 按钮点击区域尺寸
const double mobileToolbarButtonSize = 42;

/// 按钮图标尺寸
const double mobileToolbarIconSize = 18;

/// 按钮列表左侧留白
const double mobileToolbarListLeftPadding = 8;

/// 工具组分隔线高度
const double mobileToolbarDividerHeight = 24;

/// 二级面板分隔线高度
const double mobileToolbarPanelDividerHeight = 16;

/// 非输入场景胶囊栏圆角
const double mobileToolbarCapsuleRadius = mobileToolbarHeight / 2;

/// 非输入场景的胶囊样式作用域
class MobileToolbarCapsuleScope extends InheritedWidget {
  const MobileToolbarCapsuleScope({
    super.key,
    required this.capsule,
    required super.child,
  });

  final bool capsule;

  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<
          MobileToolbarCapsuleScope>()?.capsule ??
      false;

  @override
  bool updateShouldNotify(MobileToolbarCapsuleScope old) =>
      old.capsule != capsule;
}

/// 移动端快捷栏栏体
///
/// 主栏与二级面板共用同一套高度、留白、底色与圆角。
class MobileToolbarShell extends StatelessWidget {
  const MobileToolbarShell({
    super.key,
    required this.child,
    this.capsule = false,
    this.shrinkToContent = false,
  });

  final Widget child;

  /// 非输入场景使用胶囊外观，输入场景保持原样
  final bool capsule;

  /// 二级面板按内容收窄，最小占可用宽度的 40%
  final bool shrinkToContent;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool isCapsule = capsule || MobileToolbarCapsuleScope.of(context);
    // 胶囊裁剪时向内收一点，避免内容紧贴边缘被切
    final Widget body = isCapsule
        ? Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4),
            child: child,
          )
        : child;
    return LayoutBuilder(
      builder: (context, constraints) {
        final Widget content = shrinkToContent
            ? ConstrainedBox(
                constraints: BoxConstraints(
                  minWidth: constraints.maxWidth * 0.4,
                  maxWidth: constraints.maxWidth,
                ),
                child: IntrinsicWidth(child: body),
              )
            : body;
        return Container(
          height: mobileToolbarHeight,
          margin: isCapsule
              ? EdgeInsets.zero
              : const EdgeInsets.fromLTRB(2, 0, 2, 2),
          clipBehavior: isCapsule ? Clip.antiAlias : Clip.none,
          decoration: BoxDecoration(
            color: colorScheme.surface,
            borderRadius: BorderRadius.circular(
              isCapsule ? mobileToolbarCapsuleRadius : 6,
            ),
            border: isCapsule
                ? Border.all(
                    color: colorScheme.outlineVariant.withValues(alpha: 0.4),
                  )
                : null,
            boxShadow: isCapsule
                ? [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.12),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: content,
        );
      },
    );
  }
}

/// 横向滚动的按钮列表
class MobileToolbarList extends StatelessWidget {
  const MobileToolbarList({
    super.key,
    required this.children,
    this.shrinkWrap = false,
  });

  final List<Widget> children;

  /// 二级面板按内容收窄时使用 Row，超过可用宽度仍可横向滚动
  final bool shrinkWrap;

  @override
  Widget build(BuildContext context) {
    final EdgeInsets padding = const EdgeInsets.only(
      left: mobileToolbarListLeftPadding,
      right: 4,
    );
    if (shrinkWrap) {
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        padding: padding,
        child: Row(mainAxisSize: MainAxisSize.min, children: children),
      );
    }
    return ListView(
      scrollDirection: Axis.horizontal,
      padding: padding,
      children: children,
    );
  }
}

/// 单次操作按钮，不可执行时置灰且不响应点击
class MobileToolbarIconButton extends StatelessWidget {
  const MobileToolbarIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.enabled = true,
    this.isSelected = false,
    this.iconColor,
    this.size = mobileToolbarButtonSize,
    this.iconSize = mobileToolbarIconSize,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;
  final bool enabled;
  final bool isSelected;
  final Color? iconColor;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: enabled ? 1 : 0.35,
      child: PressScaleIconButton(
        icon: icon,
        tooltip: tooltip,
        isSelected: isSelected,
        size: size,
        iconSize: iconSize,
        unselectedColor: iconColor,
        onPressed: enabled ? onPressed : null,
      ),
    );
  }
}

/// 二级面板入口，对应面板展开时点亮
class MobileToolbarPanelEntry extends StatelessWidget {
  const MobileToolbarPanelEntry({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.isSelected,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final bool isSelected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PressScaleIconButton(
      icon: icon,
      tooltip: tooltip,
      isSelected: isSelected,
      size: mobileToolbarButtonSize,
      iconSize: mobileToolbarIconSize,
      onPressed: onTap,
    );
  }
}

/// 工具组之间的分隔线
class MobileToolbarDivider extends StatelessWidget {
  const MobileToolbarDivider({
    super.key,
    required this.colorScheme,
    this.height = mobileToolbarDividerHeight,
  });

  final ColorScheme colorScheme;
  final double height;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.symmetric(
        vertical: (mobileToolbarHeight - height) / 2,
      ),
      child: Container(
        width: 1,
        margin: const EdgeInsets.symmetric(horizontal: 4),
        color: colorScheme.outlineVariant,
      ),
    );
  }
}

/// 带选中态的文字选项，用于少量并列项
class MobileToolbarTextChoice extends StatelessWidget {
  const MobileToolbarTextChoice({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2),
      child: TextButton(
        onPressed: onTap,
        style: TextButton.styleFrom(
          minimumSize: const Size(0, 32),
          padding: const EdgeInsets.symmetric(horizontal: 12),
          foregroundColor: selected
              ? colorScheme.primary
              : colorScheme.onSurfaceVariant,
          backgroundColor: selected
              ? colorScheme.primary.withValues(alpha: 0.1)
              : null,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: Text(label, style: const TextStyle(fontSize: 13)),
      ),
    );
  }
}

/// 快捷栏颜色色块
class MobileToolbarSwatch extends StatelessWidget {
  const MobileToolbarSwatch({
    super.key,
    required this.color,
    required this.tooltip,
    required this.selected,
    required this.onTap,
  });

  final Color color;
  final String tooltip;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return ColorSwatchOption(
      color: color,
      tooltip: tooltip,
      selected: selected,
      onTap: onTap,
      size: 30,
      innerSize: 22,
      checkSize: 12,
      showInnerBorder: true,
      hitTargetSize: mobileToolbarButtonSize,
      pressedScale: 0.82,
    );
  }
}

/// 快捷栏颜色面板：默认色、预设色与自定义颜色
class MobileToolbarColorStrip extends StatelessWidget {
  const MobileToolbarColorStrip({
    super.key,
    required this.currentColor,
    required this.isMixed,
    required this.presets,
    required this.scene,
    required this.pickerInitialColor,
    required this.pickerTitle,
    required this.onSelected,
  });

  final Color? currentColor;
  final bool isMixed;
  final List<OutlinePresetSwatch> presets;
  final String scene;
  final Color pickerInitialColor;
  final String pickerTitle;
  final ValueChanged<Color?> onSelected;

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        MobileToolbarIconButton(
          icon: MaterialIcons.ink_eraser,
          tooltip: '默认',
          isSelected: !isMixed && currentColor == null,
          onPressed: () => onSelected(null),
        ),
        MobileToolbarDivider(
          colorScheme: colorScheme,
          height: mobileToolbarPanelDividerHeight,
        ),
        for (final preset in presets)
          MobileToolbarSwatch(
            color: preset.color,
            tooltip: preset.name,
            selected: !isMixed && currentColor == preset.color,
            onTap: () => onSelected(preset.color),
          ),
        OutlineColorSwatchMenu(
          compact: true,
          scene: scene,
          presetSwatches: presets,
          pickerInitialColor: pickerInitialColor,
          currentColor: currentColor,
          isMixed: isMixed,
          enabled: true,
          pickerTitle: pickerTitle,
          showNoneSwatch: false,
          onSelected: onSelected,
        ),
      ],
    );
  }
}
