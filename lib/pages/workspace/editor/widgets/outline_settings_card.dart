import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/qw_dropdown.dart';
import 'package:quick_write/shared/widgets/qw_switch.dart';
import 'package:quick_write/shared/widgets/segmented_control.dart';
import 'package:quick_write/shared/widgets/settings_card.dart';
import 'mind_map/outline_mind_map_layout.dart';

/// 大纲编辑器布局设置卡片
///
/// 由大纲编辑器顶部工具栏的齿轮入口在工具栏下方弹出，
/// 集中提供大纲编辑器的布局、页面视图与显示设置，导图模式下提供主题外观与显示设置。
class OutlineEditorSettingsCard extends StatelessWidget {
  /// 卡片最大宽度
  static const double maxWidth = SettingsCard.maxWidth;

  /// 卡片与屏幕左右边缘的最小留白
  static const double screenMargin = SettingsCard.screenMargin;

  /// 卡片与齿轮按钮之间的垂直间距
  static const double anchorGap = 8;

  /// 卡片与编辑器左边缘之间的间距
  static const double editorGap = 12;

  /// 页面视图模式取值，与分段选择器的选项顺序一一对应
  static const List<String> _pageViewModes = ['adaptive', 'default', 'paper'];

  /// 是否为思维导图设置卡片
  ///
  /// 思维导图与大纲编辑器共用同一锚定弹层，但设置项各自独立。
  final bool mindMap;

  const OutlineEditorSettingsCard({super.key, this.mindMap = false});

