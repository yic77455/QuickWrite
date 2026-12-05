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

/// 文本输入框的可恢复状态
class SettingGraphTextSnapshot {
  const SettingGraphTextSnapshot({
    required this.text,
    required this.styleRanges,
    required this.headingLevel,
    required this.selection,
  });

  final String text;
  final List<TextStyleRange> styleRanges;
  final int headingLevel;
  final TextSelection selection;
}

class SettingGraphTextUndoEntry {
  SettingGraphTextUndoEntry({required this.before, required this.after})
    : timestamp = DateTime.now();

  final SettingGraphTextSnapshot before;
  SettingGraphTextSnapshot after;
  DateTime timestamp;
}

/// 文本卡片输入框的撤销管理
///
/// 与画布历史分开，只记录卡片内的文本、样式和光标状态，
/// 避免输入框里的撤销退回到画布操作。
class SettingGraphTextUndoManager {
  static const int _maxLevels = 100;
  static const Duration _mergeWindow = Duration(milliseconds: 800);

  final Map<String, List<SettingGraphTextUndoEntry>> _undoStacks = {};
  final Map<String, List<SettingGraphTextUndoEntry>> _redoStacks = {};

  void record(
    String key, {
    required SettingGraphTextSnapshot before,
    required SettingGraphTextSnapshot after,
  }) {
    if (_sameState(before, after)) return;

    final stack = _undoStacks.putIfAbsent(key, () => []);
    final last = stack.isEmpty ? null : stack.last;
    final now = DateTime.now();

    // 连续输入合并为一条，与大纲编辑器保持一致
    final bool merge =
        last != null &&
        now.difference(last.timestamp) < _mergeWindow &&
        last.after.text == before.text &&
        last.after.selection == before.selection &&
        before.selection.isCollapsed &&
        before.text != after.text &&
        last.before.text != last.after.text &&
        (after.text.length - before.text.length) *
                (last.after.text.length - last.before.text.length) >
            0;

    if (merge) {
      last.after = after;
      last.timestamp = now;
    } else {
      stack.add(SettingGraphTextUndoEntry(before: before, after: after));
      if (stack.length > _maxLevels) stack.removeAt(0);
    }
    _redoStacks[key]?.clear();
  }

  SettingGraphTextSnapshot? undo(String key) {
    final stack = _undoStacks[key];
    if (stack == null || stack.isEmpty) return null;
    final entry = stack.removeLast();
    _redoStacks.putIfAbsent(key, () => []).add(entry);
    return _correctUndo(entry);
  }

  SettingGraphTextSnapshot? redo(String key) {
    final stack = _redoStacks[key];
    if (stack == null || stack.isEmpty) return null;
    final entry = stack.removeLast();
    _undoStacks.putIfAbsent(key, () => []).add(entry);
    return _correctRedo(entry);
  }

  /// 撤销折叠光标下的删除时，光标要落在恢复出来的文字末尾，
  /// 否则会停在恢复文字左侧，与正文编辑器的处理保持一致。
  static SettingGraphTextSnapshot _correctUndo(SettingGraphTextUndoEntry entry) {
    final before = entry.before;
    final after = entry.after;
    if (before.selection.isCollapsed && after.text.length < before.text.length) {
      final range = _changedRange(after.text, before.text);
      final int offset = range.end <= range.prefix ? range.prefix : range.end;
      return SettingGraphTextSnapshot(
        text: before.text,
        styleRanges: before.styleRanges,
        headingLevel: before.headingLevel,
        selection: TextSelection.collapsed(offset: offset),
      );
    }
    return before;
  }

  /// 恢复插入文本时光标可能停在新增文字左侧（输入法组合输入尤其明显），
  /// 与大编辑器一样把落后的光标推到新增文字末尾，纯空白插入除外。
  static SettingGraphTextSnapshot _correctRedo(SettingGraphTextUndoEntry entry) {
    final before = entry.before;
    final after = entry.after;
    final TextSelection selection = after.selection;
    if (!selection.isCollapsed || after.text.length <= before.text.length) {
      return after;
    }
    final range = _changedRange(before.text, after.text);
    final String inserted = after.text.substring(range.prefix, range.end);
    if (inserted.isEmpty) return after;
    if (inserted.trim().isEmpty &&
        after.text.length == before.text.length + inserted.length) {
      return after;
    }
    if (selection.baseOffset >= range.end) return after;
    return SettingGraphTextSnapshot(
      text: after.text,
      styleRanges: after.styleRanges,
      headingLevel: after.headingLevel,
      selection: TextSelection.collapsed(offset: range.end),
    );
  }

