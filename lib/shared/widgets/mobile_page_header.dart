import 'package:flutter/material.dart';
import 'package:quick_write/shared/widgets/press_scale.dart';
import 'package:quick_write/shared/widgets/qw_tooltip.dart';

/// 移动端子页面标题栏
///
/// 在标题左侧提供返回按钮，与标题同行展示，标题下方可选展示说明文字，
/// 供云同步、回收站等子页面在移动端统一返回来源页面
class MobilePageHeader extends StatelessWidget {
  /// 页面标题
  final Widget title;

  /// 标题下方的说明文字（可选）
  final Widget? subtitle;

  /// 标题行右侧的操作入口（可选）
  final List<Widget> actions;

  /// 返回按钮点击回调
  final VoidCallback onBack;

  /// 返回按钮的占位宽度（贴合图标大小，避免图标与标题之间留出多余空白）
  static const double _backButtonWidth = 28;

  /// 返回按钮与标题之间的间距
  static const double _backButtonGap = 4;

  const MobilePageHeader({
    required this.title,
    required this.onBack,
    this.subtitle,
    this.actions = const [],
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 标题行：返回按钮置于标题左侧
        Row(
          children: [
            _buildBackButton(context),
            const SizedBox(width: _backButtonGap),
            Expanded(child: title),
            if (actions.isNotEmpty) ...[
              const SizedBox(width: 4),
              ...actions,
            ],
          ],
        ),
        // 说明文字
        if (subtitle != null) ...[
          const SizedBox(height: 8),
          subtitle!,
        ],
      ],
    );
  }

  /// 构建返回按钮
  Widget _buildBackButton(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return CursorTooltipTarget(
      tooltipContent: const Text('返回'),
      child: PressScale(
        onTap: onBack,
        pressedScale: 0.82,
        hoverScale: 1,
        child: SizedBox(
          width: _backButtonWidth,
          height: 40,
          // 图标左对齐，使其与页面左侧留白对齐
          child: Align(
            alignment: Alignment.centerLeft,
            child: Icon(Icons.arrow_back, size: 24, color: colorScheme.onSurfaceVariant),
          ),
        ),
      ),
    );
  }
}
