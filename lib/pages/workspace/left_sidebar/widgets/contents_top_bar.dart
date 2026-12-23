import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/services/cache_services/misc_cache_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 目录顶部操作栏
///
/// 包含添加、排序、收起侧边栏、更多操作等按钮
/// 支持普通模式和批量管理模式
class ContentsTopBar extends StatefulWidget {
  /// 是否处于批量管理模式
  final bool isBatchMode;

  /// 是否全选
  final bool isAllSelected;

  /// 全选/取消全选回调
  final VoidCallback onToggleSelectAll;

  /// 退出批量管理模式回调
  final VoidCallback onExitBatchMode;

  /// 添加按钮提示文本
  final String addTooltip;

  /// 添加按钮回调
  final VoidCallback onAdd;

  /// 是否倒序排列
  final bool isReversed;

  /// 切换排序回调
  final VoidCallback onToggleReversed;

  /// 收起侧边栏回调
  final VoidCallback onToggleSidebar;

  /// 批量操作回调
  final VoidCallback onBatchAction;

  /// 更多菜单的附加菜单项
  final List<ContextMenuItem>? menuItems;

  /// 更多菜单是否显示“显示笔记”选项
  final bool showNotesVisibility;

  /// 当前面板紧凑布局开关状态
  final ValueListenable<bool> compactLayoutListenable;

  /// 切换当前面板紧凑布局回调
  final ValueChanged<bool> onCompactLayoutChanged;

  const ContentsTopBar({
    required this.isBatchMode,
    required this.isAllSelected,
    required this.onToggleSelectAll,
    required this.onExitBatchMode,
    required this.addTooltip,
    required this.onAdd,
    required this.isReversed,
    required this.onToggleReversed,
    required this.onToggleSidebar,
    required this.onBatchAction,
    required this.compactLayoutListenable,
    required this.onCompactLayoutChanged,
    this.menuItems,
    this.showNotesVisibility = true,
    super.key,
  });

  @override
  State<ContentsTopBar> createState() => _ContentsTopBarState();
}

class _ContentsTopBarState extends State<ContentsTopBar> {
  /// 更多操作按钮的 GlobalKey，用于定位下拉菜单
  final GlobalKey _moreButtonKey = GlobalKey();

  /// 顶部更多操作菜单是否打开
  bool _isTopMenuOpen = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 批量模式下的顶部栏
    if (widget.isBatchMode) {
      return Container(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            // 全选按钮
            GestureDetector(
              onTap: widget.onToggleSelectAll,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: 24,
                    height: 24,
                    child: IconButton(
                      onPressed: widget.onToggleSelectAll,
                      icon: Icon(
                        widget.isAllSelected ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        size: 16,
                        color: widget.isAllSelected ? colorScheme.primary : colorScheme.onSurfaceVariant,
                      ),
                      padding: EdgeInsets.zero,
                      splashRadius: 14,
                    ),
                  ),
                  const SizedBox(width: 2),
                  Text(
                    widget.isAllSelected ? '取消全选' : '全选',
                    style: context.bodySmall?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            const Spacer(),
            SmallToolbarButton(
              icon: Icons.close_rounded,
              tooltip: '退出批量管理',
              onPressed: widget.onExitBatchMode,
            ),
          ],
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
      child: Row(
        children: [
          // 左侧按钮组：添加、排序
          SmallToolbarButton(
            icon: Icons.add_rounded,
            tooltip: widget.addTooltip,
            onPressed: widget.onAdd,
          ),
          const SizedBox(width: 4),
          SmallToolbarButton(
            icon: Icons.sort_rounded,
            tooltip: '正序/倒序',
            onPressed: widget.onToggleReversed,
          ),
          // 弹性空间，将右侧按钮推到最右边
          const Spacer(),
          // 收起侧边栏按钮（移动端抽屉通过遮罩或手势关闭，无需此按钮）
          if (!PlatformCapabilities.isMobile) ...[
            SmallToolbarButton(
              icon: MaterialIcons.left_panel_close,
              tooltip: '收起侧边栏',
              onPressed: widget.onToggleSidebar,
            ),
            const SizedBox(width: 4),
          ],
          // 右侧按钮：更多操作
          SmallToolbarButton(
            key: _moreButtonKey,
            icon: Icons.more_horiz_rounded,
            tooltip: '更多',
            isMenuOpen: _isTopMenuOpen,
            onPressed: () => _showMoreMenu(context),
          ),
        ],
      ),
    );
  }

  /// 构建开关设置菜单项（切换时不关闭菜单）
  ContextMenuItem _buildSwitchMenuItem({
    required String label,
    required ValueListenable<bool> listenable,
    required ValueChanged<bool> onChanged,
  }) {
    return ContextMenuItem(
      label: _SwitchMenuRow(label: label, listenable: listenable, onChanged: onChanged),
      // 右侧扣除开关自带 5px 内边距以对齐 16px 右边距，上下补 2.5px 使行高与普通菜单项一致（37px）
      labelPadding: const EdgeInsets.only(
        left: ContextMenuMetrics.itemPaddingHorizontal,
        right: ContextMenuMetrics.itemPaddingHorizontal - 5,
        top: 2.5,
        bottom: 2.5,
      ),
      highlightOnHover: false,
      enabled: false,
    );
  }

  /// 显示更多操作菜单
  void _showMoreMenu(BuildContext context) {
    final RenderBox? button = _moreButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (button == null) return;

    setState(() {
      _isTopMenuOpen = true;
    });

    final items = <ContextMenuItem>[
      ContextMenuItem(labelText: '批量操作', onTap: widget.onBatchAction),
      ...?widget.menuItems,
      const ContextMenuItem.divider(),
      _buildSwitchMenuItem(
        label: '紧凑布局',
        listenable: widget.compactLayoutListenable,
        onChanged: widget.onCompactLayoutChanged,
      ),
      _buildSwitchMenuItem(
        label: '定位到当前标签页',
        listenable: MiscCacheService.locateCurrentTab,
        onChanged: (v) => MiscCacheService.instance.saveLocateCurrentTab(v),
      ),
      if (widget.showNotesVisibility)
        _buildSwitchMenuItem(
          label: '显示笔记',
          listenable: MiscCacheService.notesVisible,
          onChanged: (v) => MiscCacheService.instance.saveNotesVisible(v),
        ),
    ];

    ContextMenu.showMenuAt(
      context: context,
      position: button.localToGlobal(Offset.zero),
      menuItems: items,
      type: ContextMenuType.dropdownLeft,
      anchorSize: button.size,
      fontSize: 13,
      onDismissed: () {
        if (mounted) {
          setState(() {
            _isTopMenuOpen = false;
          });
        }
      },
    );
  }
}

/// 更多菜单中的开关行，文字区域与开关各自响应点击
class _SwitchMenuRow extends StatelessWidget {
  final String label;
  final ValueListenable<bool> listenable;
  final ValueChanged<bool> onChanged;

  const _SwitchMenuRow({
    required this.label,
    required this.listenable,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<bool>(
      valueListenable: listenable,
      builder: (context, value, _) {
        return Row(
          children: [
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onChanged(!value),
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: Text(
                    label,
                    style: (theme.textTheme.bodyLarge ?? const TextStyle()).copyWith(
                      color: theme.colorScheme.onSurface,
                      fontSize: 13,
                    ),
                  ),
                ),
              ),
            ),
            const SizedBox(width: 16),
            QwSwitch(value: value, onChanged: onChanged),
          ],
        );
      },
    );
  }
}