  /// 以公共前缀和公共后缀定位两段文本的变化区间，end 为相对 after 的结束位置
  static ({int prefix, int end}) _changedRange(String before, String after) {
    final int limit = before.length < after.length ? before.length : after.length;
    int prefix = 0;
    while (prefix < limit &&
        before.codeUnitAt(prefix) == after.codeUnitAt(prefix)) {
      prefix++;
    }
    int suffix = 0;
    while (suffix < limit - prefix &&
        before.codeUnitAt(before.length - suffix - 1) ==
            after.codeUnitAt(after.length - suffix - 1)) {
      suffix++;
    }
    return (prefix: prefix, end: after.length - suffix);
  }

  void clearAll() {
    _undoStacks.clear();
    _redoStacks.clear();
  }

  bool _sameState(
    SettingGraphTextSnapshot before,
    SettingGraphTextSnapshot after,
  ) {
    if (before.text != after.text ||
        before.headingLevel != after.headingLevel ||
        before.selection != after.selection ||
        before.styleRanges.length != after.styleRanges.length) {
      return false;
    }
    for (int i = 0; i < before.styleRanges.length; i++) {
      final a = before.styleRanges[i];
      final b = after.styleRanges[i];
      if (a.start != b.start ||
          a.end != b.end ||
          a.flags.bold != b.flags.bold ||
          a.flags.italic != b.flags.italic ||
          a.flags.underline != b.flags.underline ||
          a.flags.strikethrough != b.flags.strikethrough ||
          a.flags.foregroundColor != b.flags.foregroundColor ||
          a.flags.backgroundColor != b.flags.backgroundColor ||
          a.flags.linkId != b.flags.linkId) {
        return false;
      }
    }
    return true;
  }
}

