import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/services/cache_services/custom_color_cache_service.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import 'package:quick_write/core/utils/text_style_range.dart';
import 'package:quick_write/pages/workspace/editor/utils/outline_shortcut_keys.dart';
import 'package:quick_write/pages/workspace/editor/utils/outline_text_style.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_palette.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_swatch_menu.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_editor_widgets.dart';
import 'package:quick_write/shared/widgets/context_menu.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'setting_graph_node.dart';

/// 文本卡片内容变化回调
typedef SettingGraphTextChanged =
    void Function(
      String text,
      List<TextStyleRange> styleRanges,
      int headingLevel,
    );

/// 文本卡片的富文本输入区
class SettingGraphTextContent extends StatefulWidget {
  const SettingGraphTextContent({
    super.key,
    required this.node,
    required this.textColor,
    required this.hintColor,
    required this.scrollController,
    this.onChanged,
    this.onEditBegin,
    this.onEditEnd,
  });

  final GraphNode node;
  final Color textColor;
  final Color hintColor;
  final ScrollController scrollController;
  final SettingGraphTextChanged? onChanged;
  final VoidCallback? onEditBegin;
  final VoidCallback? onEditEnd;

  @override
  State<SettingGraphTextContent> createState() =>
      _SettingGraphTextContentState();
}

class _SettingGraphTextContentState extends State<SettingGraphTextContent> {
  static const double _baseFontSize = 13;
  static const double _lineHeight = 1.55;

  late final RichTextEditingController _controller;
  final FocusNode _focusNode = FocusNode(debugLabel: 'SettingGraphText');

  late int _headingLevel;
  late String _lastText;

  @override
  void initState() {
    super.initState();
    _lastText = settingGraphNodeContent(widget.node);
    _headingLevel = settingGraphNodeContentHeadingLevel(widget.node);
    _controller = RichTextEditingController(
      text: _lastText,
      styleResolver: defaultStyleResolver,
    );
    _controller.styleRanges = settingGraphNodeContentStyleRanges(widget.node);
    _focusNode.onKeyEvent = _handleKeyEvent;
    _focusNode.addListener(_handleFocusChanged);
  }

  /// 文本卡片的格式快捷键，与大纲编辑器保持一致
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool isCommand = keyboard.isControlPressed || keyboard.isMetaPressed;
    final bool isAlt = keyboard.isAltPressed;
    final LogicalKeyboardKey key = event.logicalKey;
    final TextSelection selection = _controller.selection;

    // Ctrl/Cmd+B / I / U / Enter：加粗、斜体、下划线、删除线
    if (isCommand && !isAlt) {
      if (key == LogicalKeyboardKey.keyB) {
        _toggleStyle(selection, TextStyleFlags.toggleBold);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyI) {
        _toggleStyle(selection, TextStyleFlags.toggleItalic);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyU) {
        _toggleStyle(selection, TextStyleFlags.toggleUnderline);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.enter) {
        _toggleStyle(selection, TextStyleFlags.toggleStrikethrough);
        return KeyEventResult.handled;
      }
    }

    // Alt+数字：标题级别；Alt+字母：字体颜色
    if (isAlt && !isCommand) {
      final int? level = OutlineShortcutKeys.headingLevelFromKey(key);
      if (level != null) {
        _setHeadingLevel(level);
        return KeyEventResult.handled;
      }
      if (OutlineShortcutKeys.isColorLetterKey(key)) {
        _applyColor(
          selection,
          OutlineShortcutKeys.isClearColorKey(key)
              ? null
              : OutlineShortcutKeys.foregroundColor(key),
          foreground: true,
        );
        return KeyEventResult.handled;
      }
    }

