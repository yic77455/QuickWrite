import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/qw_tooltip.dart';

/// 紧凑布局下目录项相对父级的缩进
const double kCompactItemIndent = 40;

/// 分组标题组件
///
/// 用于章节分卷、设定分类等可展开/折叠的分组标题
/// 支持悬停时将子项数量替换为菜单按钮
class GroupHeader extends StatefulWidget {
  /// 分组名称
  final String title;

  /// 分组图标
  final IconData? icon;

  /// 子项数量
  final int itemCount;

  /// 是否展开
  final bool isExpanded;

  /// 点击回调
  final VoidCallback? onTap;

  /// 子项数量显示文本（如"章"、"项"等），为空则不显示数量
  final String? itemCountSuffix;

  /// 右侧操作按钮
  final Widget? trailing;

  /// 悬停时显示的菜单按钮回调，提供此回调后悬停时子项数量会替换为菜单按钮
  /// 回调参数为菜单按钮的 BuildContext，用于定位弹出菜单
  final void Function(BuildContext)? onMenuPressed;

  /// 菜单按钮是否处于打开状态（用于保持分组标题按下效果）
  final bool isMenuOpen;

  /// 菜单按钮是否处于按下状态（仅通过按钮打开菜单时为 true，右键菜单时为 false）
  final bool isButtonPressed;

  /// 悬停时显示的新建按钮回调，提供此回调后悬停时在菜单按钮左侧显示新建按钮
  final VoidCallback? onAddPressed;

  /// 新建按钮的提示文本
  final String? addTooltip;

  /// 菜单按钮的提示文本
  final String? menuTooltip;

  /// 右键点击回调
  final void Function(TapDownDetails)? onSecondaryTapDown;

  /// 内容左侧额外缩进（用于多级分组）
  final double leftIndent;

  /// 是否使用紧凑布局
  final bool isCompact;

  const GroupHeader({
    required this.title,
    this.icon,
    required this.itemCount,
    required this.isExpanded,
    this.onTap,
    this.itemCountSuffix,
    this.trailing,
    this.onMenuPressed,
    this.isMenuOpen = false,
    this.isButtonPressed = false,
    this.onAddPressed,
    this.addTooltip,
    this.menuTooltip,
    this.onSecondaryTapDown,
    this.leftIndent = 0,
    this.isCompact = false,
    super.key,
  });

  @override
  State<GroupHeader> createState() => _GroupHeaderState();
}

class _GroupHeaderState extends State<GroupHeader> {
  /// 鼠标是否悬停在分组标题上
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 无悬停能力的平台（移动端）无法通过悬停唤出按钮，改为常显
    final alwaysShowActions = !PlatformCapabilities.supportsHover;
    // 判断是否应该显示菜单按钮（悬停时、菜单打开时，或无悬停平台常显）
    final showMenuButton =
        widget.onMenuPressed != null && (alwaysShowActions || _isHovered || widget.isMenuOpen);
    // 判断是否应该显示新建按钮（悬停时、菜单打开时，或无悬停平台常显）
    final showAddButton = widget.onAddPressed != null && (alwaysShowActions || _isHovered || widget.isMenuOpen);
    // 是否显示悬停操作按钮区域
    final showHoverActions = showMenuButton || showAddButton;