/// 文本状态变化上报回调
typedef SettingGraphTextUndoRecorder =
    void Function(
      SettingGraphTextSnapshot before,
      SettingGraphTextSnapshot after,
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
    this.onUndo,
    this.onRedo,
    this.onRecordSnapshot,
    this.restoreState,
    this.historyVersion = 0,
  });

  final GraphNode node;
  final Color textColor;
  final Color hintColor;
  final ScrollController scrollController;
  final SettingGraphTextChanged? onChanged;
  final VoidCallback? onEditBegin;
  final VoidCallback? onEditEnd;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final SettingGraphTextUndoRecorder? onRecordSnapshot;
  final SettingGraphTextSnapshot? restoreState;
  final int historyVersion;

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
  late TextSelection _lastSelection;
  late SettingGraphTextSnapshot _lastSnapshot;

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
    _lastSelection = _controller.selection.isValid
        ? _controller.selection
        : TextSelection.collapsed(offset: _lastText.length);
    _lastSnapshot = _currentSnapshot();
    _controller.addListener(_handleControllerChanged);
    _focusNode.onKeyEvent = _handleKeyEvent;
    _focusNode.addListener(_handleFocusChanged);
  }

  /// 光标移动也要更新快照，否则下一次编辑记录的起始选区是旧的
  void _handleControllerChanged() {
    // 文字变化由 onChanged 统一记录，此处只处理单纯的光标移动
    if (_controller.text != _lastSnapshot.text) return;
    final selection = _controller.selection;
    if (!selection.isValid || selection == _lastSelection) return;
    _lastSelection = selection;
    _lastSnapshot = _currentSnapshot();
  }

  SettingGraphTextSnapshot _currentSnapshot() => SettingGraphTextSnapshot(
    text: _controller.text,
    styleRanges: List.of(_controller.styleRanges),
    headingLevel: _headingLevel,
    selection: _lastSelection,
  );

  void _recordSnapshot(SettingGraphTextSnapshot after) {
    widget.onRecordSnapshot?.call(_lastSnapshot, after);
    _lastSnapshot = after;
  }

  /// 文本卡片的格式快捷键，与大纲编辑器保持一致
  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool isCommand = keyboard.isControlPressed || keyboard.isMetaPressed;
    final bool isAlt = keyboard.isAltPressed;
    final LogicalKeyboardKey key = event.logicalKey;

    // 撤销/恢复交给卡片自己的文本历史，不回退画布操作
    if (isCommand && !isAlt && key == LogicalKeyboardKey.keyZ) {
      if (keyboard.isShiftPressed) {
        widget.onRedo?.call();
      } else {
        widget.onUndo?.call();
      }
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed &&
        !isAlt &&
        key == LogicalKeyboardKey.keyY) {
      widget.onRedo?.call();
      return KeyEventResult.handled;
    }

    // Tab 只插入缩进，不切换焦点
    if (!isCommand && !isAlt && key == LogicalKeyboardKey.tab) {
      _insertTab();
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;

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
    final SettingGraphTextSnapshot? restore = widget.restoreState;
    if (restore != null && !identical(restore, oldWidget.restoreState)) {
      _applyRestore(restore);
      return;
    }
    // 图谱历史回退后即使输入框仍有焦点也要同步
    if (widget.historyVersion != oldWidget.historyVersion) {
      _syncFromNode();
      return;
    }
    if (identical(oldWidget.node, widget.node) || _focusNode.hasFocus) return;
    _syncFromNode();
  }

  /// 应用撤销/恢复得到的文本状态，并还原光标
  void _applyRestore(SettingGraphTextSnapshot state) {
    _lastText = state.text;
    _headingLevel = state.headingLevel;
    _lastSelection = state.selection;
    _lastSnapshot = state;
    _controller.value = TextEditingValue(
      text: state.text,
      selection: state.selection,
      composing: TextRange.empty,
    );
    _controller.styleRanges = List.of(state.styleRanges);
    if (mounted) setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_controller.selection != state.selection) {
        _controller.selection = state.selection;
      }
    });
  }

  @override
  void dispose() {
    if (_focusNode.hasFocus) widget.onEditEnd?.call();
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _controller.removeListener(_handleControllerChanged);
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
      final int caret = _controller.selection.isValid
          ? _controller.selection.baseOffset.clamp(0, text.length)
          : text.length;
      _controller.value = TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: caret),
      );
    }
    _controller.styleRanges = ranges;
    _lastSelection = _controller.selection.isValid
        ? _controller.selection
        : TextSelection.collapsed(offset: text.length);
    _lastSnapshot = _currentSnapshot();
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
    _lastSelection = selection;
    _recordSnapshot(
      SettingGraphTextSnapshot(
        text: value,
        styleRanges: List.of(ranges),
        headingLevel: _headingLevel,
        selection: selection,
      ),
    );
    _notifyChanged(ranges);
  }

  void _insertTab() {
    final TextEditingValue value = _controller.value;
    final TextSelection selection = value.selection;
    if (!selection.isValid) return;
    final int start = selection.start;
    final int end = selection.end;
    _controller.value = value.copyWith(
      text: '${value.text.substring(0, start)}\t${value.text.substring(end)}',
      selection: TextSelection.collapsed(offset: start + 1),
      composing: TextRange.empty,
    );
    _handleTextChanged(_controller.text);
  }

  void _notifyChanged(List<TextStyleRange> ranges) {
    widget.onChanged?.call(_controller.text, ranges, _headingLevel);
  }

  void _setHeadingLevel(int level) {
    if (!mounted || _headingLevel == level) return;
    setState(() => _headingLevel = level);
    _recordSnapshot(
      SettingGraphTextSnapshot(
        text: _controller.text,
        styleRanges: List.of(_controller.styleRanges),
        headingLevel: level,
        selection: _lastSelection,
      ),
    );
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
    _recordSnapshot(
      SettingGraphTextSnapshot(
        text: _controller.text,
        styleRanges: List.of(ranges),
        headingLevel: _headingLevel,
        selection: _lastSelection,
      ),
    );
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
        strictDoubleTap: true,
        style: settingGraphTextStyle(
          TextStyle(
            color: widget.textColor,
            height: _lineHeight,
          ),
          fontSize: outlineHeadingFontSize(_baseFontSize, _headingLevel),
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
          hintStyle: settingGraphTextStyle(
            TextStyle(color: widget.hintColor),
            fontSize: _baseFontSize,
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