    // Ctrl/Cmd+Alt+字母：字底颜色
    if (isCommand && isAlt && OutlineShortcutKeys.isColorLetterKey(key)) {
      _applyColor(
        selection,
        OutlineShortcutKeys.isClearColorKey(key)
            ? null
            : OutlineShortcutKeys.backgroundColor(key),
        foreground: false,
      );
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  @override
  void didUpdateWidget(covariant SettingGraphTextContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (identical(oldWidget.node, widget.node) || _focusNode.hasFocus) return;
    _syncFromNode();
  }

  @override
  void dispose() {
    if (_focusNode.hasFocus) widget.onEditEnd?.call();
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    if (_focusNode.hasFocus) {
      widget.onEditBegin?.call();
    } else {
      widget.onEditEnd?.call();
    }
  }

  /// 外部数据变化时同步到输入框
  void _syncFromNode() {
    final String text = settingGraphNodeContent(widget.node);
    final int headingLevel = settingGraphNodeContentHeadingLevel(widget.node);
    final List<TextStyleRange> ranges = settingGraphNodeContentStyleRanges(
      widget.node,
    );

    _lastText = text;
    _headingLevel = headingLevel;
    if (_controller.text != text) {
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: text.length),
      );
    }
    _controller.styleRanges = ranges;
    if (mounted) setState(() {});
  }

  void _handleTextChanged(String value) {
    final String oldText = _lastText;
    _lastText = value;
    final TextSelection selection = _controller.selection;
    final List<TextStyleRange> ranges = TextStyleRangeUtils.adjustForTextChange(
      _controller.styleRanges,
      oldText,
      value,
      caretOffset: selection.isValid ? selection.baseOffset : null,
    );
    _controller.styleRanges = ranges;
    _notifyChanged(ranges);
  }

  void _notifyChanged(List<TextStyleRange> ranges) {
    widget.onChanged?.call(_controller.text, ranges, _headingLevel);
  }

  void _setHeadingLevel(int level) {
    if (!mounted || _headingLevel == level) return;
    setState(() => _headingLevel = level);
    _notifyChanged(_controller.styleRanges);
  }

  void _toggleStyle(
    TextSelection selection,
    TextStyleFlags Function(TextStyleFlags) toggleFn,
  ) {
    if (!mounted || _controller.text.isEmpty) return;
    final TextStyleFlags dominant = _flagsInSelection(selection);
    final TextStyleFlags target = toggleFn(dominant);
    final bool changedBold = dominant.bold != target.bold;
    final bool changedItalic = dominant.italic != target.italic;
    final bool changedUnderline = dominant.underline != target.underline;
    final bool changedStrike = dominant.strikethrough != target.strikethrough;

    final ({int start, int end}) range = _effectiveRange(selection);
    final List<TextStyleRange> ranges = TextStyleRangeUtils.applyToggle(
      _controller.styleRanges,
      range.start,
      range.end,
      (current) => current.toggle(
        bold: changedBold ? target.bold : null,
        italic: changedItalic ? target.italic : null,
        underline: changedUnderline ? target.underline : null,
        strikethrough: changedStrike ? target.strikethrough : null,
      ),
      _controller.text.length,
    );
    _applyRanges(ranges);
  }

  void _applyColor(
    TextSelection selection,
    Color? color, {
    required bool foreground,
  }) {
    if (!mounted || _controller.text.isEmpty) return;
    final ({int start, int end}) range = _effectiveRange(selection);
    final List<TextStyleRange> ranges = TextStyleRangeUtils.applyToggle(
      _controller.styleRanges,
      range.start,
      range.end,
      (current) => current.copyWith(
        foregroundColor: foreground ? color : null,
        backgroundColor: foreground ? null : color,
        clearForegroundColor: foreground && color == null,
        clearBackgroundColor: !foreground && color == null,
      ),
      _controller.text.length,
    );
    _applyRanges(ranges);
  }

  void _applyRanges(List<TextStyleRange> ranges) {
    _controller.styleRanges = ranges;
    _notifyChanged(ranges);
  }

  /// 有选中文字时作用于选区，否则作用于整段文本
  ({int start, int end}) _effectiveRange(TextSelection selection) {
    if (selection.isValid && !selection.isCollapsed) {
      return (
        start: selection.start.clamp(0, _controller.text.length),
        end: selection.end.clamp(0, _controller.text.length),
      );
    }
    return (start: 0, end: _controller.text.length);
  }

  TextStyleFlags _flagsInSelection(TextSelection selection) {
    final String text = _controller.text;
    if (text.isEmpty) return TextStyleFlags.none;
    if (selection.isValid && !selection.isCollapsed) {
      TextStyleFlags flags = TextStyleFlags.none;
      for (final TextStyleRange range in _controller.styleRanges) {
        if (range.end <= selection.start || range.start >= selection.end) {
          continue;
        }
        flags = flags.merge(range.flags);
      }
      return flags;
    }
    return _flagsAtOffset(
      selection.isValid ? selection.extentOffset : text.length,
    );
  }

  TextStyleFlags _flagsAtOffset(int offset) {
    final String text = _controller.text;
    if (text.isEmpty) return TextStyleFlags.none;
    final int index = offset.clamp(0, text.length - 1);
    for (final TextStyleRange range in _controller.styleRanges) {
      if (index >= range.start && index < range.end) return range.flags;
    }
    return TextStyleFlags.none;
  }

  ({bool isMixed, Color? color}) _colorInSelection(
    TextSelection selection, {
    required bool foreground,
  }) {
    final String text = _controller.text;
    if (text.isEmpty) return (isMixed: false, color: null);

    if (selection.isValid && !selection.isCollapsed) {
      final Set<Color?> colors = {};
      for (final TextStyleRange range in _controller.styleRanges) {
        if (range.end <= selection.start || range.start >= selection.end) {
          continue;
        }
        colors.add(
          foreground
              ? range.flags.foregroundColor
              : range.flags.backgroundColor,
        );
      }
      if (colors.length > 1) return (isMixed: true, color: null);
      return (isMixed: false, color: colors.isEmpty ? null : colors.first);
    }

    final TextStyleFlags flags = _flagsAtOffset(
      selection.isValid ? selection.extentOffset : text.length,
    );
    return (
      isMixed: false,
      color: foreground ? flags.foregroundColor : flags.backgroundColor,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ImeCursorFixerWrapper(
      controller: _controller,
      focusNode: _focusNode,
      child: QwTextField(
        controller: _controller,
        focusNode: _focusNode,
        scrollController: widget.scrollController,
        expands: true,
        maxLines: null,
        minLines: null,
        textAlignVertical: TextAlignVertical.top,
        keyboardType: TextInputType.multiline,
        cursorColor: widget.textColor,
        style: TextStyle(
          color: widget.textColor,
          fontSize: outlineHeadingFontSize(_baseFontSize, _headingLevel),
          height: _lineHeight,
        ),
        decoration: InputDecoration(
          isDense: true,
          filled: false,
          contentPadding: EdgeInsets.zero,
          border: InputBorder.none,
          enabledBorder: InputBorder.none,
          focusedBorder: InputBorder.none,
          disabledBorder: InputBorder.none,
          errorBorder: InputBorder.none,
          focusedErrorBorder: InputBorder.none,
          hintText: '输入文本内容',
          hintStyle: TextStyle(
            fontSize: _baseFontSize,
            color: widget.hintColor,
          ),
        ),
        onChanged: _handleTextChanged,
        contextMenuBuilder: (context, editableTextState) =>
            _SettingGraphTextMenu(
              editableTextState: editableTextState,
              editor: this,
            ),
      ),
    );
  }

  /// 构建富文本右键菜单
  List<ContextMenuItem> _buildMenuItems(TextSelection selection) {
    final TextStyleFlags flags = _flagsInSelection(selection);
    final ({bool isMixed, Color? color}) foreground = _colorInSelection(
      selection,
      foreground: true,
    );
    final ({bool isMixed, Color? color}) background = _colorInSelection(
      selection,
      foreground: false,
    );

    return [
      ContextMenuItem(
        label: HeadingLevelSelector(
          initialLevel: _headingLevel,
          onLevelChanged: _setHeadingLevel,
        ),
        labelPadding: outlineFormatItemPadding,
        enabled: false,
      ),
      ContextMenuItem(
        label: TextStyleToggleRow(
          initialFlags: flags,
          onToggle: (toggle) => _toggleStyle(selection, toggle),
        ),
        labelPadding: outlineFormatItemPadding,
        enabled: false,
      ),
      ContextMenuItem.divider(),
      ContextMenuItem(
        labelText: '字体颜色',
        iconBuilder: (color) => OutlineColorPalette.buildColorBarIcon(
          Icons.format_color_text,
          color,
          Colors.red,
        ),
        children: [
          ContextMenuItem(
            label: OutlineColorSwatchMenu(
              scene: CustomColorCacheService.sceneOutlineFont,
              presetSwatches: [
                for (final color in OutlineColorPalette.colors)
                  (color: color.foreground, name: color.name),
              ],
              pickerInitialColor: widget.textColor,
              currentColor: foreground.color,
              isMixed: foreground.isMixed,
              enabled: true,
              pickerTitle: '自定义字体颜色',
              onSelected: (color) =>
                  _applyColor(selection, color, foreground: true),
            ),
            labelPadding: outlineColorSwatchPadding,
            highlightOnHover: false,
            enabled: false,
          ),
        ],
      ),
      ContextMenuItem(
        labelText: '字底颜色',
        iconBuilder: (color) => OutlineColorPalette.buildColorBarIcon(
          Icons.format_color_fill,
          color,
          Colors.amber,
        ),
        children: [
          ContextMenuItem(
            label: OutlineColorSwatchMenu(
              scene: CustomColorCacheService.sceneOutlineBackground,
              presetSwatches: [
                for (final color in OutlineColorPalette.colors)
                  (color: color.background, name: color.name),
              ],
              pickerInitialColor: Theme.of(context).colorScheme.surface,
              currentColor: background.color,
              isMixed: background.isMixed,
              enabled: true,
              pickerTitle: '自定义字底颜色',
              onSelected: (color) =>
                  _applyColor(selection, color, foreground: false),
            ),
            labelPadding: outlineColorSwatchPadding,
            highlightOnHover: false,
            enabled: false,
          ),
        ],
      ),
    ];
  }
}

