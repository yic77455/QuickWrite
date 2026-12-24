import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import '../left_sidebar/left_sidebar.dart';

/// 全屏模式下的边缘唤起层
///
/// 鼠标靠近屏幕上边缘时浮现标签栏，靠近左边缘时浮现章节目录，
/// 鼠标离开浮现区域后自动收起，用于全屏编辑时切换文档
class FullscreenEdgeReveal extends StatefulWidget {
  /// 是否启用边缘唤起
  final bool enabled;

  /// 被包裹的内容
  final Widget child;

  const FullscreenEdgeReveal({
    super.key,
    required this.enabled,
    required this.child,
  });

  @override
  State<FullscreenEdgeReveal> createState() => _FullscreenEdgeRevealState();
}

class _FullscreenEdgeRevealState extends State<FullscreenEdgeReveal> {
  /// 鼠标距屏幕边缘的触发距离
  static const double _edgeTriggerSize = 20;

  /// 桌面端标签栏高度
  static const double _tabBarHeight = 35;

  /// 目录浮层是否显示
  bool _showDirectory = false;

  /// 标签栏浮层是否显示
  bool _showTabBar = false;

  @override
  void didUpdateWidget(covariant FullscreenEdgeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 退出全屏时收起所有浮层
    if (!widget.enabled) {
      _showDirectory = false;
      _showTabBar = false;
    }
  }

  /// 根据鼠标位置切换浮层显隐
  void _handleHover(PointerHoverEvent event) {
    if (!widget.enabled) return;
    final Offset position = event.localPosition;
    final double directoryWidth = context
        .read<WorkspaceProvider>()
        .leftSidebarWidth;
    // 已显示时鼠标停留在浮层范围内也保持显示
    final bool showDirectory =
        position.dx <= _edgeTriggerSize ||
        (_showDirectory && position.dx <= directoryWidth);
    final bool showTabBar =
        position.dy <= _edgeTriggerSize ||
        (_showTabBar && position.dy <= _tabBarHeight);
    if (showDirectory == _showDirectory && showTabBar == _showTabBar) return;
    setState(() {
      _showDirectory = showDirectory;
      _showTabBar = showTabBar;
    });
  }

  /// 鼠标移出窗口时收起浮层
  void _handleExit(PointerExitEvent event) {
    if (!_showDirectory && !_showTabBar) return;
    setState(() {
      _showDirectory = false;
      _showTabBar = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final double directoryWidth = context.select<WorkspaceProvider, double>(
      (provider) => provider.leftSidebarWidth,
    );

    return MouseRegion(
      onHover: _handleHover,
      onExit: _handleExit,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (widget.enabled) ...[
            // 顶部标签栏浮层
            Positioned(
              left: 0,
              right: 0,
              top: 0,
              child: _OverlayReveal(
                visible: _showTabBar,
                slideOffset: const Offset(0, -1),
                child: IgnorePointer(
                  ignoring: !_showTabBar,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.12),
                          blurRadius: 12,
                          offset: const Offset(0, 2),
                        ),
                      ],
                    ),
                    child: const _ReactiveTabBar(),
                  ),
                ),
              ),
            ),
            // 左侧目录浮层
            Positioned(
              left: 0,
              top: 0,
              bottom: 0,
              width: directoryWidth,
              child: _OverlayReveal(
                visible: _showDirectory,
                slideOffset: const Offset(-1, 0),
                child: IgnorePointer(
                  ignoring: !_showDirectory,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 16,
                          offset: const Offset(2, 0),
                        ),
                      ],
                    ),
                    child: const SizedBox.expand(
                      child: LeftSidebar(forceExpanded: true),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }
}

/// 标签栏浮层，随工作台状态刷新
class _ReactiveTabBar extends StatelessWidget {
  const _ReactiveTabBar();

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<WorkspaceProvider>();
    return TabBarWidget(provider: provider);
  }
}

/// 浮层的滑入滑出过渡
class _OverlayReveal extends StatelessWidget {
  /// 是否显示
  final bool visible;

  /// 隐藏时相对最终位置的偏移
  final Offset slideOffset;

  /// 浮层内容
  final Widget child;

  const _OverlayReveal({
    required this.visible,
    required this.slideOffset,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (currentChild, previousChildren) => Stack(
        fit: StackFit.passthrough,
        children: [...previousChildren, ?currentChild],
      ),
      transitionBuilder: (child, animation) => SlideTransition(
        position: Tween<Offset>(
          begin: slideOffset,
          end: Offset.zero,
        ).animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: visible
          ? KeyedSubtree(key: const ValueKey('visible'), child: child)
          : const SizedBox.shrink(key: ValueKey('hidden')),
    );
  }
}
