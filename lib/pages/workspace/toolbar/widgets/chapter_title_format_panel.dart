import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/right_sidebar_widgets.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/segmented_control.dart';
import 'package:quick_write/shared/widgets/settings_card.dart';

/// 章节标题格式设置面板
///
/// 作为顶部工具栏"更多格式"下拉菜单的内容，使用通用弹出设置卡片外壳，
/// 提供标题字号、对齐方式、颜色，并在分组右侧提供恢复默认设置入口
class ChapterTitleFormatPanel extends StatelessWidget {
  /// 面板宽度，确保滑块和文字有足够空间
  static const double _panelWidth = 220;

  /// 卡片与屏幕边缘的最小留白
  static const double _screenMargin = 16;

  /// 卡片与锚点按钮之间的间距
  static const double _anchorGap = 6;

  /// 关闭外层卡片的回调
  /// 卡片最大高度，超出时内容内部纵向滚动
  final double? maxHeight;

  const ChapterTitleFormatPanel({
    super.key,
    this.maxHeight,
  });

  /// 在锚点按钮下方弹出格式卡片
  ///
  /// 卡片以透明遮罩的弹窗承载：点击卡片之外的区域仅关闭卡片，
  /// 并拦截该次点击，避免误触下方的编辑器。
  static Future<void> show({
    required BuildContext context,
    required Rect anchorRect,
  }) {
    final screenSize = MediaQuery.sizeOf(context);
    // 卡片右边缘贴齐按钮，并限制在屏幕范围内
    final double left = (anchorRect.right - _panelWidth)
        .clamp(0.0, math.max(0.0, screenSize.width - _panelWidth - _screenMargin));
    final double top = anchorRect.bottom + _anchorGap;
    final double maxHeight = math.max(0.0, screenSize.height - top - _screenMargin);

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: '关闭更多格式',
      pageBuilder: (_, _, _) => Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: ChapterTitleFormatPanel(maxHeight: maxHeight),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SettingsCard(
      width: _panelWidth,
      maxHeight: maxHeight,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      child: ListenableBuilder(
        // 监听设置变化，使各设置项始终回显当前设置
        listenable: SettingsService.instance,
        builder: (context, _) {
          final settings = SettingsService.instance;
          // 向左对齐位于分段选择器的第二个选项
          final bool isLeftAligned = settings.isChapterTitleLeftAligned;

          return Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SettingsCard.groupLabel(
                context,
                '标题',
                onReset: () => settings.resetChapterTitleFormatSettings(),
              ),
              const SizedBox(height: SettingsCard.labelSpacing),
              SettingsCard.sliderRow(
                context,
                icon: Icons.format_size_rounded,
                label: '字号',
                value: settings.chapterTitleFontSize,
                unit: 'px',
                min: 12,
                max: 48,
                divisions: 36,
                onChanged: (value) => settings.updateChapterTitleFontSize(value, debounce: true),
              ),
              const SizedBox(height: SettingsCard.rowSpacing),
              Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.format_align_left_rounded, size: 18, color: colorScheme.onSurfaceVariant),
                      const SizedBox(width: 6),
                      Text(
                        '对齐',
                        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  SegmentedControl(
                    labels: const ['居中', '向左'],
                    selectedIndex: isLeftAligned ? 1 : 0,
                    height: 30,
                    onChanged: (index) => settings.updateChapterTitleAlignment(index == 1),
                  ),
                ],
              ),
              const SizedBox(height: SettingsCard.rowSpacing),
              ColorSettingRow(
                icon: Icons.color_lens_outlined,
                label: '颜色',
                color: ColorUtils.getChapterTitleColorForTheme(context),
                padding: const EdgeInsets.symmetric(vertical: 8),
                onTap: () => _showColorPicker(context),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 打开颜色选择器对话框
  void _showColorPicker(BuildContext context) {
    ColorPickerDialog.show(
      context: context,
      title: '选择章节标题颜色',
      initialColorHex: ColorUtils.getChapterTitleColorHexForTheme(context),
      onColorSelected: (colorHex) => ColorUtils.updateChapterTitleColorForTheme(context, colorHex),
    );
  }
}
