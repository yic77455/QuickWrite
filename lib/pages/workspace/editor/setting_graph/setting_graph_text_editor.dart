import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_markdown_preview.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_node.dart';
import 'package:quick_write/shared/widgets/context_menu.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 文本卡片内容变化回调
typedef SettingGraphTextChanged = void Function(String markdown);

/// 文本输入框的可恢复状态
class SettingGraphTextSnapshot {
  const SettingGraphTextSnapshot({required this.text, required this.selection});

  final String text;
  final TextSelection selection;
}

class SettingGraphTextUndoEntry {
  SettingGraphTextUndoEntry({required this.before, required this.after})
    : timestamp = DateTime.now();

  final SettingGraphTextSnapshot before;
  SettingGraphTextSnapshot after;
  DateTime timestamp;
}

/// 卡片内的 Markdown 文本撤销栈，与画布历史分开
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
    if (before.text == after.text && before.selection == after.selection) {
      return;
    }
    final List<SettingGraphTextUndoEntry> stack = _undoStacks.putIfAbsent(
      key,
      () => [],
    );
    final SettingGraphTextUndoEntry? last = stack.isEmpty ? null : stack.last;
    final DateTime now = DateTime.now();
    final bool merge =
        last != null &&
        now.difference(last.timestamp) < _mergeWindow &&
        last.after.text == before.text &&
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
    final List<SettingGraphTextUndoEntry>? stack = _undoStacks[key];
    if (stack == null || stack.isEmpty) return null;
    final SettingGraphTextUndoEntry entry = stack.removeLast();
    _redoStacks.putIfAbsent(key, () => []).add(entry);
    return entry.before;
  }

  SettingGraphTextSnapshot? redo(String key) {
    final List<SettingGraphTextUndoEntry>? stack = _redoStacks[key];
    if (stack == null || stack.isEmpty) return null;
    final SettingGraphTextUndoEntry entry = stack.removeLast();
    _undoStacks.putIfAbsent(key, () => []).add(entry);
    return entry.after;
  }

  void clearAll() {
    _undoStacks.clear();
    _redoStacks.clear();
  }
}

/// 文本状态变化上报回调
typedef SettingGraphTextUndoRecorder =
    void Function(
      SettingGraphTextSnapshot before,
      SettingGraphTextSnapshot after,
    );

