import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_mind_map_theme.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/right_sidebar_widgets.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'package:quick_write/shared/widgets/qw_dropdown.dart';
import 'package:quick_write/shared/widgets/settings_card.dart';
import 'outline_mind_map_layout.dart';

/// 文件级导图主题设置卡片
///
/// 由中心主题点击进入。桌面端以带箭头的气泡卡片锚定在主题上下方，
/// 移动端改用通用弹窗外壳，避免窄屏上的气泡卡片溢出屏幕。
class OutlineMindMapThemeCard extends StatefulWidget {
  final OutlineMindMapTheme theme;
  final ValueChanged<OutlineMindMapTheme> onChanged;

  const OutlineMindMapThemeCard({
    super.key,
    required this.theme,
    required this.onChanged,
  });

  /// 桌面端卡片宽度与箭头尺寸
  static const double width = SettingsCard.maxWidth;
  static const double arrowWidth = 16;
  static const double arrowHeight = 9;
  static const double gap = 10;
  static const double estimatedHeight = 330;

  /// 在中心主题上方或下方弹出设置卡片
  ///
  /// [anchorRect] 为中心主题卡片在屏幕坐标系中的矩形。
  /// 主题位于窗口上半区时卡片挂在下方，位于下半区时挂在上方。
  static Future<void> show({
    required BuildContext context,
    required Rect anchorRect,
    required OutlineMindMapTheme theme,
    required ValueChanged<OutlineMindMapTheme> onChanged,
  }) {
    if (PlatformCapabilities.isMobile) {
      return showDialogBase<void>(
        context: context,
        title: '主题设置',
        width: 360,
        height: 460,
        adaptiveHeight: true,
        content: OutlineMindMapThemeCard(theme: theme, onChanged: onChanged),
      );
    }

    final Size screen = MediaQuery.sizeOf(context);
    const double margin = SettingsCard.screenMargin;
    final double left = (anchorRect.center.dx - width / 2).clamp(
      margin,
      math.max(margin, screen.width - width - margin),
    );
    final bool above = anchorRect.center.dy >= screen.height / 2;
    final double rawTop = above
        ? anchorRect.top - gap - estimatedHeight
        : anchorRect.bottom + gap;
    final double top = rawTop.clamp(
      margin,
      math.max(margin, screen.height - estimatedHeight - margin),
    );
    final double maxHeight = math.max(
      200.0,
      above ? anchorRect.top - gap - top : screen.height - margin - top,
    );
    final double arrowDx = (anchorRect.center.dx - left - arrowWidth / 2).clamp(
      arrowWidth,
      width - arrowWidth * 2,
    );

    return showGeneralDialog<void>(
      context: context,
      barrierDismissible: true,
      barrierColor: Colors.transparent,
      barrierLabel: '关闭主题设置',
      pageBuilder: (_, _, _) => Stack(
        children: [
          Positioned(
            left: left,
            top: top,
            child: _ArrowCard(
              arrowDx: arrowDx,
              arrowAtTop: !above,
              maxHeight: maxHeight,
              child: OutlineMindMapThemeCard(theme: theme, onChanged: onChanged),
            ),
          ),
        ],
      ),
    );
  }

  @override
  State<OutlineMindMapThemeCard> createState() => _OutlineMindMapThemeCardState();
}

class _OutlineMindMapThemeCardState extends State<OutlineMindMapThemeCard> {
  late OutlineMindMapTheme _theme = widget.theme;

  void _update(OutlineMindMapTheme theme) {
    if (theme == _theme) return;
    setState(() => _theme = theme);
    widget.onChanged(theme);
  }

  /// 切换结构会改变画布布局与中心主题位置，桌面端气泡卡片随即关闭避免错位
  void _changeStructure(MindMapStructure structure) {
    _update(_theme.copyWith(structure: structure));
    if (!PlatformCapabilities.isMobile && mounted) {
      Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color rootColor = _theme.rootColorHex == null
        ? colorScheme.inverseSurface
        : (ColorUtils.tryParseHex(_theme.rootColorHex!) ?? colorScheme.inverseSurface);

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SettingsCard.groupLabel(
          context,
          '导图主题',
          onReset: () => _update(OutlineMindMapTheme.defaults),
        ),
        const SizedBox(height: SettingsCard.labelSpacing),
        _buildDropdown(
          context,
          icon: Icons.account_tree_outlined,
          label: '结构',
          value: _theme.structure.name,
          items: const [
            DropdownItem(displayText: '思维导图', value: 'mindMap'),
            DropdownItem(displayText: '逻辑图', value: 'logic'),
          ],
          onChanged: (value) => _changeStructure(
            MindMapStructure.values.firstWhere(
              (item) => item.name == value,
              orElse: () => MindMapStructure.mindMap,
            ),
          ),
        ),
        const SizedBox(height: SettingsCard.rowSpacing),
        _buildDropdown(
          context,
          icon: Icons.balance,
          label: '平衡模式',
          value: _theme.structure == MindMapStructure.logic
              ? MindMapBalance.unbalanced.name
              : _theme.balance.name,
          items: const [
            DropdownItem(displayText: '不平衡', value: 'unbalanced'),
            DropdownItem(displayText: '顺时针', value: 'clockwise'),
            DropdownItem(displayText: '从上到下', value: 'topDown'),
          ],
          // 逻辑图固定为单侧展开，整项置灰但仍保留用户上次的选择
          enabled: _theme.structure != MindMapStructure.logic,
          onChanged: (value) => _update(
            _theme.copyWith(
              balance: MindMapBalance.values.firstWhere(
                (item) => item.name == value,
                orElse: () => MindMapBalance.clockwise,
              ),
            ),
          ),
        ),
        SettingsCard.divider(context),
        _buildDropdown(
          context,
          icon: Icons.palette_outlined,
          label: '配色方案',
          value: _theme.colorScheme,
          items: [
            for (final option in MindMapBranchPalette.options)
              DropdownItem(displayText: option.label, value: option.id),
          ],
          onChanged: (value) => _update(_theme.copyWith(colorScheme: value)),
        ),
        const SizedBox(height: 18),
        ColorSettingRow(
          icon: Icons.color_lens_outlined,
          label: '根主题颜色',
          color: rootColor,
          onTap: () => ColorPickerDialog.show(
            context: context,
            title: '选择根主题颜色',
            initialColorHex: ColorUtils.toHex(rootColor),
            onColorSelected: (hex) => _update(_theme.copyWith(rootColorHex: hex)),
          ),
        ),
      ],
    );
  }

  /// 下拉设置项：图标与名称在上，下拉框占满下一行
  Widget _buildDropdown(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required List<DropdownItem> items,
    required ValueChanged<String> onChanged,
    bool enabled = true,
  }) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Widget row = Column(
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
          onChanged: enabled ? onChanged : (_) {},
        ),
      ],
    );
    // 禁用时连标题一起置灰，并拦截点击
    return enabled
        ? row
        : Opacity(opacity: 0.45, child: AbsorbPointer(child: row));
  }
}

