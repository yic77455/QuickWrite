import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/models/outline_view_mode.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/font_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/code_line_selection_utils.dart';
import 'package:quick_write/core/utils/paragraph_formatter.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/editor/utils/shortcut_catalog.dart';
import 'package:quick_write/pages/workspace/editor/outline_editor.dart';
import 'package:quick_write/pages/workspace/editor/novel_editor.dart';
import 'package:quick_write/pages/workspace/toolbar/widgets/chapter_title_format_panel.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 字体格式区作用的编辑器
enum _FormatTarget { chapter, outline, settingGraph }

/// 工作台顶部工具栏
///
/// 包含字体格式区、功能区、设置图标区三个部分
class WorkspaceToolbar extends StatefulWidget {
  /// 是否以紧凑模式渲染
  ///
  /// 移动端放入横向滚动容器时使用，宽度由内容决定而非撑满父容器
  final bool compact;

  const WorkspaceToolbar({super.key, this.compact = false});

  @override
  State<WorkspaceToolbar> createState() => _WorkspaceToolbarState();
}

class _WorkspaceToolbarState extends State<WorkspaceToolbar> {
  /// 「更多格式」按钮定位键，用于在其下方弹出格式卡片
  final GlobalKey _formatButtonKey = GlobalKey();

  /// 格式卡片是否打开，打开期间按钮保持高亮
  bool _isFormatCardOpen = false;

