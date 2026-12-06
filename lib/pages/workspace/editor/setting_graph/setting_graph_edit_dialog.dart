import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/clean_scroll.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'setting_graph_text_editor.dart';

/// 在弹窗中编辑文本卡片或注释内容
Future<void> showSettingGraphEditDialog({
  required BuildContext context,
  required String title,
  required String initialText,
  required ValueChanged<String> onChanged,
  String hintText = '输入文本内容',
  bool markdown = true,
  int? initialOffset,
  ValueChanged<int>? onClosed,
}) {
  return showDialogBase<void>(
    context: context,
    title: title,
    titleIcon: Icons.edit_note_rounded,
    width: 480,
    height: 460,
    content: _SettingGraphEditDialogContent(
      initialText: initialText,
      hintText: hintText,
      markdown: markdown,
      initialOffset: initialOffset,
      onClosed: onClosed,
      onChanged: onChanged,
    ),
  );
}

class _SettingGraphEditDialogContent extends StatefulWidget {
  const _SettingGraphEditDialogContent({
    required this.initialText,
    required this.hintText,
    required this.markdown,
    required this.initialOffset,
    required this.onClosed,
    required this.onChanged,
  });

  final String initialText;
  final String hintText;
  final bool markdown;

  /// 打开时光标所在的源码偏移，为空时定位到开头
  final int? initialOffset;

  /// 关闭时回传光标偏移，供预览态定位
  final ValueChanged<int>? onClosed;
  final ValueChanged<String> onChanged;

  @override
  State<_SettingGraphEditDialogContent> createState() =>
      _SettingGraphEditDialogContentState();
}

class _SettingGraphEditDialogContentState
    extends State<_SettingGraphEditDialogContent> {
  static const String _undoKey = 'dialog';

  late final TextEditingController _controller;
  final FocusNode _focusNode = FocusNode(debugLabel: 'SettingGraphEditDialog');
  final ScrollController _scrollController = ScrollController();
  final GlobalKey _editKey = GlobalKey();
  final SettingGraphTextUndoManager _undoManager =
      SettingGraphTextUndoManager();
  late SettingGraphTextSnapshot _snapshot;
  bool _suppressChange = false;

  @override
  void initState() {
    super.initState();
    final int caret = (widget.initialOffset ?? 0).clamp(
      0,
      widget.initialText.length,
    );
    _controller = TextEditingController(text: widget.initialText);
    final TextSelection selection = TextSelection.collapsed(offset: caret);
    _controller.selection = selection;
    _snapshot = SettingGraphTextSnapshot(
      text: widget.initialText,
      selection: selection,
    );
    _controller.addListener(_handleControllerChanged);
    _focusNode.onKeyEvent = _handleKeyEvent;
    if (widget.initialOffset != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        // 等输入框完成聚焦与布局后再把光标所在行移到视口中间
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          centerSettingGraphCaret(
            editKey: _editKey,
            scroll: _scrollController,
            caret: caret,
          );
        });
      });
    }
  }

  @override
  void dispose() {
    final TextSelection selection = _controller.selection;
    final int caret = selection.isValid
        ? selection.extentOffset
        : _controller.text.length;
    widget.onClosed?.call(caret);
    _scrollController.dispose();
    _focusNode.dispose();
    _controller.removeListener(_handleControllerChanged);
    _controller.dispose();
    super.dispose();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    return SettingGraphTextShortcuts.handle(
      event: event,
      controller: _controller,
      onChanged: _handleTextChanged,
      onClose: _close,
      onUndo: _undo,
      onRedo: _redo,
      markdown: widget.markdown,
    );
  }

  void _close() => Navigator.of(context).pop();

  /// 只改光标时同步快照，让撤销回到正确位置
  void _handleControllerChanged() {
    if (_suppressChange) return;
    if (_controller.text != _snapshot.text) return;
    final TextSelection selection = _controller.selection;
    if (!selection.isValid || selection == _snapshot.selection) return;
    _snapshot = SettingGraphTextSnapshot(
      text: _snapshot.text,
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
    _undoManager.record(_undoKey, before: _snapshot, after: after);
    _snapshot = after;
    widget.onChanged(text);
  }

  void _undo() {
    final SettingGraphTextSnapshot? state = _undoManager.undo(_undoKey);
    if (state != null) _applySnapshot(state);
  }

  void _redo() {
    final SettingGraphTextSnapshot? state = _undoManager.redo(_undoKey);
    if (state != null) _applySnapshot(state);
  }

  void _applySnapshot(SettingGraphTextSnapshot state) {
    _suppressChange = true;
    _controller.value = TextEditingValue(
      text: state.text,
      selection: state.selection,
      composing: TextRange.empty,
    );
    _suppressChange = false;
    _snapshot = state;
    widget.onChanged(state.text);
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Padding(
      // 右侧只留出滚动条区域，文本宽度与无滚动条时一致
      padding: const EdgeInsets.fromLTRB(20, 4, 4, 20),
      child: MediaQuery.removePadding(
        context: context,
        removeTop: true,
        removeBottom: true,
        removeLeft: true,
        removeRight: true,
        child: Scrollbar(
          controller: _scrollController,
          thickness: editorScrollbarThickness,
          radius: Radius.circular(editorScrollbarThickness / 2),
          // 移动端默认把滚动条当作纯指示器，显式开启拖动交互
          interactive: PlatformCapabilities.isMobile ? true : null,
          child: ScrollConfiguration(
            behavior: CleanEditorScrollBehavior(),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Expanded(
                  child: SettingGraphEditField(
                    editKey: _editKey,
                    controller: _controller,
                    focusNode: _focusNode,
                    scrollController: _scrollController,
                    textColor: colorScheme.onSurface,
                    hintColor: colorScheme.onSurfaceVariant.withValues(
                      alpha: 0.5,
                    ),
                    expands: true,
                    autofocus: true,
                    hintText: widget.hintText,
                    onChanged: _handleTextChanged,
                  ),
                ),
                // 独立命中区，避免滚动条手势被输入框抢走
                const SizedBox(
                  width: 16,
                  child: Listener(
                    behavior: HitTestBehavior.opaque,
                    child: SizedBox.expand(),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