/// 箭头与卡片合并为同一条轮廓，填充和描边一次完成，避免出现拼接感
class _ArrowCard extends StatelessWidget {
  final double arrowDx;
  final bool arrowAtTop;
  final double maxHeight;
  final Widget child;

  const _ArrowCard({
    required this.arrowDx,
    required this.arrowAtTop,
    required this.maxHeight,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return Stack(
      children: [
        Positioned.fill(
          child: CustomPaint(
            painter: _ArrowShapePainter(
              color: colorScheme.surface,
              borderColor: colorScheme.outlineVariant,
              arrowAtTop: arrowAtTop,
              arrowCenter: arrowDx + OutlineMindMapThemeCard.arrowWidth / 2,
            ),
          ),
        ),
        Padding(
          padding: EdgeInsets.only(
            top: arrowAtTop ? OutlineMindMapThemeCard.arrowHeight : 0,
            bottom: arrowAtTop ? 0 : OutlineMindMapThemeCard.arrowHeight,
          ),
          child: SizedBox(
            width: OutlineMindMapThemeCard.width,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxHeight),
              child: SingleChildScrollView(
                child: Padding(
                  padding: const EdgeInsets.all(SettingsCard.padding),
                  child: child,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 圆角矩形 + 三角形的一体化轮廓，阴影与描边共用同一路径
class _ArrowShapePainter extends CustomPainter {
  final Color color;
  final Color borderColor;
  final bool arrowAtTop;
  final double arrowCenter;

  const _ArrowShapePainter({
    required this.color,
    required this.borderColor,
    required this.arrowAtTop,
    required this.arrowCenter,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final double tip = OutlineMindMapThemeCard.arrowHeight;
    final double half = OutlineMindMapThemeCard.arrowWidth / 2;
    final double bodyTop = arrowAtTop ? tip : 0;
    final double bodyBottom = arrowAtTop ? size.height : size.height - tip;
    final double radius = SettingsCard.radius;

    final Path path = Path();
    path.moveTo(radius, bodyTop);
    if (arrowAtTop) {
      path
        ..lineTo(arrowCenter - half, bodyTop)
        ..lineTo(arrowCenter, bodyTop - tip)
        ..lineTo(arrowCenter + half, bodyTop);
    }
    path
      ..lineTo(size.width - radius, bodyTop)
      ..quadraticBezierTo(size.width, bodyTop, size.width, bodyTop + radius)
      ..lineTo(size.width, bodyBottom - radius)
      ..quadraticBezierTo(size.width, bodyBottom, size.width - radius, bodyBottom);
    if (!arrowAtTop) {
      path
        ..lineTo(arrowCenter + half, bodyBottom)
        ..lineTo(arrowCenter, bodyBottom + tip)
        ..lineTo(arrowCenter - half, bodyBottom);
    }
    path
      ..lineTo(radius, bodyBottom)
      ..quadraticBezierTo(0, bodyBottom, 0, bodyBottom - radius)
      ..lineTo(0, bodyTop + radius)
      ..quadraticBezierTo(0, bodyTop, radius, bodyTop)
      ..close();

    canvas
      ..save()
      ..translate(0, 2)
      ..drawPath(
        path,
        Paint()
          ..color = Colors.black.withValues(alpha: 0.16)
          ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8),
      )
      ..restore();
    canvas.drawPath(path, Paint()..color = color);
    canvas.drawPath(
      path,
      Paint()
        ..color = borderColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1,
    );
  }

  @override
  bool shouldRepaint(covariant _ArrowShapePainter oldDelegate) =>
      oldDelegate.color != color ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.arrowAtTop != arrowAtTop ||
      oldDelegate.arrowCenter != arrowCenter;
}
