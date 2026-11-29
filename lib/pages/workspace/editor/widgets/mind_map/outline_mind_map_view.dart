import 'package:flutter/material.dart';

/// 思维导图视图
///
/// 当前为占位实现，后续在此接入节点布局、连接线与编辑交互。
class OutlineMindMapView extends StatelessWidget {
  /// 颜色方案
  final ColorScheme colorScheme;

  /// 画布背景色（与编辑器背景保持一致）
  final Color backgroundColor;

  const OutlineMindMapView({
    super.key,
    required this.colorScheme,
    required this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      color: backgroundColor,
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.hub_outlined,
              size: 48,
              color: colorScheme.primary.withValues(alpha: 0.6),
            ),
            const SizedBox(height: 12),
            Text('思维导图视图', style: Theme.of(context).textTheme.titleMedium),
            const SizedBox(height: 6),
            Text(
              '布局与编辑交互将在下一步接入，可随时切回节点树',
              style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