  /// 在锚点按钮下方弹出设置卡片
  ///
  /// [anchorRect] 为齿轮按钮在屏幕坐标系中的矩形，用于确定卡片的上边缘；
  /// [editorLeft] 为编辑器左边缘的屏幕横坐标，卡片与其保持固定间距；
  /// [mindMap] 为 true 时展示思维导图专属设置项。
  /// 卡片以透明遮罩的弹窗承载，点击卡片之外的区域仅关闭卡片，
  /// 并拦截该次点击，避免误触浮层下方的编辑器
  static Future<void> show({
    required BuildContext context,
    required Rect anchorRect,
    required double editorLeft,
    bool mindMap = false,
  }) {
    final screenSize = MediaQuery.sizeOf(context);
    final cardWidth = SettingsCard.widthForScreen(context);

    // 卡片左边缘与编辑器左边缘保持固定间距，并限制在屏幕范围内
    final double left =
        (editorLeft + editorGap).clamp(0.0, math.max(0.0, screenSize.width - cardWidth));
    final double top = anchorRect.bottom + anchorGap;
    // 可用高度取锚点下方到屏幕底部之间的空间，超出时卡片内容自行滚动
    final double maxHeight = screenSize.height - top - screenMargin;

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: mindMap ? '关闭思维导图设置' : '关闭大纲编辑器设置',
      pageBuilder: (_, _, _) => Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: SettingsCard(
              width: cardWidth,
              maxHeight: maxHeight,
              child: OutlineEditorSettingsCard(mindMap: mindMap),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (mindMap) return _buildMindMapCard(context);

    return ListenableBuilder(
      // 监听设置变化，使各设置项始终回显当前设置
      listenable: SettingsService.instance,
      builder: (context, _) {
        final settings = SettingsService.instance;
        // 页面视图模式在分段选择器中的当前索引
        final selectedIndex = _pageViewModes
            .indexOf(settings.outlinePageViewMode)
            .clamp(0, _pageViewModes.length - 1);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsCard.groupLabel(
              context,
              '布局',
              onReset: () => settings.resetOutlineLayoutSettings(),
            ),
            const SizedBox(height: SettingsCard.labelSpacing),
            SettingsCard.sliderRow(
              context,
              icon: Icons.vertical_align_top_outlined,
              label: '顶边距',
              value: settings.outlineTopMargin,
              unit: '%',
              min: 0,
              max: 50,
              divisions: 100,
              onChanged: (value) => settings.updateOutlineTopMargin(value, debounce: true),
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            SettingsCard.sliderRow(
              context,
              icon: Icons.swap_horiz,
              label: '左右边距',
              value: settings.outlineHorizontalMargin,
              unit: '%',
              min: 0,
              max: 40,
              divisions: 80,
              onChanged: (value) => settings.updateOutlineHorizontalMargin(value, debounce: true),
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            SettingsCard.sliderRow(
              context,
              icon: Icons.vertical_align_bottom_outlined,
              label: '底边距',
              value: settings.outlineBottomMargin,
              unit: '%',
              min: 0,
              max: 100,
              divisions: 100,
              onChanged: (value) => settings.updateOutlineBottomMargin(value, debounce: true),
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            SettingsCard.sliderRow(
              context,
              icon: Icons.format_line_spacing_rounded,
              label: '节点间距',
              value: settings.outlineNodeSpacing,
              unit: 'px',
              min: 0,
              max: 20,
              divisions: 20,
              onChanged: (value) => settings.updateOutlineNodeSpacing(value, debounce: true),
            ),
            // 页面视图仅桌面端可用，移动端固定为默认表现
            if (!PlatformCapabilities.isMobile) ...[
              SettingsCard.divider(context),
              SettingsCard.groupLabel(context, '页面视图'),
              const SizedBox(height: SettingsCard.labelSpacing),
              SegmentedControl(
                labels: const ['自适应', '默认', '纸张'],
                selectedIndex: selectedIndex,
                onChanged: (index) =>
                    SettingsService.instance.updateOutlinePageViewMode(_pageViewModes[index]),
              ),
            ],
            SettingsCard.divider(context),
            SettingsCard.groupLabel(context, '显示'),
            const SizedBox(height: SettingsCard.labelSpacing),
            _buildSwitchRow(
              context,
              icon: Icons.title_rounded,
              label: '显示标题',
              value: settings.outlineShowTitle,
              onChanged: (value) => settings.updateOutlineShowTitle(value),
            ),
            // 底部快捷键提示仅桌面端可用，移动端没有物理键盘
            if (!PlatformCapabilities.isMobile) ...[
              const SizedBox(height: SettingsCard.rowSpacing),
              _buildSwitchRow(
                context,
                icon: Icons.keyboard_outlined,
                label: '底部快捷键提示',
                value: settings.outlineBottomHintEnabled,
                onChanged: (value) => settings.updateOutlineBottomHintEnabled(value),
              ),
            ],
          ],
        );
      },
    );
  }

  /// 思维导图设置卡片内容：主题外观与显示设置
  Widget _buildMindMapCard(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return ListenableBuilder(
      listenable: SettingsService.instance,
      builder: (context, _) {
        final settings = SettingsService.instance;
        final List<DropdownItem> paletteItems = [
          for (final option in MindMapBranchPalette.options)
            DropdownItem(displayText: option.label, value: option.id),
        ];
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsCard.groupLabel(
              context,
              '主题外观',
              onReset: () => settings.resetMindMapAppearanceSettings(),
            ),
            const SizedBox(height: SettingsCard.labelSpacing),
            SettingsCard.sliderRow(
              context,
              icon: Icons.straighten_rounded,
              label: '宽度',
              value: settings.mindMapTopicWidth.clamp(260.0, 800.0).toDouble(),
              unit: 'px',
              min: 260,
              max: 800,
              divisions: 54,
              decimals: 0,
              onChanged: (value) => settings.updateMindMapTopicWidth(value, debounce: true),
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            SettingsCard.sliderRow(
              context,
              icon: Icons.rounded_corner_rounded,
              label: '圆角',
              value: settings.mindMapCardRadius.clamp(0.0, 24.0).toDouble(),
              unit: 'px',
              min: 0,
              max: 24,
              divisions: 24,
              decimals: 0,
              onChanged: (value) => settings.updateMindMapCardRadius(value, debounce: true),
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            _buildDropdownRow(
              context,
              icon: Icons.palette_outlined,
              label: '配色方案',
              value: settings.mindMapColorScheme,
              items: paletteItems,
              onChanged: (value) => settings.updateMindMapColorScheme(value),
            ),
            const SizedBox(height: 18),
            _buildColorRow(
              context,
              icon: Icons.color_lens_outlined,
              label: '根主题颜色',
              colorHex: settings.mindMapRootColorHex,
              defaultColor: colorScheme.inverseSurface,
              onChanged: (hex) => settings.updateMindMapRootColor(hex),
            ),
            if (!PlatformCapabilities.isMobile) ...[
              SettingsCard.divider(context),
              SettingsCard.groupLabel(context, '显示'),
              const SizedBox(height: SettingsCard.labelSpacing),
              _buildSwitchRow(
                context,
                icon: Icons.keyboard_outlined,
                label: '底部快捷键提示',
                value: settings.mindMapBottomHintEnabled,
                onChanged: (value) => settings.updateMindMapBottomHintEnabled(value),
              ),
            ],
          ],
        );
      },
    );
  }

  /// 构建颜色设置项：色块可打开取色器
  Widget _buildColorRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String? colorHex,
    required Color defaultColor,
    required ValueChanged<String> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;
    final Color color =
        colorHex == null ? defaultColor : (ColorUtils.tryParseHex(colorHex) ?? defaultColor);

    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        GestureDetector(
          onTap: () => ColorPickerDialog.show(
            context: context,
            title: '选择$label',
            initialColorHex: ColorUtils.toHex(color),
            onColorSelected: onChanged,
          ),
          child: Container(
            width: 22,
            height: 22,
            decoration: BoxDecoration(
              color: color,
              shape: BoxShape.circle,
              border: Border.all(color: colorScheme.outline.withValues(alpha: 0.4)),
            ),
          ),
        ),
      ],
    );
  }

  /// 构建下拉框设置项：图标与名称在上，下拉框占满下一行
  Widget _buildDropdownRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required List<DropdownItem> items,
    required ValueChanged<String> onChanged,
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
          ],
        ),
        const SizedBox(height: 6),
        CustomDropdown(
          width: double.infinity,
          value: value,
          items: items,
          onChanged: onChanged,
        ),
      ],
    );
  }

  /// 构建开关设置项
  ///
  /// 图标与设置名称居左，开关居右
  Widget _buildSwitchRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      children: [
        Icon(icon, size: 18, color: colorScheme.onSurfaceVariant),
        const SizedBox(width: 6),
        Expanded(
          child: Text(
            label,
            style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
          ),
        ),
        QwSwitch(value: value, onChanged: onChanged),
      ],
    );
  }
}
