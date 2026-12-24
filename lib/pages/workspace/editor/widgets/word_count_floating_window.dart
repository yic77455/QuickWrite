import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/word_count_floating_mode.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/cache_services/misc_cache_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import '../utils/drag_cursor.dart';

/// 字数浮窗（双端）
///
/// 仅在章节正文编辑器中显示：移动端叠加在编辑区上，支持位置、样式与码字速度；
/// 桌面端仅全屏且开启设置时显示，支持拖动并记忆位置。
/// 浮窗不参与正文操作，移动端不拦截点击。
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

  /// 桌面端全屏字数浮窗的左上角位置（null 表示默认贴右下角）
  Offset? _desktopPosition;

  /// 桌面端全屏字数浮窗的可视区域尺寸
  Size? _desktopBounds;

  /// 拖拽时的浮窗尺寸
  Size _dragWindowSize = Size.zero;

  /// 浮窗是否正在拖动
  bool _isDraggingWindow = false;

  /// 位置校正是否已排队
  bool _clampScheduled = false;

  /// 浮窗尺寸测量键
  final GlobalKey _floatingKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    // 恢复上次保存的全屏字数浮窗位置
    _desktopPosition = MiscCacheService.instance.getFullscreenWordCountPosition();
    if (PlatformCapabilities.isDesktop) unawaited(DragCursor.load());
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
    final provider = context.watch<WorkspaceProvider>();
    final tab = provider.currentTab;
    // 仅章节正文编辑器显示
    if (tab == null || tab.type != EditorTabType.chapter || tab.loadErrorMessage != null) {
      return const SizedBox.shrink();
    }

    // 桌面端全屏模式下的字数浮窗：可拖动，默认右下角，不显示码字速度
    if (PlatformCapabilities.isDesktop) {
      if (!provider.isEditorFullscreen) return const SizedBox.shrink();
      if (!SettingsService.instance.fullscreenWordCountEnabled) {
        return const SizedBox.shrink();
      }
      return _buildDesktopFloatingWindow(context, provider);
    }

    if (!PlatformCapabilities.isMobile) return const SizedBox.shrink();
    // 未开启时不显示
    if (!SettingsService.instance.wordCountFloatingEnabled) return const SizedBox.shrink();

    return _buildFloatingWindow(
      context,
      provider,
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

  /// 构建桌面端全屏模式的可拖动字数浮窗
  Widget _buildDesktopFloatingWindow(
    BuildContext context,
    WorkspaceProvider provider,
  ) {
    final tab = provider.currentTab;
    if (tab == null) return const SizedBox.shrink();
    final Listenable listenable = provider.wordCountNotifier;

    return Positioned.fill(
      child: LayoutBuilder(
        builder: (context, constraints) {
          _desktopBounds = Size(constraints.maxWidth, constraints.maxHeight);
          if (_desktopPosition != null) _scheduleClampToBounds();
          final Offset? position = _desktopPosition;
          final Widget window = ListenableBuilder(
            listenable: listenable,
            builder: (context, _) => _buildWindow(
              context,
              tab.wordCount,
              null,
              WordCountFloatingMode.defaultMode,
            ),
          );
          return Stack(
            children: [
              if (position == null)
                Positioned(
                  right: _edgeMargin,
                  bottom: _edgeMargin,
                  child: _buildDraggableWindow(window),
                )
              else
                Positioned(
                  left: position.dx,
                  top: position.dy,
                  child: _buildDraggableWindow(window),
                ),
            ],
          );
        },
      ),
    );
  }

  /// 构建可拖动的浮窗包装
  Widget _buildDraggableWindow(Widget child) {
    return GestureDetector(
      key: _floatingKey,
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) => _handleDragStart(),
      onPanUpdate: _handleDragUpdate,
      onPanEnd: (_) => _persistDesktopPosition(),
      onPanCancel: _persistDesktopPosition,
      child: ValueListenableBuilder<MouseCursor>(
        valueListenable: DragCursor.grabNotifier,
        builder: (context, grabCursor, child) =>
            ValueListenableBuilder<MouseCursor>(
          valueListenable: DragCursor.notifier,
          builder: (context, grabbingCursor, child) => MouseRegion(
            cursor: _isDraggingWindow ? grabbingCursor : grabCursor,
            child: child,
          ),
          child: child,
        ),
        child: child,
      ),
    );
  }

  /// 记录拖拽起点
  void _handleDragStart() {
    final Size? bounds = _desktopBounds;
    final RenderBox? box =
        _floatingKey.currentContext?.findRenderObject() as RenderBox?;
    if (bounds == null || box == null || !box.hasSize) return;
    _dragWindowSize = box.size;
    final Offset position = _desktopPosition ??
        Offset(
          bounds.width - box.size.width - _edgeMargin,
          bounds.height - box.size.height - _edgeMargin,
        );
    setState(() {
      _desktopPosition = _clampPosition(position, box.size, bounds);
      _isDraggingWindow = true;
    });
  }

  /// 按拖拽增量更新浮窗位置
  void _handleDragUpdate(DragUpdateDetails details) {
    final Offset? position = _desktopPosition;
    final Size? bounds = _desktopBounds;
    if (position == null || bounds == null) return;
    setState(() {
      _desktopPosition = _clampPosition(
        position + details.delta,
        _dragWindowSize,
        bounds,
      );
    });
  }

  /// 将浮窗位置限制在可视区域内
  Offset _clampPosition(Offset position, Size windowSize, Size bounds) {
    final double maxLeft = math.max(0, bounds.width - windowSize.width);
    final double maxTop = math.max(0, bounds.height - windowSize.height);
    return Offset(
      position.dx.clamp(0, maxLeft).toDouble(),
      position.dy.clamp(0, maxTop).toDouble(),
    );
  }

  /// 尺寸变化后校正已记录的位置
  void _scheduleClampToBounds() {
    if (_clampScheduled) return;
    _clampScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _clampScheduled = false;
      if (!mounted) return;
      final Offset? position = _desktopPosition;
      final Size? bounds = _desktopBounds;
      final RenderBox? box =
          _floatingKey.currentContext?.findRenderObject() as RenderBox?;
      if (position == null || bounds == null || box == null || !box.hasSize) {
        return;
      }
      final Offset clamped = _clampPosition(position, box.size, bounds);
      if (clamped != position) {
        setState(() => _desktopPosition = clamped);
      }
    });
  }

  /// 保存浮窗位置到缓存
  void _persistDesktopPosition() {
    if (!mounted) return;
    setState(() => _isDraggingWindow = false);
    final Offset? position = _desktopPosition;
    if (position == null) return;
    MiscCacheService.instance.saveFullscreenWordCountPosition(position);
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