/// 富文本输入框的右键菜单承载组件
class _SettingGraphTextMenu extends StatefulWidget {
  const _SettingGraphTextMenu({
    required this.editableTextState,
    required this.editor,
  });

  final EditableTextState editableTextState;
  final _SettingGraphTextContentState editor;

  @override
  State<_SettingGraphTextMenu> createState() => _SettingGraphTextMenuState();
}

class _SettingGraphTextMenuState extends State<_SettingGraphTextMenu> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final TextSelection selection =
          widget.editableTextState.textEditingValue.selection;
      final EditableTextState state = widget.editableTextState;
      ContextMenu.showMenuAt(
        context: context,
        position: state.contextMenuAnchors.primaryAnchor,
        showIcons: true,
        fontSize: 13,
        menuItems: [
          ...widget.editor._buildMenuItems(selection),
          ContextMenuItem.divider(),
          ContextMenuItem(
            labelText: '剪切',
            enabled: state.cutEnabled,
            onTap: () => state.cutSelection(SelectionChangedCause.toolbar),
          ),
          ContextMenuItem(
            labelText: '复制',
            enabled: state.copyEnabled,
            onTap: () => state.copySelection(SelectionChangedCause.toolbar),
          ),
          ContextMenuItem(
            labelText: '粘贴',
            enabled: state.pasteEnabled,
            onTap: () => state.pasteText(SelectionChangedCause.toolbar),
          ),
          ContextMenuItem.divider(),
          ContextMenuItem(
            labelText: '全选',
            enabled: state.selectAllEnabled,
            onTap: () => state.selectAll(SelectionChangedCause.toolbar),
          ),
        ],
      );
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
