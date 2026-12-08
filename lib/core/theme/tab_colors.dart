import 'package:flutter/material.dart';
import 'qw_theme_extension.dart';
import 'theme_palette.dart';

/// 标签页配色方案
/// 
/// 封装了标签页在不同状态下的所有颜色配置
/// 包括选中、未选中、悬停等状态的背景色、前景色、边框色等
class TabColors {
  /// 选中状态背景色
  final Color selectedBg;

  /// 选中状态前景色（文字、图标）
  final Color selectedFg;

  /// 选中状态顶部指示条颜色
  final Color selectedIndicator;

  /// 选中状态边框颜色
  final Color selectedBorder;

  /// 未选中状态背景色
  final Color unselectedBg;

  /// 未选中状态前景色
  final Color unselectedFg;

  /// 未选中状态边框颜色
  final Color unselectedBorder;

  /// 悬停状态背景色
  final Color hoverBg;

  /// 悬停状态前景色
  final Color hoverFg;

  /// 修改标记颜色（圆点）
  final Color modifiedMark;

  /// 关闭按钮悬停背景色
  final Color closeHoverBg;

  const TabColors({
    required this.selectedBg,
    required this.selectedFg,
    required this.selectedIndicator,
    required this.selectedBorder,
    required this.unselectedBg,
    required this.unselectedFg,
    required this.unselectedBorder,
    required this.hoverBg,
    required this.hoverFg,
    required this.modifiedMark,
    required this.closeHoverBg,
  });

  /// 亮色主题配色
  static final TabColors light = fromPalette(ThemePalette.light);

  /// 暗色主题配色
  static final TabColors dark = fromPalette(ThemePalette.dark);

  /// 根据主题亮度获取对应的配色方案
  /// 
  /// [brightness] 主题亮度（亮色/暗色）
  /// 返回对应的标签页配色方案
  static TabColors fromBrightness(Brightness brightness) {
    return brightness == Brightness.dark ? dark : light;
  }

  /// 根据调色板派生标签页配色
  ///
  /// 供自定义主题使用，保证标签页配色与自定义配色整体协调
  static TabColors fromPalette(ThemePalette palette) {
    return TabColors(
      selectedBg: palette.tabSelectedBg,
      selectedFg: palette.primary,
      selectedIndicator: palette.primary,
      selectedBorder: palette.tabBorder,
      unselectedBg: palette.tabUnselectedBg,
      unselectedFg: palette.textVariant,
      unselectedBorder: palette.tabBorder,
      hoverBg: palette.tabHoverBg,
      hoverFg: palette.tabHoverFg,
      modifiedMark: palette.tabModifiedMark,
      closeHoverBg: palette.tabCloseHoverBg,
    );
  }

  /// 从 BuildContext 获取配色方案
  ///
  /// 优先使用自定义主题注入的配色；内置主题未注入该覆盖时，
  /// 按当前主题亮度回落到原有配色，行为保持不变
  static TabColors of(BuildContext context) {
    final theme = Theme.of(context);
    final override = theme.extension<QwThemeExtension>()?.tabColors;
    if (override != null) return override;
    return fromBrightness(theme.brightness);
  }
}
