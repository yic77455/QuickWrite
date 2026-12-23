import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/cache_services/misc_cache_service.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'panels/chapter_panel.dart';
import 'panels/setting_panel.dart';

/// 工作台左侧边栏组件
///
/// 包含章节目录、设定与笔记三个可切换的面板
/// 支持左右滑动切换面板
/// 支持平滑的展开/收起动画
class LeftSidebar extends StatefulWidget {
  /// 是否强制展开
  ///
  /// 移动端以抽屉形式展示时使用，忽略 Provider 的收起状态，始终按完整宽度渲染
  final bool forceExpanded;

  const LeftSidebar({super.key, this.forceExpanded = false});

  @override
  State<LeftSidebar> createState() => _LeftSidebarState();
}

class _LeftSidebarState extends State<LeftSidebar>
    with TickerProviderStateMixin {
  /// PageView 控制器，用于控制页面切换和监听滑动
  late PageController _pageController;

  /// 展开收起动画控制器
  late AnimationController _expandController;

  /// 展开收起动画对象
  late Animation<double> _expandAnimation;

  /// 当前页面索引，用于同步标签按钮和 PageView 状态
  int _currentPageIndex = 0;

  /// 是否正在通过程序控制切换页面（避免滑动时重复触发状态更新）
  bool _isProgrammaticPageChange = false;

  /// 上一次的展开状态，用于检测状态变化触发动画
  bool _lastExpanded = true;

  /// 上一次的标签页ID，用于检测标签页是否真正切换
  String? _lastTabId;

  /// 上一次从 Provider 读到的面板索引，用于识别索引是否被外部改动
  int _lastProviderIndex = 0;

  @override
  void initState() {
    super.initState();
    // 移动端抽屉每次开合都会重新挂载本组件，初始面板优先跟随当前标签页，
    // 避免打开抽屉后才发现面板不对、再从另一个面板滑动切换过来
    final provider = context.read<WorkspaceProvider>();
    _lastTabId = provider.currentTab?.id;
    final providerIndex = provider.leftSidebarSelectedIndex;
    _lastProviderIndex = !MiscCacheService.instance.isNotesVisible() && providerIndex == 2
        ? 0
        : providerIndex;
    if (provider.isNotesWorkspace) {
      // 笔记专属工作台只展示笔记目录，不创建多面板 PageView
      _currentPageIndex = 2;
    } else {
      _currentPageIndex =
          _panelIndexForTab(provider.currentTab) ?? _lastProviderIndex;
      // 初始面板与记录不一致时回写 Provider，保持下次打开抽屉时的兜底值正确
      if (_currentPageIndex != _lastProviderIndex) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) provider.setLeftSidebarSelectedIndex(_currentPageIndex);
        });
      }
    }
    // 初始化 PageController，初始页面为上述面板
    _pageController = PageController(initialPage: _currentPageIndex);

    MiscCacheService.notesVisible.addListener(_onNotesVisibilityChanged);

    // 初始化展开/收起动画控制器
    _expandController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 200),
    );

    // 创建动画曲线，使用 easeInOut 实现自然流畅的过渡效果
    _expandAnimation = CurvedAnimation(
      parent: _expandController,
      curve: Curves.easeInOut,
    );

    // 默认展开状态，动画值为1.0
    _expandController.value = 1.0;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();

    final provider = context.watch<WorkspaceProvider>();

    if (provider.isNotesWorkspace) {
      // 笔记工作台仅保留展开/收起动画，不联动面板索引
      final isExpanded = widget.forceExpanded || provider.isLeftSidebarExpanded;
      if (isExpanded != _lastExpanded) {
        _lastExpanded = isExpanded;
        if (isExpanded) {
          _expandController.forward();
        } else {
          _expandController.reverse();
        }
      }
      return;
    }

    // 监听 Provider 中的选中索引变化，同步更新 PageView
    // 仅在索引被外部改动时同步，避免与初始面板、标签页联动互相覆盖
    final rawProviderIndex = provider.leftSidebarSelectedIndex;
    final providerIndex = !MiscCacheService.instance.isNotesVisible() && rawProviderIndex == 2
        ? 0
        : rawProviderIndex;
    if (!_isProgrammaticPageChange &&
        providerIndex != _lastProviderIndex &&
        providerIndex != _currentPageIndex) {
      _syncPageFromProvider(providerIndex);
    }
    _lastProviderIndex = providerIndex;

    // 根据当前标签页类型自动切换左侧边栏面板（关闭自动定位时不联动）
    final currentTab = provider.currentTab;
    if (currentTab != null && currentTab.id != _lastTabId) {
      _lastTabId = currentTab.id;
      final targetIndex = MiscCacheService.instance.isLocateCurrentTab()
          ? _panelIndexForTab(currentTab)
          : null;
      if (targetIndex != null &&
          targetIndex != _currentPageIndex &&
          !_isProgrammaticPageChange) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          provider.setLeftSidebarSelectedIndex(targetIndex);
          _syncPageFromProvider(targetIndex);
        });
      }
    }

    // 监听左侧边栏的展开/收起状态变化，只在状态改变时播放动画
    // 强制展开时（移动端以抽屉展示）忽略 Provider 的收起状态
    final isExpanded = widget.forceExpanded || provider.isLeftSidebarExpanded;
    if (isExpanded != _lastExpanded) {
      _lastExpanded = isExpanded;
      if (isExpanded) {
        _expandController.forward(); // 展开动画
      } else {
        _expandController.reverse(); // 收起动画
      }
    }
  }

  /// 笔记面板显示状态变化时，收起当前笔记页并重建面板
  void _onNotesVisibilityChanged() {
    if (!mounted) return;
    if (!MiscCacheService.instance.isNotesVisible() && _currentPageIndex == 2) {
      _currentPageIndex = 0;
      _pageController.jumpToPage(0);
      context.read<WorkspaceProvider>().setLeftSidebarSelectedIndex(0);
    }
    setState(() {});
  }

  /// 标签页对应的面板索引：笔记为 2，设定与设定图谱为 1，其余为 0；备份预览与无标签页不联动面板
  int? _panelIndexForTab(EditorTab? tab) {
    if (tab == null || tab.type == EditorTabType.backupPreview) return null;
    if (tab.isNote) {
      return MiscCacheService.instance.isNotesVisible() ? 2 : 0;
    }
    return tab.type == EditorTabType.settings ||
            tab.type == EditorTabType.settingGraph
        ? 1
        : 0;
  }

  /// 从 Provider 同步页面索引到 PageView
  void _syncPageFromProvider(int index) {
    _currentPageIndex = index;
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 300),
      curve: Curves.easeInOut,
    );
  }

  @override
  void dispose() {
    MiscCacheService.notesVisible.removeListener(_onNotesVisibilityChanged);
    _pageController.dispose();
    _expandController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final workspaceProvider = context.watch<WorkspaceProvider>();

    // 强制展开时（移动端以抽屉展示）直接铺满父级约束，
    // 抽屉宽度与侧边栏配置宽度不一致，无需参与宽度与展开动画
    if (widget.forceExpanded) {
      return Padding(
        padding: const EdgeInsets.all(2),
        child: _buildSidebarContent(context, workspaceProvider),
      );
    }

    final isExpanded = workspaceProvider.isLeftSidebarExpanded;
    final width = workspaceProvider.leftSidebarWidth;

    // 使用 AnimatedBuilder 监听动画值变化，实时更新UI
    return AnimatedBuilder(
      animation: _expandAnimation,
      builder: (context, child) {
        // 获取当前动画进度值（0.0 - 1.0）
        final animationValue = _expandAnimation.value;

        // 根据展开状态和动画值计算实际宽度
        // 展开时：从 0 过渡到 width；收起时：从 width 过渡到 0
        final currentWidth = isExpanded ? width : 0.0;
        final effectiveWidth = currentWidth * animationValue;

        return Container(
          // 动态宽度：控制展开/收起效果
          width: effectiveWidth,
          // 边距也随动画缩放，保持视觉一致性
          margin: EdgeInsets.all(2 * animationValue),
          // 始终保留子组件在 widget 树中，通过 ClipRect 裁剪实现隐藏
          // 避免收起时 PageView 被移除导致状态丢失
          child: ClipRect(
            child: OverflowBox(
              minWidth: width,
              maxWidth: width,
              alignment: Alignment.centerLeft,
              child: child,
            ),
          ),
        );
      },
      // 子组件：构建完整的侧边栏内容（不受动画影响，避免重建）
      child: _buildSidebarContent(context, workspaceProvider),
    );
  }

  /// 构建完整的侧边栏内容
  Widget _buildSidebarContent(
    BuildContext context,
    WorkspaceProvider workspaceProvider,
  ) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surface,
        borderRadius: BorderRadius.circular(6),
      ),
      child: Column(
        children: [
          // 笔记工作台仅显示占位标题栏与笔记目录，无法切换到章节/设定
          if (workspaceProvider.isNotesWorkspace) ...[
            _buildNotesPlaceholderHeader(context),
            const Expanded(child: SettingPanel(isNotes: true)),
          ] else ...[
            // 左侧边栏顶部切换按钮
            _buildSidebarHeader(context, workspaceProvider),

            // 面板内容区域
            Expanded(
              child: _buildSwipeablePanelContent(context, workspaceProvider),
            ),
          ],
        ],
      ),
    );
  }

  /// 构建笔记工作台的占位标题栏（替代章节/设定/笔记分段选择器）
  Widget _buildNotesPlaceholderHeader(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      alignment: Alignment.centerLeft,
      child: Row(
        children: [
          Icon(Icons.sticky_note_2_outlined, size: 18, color: colorScheme.primary),
          const SizedBox(width: 8),
          Text(
            '笔记',
            style: Theme.of(context).textTheme.titleSmall?.copyWith(
              fontWeight: FontWeight.w600,
              color: colorScheme.onSurface,
            ),
          ),
        ],
      ),
    );
  }

  /// 构建侧边栏顶部切换按钮
  Widget _buildSidebarHeader(BuildContext context, WorkspaceProvider provider) {
    return Container(
      height: 40,
      padding: const EdgeInsets.only(left: 8, right: 8, top: 4),
      child: Row(
        children: [
          // 标签切换按钮（自适应宽度）
          Expanded(child: _buildTabButtons(context, provider)),
        ],
      ),
    );
  }

  /// 构建标签切换按钮组（iOS 分段控制器风格）
  Widget _buildTabButtons(BuildContext context, WorkspaceProvider provider) {
    return SegmentedControl(
      labels: MiscCacheService.instance.isNotesVisible()
          ? const ['章节', '设定', '笔记']
          : const ['章节', '设定'],
      selectedIndex: _currentPageIndex,
      onChanged: (index) => _onTabPressed(index, provider),
    );
  }

  /// 标签按钮点击处理
  /// 点击标签时，切换 PageView 到对应页面
  void _onTabPressed(int index, WorkspaceProvider provider) {
    if (_currentPageIndex == index) return;

    // 更新 Provider 状态
    provider.setLeftSidebarSelectedIndex(index);

    // 标记为程序控制切换，避免 didChangeDependencies 中重复触发
    setState(() {
      _isProgrammaticPageChange = true;
      _currentPageIndex = index;
    });

    // 使用 animateToPage 实现平滑过渡
    _pageController
        .animateToPage(
          index,
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeInOut,
        )
        .then((_) {
          if (mounted) {
            setState(() {
              _isProgrammaticPageChange = false;
            });
          }
        });
  }

  /// 构建可滑动的面板内容区域
  /// 使用 PageView 实现左右滑动切换效果
  Widget _buildSwipeablePanelContent(
    BuildContext context,
    WorkspaceProvider provider,
  ) {
    return PageView(
      controller: _pageController,
      physics: const BouncingScrollPhysics(),
      onPageChanged: (index) {
        // 滑动切换时更新状态
        if (!_isProgrammaticPageChange) {
          setState(() {
            _currentPageIndex = index;
          });
          // 同步更新 Provider 状态
          provider.setLeftSidebarSelectedIndex(index);
        }
      },
      children: MiscCacheService.instance.isNotesVisible()
          ? const [
              ChapterPanel(),
              SettingPanel(),
              SettingPanel(isNotes: true),
            ]
          : const [
              ChapterPanel(),
              SettingPanel(),
            ],
    );
  }
}