/// 文本卡片：编辑态显示 Markdown 原文，非编辑态显示带样式的预览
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

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode(debugLabel: 'SettingGraphText');
  final GlobalKey _editKey = GlobalKey();
  late String _lastText;
  late TextSelection _lastSelection;
  late SettingGraphTextSnapshot _lastSnapshot;
  bool _isEditing = false;
  bool _suppressChange = false;

  @override
  void initState() {
    super.initState();
    _lastText = settingGraphNodeContentMarkdown(widget.node);
    _controller = TextEditingController(text: _lastText);
    _lastSelection = TextSelection.collapsed(offset: _lastText.length);
    _lastSnapshot = SettingGraphTextSnapshot(
      text: _lastText,
      selection: _lastSelection,
    );
    _controller.addListener(_handleControllerChanged);
    _focusNode.onKeyEvent = _handleKeyEvent;
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant SettingGraphTextContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final SettingGraphTextSnapshot? restore = widget.restoreState;
    if (restore != null && !identical(restore, oldWidget.restoreState)) {
      _applyRestore(restore);
      return;
    }
    if (widget.historyVersion != oldWidget.historyVersion) {
      _syncFromNode();
      return;
    }
    if (identical(oldWidget.node, widget.node) || _focusNode.hasFocus) return;
    _syncFromNode();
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

  void _syncFromNode() {
    final String text = settingGraphNodeContentMarkdown(widget.node);
    _lastText = text;
    if (_controller.text != text) {
      _setValue(text, TextSelection.collapsed(offset: text.length));
    }
    _lastSelection = _controller.selection.isValid
        ? _controller.selection
        : TextSelection.collapsed(offset: text.length);
    _lastSnapshot = SettingGraphTextSnapshot(
      text: text,
      selection: _lastSelection,
    );
    if (mounted) setState(() {});
  }

  void _applyRestore(SettingGraphTextSnapshot state) {
    _lastText = state.text;
    _lastSelection = state.selection;
    _lastSnapshot = state;
    _setValue(state.text, state.selection);
    if (mounted) setState(() {});
  }

  void _setValue(String text, TextSelection selection) {
    _suppressChange = true;
    _controller.value = TextEditingValue(
      text: text,
      selection: selection,
      composing: TextRange.empty,
    );
    _suppressChange = false;
  }

  void _handleControllerChanged() {
    if (_suppressChange) return;
    if (_controller.text != _lastSnapshot.text) return;
    final TextSelection selection = _controller.selection;
    if (!selection.isValid || selection == _lastSelection) return;
    _lastSelection = selection;
    _lastSnapshot = SettingGraphTextSnapshot(
      text: _lastText,
      selection: selection,
    );
  }

  void _handleTextChanged() {
    if (_suppressChange) return;
    final String text = _controller.text;
    final TextSelection selection = _controller.selection.isValid
        ? _controller.selection
        : TextSelection.collapsed(offset: text.length);
    final SettingGraphTextSnapshot after = SettingGraphTextSnapshot(
      text: text,
      selection: selection,
    );
    _lastText = text;
    _lastSelection = selection;
    widget.onRecordSnapshot?.call(_lastSnapshot, after);
    _lastSnapshot = after;
    widget.onChanged?.call(text);
  }

  void _handleFocusChanged() {
    if (_focusNode.hasFocus) {
      widget.onEditBegin?.call();
      return;
    }
    if (mounted) setState(() => _isEditing = false);
    widget.onEditEnd?.call();
  }

  void _startEditing() {
    if (_isEditing) return;
    setState(() => _isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focusNode.canRequestFocus) return;
      _focusNode.requestFocus();
      _controller.selection = TextSelection.collapsed(
        offset: _controller.text.length,
      );
    });
  }

  void _startEditingAt(int offset) {
    if (_isEditing) return;
    setState(() => _isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_focusNode.canRequestFocus) return;
      _focusNode.requestFocus();
      final int caret = offset.clamp(0, _controller.text.length);
      _controller.selection = TextSelection.collapsed(offset: caret);
      _lastSelection = _controller.selection;
      _lastSnapshot = SettingGraphTextSnapshot(
        text: _controller.text,
        selection: _lastSelection,
      );
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _centerCaretInViewport(caret);
      });
    });
  }

  /// 让光标所在行尽量落在视口中间
  void _centerCaretInViewport(int caret) {
    final ScrollController scroll = widget.scrollController;
    if (!scroll.hasClients) return;
    final BuildContext? editContext = _editKey.currentContext;
    if (editContext == null) return;
    final RenderBox? root = editContext.findRenderObject() as RenderBox?;
    if (root == null) return;
    final RenderEditable? editable = _findRenderEditable(root);
    if (editable == null) return;

    final Rect caretRect = editable.getLocalRectForCaret(
      TextPosition(offset: caret),
    );
    // getLocalRectForCaret 已含绘制偏移，需补回当前滚动量才是内容坐标
    final double viewport = scroll.position.viewportDimension;
    final double target = scroll.offset + caretRect.center.dy - viewport / 2;
    final double max = scroll.position.maxScrollExtent;
    scroll.jumpTo(target.clamp(0.0, max));
  }

  RenderEditable? _findRenderEditable(RenderObject node) {
    if (node is RenderEditable) return node;
    RenderEditable? found;
    node.visitChildren((RenderObject child) {
      found ??= _findRenderEditable(child);
    });
    return found;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool isCommand = keyboard.isControlPressed || keyboard.isMetaPressed;
    final bool isAlt = keyboard.isAltPressed;
    final LogicalKeyboardKey key = event.logicalKey;

    if (isCommand && !isAlt && key == LogicalKeyboardKey.keyZ) {
      if (keyboard.isShiftPressed) {
        widget.onRedo?.call();
      } else {
        widget.onUndo?.call();
      }
      return KeyEventResult.handled;
    }
    if (keyboard.isControlPressed && !isAlt && key == LogicalKeyboardKey.keyY) {
      widget.onRedo?.call();
      return KeyEventResult.handled;
    }
    if (!isCommand && !isAlt && key == LogicalKeyboardKey.tab) {
      _insertMarkup('  ', '', '  ');
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent) return KeyEventResult.ignored;

    if (isCommand && !isAlt) {
      if (key == LogicalKeyboardKey.keyB) {
        _insertMarkup('**', '**', '粗体');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyI) {
        _insertMarkup('*', '*', '斜体');
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.keyK) {
        _insertMarkup('[', '](https://)', '链接文字');
        return KeyEventResult.handled;
      }
    }
    if (isAlt && !isCommand) {
      final int? level = switch (key) {
        LogicalKeyboardKey.digit1 => 1,
        LogicalKeyboardKey.digit2 => 2,
        LogicalKeyboardKey.digit3 => 3,
        _ => null,
      };
      if (level != null) {
        _prefixLine('${'#' * level} ');
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _insertMarkup(String before, String after, String placeholder) {
    final TextSelection selection = _controller.selection;
    if (!selection.isValid) return;
    final int start = selection.start;
    final int end = selection.end;
    final String selected = start == end
        ? placeholder
        : _controller.text.substring(start, end);
    final String inserted = '$before$selected$after';
    _setValue(
      '${_controller.text.substring(0, start)}$inserted${_controller.text.substring(end)}',
      TextSelection.collapsed(offset: start + before.length + selected.length),
    );
    _handleTextChanged();
  }

  void _prefixLine(String prefix) {
    final TextSelection selection = _controller.selection;
    if (!selection.isValid) return;
    final String text = _controller.text;
    final int lineStart =
        (selection.start > 0
            ? text.lastIndexOf('\n', selection.start - 1)
            : -1) +
        1;
    if (text.substring(lineStart).startsWith(prefix)) return;
    _setValue(
      '${text.substring(0, lineStart)}$prefix${text.substring(lineStart)}',
      TextSelection.collapsed(
        offset: (selection.start + prefix.length).clamp(
          0,
          text.length + prefix.length,
        ),
      ),
    );
    _handleTextChanged();
  }

  @override
  Widget build(BuildContext context) {
    if (!_isEditing) {
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _startEditing,
        child: SingleChildScrollView(
          controller: widget.scrollController,
          child: SettingGraphMarkdownPreview(
            source: _lastText,
            textColor: widget.textColor,
            hintColor: widget.hintColor,
            onTapSourceOffset: _startEditingAt,
          ),
        ),
      );
    }
    return ImeCursorFixerWrapper(
      controller: _controller,
      focusNode: _focusNode,
      child: KeyedSubtree(
        key: _editKey,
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
            TextStyle(color: widget.textColor, height: _lineHeight),
            fontSize: _baseFontSize,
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
            hintText: '输入 Markdown',
            hintStyle: settingGraphTextStyle(
              TextStyle(color: widget.hintColor),
              fontSize: _baseFontSize,
            ),
          ),
          onChanged: (_) => _handleTextChanged(),
          contextMenuBuilder: (context, editableTextState) =>
              _SettingGraphMarkdownMenu(
                editableTextState: editableTextState,
                editor: this,
              ),
        ),
      ),
    );
  }

  List<ContextMenuItem> _buildMenuItems(EditableTextState state) => [
    ContextMenuItem(
      labelText: '粗体',
      icon: Icons.format_bold,
      onTap: () => _insertMarkup('**', '**', '粗体'),
    ),
    ContextMenuItem(
      labelText: '斜体',
      icon: Icons.format_italic,
      onTap: () => _insertMarkup('*', '*', '斜体'),
    ),
    ContextMenuItem(
      labelText: '行内代码',
      icon: Icons.code,
      onTap: () => _insertMarkup('`', '`', '代码'),
    ),
    ContextMenuItem(
      labelText: '链接',
      icon: Icons.link,
      onTap: () => _insertMarkup('[', '](https://)', '链接文字'),
    ),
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
  ];
}

class _SettingGraphMarkdownMenu extends StatefulWidget {
  const _SettingGraphMarkdownMenu({
    required this.editableTextState,
    required this.editor,
  });

  final EditableTextState editableTextState;
  final _SettingGraphTextContentState editor;

  @override
  State<_SettingGraphMarkdownMenu> createState() =>
      _SettingGraphMarkdownMenuState();
}

class _SettingGraphMarkdownMenuState extends State<_SettingGraphMarkdownMenu> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final EditableTextState state = widget.editableTextState;
      ContextMenu.showMenuAt(
        context: context,
        position: state.contextMenuAnchors.primaryAnchor,
        showIcons: true,
        fontSize: 13,
        menuItems: widget.editor._buildMenuItems(state),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