  /// 获取字体列表（从全局 FontService 获取）
  List<DropdownItem> get _fontList {
    final fonts = FontService().systemFonts;
    if (fonts.isEmpty) {
      // 字体服务未加载时使用默认字体列表
      return [
        DropdownItem(displayText: '微软雅黑', value: '微软雅黑'),
        DropdownItem(displayText: '宋体', value: '宋体'),
        DropdownItem(displayText: '黑体', value: '黑体'),
        DropdownItem(displayText: '楷体', value: '楷体'),
      ];
    }

    // 从 FontService 获取字体列表并转换为 DropdownItem
    return fonts.map((font) => DropdownItem(displayText: font.displayName, value: font.fontFamily)).toList();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    // 监听标签页切换，根据当前标签页类型切换格式区的设置源
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final currentTab = workspaceProvider.currentTab;
    final bool isNotesWorkspace = workspaceProvider.isNotesWorkspace;
    // 判断当前标签页是否是大纲编辑器（设定项或设定项的备份预览）
    final bool isOutlineTab = currentTab != null &&
        (currentTab.type == EditorTabType.settings ||
            (currentTab.type == EditorTabType.backupPreview && currentTab.originalIsSetting));
    // 设定图谱使用独立字体设置，大纲与设定图谱只开放字体与字号
    final _FormatTarget formatTarget = currentTab?.type == EditorTabType.settingGraph
        ? _FormatTarget.settingGraph
        : isOutlineTab
        ? _FormatTarget.outline
        : _FormatTarget.chapter;

    // 使用与标题栏相同的背景色，视觉上一体
    return Container(
      height: 88,
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(color: colorScheme.surface),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        // 紧凑模式下宽度由内容决定，避免在横向滚动容器中撑满无限宽度
        mainAxisSize: widget.compact ? MainAxisSize.min : MainAxisSize.max,
        children: [
          // 字体格式区
          _buildFontFormatSection(context, target: formatTarget),

          const SizedBox(width: 16),

          // 分隔线
          _buildVerticalDivider(context),

          const SizedBox(width: 16),

          // 功能区
          _buildFunctionSection(context, isOutlineTab: isOutlineTab),

          // 笔记工作台不提供作品专属的布局/排版/工具入口
          if (!isNotesWorkspace) ...[
            const SizedBox(width: 16),

            // 分隔线
            _buildVerticalDivider(context),

            const SizedBox(width: 16),

            // 设置图标区
            _buildSettingsSection(context),

            const SizedBox(width: 16),

            // 分隔线
            _buildVerticalDivider(context),

            const SizedBox(width: 16),

            // 工具区
            _buildToolsSection(context),
          ],
        ],
      ),
    );
  }

  /// 构建垂直分隔线
  Widget _buildVerticalDivider(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Container(width: 1, height: 56, color: colorScheme.outlineVariant.withValues(alpha: 0.5));
  }

  /// 构建字体格式区（两行布局）
  ///
  /// [target] 为大纲或设定图谱时，字体和字号下拉框读写对应字体设置，
  /// 颜色、加粗、斜体、下划线、更多格式按钮锁定为不可用状态
  Widget _buildFontFormatSection(BuildContext context, {required _FormatTarget target}) {
    final bool limitedFormat = target != _FormatTarget.chapter;
    // 字体下拉框依赖系统字体枚举，移动端无法枚举字体，仅保留字号选择
    final showFontDropdown = PlatformCapabilities.supportsSystemFontEnumeration;
    // 两行统一宽度：字体下拉框(130) + 间距(8) + 字号下拉框(64) = 202，
    // 该宽度同时用于容纳第二行的五个格式按钮；移动端隐藏字体下拉框后不再等于第一行内容宽度
    const double firstRowWidth = 202.0;

    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 第一行：字体选择（仅桌面端）、字号选择
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (showFontDropdown) ...[
              // 字体选择下拉框
              _buildFontDropdown(context, target: target),
              const SizedBox(width: 8),
            ],
            // 字号选择下拉框
            _buildFontSizeDropdown(context, target: target),
          ],
        ),
        const SizedBox(height: 6),
        // 第二行：颜色、加粗、斜体、下划线、更多（两端对齐）
        SizedBox(
          width: firstRowWidth,
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              // 颜色选择图标
              _wrapDisabled(_buildColorButton(context), limitedFormat),
              _wrapDisabled(
                ToggleToolButton(
                  icon: Icons.format_bold_rounded,
                  tooltip: '加粗',
                  initialValue: SettingsService.instance.isBold,
                  onChanged: (value) {
                    SettingsService.instance.updateIsBold(value);
                  },
                ),
                limitedFormat,
              ),
              _wrapDisabled(
                ToggleToolButton(
                  icon: Icons.format_italic_rounded,
                  tooltip: '斜体',
                  initialValue: SettingsService.instance.isItalic,
                  onChanged: (value) {
                    SettingsService.instance.updateIsItalic(value);
                  },
                ),
                limitedFormat,
              ),
              _wrapDisabled(
                ToggleToolButton(
                  icon: Icons.format_underlined_rounded,
                  tooltip: '下划线',
                  initialValue: SettingsService.instance.isUnderline,
                  onChanged: (value) {
                    SettingsService.instance.updateIsUnderline(value);
                  },
                ),
                limitedFormat,
              ),
              _wrapDisabled(
                SmallToolbarButton(
                  key: _formatButtonKey,
                  icon: Icons.more_horiz_rounded,
                  tooltip: '更多格式',
                  height: 32,
                  isMenuOpen: _isFormatCardOpen,
                  onPressed: _showFormatCard,
                ),
                limitedFormat,
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 在「更多格式」按钮下方弹出标题格式卡片
  Future<void> _showFormatCard() async {
    final box = _formatButtonKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;

    final Rect anchorRect = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _isFormatCardOpen = true);
    await ChapterTitleFormatPanel.show(context: context, anchorRect: anchorRect);
    if (!mounted) return;
    setState(() => _isFormatCardOpen = false);
  }

  /// 根据禁用状态包装组件
  ///
  /// 禁用时拦截指针事件并降低不透明度
  Widget _wrapDisabled(Widget child, bool disabled) {
    if (!disabled) return child;
    return IgnorePointer(
      child: Opacity(opacity: 0.38, child: child),
    );
  }

  /// 构建字体选择下拉框
  ///
  /// 顶部置顶一个"默认"选项，选择后恢复为系统默认字体
  Widget _buildFontDropdown(BuildContext context, {required _FormatTarget target}) {
    // 在字体列表顶部插入"默认"选项，作为恢复默认字体的入口
    final fontItems = <DropdownItem>[
      DropdownItem(displayText: '默认', value: '__default_font__'),
      ..._fontList,
    ];
    final settings = SettingsService.instance;
    final String currentFamily = switch (target) {
      _FormatTarget.chapter => settings.fontFamily,
      _FormatTarget.outline => settings.outlineFontFamily,
      _FormatTarget.settingGraph => settings.settingGraphFontFamily,
    };

    return CustomDropdown(
      width: 130,
      value: currentFamily,
      items: fontItems,
      onChanged: (value) {
        final font = value == '__default_font__'
            ? settings.defaultFontFamily
            : value;
        _updateFontFamily(target, font);
        // 触发重建，使下拉框显示实际默认字体的名称而非"默认"
        setState(() {});
      },
    );
  }

  /// 构建字号选择下拉框
  ///
  /// 顶部置顶一个"默认"选项，选择后恢复为默认字号
  Widget _buildFontSizeDropdown(BuildContext context, {required _FormatTarget target}) {
    // 生成字号列表，并在顶部插入"默认"选项
    // 大纲与图谱最小字号为10，主编辑器最小字号为5，最大字号均为72
    final minSize = target == _FormatTarget.chapter ? 5 : 10;
    final fontSizeItems = <DropdownItem>[
      DropdownItem(displayText: '默认', value: '__default_size__'),
      ...List.generate(72 - minSize + 1, (index) {
        final size = (index + minSize).toString();
        return DropdownItem(displayText: size, value: size);
      }),
    ];
    final settings = SettingsService.instance;
    final double currentSize = switch (target) {
      _FormatTarget.chapter => settings.fontSize,
      _FormatTarget.outline => settings.outlineFontSize,
      _FormatTarget.settingGraph => settings.settingGraphFontSize,
    };
    return CustomDropdown(
      width: 64,
      value: currentSize.toStringAsFixed(0),
      items: fontSizeItems,
      onChanged: (value) {
        final double size = value == '__default_size__'
            ? switch (target) {
                _FormatTarget.chapter => settings.defaultFontSize,
                _FormatTarget.outline => settings.defaultOutlineFontSize,
                _FormatTarget.settingGraph =>
                  settings.defaultSettingGraphFontSize,
              }
            : (double.tryParse(value) ?? 0);
        if (size <= 0) return;
        _updateFontSize(target, size);
        // 触发重建，使下拉框显示实际默认字号而非"默认"
        setState(() {});
      },
    );
  }

  /// 写入当前编辑器对应的字体名称
  Future<bool> _updateFontFamily(_FormatTarget target, String value) {
    final settings = SettingsService.instance;
    return switch (target) {
      _FormatTarget.chapter => settings.updateFontFamily(value),
      _FormatTarget.outline => settings.updateOutlineFontFamily(value),
      _FormatTarget.settingGraph => settings.updateSettingGraphFontFamily(value),
    };
  }

  /// 写入当前编辑器对应的字号
  Future<bool> _updateFontSize(_FormatTarget target, double value) {
    final settings = SettingsService.instance;
    return switch (target) {
      _FormatTarget.chapter => settings.updateFontSize(value),
      _FormatTarget.outline => settings.updateOutlineFontSize(value),
      _FormatTarget.settingGraph => settings.updateSettingGraphFontSize(value),
    };
  }

  /// 构建颜色选择按钮
  Widget _buildColorButton(BuildContext context) {
    return ColorToolButton(
      tooltip: '字体颜色',
      color: ColorUtils.getFontColorForTheme(context),
      onPressed: () => _showFontColorPicker(context),
    );
  }

  /// 构建功能区（大图标）
  Widget _buildFunctionSection(BuildContext context, {required bool isOutlineTab}) {
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final rightSidebarType = workspaceProvider.rightSidebarType;
    final isRightSidebarExpanded = workspaceProvider.isRightSidebarExpanded;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        LargeToolbarButton(
          icon: Icons.find_replace_rounded,
          label: '查找替换',
          tooltip: '查找替换 ($findReplaceShortcutKeys)',
          onPressed: () {
            context.read<WorkspaceProvider>().toggleFindReplace();
          },
        ),
        const SizedBox(width: 8),
        ToggleLargeToolbarButton(
          icon: Icons.search_rounded,
          label: '全文搜索',
          tooltip: '全文搜索 ($globalSearchShortcutKeys)',
          // 当前侧边栏打开且类型为搜索时显示选中状态
          isSelected: isRightSidebarExpanded && rightSidebarType == RightSidebarType.search,
          onPressed: () {
            context.read<WorkspaceProvider>().toggleRightSidebar(RightSidebarType.search);
          },
        ),
        const SizedBox(width: 8),
        _buildParagraphOrBalanceButton(context, isOutlineTab: isOutlineTab),
        const SizedBox(width: 8),
        ToggleLargeToolbarButton(
          icon: Icons.history_rounded,
          label: '历史版本',
          tooltip: '查看历史版本',
          // 当前侧边栏打开且类型为历史版本时显示选中状态
          isSelected: isRightSidebarExpanded && rightSidebarType == RightSidebarType.history,
          onPressed: () {
            context.read<WorkspaceProvider>().toggleRightSidebar(RightSidebarType.history);
          },
        ),
      ],
    );
  }

  /// 段落整理 / 平衡布局
  ///
  /// 正文编辑器显示可用的段落整理，大纲与设定图谱编辑器置灰，
  /// 大纲切到思维导图后同一位置改为平衡左右布局。
  Widget _buildParagraphOrBalanceButton(BuildContext context, {required bool isOutlineTab}) {
    final workspaceProvider = context.read<WorkspaceProvider>();
    return ValueListenableBuilder<int>(
      valueListenable: workspaceProvider.outlineViewModeNotifier,
      builder: (context, _, _) {
        final tab = workspaceProvider.currentTab;
        final state = tab?.editorKey.currentState;
        final OutlineEditorState? outlineState = state is OutlineEditorState ? state : null;
        // 大纲与设定图谱均不支持段落整理
        final bool unsupported = isOutlineTab || tab?.type == EditorTabType.settingGraph;
        if (isOutlineTab && outlineState != null && outlineState.viewMode == OutlineViewMode.mindMap) {
          return LargeToolbarButton(
            icon: Icons.balance,
            label: '平衡布局',
            tooltip: '按两侧高度重新分配一级主题',
            onPressed: outlineState.rebalanceMindMap,
          );
        }
        return LargeToolbarButton(
          icon: Icons.format_align_left_rounded,
          label: '段落整理',
          tooltip: tab?.type == EditorTabType.settingGraph
              ? '设定图谱不支持段落整理'
              : isOutlineTab
              ? '大纲编辑器不支持段落整理'
              : '根据排版设置一键整理段落',
          onPressed: unsupported ? null : () => _handleFormatParagraph(context),
          enabled: !unsupported,
        );
      },
    );
  }

  /// 构建设置图标区（开关式大图标，点击切换右侧边栏）
  Widget _buildSettingsSection(BuildContext context) {
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final rightSidebarType = workspaceProvider.rightSidebarType;
    final isRightSidebarExpanded = workspaceProvider.isRightSidebarExpanded;

    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ToggleLargeToolbarButton(
          icon: Icons.space_dashboard_outlined,
          label: '布局',
          tooltip: '布局设置',
          // 当前侧边栏打开且类型为布局时显示选中状态
          isSelected: isRightSidebarExpanded && rightSidebarType == RightSidebarType.layout,
          onPressed: () {
            context.read<WorkspaceProvider>().toggleRightSidebar(RightSidebarType.layout);
          },
        ),
        const SizedBox(width: 8),
        ToggleLargeToolbarButton(
          icon: Icons.format_line_spacing,
          label: '排版',
          tooltip: '排版设置',
          // 当前侧边栏打开且类型为排版时显示选中状态
          isSelected: isRightSidebarExpanded && rightSidebarType == RightSidebarType.typeset,
          onPressed: () {
            context.read<WorkspaceProvider>().toggleRightSidebar(RightSidebarType.typeset);
          },
        ),
        const SizedBox(width: 8),
        ToggleLargeToolbarButton(
          icon: Icons.tune_rounded,
          label: '其他',
          tooltip: '其他设置',
          // 当前侧边栏打开且类型为其他时显示选中状态
          isSelected: isRightSidebarExpanded && rightSidebarType == RightSidebarType.other,
          onPressed: () {
            context.read<WorkspaceProvider>().toggleRightSidebar(RightSidebarType.other);
          },
        ),
      ],
    );
  }

  /// 构建工具区
  Widget _buildToolsSection(BuildContext context) {
    final workspaceProvider = context.watch<WorkspaceProvider>();
    final rightSidebarType = workspaceProvider.rightSidebarType;
    final isRightSidebarExpanded = workspaceProvider.isRightSidebarExpanded;

    return ToggleLargeToolbarButton(
      icon: Icons.build_circle_outlined,
      label: '工具',
      tooltip: '工具',
      // 当前侧边栏打开且类型为工具时显示选中状态
      isSelected: isRightSidebarExpanded && rightSidebarType == RightSidebarType.tools,
      onPressed: () {
        context.read<WorkspaceProvider>().toggleRightSidebar(RightSidebarType.tools);
      },
    );
  }

  /// 处理段落整理操作
  ///
  /// 对当前编辑器中的文本进行格式化
  void _handleFormatParagraph(BuildContext context) {
    final workspaceProvider = context.read<WorkspaceProvider>();
    final currentTab = workspaceProvider.currentTab;
    if (currentTab == null || currentTab.textController == null) return;

    final textController = currentTab.textController!;
    final String currentText = textController.text;
    if (currentText.isEmpty) return;

    final String formattedText = ParagraphFormatter.formatText(currentText);
    if (formattedText == currentText) return;

    // 程序化改写全文，不产生编辑事件
    NovelEditorState.runSilently(() {
      textController.text = formattedText;
      textController.selection = CodeLineSelectionUtils.collapsedSelection(formattedText, 0);
    });

    // 标记为已修改
    if (!currentTab.isModified) {
      currentTab.isModified = true;
      workspaceProvider.notifyTabModified(currentTab.id);
    }

    // 更新字数统计
    currentTab.updateWordCount();
    workspaceProvider.notifyWordCountUpdated();

    // 触发自动保存
    workspaceProvider.triggerAutoSave();
  }

  /// 显示正文字体颜色选择器对话框
  void _showFontColorPicker(BuildContext context) {
    ColorPickerDialog.show(
      context: context,
      title: '选择正文字体颜色',
      initialColorHex: ColorUtils.getFontColorHexForTheme(context),
      onColorSelected: (colorHex) {
        ColorUtils.updateFontColorForTheme(context, colorHex);
        setState(() {});
      },
    );
  }
}
