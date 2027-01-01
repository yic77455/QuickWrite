import 'dart:math' as math;
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/services/font_service.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/mobile_layout.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/right_sidebar_widgets.dart';
import 'package:quick_write/shared/dialogs/color_picker_dialog.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 移动端格式卡片作用的编辑器
enum MobileFormatTarget { chapter, outline, settingGraph }

/// 移动端格式设置卡片
///
/// 由顶部操作栏的格式入口在操作栏下方弹出，每个设置项独占一行，
/// 正文提供字体、字号、样式（字体颜色、加粗、斜体、下划线），
/// 标题提供字号、对齐方式与颜色。样式与颜色按钮复用桌面端工具栏的按钮组件。
/// 当前标签页为大纲或设定图谱时，仅字体与字号作用于对应字体设置，其余设置项不可用
class MobileFormatCard extends StatefulWidget {
  /// 卡片最大宽度
  static const double maxWidth = SettingsCard.maxWidth;

  /// 横屏下的卡片最大宽度（正文与标题左右两栏）
  static const double landscapeMaxWidth = 440;

  /// 卡片与屏幕左右边缘的最小留白
  static const double screenMargin = SettingsCard.screenMargin;

  /// 按屏幕方向取卡片最大宽度
  static double maxWidthFor(BuildContext context) =>
      PlatformCapabilities.isMobile && MobileLayout.isLandscape(context) ? landscapeMaxWidth : maxWidth;

  /// 字体与字号作用的编辑器
  final MobileFormatTarget target;

  /// 卡片的最大高度
  ///
  /// 由弹出方按操作栏下方的屏幕剩余空间给出，内容超出该高度时转为内部纵向滚动，
  /// 避免横屏等纵向空间紧张的场景下设置项被截断
  final double maxHeight;

  const MobileFormatCard({super.key, required this.target, required this.maxHeight});

  @override
  State<MobileFormatCard> createState() => _MobileFormatCardState();
}

class _MobileFormatCardState extends State<MobileFormatCard> {
  /// 下拉框宽度
  static const double _dropdownWidth = 130;

  /// 字体下拉框中「选择字体文件」选项的值，用于与真实字体名区分
  static const String _pickFontValue = '__pick_font__';

  /// 字号下拉框中「默认」选项的值，用于与真实字号区分
  static const String _defaultSizeValue = '__default_size__';

  /// 字体下拉框的重建标记，用于在选择「选择字体文件」后强制重建下拉框
  int _fontDropdownNonce = 0;

  @override
  Widget build(BuildContext context) {
    final bool landscape = PlatformCapabilities.isMobile && MobileLayout.isLandscape(context);
    return SettingsCard(
      width: landscape
          ? math.min(
              MobileFormatCard.maxWidthFor(context),
              MediaQuery.sizeOf(context).width - MobileFormatCard.screenMargin * 2,
            )
          : null,
      maxHeight: widget.maxHeight,
      child: ListenableBuilder(
        // 监听设置变化，使各设置项始终回显当前设置
        listenable: SettingsService.instance,
        builder: (context, _) => landscape ? _buildLandscapeContent(context) : _buildPortraitContent(context),
      ),
    );
  }

