import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_markdown_preview.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_node.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_search.dart';
import 'package:quick_write/pages/workspace/editor/utils/outline_shortcut_keys.dart';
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
    return _correctUndoCursor(entry);
  }

  SettingGraphTextSnapshot? redo(String key) {
    final List<SettingGraphTextUndoEntry>? stack = _redoStacks[key];
    if (stack == null || stack.isEmpty) return null;
    final SettingGraphTextUndoEntry entry = stack.removeLast();
    _undoStacks.putIfAbsent(key, () => []).add(entry);
    return _correctRedoCursor(entry);
  }

  /// 撤销删除后光标落在恢复文字末尾，与大纲/正文编辑器一致
  static SettingGraphTextSnapshot _correctUndoCursor(
    SettingGraphTextUndoEntry entry,
  ) {
    final SettingGraphTextSnapshot before = entry.before;
    final SettingGraphTextSnapshot after = entry.after;
    if (before.selection.isCollapsed &&
        after.text.length < before.text.length) {
      final ({int prefix, int end}) range = _changedRange(
        after.text,
        before.text,
      );
      final int offset = range.end <= range.prefix ? range.prefix : range.end;
      return SettingGraphTextSnapshot(
        text: before.text,
        selection: TextSelection.collapsed(offset: offset),
      );
    }
    return before;
  }

  /// 恢复插入后光标落后于新增文字时推到末尾，避免停在文字前面
  static SettingGraphTextSnapshot _correctRedoCursor(
    SettingGraphTextUndoEntry entry,
  ) {
    final SettingGraphTextSnapshot before = entry.before;
    final SettingGraphTextSnapshot after = entry.after;
    final TextSelection selection = after.selection;
    if (!selection.isCollapsed || after.text.length <= before.text.length) {
      return after;
    }
    final ({int prefix, int end}) range = _changedRange(
      before.text,
      after.text,
    );
    final String inserted = after.text.substring(range.prefix, range.end);
    if (inserted.isEmpty) return after;
    if (inserted.trim().isEmpty &&
        after.text.length == before.text.length + inserted.length) {
      return after;
    }
    if (selection.baseOffset >= range.end) return after;
    return SettingGraphTextSnapshot(
      text: after.text,
      selection: TextSelection.collapsed(offset: range.end),
    );
  }

  static ({int prefix, int end}) _changedRange(String before, String after) {
    final int limit = before.length < after.length
        ? before.length
        : after.length;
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
    this.contentPadding = EdgeInsets.zero,
    this.searchHit,
    this.onChanged,
    this.onEditBegin,
    this.onEditEnd,
    this.onUndo,
    this.onRedo,
    this.onRecordSnapshot,
    this.restoreState,
    this.historyVersion = 0,
    this.editable = true,
  });

  final GraphNode node;
  final Color textColor;
  final Color hintColor;
  final ScrollController scrollController;
  final EdgeInsetsGeometry contentPadding;

  /// 查找或全文搜索命中，用于高亮并滚动到关键词
  final SettingGraphSearchHit? searchHit;

  final SettingGraphTextChanged? onChanged;
  final VoidCallback? onEditBegin;
  final VoidCallback? onEditEnd;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final SettingGraphTextUndoRecorder? onRecordSnapshot;
  final SettingGraphTextSnapshot? restoreState;
  final int historyVersion;

  /// false 时只允许预览与选中，不进入输入态
  final bool editable;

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
  final GlobalKey<SettingGraphMarkdownPreviewState> _previewKey =
      GlobalKey<SettingGraphMarkdownPreviewState>();
  late String _lastText;
  late TextSelection _lastSelection;
  late SettingGraphTextSnapshot _lastSnapshot;
  bool _isEditing = false;
  bool _suppressChange = false;
  int? _pendingPreviewSourceOffset;
  bool _restorePreviewPending = false;

  /// 桌面端预览区的双击识别
  Offset? _lastPreviewTapPosition;
  DateTime? _lastPreviewTapAt;
  Offset? _previewPointerDownPosition;

  @override
  void initState() {
    super.initState();
    _lastText = settingGraphNodeContentMarkdown(widget.node);
    _controller = TextEditingController(text: _lastText);
    _lastSelection = TextSelection.collapsed(offset: 0);
    _lastSnapshot = SettingGraphTextSnapshot(
      text: _lastText,
      selection: _lastSelection,
    );
    _controller.addListener(_handleControllerChanged);
    _focusNode.onKeyEvent = _handleKeyEvent;
    _focusNode.addListener(_handleFocusChanged);
    ContextMenu.showingListenable.addListener(_handleContextMenuChanged);
    if (widget.searchHit != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _revealSearchHit();
      });
    }
  }

  @override
  void didUpdateWidget(covariant SettingGraphTextContent oldWidget) {
    super.didUpdateWidget(oldWidget);
    final bool hitChanged = !identical(widget.searchHit, oldWidget.searchHit);
    final SettingGraphTextSnapshot? restore = widget.restoreState;
    if (restore != null && !identical(restore, oldWidget.restoreState)) {
      _applyRestore(restore);
      return;
    }
    if (widget.historyVersion != oldWidget.historyVersion) {
      _syncFromNode();
      if (hitChanged) _revealSearchHit();
      return;
    }
    if (!identical(oldWidget.node, widget.node) && !_focusNode.hasFocus) {
      _syncFromNode();
    }
    if (hitChanged) _revealSearchHit();
  }

  @override
  void dispose() {
    if (_isEditing) widget.onEditEnd?.call();
    ContextMenu.showingListenable.removeListener(_handleContextMenuChanged);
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
      if (!widget.editable) {
        _focusNode.unfocus();
        return;
      }
      widget.onEditBegin?.call();
      return;
    }
    // 右键菜单会把焦点从输入框移走，菜单关闭后再把焦点还回来
    if (ContextMenu.showingListenable.value || ContextMenu.wasJustClosed()) {
      return;
    }
    _exitEditing();
  }

  void _handleContextMenuChanged() {
    if (!widget.editable || ContextMenu.showingListenable.value) return;
    if (_isEditing && mounted && !_focusNode.hasFocus) {
      _focusNode.requestFocus();
    }
  }

  void _exitEditing() {
    if (!_isEditing) return;
    _pendingPreviewSourceOffset = _controller.selection.isValid
        ? _controller.selection.baseOffset
        : _controller.text.length;
    _restorePreviewPending = true;
    if (mounted) setState(() => _isEditing = false);
    widget.onEditEnd?.call();
  }

  void _finishEditing() {
    if (!_isEditing) return;
    _focusNode.unfocus();
    if (_isEditing) _exitEditing();
  }

  void _startEditing() => _startEditingAt(null);

  void _startEditingAt(int? offset) {
    if (!widget.editable || _isEditing) return;
    setState(() => _isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.editable || !_focusNode.canRequestFocus) return;
      _focusNode.requestFocus();
      final int desired = offset ?? _lastSelection.baseOffset;
      final int caret = desired.clamp(0, _controller.text.length);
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

  /// 在预览文本中高亮关键词，并滚动到首次出现处
  void _revealSearchHit() {
    final SettingGraphSearchHit? hit = widget.searchHit;
    if (hit == null || hit.field != SettingGraphSearchField.textContent) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isEditing) return;
      final double? localY = _previewKey.currentState?.highlightLocalY(
        widget.searchHit?.occurrence ?? 0,
      );
      if (localY != null) _scrollToLocalY(localY);
    });
  }

  /// 让预览中的源码位置尽量落在视口中间
  void _scrollToSourceOffset(int sourceOffset) {
    final double? localY = _previewKey.currentState?.localYForSourceOffset(
      sourceOffset,
    );
    if (localY != null) _scrollToLocalY(localY);
  }

  /// 让预览中的局部纵坐标尽量落在视口中间
  ///
  /// [localY] 是内容内坐标，不需要再叠加当前滚动量。
  void _scrollToLocalY(double localY) {
    final ScrollController scroll = widget.scrollController;
    if (!scroll.hasClients) return;
    final double top = widget.contentPadding
        .resolve(Directionality.of(context))
        .top;
    final double target = localY + top - scroll.position.viewportDimension / 2;
    scroll.jumpTo(target.clamp(0.0, scroll.position.maxScrollExtent));
  }

  /// 只记录左键按下点，拖动与滚动不参与双击判断
  void _handlePreviewPointerDown(PointerDownEvent event) {
    _previewPointerDownPosition = (event.buttons & kPrimaryButton) == 0
        ? null
        : event.position;
  }

  void _handlePreviewPointerUp(PointerUpEvent event) {
    final Offset? downPosition = _previewPointerDownPosition;
    _previewPointerDownPosition = null;
    if (downPosition == null) return;
    if ((event.position - downPosition).distance > 8) return;

    final DateTime now = DateTime.now();
    final DateTime? last = _lastPreviewTapAt;
    final Offset? lastPosition = _lastPreviewTapPosition;
    if (last != null &&
        lastPosition != null &&
        now.difference(last) <= kDoubleTapTimeout &&
        (event.position - lastPosition).distance <= 16) {
      _lastPreviewTapAt = null;
      _lastPreviewTapPosition = null;
      _startEditingAt(_previewKey.currentState?.sourceOffsetAt(event.position));
      return;
    }
    _lastPreviewTapAt = now;
    _lastPreviewTapPosition = event.position;
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    final bool isCommand = keyboard.isControlPressed || keyboard.isMetaPressed;
    final bool isAlt = keyboard.isAltPressed;
    final LogicalKeyboardKey key = event.logicalKey;

    if (isCommand && key == LogicalKeyboardKey.enter) {
      _finishEditing();
      return KeyEventResult.handled;
    }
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
      // Alt+R/O/Y/G/C/B/P：插入字体颜色
      final Color? foreground = OutlineShortcutKeys.foregroundColor(key);
      if (foreground != null) {
        _insertColorMarkup(color: foreground, isForeground: true);
        return KeyEventResult.handled;
      }
    }
    if (isCommand && isAlt) {
      // Ctrl/Cmd+Alt+R/O/Y/G/C/B/P：插入字底颜色
      final Color? background = OutlineShortcutKeys.backgroundColor(key);
      if (background != null) {
        _insertColorMarkup(color: background, isForeground: false);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _insertColorMarkup({required Color color, required bool isForeground}) {
    final String hex = ColorUtils.toHex(color);
    final String property = isForeground ? 'color' : 'background-color';
    _insertMarkup('<span style="$property:$hex">', '</span>', '文字');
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
      if (_restorePreviewPending) {
        _restorePreviewPending = false;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final int? sourceOffset = _pendingPreviewSourceOffset;
          if (sourceOffset != null) _scrollToSourceOffset(sourceOffset);
        });
      }
      final Widget preview = SingleChildScrollView(
        controller: widget.scrollController,
        padding: widget.contentPadding,
        child: SettingGraphMarkdownPreview(
          key: _previewKey,
          source: _lastText,
          textColor: widget.textColor,
          hintColor: widget.hintColor,
          highlightKeyword:
              widget.searchHit?.field == SettingGraphSearchField.textContent
              ? widget.searchHit?.keyword
              : null,
          highlightOccurrence: widget.searchHit?.occurrence ?? 0,
          onTapSourceOffset: PlatformCapabilities.isMobile
              ? _startEditingAt
              : null,
        ),
      );
      // 桌面端让单击落在画布上完成选中，双击才进入编辑
      if (PlatformCapabilities.isMobile) {
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _startEditing,
          child: preview,
        );
      }
      return Listener(
        behavior: HitTestBehavior.translucent,
        onPointerDown: _handlePreviewPointerDown,
        onPointerUp: _handlePreviewPointerUp,
        child: preview,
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
            contentPadding: widget.contentPadding,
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
          onChanged: (_) => _handleTextChanged(),
        ),
      ),
    );
  }
}
