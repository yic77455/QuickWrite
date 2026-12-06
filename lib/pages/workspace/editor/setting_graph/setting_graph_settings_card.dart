import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/models/app_settings.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/qw_switch.dart';
import 'package:quick_write/shared/widgets/segmented_control.dart';
import 'package:quick_write/shared/widgets/settings_card.dart';

/// 设定图谱编辑器设置卡片
///
/// 由顶部工具栏的齿轮入口在下方弹出，提供画布、连接线与提示的显示设置。
class SettingGraphSettingsCard extends StatelessWidget {
  /// 卡片与齿轮按钮之间的垂直间距
  static const double anchorGap = 8;

  /// 卡片与编辑器左边缘之间的间距
  static const double editorGap = 12;

  /// 连接线样式选项顺序，与分段选择器一一对应
  static const List<String> _connectionStyles = [
    AppSettings.settingGraphConnectionCurved,
    AppSettings.settingGraphConnectionOrthogonal,
  ];

  const SettingGraphSettingsCard({super.key});

  /// 在锚点按钮下方弹出设置卡片
  static Future<void> show({
    required BuildContext context,
    required Rect anchorRect,
    required double editorLeft,
  }) {
    final Size screenSize = MediaQuery.sizeOf(context);
    final double cardWidth = SettingsCard.widthForScreen(context);

    // 卡片左边缘与编辑器左边缘保持固定间距，并限制在屏幕范围内
    final double left = (editorLeft + editorGap).clamp(
      0.0,
      math.max(0.0, screenSize.width - cardWidth),
    );
    final double top = anchorRect.bottom + anchorGap;
    final double maxHeight =
        screenSize.height - top - SettingsCard.screenMargin;

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: '关闭设定图谱设置',
      pageBuilder: (_, _, _) => Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: SettingsCard(
              width: cardWidth,
              maxHeight: maxHeight,
              child: const SettingGraphSettingsCard(),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      // 监听设置变化，使各设置项始终回显当前设置
      listenable: SettingsService.instance,
      builder: (context, _) {
        final settings = SettingsService.instance;
        final int styleIndex = _connectionStyles
            .indexOf(settings.settingGraphConnectionStyle)
            .clamp(0, _connectionStyles.length - 1);

        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SettingsCard.groupLabel(context, '画布'),
            const SizedBox(height: SettingsCard.labelSpacing),
            _buildSwitchRow(
              context,
              icon: Icons.map_outlined,
              label: '图谱导航',
              value: settings.settingGraphMinimapEnabled,
              onChanged: settings.updateSettingGraphMinimapEnabled,
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            _buildSwitchRow(
              context,
              icon: Icons.grid_4x4_rounded,
              label: '显示网格',
              value: settings.settingGraphShowGrid,
              onChanged: settings.updateSettingGraphShowGrid,
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            _buildSwitchRow(
              context,
              icon: Icons.align_vertical_center_rounded,
              label: '吸附到网格',
              value: settings.settingGraphSnapToGrid,
              onChanged: settings.updateSettingGraphSnapToGrid,
            ),
            if (PlatformCapabilities.isMobile) ...[
              SettingsCard.divider(context),
              SettingsCard.groupLabel(context, '编辑'),
              const SizedBox(height: SettingsCard.labelSpacing),
              _buildSwitchRow(
                context,
                icon: MaterialIcons.edit_square,
                label: '在弹窗中编辑',
                value: settings.settingGraphEditInDialog,
                onChanged: settings.updateSettingGraphEditInDialog,
              ),
            ],
            SettingsCard.divider(context),
            SettingsCard.groupLabel(context, '连接线'),
            const SizedBox(height: SettingsCard.labelSpacing),
            SegmentedControl(
              labels: const ['曲线', '折线'],
              selectedIndex: styleIndex,
              onChanged: (index) => settings.updateSettingGraphConnectionStyle(
                _connectionStyles[index],
              ),
            ),
            const SizedBox(height: SettingsCard.rowSpacing),
            _buildSwitchRow(
              context,
              icon: Icons.double_arrow_rounded,
              label: '显示箭头',
              value: settings.settingGraphShowArrows,
              onChanged: settings.updateSettingGraphShowArrows,
            ),
            // 移动端不显示底部提示，对应设置项一并隐藏
            if (!PlatformCapabilities.isMobile) ...[
              SettingsCard.divider(context),
              SettingsCard.groupLabel(context, '提示'),
              const SizedBox(height: SettingsCard.labelSpacing),
              _buildSwitchRow(
                context,
                icon: Icons.info_outline_rounded,
                label: '底部提示',
                value: settings.settingGraphBottomHintEnabled,
                onChanged: settings.updateSettingGraphBottomHintEnabled,
              ),
            ],
          ],
        );
      },
    );
  }

  /// 构建开关设置项：图标与名称居左，开关居右
  Widget _buildSwitchRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return SettingsCard.settingRow(
      context,
      icon: icon,
      label: label,
      control: QwSwitch(value: value, onChanged: onChanged),
    );
  }
}