  /// 竖向排列的正文与标题设置项
  Widget _buildPortraitContent(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ..._buildTextGroup(context),
        SettingsCard.divider(context),
        ..._buildTitleGroup(context),
      ],
    );
  }

  /// 左右两栏并排的正文与标题设置项
  Widget _buildLandscapeContent(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _buildTextGroup(context),
          ),
        ),
        const SizedBox(width: 20),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: _buildTitleGroup(context),
          ),
        ),
      ],
    );
  }

  /// 正文设置项
  List<Widget> _buildTextGroup(BuildContext context) {
    return [
      SettingsCard.groupLabel(context, '正文'),
      const SizedBox(height: SettingsCard.labelSpacing),
      SettingsCard.settingRow(
        context,
        icon: Icons.text_fields_rounded,
        label: '字体',
        control: _buildFontDropdown(),
      ),
      const SizedBox(height: SettingsCard.rowSpacing),
      SettingsCard.settingRow(
        context,
        icon: Icons.format_size_rounded,
        label: '字号',
        control: _buildFontSizeDropdown(),
      ),
      const SizedBox(height: SettingsCard.rowSpacing),
      _wrapDisabled(_buildStyleRow()),
    ];
  }

  /// 标题设置项
  List<Widget> _buildTitleGroup(BuildContext context) {
    return [
      SettingsCard.groupLabel(context, '标题'),
      const SizedBox(height: SettingsCard.labelSpacing),
      _wrapDisabled(
        SettingsCard.settingRow(
          context,
          icon: Icons.format_size_rounded,
          label: '字号',
          control: _buildTitleFontSizeDropdown(),
        ),
      ),
      const SizedBox(height: SettingsCard.rowSpacing),
      _wrapDisabled(
        SettingsCard.settingRow(
          context,
          icon: Icons.format_align_left_rounded,
          label: '对齐',
          control: _buildTitleAlignmentControl(),
        ),
      ),
      const SizedBox(height: SettingsCard.rowSpacing),
      _wrapDisabled(_buildTitleColorRow()),
    ];
  }

  /// 当前标签页是否只支持字体与字号
  bool get _limitedFormat => widget.target != MobileFormatTarget.chapter;

  /// 按受限标签页的可用性包装设置项
  ///
  /// 大纲与设定图谱下仅字体与字号生效，其余设置项拦截点击并降低不透明度
  Widget _wrapDisabled(Widget child) {
    if (!_limitedFormat) return child;
    return IgnorePointer(
      child: Opacity(opacity: 0.38, child: child),
    );
  }

  /// 当前生效的字体
  String get _currentFontFamily {
    final settings = SettingsService.instance;
    return switch (widget.target) {
      MobileFormatTarget.chapter => settings.fontFamily,
      MobileFormatTarget.outline => settings.outlineFontFamily,
      MobileFormatTarget.settingGraph => settings.settingGraphFontFamily,
    };
  }

  /// 当前生效的字号
  String get _currentFontSize {
    final settings = SettingsService.instance;
    final double size = switch (widget.target) {
      MobileFormatTarget.chapter => settings.fontSize,
      MobileFormatTarget.outline => settings.outlineFontSize,
      MobileFormatTarget.settingGraph => settings.settingGraphFontSize,
    };
    return size.toStringAsFixed(0);
  }

  /// 构建字体下拉框（默认 + 已导入字体 + 选择字体文件）
  Widget _buildFontDropdown() {
    return CustomDropdown(
      // 通过重建标记，使「选择字体文件」后下拉框回退显示当前字体
      key: ValueKey('mobile-font-$_fontDropdownNonce'),
      width: _dropdownWidth,
      height: 36,
      value: _currentFontFamily,
      items: [
        // 顶部的「默认」项，用于恢复系统默认字体
        DropdownItem(displayText: '默认', value: SettingsService.instance.defaultFontFamily),
        ...FontService().userFonts.map(
              (font) => DropdownItem(displayText: font.displayName, value: font.fontFamily),
            ),
        const DropdownItem(displayText: '选择字体文件…', value: _pickFontValue),
      ],
      onChanged: _onFontChanged,
    );
  }

  /// 构建正文字号下拉框（默认 + 连续字号）
  Widget _buildFontSizeDropdown() {
    return CustomDropdown(
      width: _dropdownWidth,
      height: 36,
      value: _currentFontSize,
      items: _buildSizeItems(minSize: _limitedFormat ? 10 : 5),
      onChanged: _onFontSizeChanged,
    );
  }

  /// 构建标题字号下拉框（默认 + 连续字号）
  Widget _buildTitleFontSizeDropdown() {
    return CustomDropdown(
      width: _dropdownWidth,
      height: 36,
      value: SettingsService.instance.chapterTitleFontSize.toStringAsFixed(0),
      items: _buildSizeItems(minSize: 12, maxSize: 48),
      onChanged: _onTitleFontSizeChanged,
    );
  }

  /// 构建标题对齐方式分段选择器（居中 / 向左）
  Widget _buildTitleAlignmentControl() {
    // 向左对齐位于分段选择器的第二个选项
    final bool isLeftAligned = SettingsService.instance.isChapterTitleLeftAligned;
    return SizedBox(
      width: _dropdownWidth,
      child: SegmentedControl(
        labels: const ['居中', '向左'],
        selectedIndex: isLeftAligned ? 1 : 0,
        height: 32,
        onChanged: (index) => SettingsService.instance.updateChapterTitleAlignment(index == 1),
      ),
    );
  }

  /// 构建字号选项（默认 + [minSize] 到 [maxSize] 的连续整数字号）
  List<DropdownItem> _buildSizeItems({required int minSize, int maxSize = 72}) {
    return [
      const DropdownItem(displayText: '默认', value: _defaultSizeValue),
      ...List.generate(maxSize - minSize + 1, (index) {
        final size = (index + minSize).toString();
        return DropdownItem(displayText: size, value: size);
      }),
    ];
  }

  /// 处理字体选择
  Future<void> _onFontChanged(String value) async {
    if (value == _pickFontValue) {
      await _pickFontFile();
      return;
    }
    await _updateFontFamily(value);
  }

  /// 处理正文字号选择
  Future<void> _onFontSizeChanged(String value) async {
    final settings = SettingsService.instance;
    final double size = value == _defaultSizeValue
        ? switch (widget.target) {
            MobileFormatTarget.chapter => settings.defaultFontSize,
            MobileFormatTarget.outline => settings.defaultOutlineFontSize,
            MobileFormatTarget.settingGraph =>
              settings.defaultSettingGraphFontSize,
          }
        : (double.tryParse(value) ?? 0);
    if (size <= 0) return;
    await _updateFontSize(size);
  }

  /// 写入当前编辑器对应的字体名称
  Future<bool> _updateFontFamily(String value) {
    final settings = SettingsService.instance;
    return switch (widget.target) {
      MobileFormatTarget.chapter => settings.updateFontFamily(value),
      MobileFormatTarget.outline => settings.updateOutlineFontFamily(value),
      MobileFormatTarget.settingGraph =>
        settings.updateSettingGraphFontFamily(value),
    };
  }

  /// 写入当前编辑器对应的字号
  Future<bool> _updateFontSize(double value) {
    final settings = SettingsService.instance;
    return switch (widget.target) {
      MobileFormatTarget.chapter => settings.updateFontSize(value),
      MobileFormatTarget.outline => settings.updateOutlineFontSize(value),
      MobileFormatTarget.settingGraph => settings.updateSettingGraphFontSize(value),
    };
  }

  /// 处理标题字号选择
  Future<void> _onTitleFontSizeChanged(String value) async {
    final settings = SettingsService.instance;
    final double size = value == _defaultSizeValue
        ? settings.defaultChapterTitleFontSize
        : (double.tryParse(value) ?? 0);
    if (size <= 0) return;

    await settings.updateChapterTitleFontSize(size);
  }

  /// 唤起系统文件选择器导入字体文件并应用到当前编辑器
  Future<void> _pickFontFile() async {
    // 先重建下拉框，避免其把「选择字体文件」当作已选项停留在触发器上
    setState(() => _fontDropdownNonce++);

    FilePickerResult? result;
    try {
      result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: const ['ttf', 'otf', 'ttc'],
      );
    } catch (e) {
      if (mounted) SnackBarService.show(context, '无法打开文件选择器');
      return;
    }

    final path = result?.files.single.path;
    if (path == null) return; // 用户取消了选择

    final info = await FontService().importFontFile(path);
    if (!mounted) return;
    if (info == null) {
      SnackBarService.show(context, '字体文件无法解析，请更换字体文件');
      return;
    }

    await _updateFontFamily(info.fontFamily);
  }

  /// 构建正文样式按钮行（字体颜色、加粗、斜体、下划线）
  ///
  /// 复用桌面端工具栏的按钮组件，四个按钮等距铺满整行
  Widget _buildStyleRow() {
    final settings = SettingsService.instance;
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        ColorToolButton(
          tooltip: '字体颜色',
          color: ColorUtils.getFontColorForTheme(context),
          onPressed: _showFontColorPicker,
        ),
        ToggleToolButton(
          icon: Icons.format_bold_rounded,
          tooltip: '加粗',
          isSelected: settings.isBold,
          onChanged: (value) => settings.updateIsBold(value),
        ),
        ToggleToolButton(
          icon: Icons.format_italic_rounded,
          tooltip: '斜体',
          isSelected: settings.isItalic,
          onChanged: (value) => settings.updateIsItalic(value),
        ),
        ToggleToolButton(
          icon: Icons.format_underlined_rounded,
          tooltip: '下划线',
          isSelected: settings.isUnderline,
          onChanged: (value) => settings.updateIsUnderline(value),
        ),
      ],
    );
  }

  /// 构建标题颜色行（设置名称 + 颜色色块）
  Widget _buildTitleColorRow() {
    return ColorSettingRow(
      icon: Icons.color_lens_outlined,
      label: '颜色',
      color: ColorUtils.getChapterTitleColorForTheme(context),
      padding: const EdgeInsets.symmetric(vertical: 8),
      onTap: _showTitleColorPicker,
    );
  }

  /// 打开正文字体颜色选择器
  void _showFontColorPicker() {
    ColorPickerDialog.show(
      context: context,
      title: '选择正文字体颜色',
      initialColorHex: ColorUtils.getFontColorHexForTheme(context),
      onColorSelected: (colorHex) => ColorUtils.updateFontColorForTheme(context, colorHex),
    );
  }

  /// 打开章节标题颜色选择器
  void _showTitleColorPicker() {
    ColorPickerDialog.show(
      context: context,
      title: '选择章节标题颜色',
      initialColorHex: ColorUtils.getChapterTitleColorHexForTheme(context),
      onColorSelected: (colorHex) => ColorUtils.updateChapterTitleColorForTheme(context, colorHex),
    );
  }
}
