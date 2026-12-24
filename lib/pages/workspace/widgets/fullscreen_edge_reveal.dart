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

  const FullscreenEdgeReveal({super.key, required this.enabled, required this.child});

  @override
  State<FullscreenEdgeReveal> createState() => _FullscreenEdgeRevealState();
}

class _FullscreenEdgeRevealState extends State<FullscreenEdgeReveal> {
  /// 鼠标距屏幕边缘的触发距离
  static const double _edgeTriggerSize = 20;

  /// 桌面端标签栏高度
  static const double _tabBarHeight = 35;

  /// 标签栏浮层的可悬停总高度
  static const double _tabBarRevealHeight = _tabBarHeight + 1;

  /// 目录浮层是否显示
  bool _showDirectory = false;

  /// 标签栏浮层是否显示
  bool _showTabBar = false;

  /// 所在工作台的 Provider，用于同步目录让位宽度
  WorkspaceProvider? _workspaceProvider;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _workspaceProvider = context.read<WorkspaceProvider>();
  }

  @override
  void didUpdateWidget(covariant FullscreenEdgeReveal oldWidget) {
    super.didUpdateWidget(oldWidget);
    // 退出全屏时收起所有浮层
    if (!widget.enabled) {
      _showDirectory = false;
      _showTabBar = false;
      // 编辑器的让位宽度在帧末归零，避免构建期间通知子组件重建
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _syncDirectoryWidth(0);
      });
    }
  }

  /// 同步目录浮层的让位宽度
  void _syncDirectoryWidth(double width) {
    final notifier = _workspaceProvider?.fullscreenDirectoryWidth;
    if (notifier == null || notifier.value == width) return;
    notifier.value = width;
  }

  /// 根据鼠标位置切换浮层显隐
  void _handleHover(PointerHoverEvent event) {
    if (!widget.enabled) return;
    final Offset position = event.localPosition;
    final double directoryWidth = context.read<WorkspaceProvider>().leftSidebarWidth;
    // 已显示时鼠标停留在浮层范围内也保持显示
    final bool showDirectory = position.dx <= _edgeTriggerSize || (_showDirectory && position.dx <= directoryWidth);
    final bool showTabBar = position.dy <= _edgeTriggerSize || (_showTabBar && position.dy <= _tabBarRevealHeight);
    if (showDirectory == _showDirectory && showTabBar == _showTabBar) return;
    if (showDirectory != _showDirectory) {
      _syncDirectoryWidth(showDirectory ? directoryWidth : 0);
    }
    setState(() {
      _showDirectory = showDirectory;
      _showTabBar = showTabBar;
    });
  }

  /// 鼠标移出窗口时收起浮层
  void _handleExit(PointerExitEvent event) {
    if (!_showDirectory && !_showTabBar) return;
    if (_showDirectory) _syncDirectoryWidth(0);
    setState(() {
      _showDirectory = false;
      _showTabBar = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    final double directoryWidth = context.select<WorkspaceProvider, double>((provider) => provider.leftSidebarWidth);

    return MouseRegion(
      onHover: _handleHover,
      onExit: _handleExit,
      child: Stack(
        fit: StackFit.expand,
        children: [
          widget.child,
          if (widget.enabled) ...[
            // 顶部标签栏浮层，目录显示时右侧让位避免被遮挡
            AnimatedPositioned(
              duration: const Duration(milliseconds: 160),
              curve: Curves.easeOut,
              left: _showDirectory ? directoryWidth : 0,
              right: 0,
              top: 0,
              child: _OverlayReveal(
                visible: _showTabBar,
                slideOffset: const Offset(0, -1),
                child: IgnorePointer(
                  ignoring: !_showTabBar,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(2, 1, 4, 0),
                    color: Theme.of(context).colorScheme.surface,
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
                  child: Container(
                    decoration: BoxDecoration(
                      color: Theme.of(context).colorScheme.surface,
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.16),
                          blurRadius: 16,
                          offset: const Offset(2, 0),
                        ),
                      ],
                    ),
                    child: const Padding(
                      padding: EdgeInsets.only(top: 6),
                      child: SizedBox.expand(child: LeftSidebar(forceExpanded: true)),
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

/// 全屏目录浮层的让位容器
///
/// 目录浮层显示时为子组件左侧让出相同宽度；未启用或未显示时不施加内边距
class FullscreenDirectoryYield extends StatelessWidget {
  /// 是否需要让位（由编辑器模式决定）
  final bool enabled;

  /// 需要让位的子组件
  final Widget child;

  const FullscreenDirectoryYield({super.key, required this.enabled, required this.child});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<double>(
      valueListenable: context.read<WorkspaceProvider>().fullscreenDirectoryWidth,
      builder: (context, width, child) => Padding(
        padding: EdgeInsets.only(left: enabled ? width : 0),
        child: child,
      ),
      child: child,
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

  const _OverlayReveal({required this.visible, required this.slideOffset, required this.child});

  @override
  Widget build(BuildContext context) {
    return AnimatedSwitcher(
      duration: const Duration(milliseconds: 160),
      switchInCurve: Curves.easeOut,
      switchOutCurve: Curves.easeIn,
      layoutBuilder: (currentChild, previousChildren) =>
          Stack(fit: StackFit.passthrough, children: [...previousChildren, ?currentChild]),
      transitionBuilder: (child, animation) => SlideTransition(
        position: Tween<Offset>(begin: slideOffset, end: Offset.zero).animate(animation),
        child: FadeTransition(opacity: animation, child: child),
      ),
      child: visible
          ? KeyedSubtree(key: const ValueKey('visible'), child: child)
          : const SizedBox.shrink(key: ValueKey('hidden')),
    );
  }
}