    return MouseRegion(
      onEnter: (_) => setState(() => _isHovered = true),
      onExit: (_) => setState(() => _isHovered = false),
      child: Padding(
        padding: EdgeInsets.only(
          left: 4,
          right: 4,
          top: widget.isCompact ? 4 : 2,
          bottom: 2,
        ),
        child: Material(
          color: Colors.transparent,
          borderRadius: BorderRadius.circular(6),
          child: InkWell(
            onTap: widget.onTap,
            onSecondaryTapDown: widget.onSecondaryTapDown,
            borderRadius: BorderRadius.circular(6),
            child: AnimatedContainer(
            duration: const Duration(milliseconds: 280),
            curve: Curves.easeInOut,
              height: widget.isCompact ? 32 : 40,
              padding: EdgeInsets.only(left: 8 + widget.leftIndent, right: 8),
              decoration: BoxDecoration(
                color: widget.isMenuOpen
                    ? colorScheme.onSurfaceVariant.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  // 展开/折叠图标
                  AnimatedRotation(
                    turns: widget.isExpanded ? 0.25 : 0,
                    duration: const Duration(milliseconds: 200),
                    child: Icon(
                      Icons.chevron_right_rounded,
                      size: widget.isCompact ? 16 : 18,
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(width: 4),
                  // 分组图标
                  if (widget.icon != null) ...[
                    Icon(
                      widget.icon,
                      size: widget.isCompact ? 16 : 18,
                      color: colorScheme.onSurfaceVariant,
                    ),
                    SizedBox(width: widget.isCompact ? 6 : 8),
                  ],
                  // 分组名称
                  Expanded(
                    child: OverflowTooltipText(
                      text: widget.title,
                      style: context.titleSmall?.copyWith(
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  // 子项数量或悬停操作按钮
                  if (showHoverActions) ...[
                    // 新建按钮
                    if (showAddButton)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: SizedBox(
                          width: widget.isCompact ? 24 : 28,
                          height: widget.isCompact ? 24 : 28,
                          child: CursorTooltipTarget(
                            tooltipContent: Text(widget.addTooltip ?? ''),
                            child: Material(
                              color: Colors.transparent,
                              borderRadius: BorderRadius.circular(28),
                              child: InkWell(
                                onTap: widget.onAddPressed,
                                hoverColor: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.08),
                                highlightColor: colorScheme.onSurfaceVariant
                                    .withValues(alpha: 0.12),
                                // 移动端无悬停状态，点击时用与悬停一致的底色扩散反馈弥补点击反馈的缺失
                                splashColor: PlatformCapabilities.isMobile
                                    ? colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.08)
                                    : Colors.transparent,
                                borderRadius: BorderRadius.circular(28),
                                child: Center(
                                  child: Icon(
                                    Icons.add_rounded,
                                    size: widget.isCompact ? 14 : 16,
                                    color: colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.7),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    // 菜单按钮
                    if (showMenuButton)
                      Padding(
                        padding: const EdgeInsets.only(right: 4),
                        child: SizedBox(
                          width: widget.isCompact ? 24 : 28,
                          height: widget.isCompact ? 24 : 28,
                          child: Builder(
                            builder: (buttonContext) {
                              return CursorTooltipTarget(
                                tooltipContent: Text(widget.menuTooltip ?? ''),
                                child: Material(
                                  color: widget.isButtonPressed
                                      ? colorScheme.onSurfaceVariant.withValues(
                                          alpha: 0.12,
                                        )
                                      : Colors.transparent,
                                  borderRadius: BorderRadius.circular(28),
                                  animationDuration: Duration.zero,
                                  child: InkWell(
                                    onTap: () => widget.onMenuPressed?.call(
                                      buttonContext,
                                    ),
                                    hoverColor: colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.08),
                                    highlightColor: colorScheme.onSurfaceVariant
                                        .withValues(alpha: 0.12),
                                    // 移动端无悬停状态，点击时用与悬停一致的底色扩散反馈弥补点击反馈的缺失
                                    splashColor: PlatformCapabilities.isMobile
                                        ? colorScheme.onSurfaceVariant
                                            .withValues(alpha: 0.08)
                                        : Colors.transparent,
                                    borderRadius: BorderRadius.circular(28),
                                    child: Center(
                                      child: Icon(
                                        Icons.more_vert_rounded,
                                        size: widget.isCompact ? 14 : 16,
                                        color: colorScheme.onSurfaceVariant
                                            .withValues(alpha: 0.7),
                                      ),
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                  ] else if (widget.itemCountSuffix != null &&
                      widget.itemCount > 0)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        '${widget.itemCount}${widget.itemCountSuffix}',
                        style: context.labelSmall?.copyWith(
                          color: colorScheme.onSurfaceVariant.withValues(
                            alpha: 0.7,
                          ),
                        ),
                      ),
                    ),
                  // 右侧操作按钮
                  if (widget.trailing != null) widget.trailing!,
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 吸顶分组标题的 SliverPersistentHeaderDelegate
///
/// 用于在滚动时将分组标题固定在视口顶部，使当前分组始终可见
class StickyGroupHeaderDelegate extends SliverPersistentHeaderDelegate {
  /// 子组件
  final Widget child;

  /// 标题高度
  final double height;

  StickyGroupHeaderDelegate({
    required this.child,
    required this.height,
  });

  @override
  double get minExtent => height;

  @override
  double get maxExtent => height;

  @override
  Widget build(BuildContext context, double shrinkOffset, bool overlapsContent) {
    final colorScheme = Theme.of(context).colorScheme;
    // 使用不透明背景色，避免滚动内容从吸顶标题下方透出
    return ColoredBox(
      color: colorScheme.surface,
      child: child,
    );
  }

  @override
  bool shouldRebuild(StickyGroupHeaderDelegate oldDelegate) => true;
}

/// 序号标签组件
///
/// 用于显示章节序号等，框大小固定，数字自适应缩放
class IndexBadge extends StatelessWidget {
  /// 序号文本
  final String text;

  /// 是否选中
  final bool isSelected;

  const IndexBadge({required this.text, this.isSelected = false, super.key});

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 固定框的大小
    return Container(
      width: 28,
      height: 28,
      decoration: BoxDecoration(
        color: isSelected
            ? colorScheme.primary.withValues(alpha: 0.15)
            : colorScheme.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(4),
      ),
      // 使用 FittedBox 让数字自适应缩放
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 4),
          child: Text(
            text,
            style: context.labelSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: isSelected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
          ),
        ),
      ),
    );
  }
}

/// 列表项组件
///
/// 通用的列表项，支持序号、标题、副标题、操作按钮等
class ListItem extends StatefulWidget {
  /// 序号文本
  final String? indexText;

  /// 标题
  final String title;

  /// 副标题
  final String? subtitle;

  /// 是否选中
  final bool isSelected;

  /// 是否按下（菜单打开时锁定按下状态）
  final bool isPressed;

  /// 左侧缩进
  final double leftIndent;

  /// 点击回调
  final VoidCallback? onTap;

  /// 右键点击回调
  final void Function(TapDownDetails)? onSecondaryTapDown;

  /// 右侧操作按钮
  final Widget? trailing;

  /// 左侧图标（替代序号）
  final Widget? leading;

  /// 右侧菜单按钮左侧的附加文字
  final String? trailingText;

  /// 是否使用紧凑布局
  final bool isCompact;

  /// 紧凑布局下右侧不悬停时显示附加文字、悬停或菜单打开时切换为操作按钮
  final bool hoverRevealTrailing;

  const ListItem({
    this.indexText,
    required this.title,
    this.subtitle,
    this.isSelected = false,
    this.isPressed = false,
    this.leftIndent = 8,
    this.onTap,
    this.onSecondaryTapDown,
    this.trailing,
    this.leading,
    this.trailingText,
    this.isCompact = false,
    this.hoverRevealTrailing = false,
    super.key,
  });

  @override
  State<ListItem> createState() => _ListItemState();
}

class _ListItemState extends State<ListItem> {
  bool _isHovered = false;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    const borderRadius = BorderRadius.all(Radius.circular(6));

    return MouseRegion(
      onEnter: widget.hoverRevealTrailing ? (_) => setState(() => _isHovered = true) : null,
      onExit: widget.hoverRevealTrailing ? (_) => setState(() => _isHovered = false) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            onTap: widget.onTap,
            onSecondaryTapDown: widget.onSecondaryTapDown,
            borderRadius: borderRadius,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              padding: EdgeInsets.only(left: widget.leftIndent, right: 8),
              decoration: BoxDecoration(
                color: widget.isSelected
                    ? colorScheme.primary.withValues(alpha: 0.12)
                    : widget.isPressed
                    ? colorScheme.onSurfaceVariant.withValues(alpha: 0.12)
                    : Colors.transparent,
                borderRadius: borderRadius,
              ),
              child: Row(
                children: [
                  // 左侧：序号或图标
                  if (widget.leading != null)
                    widget.leading!
                  else if (widget.indexText != null)
                    IndexBadge(text: widget.indexText!, isSelected: widget.isSelected),
                  SizedBox(width: widget.isCompact ? 6 : 8),
                  // 中间：标题和副标题
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        OverflowTooltipText(
                          text: widget.title,
                          style: context.titleSmall?.copyWith(
                            fontSize: widget.isCompact ? 14 : null,
                            height: widget.isCompact ? 1.2 : null,
                            fontWeight: widget.isSelected ? FontWeight.w600 : FontWeight.w400,
                            color: widget.isSelected
                                ? colorScheme.primary
                                : colorScheme.onSurface,
                          ),
                        ),
                        if (widget.subtitle != null) ...[
                          const SizedBox(height: 2),
                          Text(
                            widget.subtitle!,
                            style: context.labelSmall?.copyWith(
                              color: colorScheme.onSurfaceVariant.withValues(
                                alpha: 0.7,
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  if (widget.hoverRevealTrailing) ...[
                    const SizedBox(width: 12),
                    _buildHoverSwapTrailing(context),
                  ] else ...[
                    if (widget.trailingText != null) ...[
                      const SizedBox(width: 4),
                      Text(
                        widget.trailingText!,
                        style: context.labelSmall?.copyWith(
                          fontWeight: FontWeight.w400,
                          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                        ),
                      ),
                    ],
                    if (widget.trailing != null) ...[
                      const SizedBox(width: 4),
                      widget.trailing!,
                    ],
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 固定宽度插槽内的文字与按钮互换，切换时标题宽度保持不变
  Widget _buildHoverSwapTrailing(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final showButton = _isHovered ||
        widget.isPressed ||
        !PlatformCapabilities.supportsHover;
    final slotWidth = widget.trailingText != null ? 48.0 : 24.0;

    return SizedBox(
      width: slotWidth,
      height: 24,
      child: Stack(
        children: [
          if (widget.trailingText != null)
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: IgnorePointer(
                  child: AnimatedOpacity(
                    opacity: showButton ? 0 : 1,
                    duration: const Duration(milliseconds: 120),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: Text(
                        widget.trailingText!,
                        maxLines: 1,
                        style: context.labelSmall?.copyWith(
                          fontWeight: FontWeight.w400,
                          color: colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          if (widget.trailing != null)
            Positioned.fill(
              child: Align(
                alignment: Alignment.centerRight,
                child: IgnorePointer(
                  ignoring: !showButton,
                  child: AnimatedOpacity(
                    opacity: showButton ? 1 : 0,
                    duration: const Duration(milliseconds: 120),
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: widget.trailing!,
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// 列表项右侧的下拉菜单按钮
class RowMenuButton extends StatelessWidget {
  /// 菜单是否处于打开状态
  final bool isMenuOpen;

  /// 是否使用紧凑布局
  final bool isCompact;

  /// 图标尺寸（缺省按布局取 16/14）
  final double? iconSize;

  /// 点击回调，参数为按钮的 BuildContext
  final ValueChanged<BuildContext> onTap;

  const RowMenuButton({
    required this.isMenuOpen,
    required this.isCompact,
    required this.onTap,
    this.iconSize,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final size = isCompact ? 24.0 : 28.0;

    return SizedBox(
      width: size,
      height: size,
      child: Builder(
        builder: (buttonContext) {
          return Material(
            color: isMenuOpen ? colorScheme.onSurfaceVariant.withValues(alpha: 0.12) : Colors.transparent,
            borderRadius: BorderRadius.circular(size),
            animationDuration: Duration.zero,
            child: InkWell(
              onTap: () => onTap(buttonContext),
              hoverColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
              highlightColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.12),
              splashColor: Colors.transparent,
              borderRadius: BorderRadius.circular(size),
              child: Center(
                child: Icon(
                  Icons.more_vert_rounded,
                  size: iconSize ?? (isCompact ? 14 : 16),
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.7),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}
