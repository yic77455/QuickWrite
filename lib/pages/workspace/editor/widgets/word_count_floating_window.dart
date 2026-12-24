import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/word_count_floating_mode.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';

/// 字数浮窗
///
/// 移动端叠加在编辑区上的一层半透明浮窗，实时显示当前标签页字数；
/// 开启码字速度后额外显示一行码字速度，显示位置由设置决定。
/// 桌面端仅在全屏模式且开启对应设置时显示，固定于右下角。
/// 浮窗不参与点击，不影响正文操作。
class WordCountFloatingWindow extends StatefulWidget {
  const WordCountFloatingWindow({super.key});

  @override
  State<WordCountFloatingWindow> createState() => _WordCountFloatingWindowState();
}

class _WordCountFloatingWindowState extends State<WordCountFloatingWindow> {
  /// 浮窗与编辑区边缘的间距
  static const double _edgeMargin = 12;

  /// 浮窗背景不透明度（半透明效果）
  static const double _backgroundOpacity = 0.72;

  @override
  void initState() {
    super.initState();
    // 设置变化（开关、显示位置、码字速度）需要重新构建以应用
    SettingsService.instance.addListener(_onSettingsChanged);
  }

  @override
  void dispose() {
    SettingsService.instance.removeListener(_onSettingsChanged);
    super.dispose();
  }

  /// 处理设置变化
  void _onSettingsChanged() {
    if (mounted) {
      setState(() {
        // 重新构建以应用新的设置
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    // 桌面端全屏模式下的字数浮窗：固定右下角，不显示码字速度
    if (PlatformCapabilities.isDesktop) {
      final bool isFullscreen = context.select<WorkspaceProvider, bool>(
        (provider) => provider.isEditorFullscreen,
      );
      if (!isFullscreen) return const SizedBox.shrink();
      if (!SettingsService.instance.fullscreenWordCountEnabled) {
        return const SizedBox.shrink();
      }
      return _buildFloatingWindow(
        context,
        context.watch<WorkspaceProvider>(),
        position: 'bottomRight',
        speedEnabled: false,
        mode: WordCountFloatingMode.defaultMode,
      );
    }

    if (!PlatformCapabilities.isMobile) return const SizedBox.shrink();
    // 未开启时不显示
    if (!SettingsService.instance.wordCountFloatingEnabled) return const SizedBox.shrink();

    return _buildFloatingWindow(
      context,
      context.watch<WorkspaceProvider>(),
      position: SettingsService.instance.wordCountFloatingPosition,
      speedEnabled: SettingsService.instance.wordCountFloatingSpeedEnabled,
      mode: SettingsService.instance.wordCountFloatingMode,
    );
  }

  /// 按显示位置与显示样式构建浮窗
  Widget _buildFloatingWindow(
    BuildContext context,
    WorkspaceProvider provider, {
    required String position,
    required bool speedEnabled,
    required WordCountFloatingMode mode,
  }) {
    final tab = provider.currentTab;
    // 没有打开的标签页时不显示
    if (tab == null) return const SizedBox.shrink();

    // 码字速度开启时需同时监听会话追踪器，随其每秒刷新
    final tracker = provider.sessionTracker;
    final Listenable listenable = speedEnabled && tracker != null
        ? Listenable.merge([provider.wordCountNotifier, tracker])
        : provider.wordCountNotifier;

    final bool alignTop = position == 'topLeft' || position == 'topRight';
    final bool alignLeft = position == 'topLeft' || position == 'bottomLeft';

    return Positioned(
      top: alignTop ? _edgeMargin : null,
      bottom: alignTop ? null : _edgeMargin,
      left: alignLeft ? _edgeMargin : null,
      right: alignLeft ? null : _edgeMargin,
      child: IgnorePointer(
        child: ListenableBuilder(
          listenable: listenable,
          builder: (context, _) => _buildWindow(
            context,
            tab.wordCount,
            speedEnabled ? (tracker?.writingSpeed ?? 0) : null,
            mode,
          ),
        ),
      ),
    );
  }

  /// 构建浮窗内容
  ///
  /// [writingSpeed] 非空时额外渲染一行码字速度
  /// [mode] 决定每一行展示图标、标签与数值的组合
  Widget _buildWindow(BuildContext context, int wordCount, int? writingSpeed, WordCountFloatingMode mode) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        // 半透明底色，保留正文可见
        color: colorScheme.surface.withValues(alpha: _backgroundOpacity),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.6)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          // 本章字数
          _buildRow(
            context,
            icon: Icons.text_fields_rounded,
            label: '字数',
            value: '$wordCount 字',
            mode: mode,
          ),
          if (writingSpeed != null) ...[
            const SizedBox(height: 4),
            // 码字速度
            _buildRow(
              context,
              icon: Icons.speed_rounded,
              label: '速度',
              value: '$writingSpeed 字/分',
              mode: mode,
            ),
          ],
        ],
      ),
    );
  }

  /// 构建单行统计
  ///
  /// 按 [mode] 决定是否渲染图标与标签，数值始终显示
  Widget _buildRow(
    BuildContext context, {
    required IconData icon,
    required String label,
    required String value,
    required WordCountFloatingMode mode,
  }) {
    final colorScheme = Theme.of(context).colorScheme;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (mode.showIcon) ...[
          Icon(icon, size: 14, color: colorScheme.primary),
          const SizedBox(width: 6),
        ],
        if (mode.showLabel) ...[
          Text(label, style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant)),
          const SizedBox(width: 8),
        ],
        Text(
          value,
          style: context.bodyMedium?.copyWith(color: colorScheme.onSurface, fontWeight: FontWeight.w600),
        ),
      ],
    );
  }
}
