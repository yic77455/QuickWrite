import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/persistent_selection.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 大纲节点富文本输入框，供大纲行与导图节点行内编辑共用
class OutlineNodeTextField extends StatefulWidget {
  final OutlineNode node;
  final TextEditingController controller;
  final FocusNode focusNode;
  final ColorScheme colorScheme;

  /// 输入框下方的实际背景色，用于派生可见的光标颜色
  final Color cursorBackgroundColor;
  final double fontSize;
  final double lineHeightFactor;
  final bool readOnly;
  final bool ignorePointer;
  final ValueChanged<String>? onChanged;

  /// 移动端输入法直接提交换行符时触发，用于新建同级节点
  final VoidCallback? onImeNewline;

  /// 移动端输入法一次性提交多行文本时触发（参数为插入的文本）
  final ValueChanged<String>? onMultilineText;

  /// 移动端工具栏粘贴回调，非空时替代输入框默认粘贴
  final VoidCallback? onPaste;
  final ValueChanged<String>? onLinkTap;
  final GlobalKey fieldKey;

  /// 失焦时查询是否保留选区（右键菜单显示期间保留，供剪切、复制与关联使用）
  final bool Function()? persistSelectionOnFocusLoss;

  /// 导图模式传入与预览一致的样式与行数
  final TextStyle? textStyle;
  final StrutStyle? strutStyle;
  final int? maxLines;
  final int? minLines;

  /// 导图模式跳过 InputDecorator，避免主题内边距造成文本偏移
  final bool edgeToEdge;

  const OutlineNodeTextField({
    super.key,
    required this.node,
    required this.controller,
    required this.focusNode,
    required this.colorScheme,
    required this.cursorBackgroundColor,
    required this.fontSize,
    required this.lineHeightFactor,
    required this.readOnly,
    required this.ignorePointer,
    required this.onChanged,
    required this.fieldKey,
    this.onImeNewline,
    this.onMultilineText,
    this.onPaste,
    this.onLinkTap,
    this.persistSelectionOnFocusLoss,
    this.textStyle,
    this.strutStyle,
    this.maxLines,
    this.minLines,
    this.edgeToEdge = false,
  });

  @override
  State<OutlineNodeTextField> createState() => _OutlineNodeTextFieldState();
}

class _OutlineNodeTextFieldState extends State<OutlineNodeTextField> {
  static const double _linkTapSlop = 6.0;

  Offset? _linkPointerDownPosition;
  DateTime? _linkPointerDownTime;
  bool _linkPointerIsPrimary = false;
  bool _isHoveringLink = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  void _onFocusChanged() {
    if (widget.focusNode.hasFocus || (widget.persistSelectionOnFocusLoss?.call() ?? false)) return;
    final offset = widget.controller.selection.baseOffset.clamp(0, widget.controller.text.length);
    widget.controller.selection = TextSelection.collapsed(offset: offset);
  }

  /// 帧末再回调，避免在输入法更新编辑值的过程中改动节点结构
  void _handleImeNewline() {
    final VoidCallback? onImeNewline = widget.onImeNewline;
    if (onImeNewline == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) onImeNewline();
    });
  }

  void _handleLinkPointerDown(PointerDownEvent event) {
    if (widget.onLinkTap == null) return;
    _linkPointerDownPosition = event.position;
    _linkPointerDownTime = DateTime.now();
    _linkPointerIsPrimary = event.buttons == kPrimaryButton || event.kind == PointerDeviceKind.touch;
  }

  void _handleLinkPointerUp(PointerUpEvent event) {
    final Offset? downPosition = _linkPointerDownPosition;
    final DateTime? downTime = _linkPointerDownTime;
    _linkPointerDownPosition = null;
    _linkPointerDownTime = null;
    final ValueChanged<String>? onLinkTap = widget.onLinkTap;
    if (onLinkTap == null || !_linkPointerIsPrimary || downPosition == null || downTime == null) return;
    if (DateTime.now().difference(downTime).inMilliseconds > 300) return;
    if ((event.position - downPosition).distance > _linkTapSlop) return;

    final renderEditable = findPersistentRenderEditable(widget.fieldKey);
    if (renderEditable == null || !renderEditable.attached) return;
    final span = widget.node.linkSpanAt(renderEditable.getPositionForPoint(event.position).offset);
    if (span == null) return;

    widget.controller.selection = TextSelection.collapsed(offset: span.end);
    onLinkTap(span.linkId);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final selection = widget.controller.selection;
      if (!selection.isValid || !selection.isCollapsed) return;
      final current = widget.node.linkSpanAt(selection.start);
      if (current == null || selection.start == current.start) return;
      widget.controller.selection = TextSelection.collapsed(offset: current.end);
    });
  }

  void _handleLinkHover(PointerHoverEvent event) {
    if (widget.onLinkTap == null) {
      if (_isHoveringLink) setState(() => _isHoveringLink = false);
      return;
    }
    final renderEditable = findPersistentRenderEditable(widget.fieldKey);
    if (renderEditable == null || !renderEditable.attached) return;
    final hovering = widget.node.linkSpanAt(renderEditable.getPositionForPoint(event.position).offset) != null;
    if (hovering != _isHoveringLink) setState(() => _isHoveringLink = hovering);
  }

  void _handleLinkHoverExit(PointerExitEvent event) {
    if (_isHoveringLink) setState(() => _isHoveringLink = false);
  }

  @override
  Widget build(BuildContext context) {
    final Color selectionColor = ColorUtils.getSelectionColorOn(widget.cursorBackgroundColor, widget.colorScheme);
    return IgnorePointer(
      ignoring: widget.ignorePointer,
      child: ImeCursorFixerWrapper(
        controller: widget.controller,
        focusNode: widget.focusNode,
        child: DefaultSelectionStyle.merge(
          selectionColor: selectionColor,
          child: MouseRegion(
            opaque: false,
            onHover: _handleLinkHover,
            onExit: _handleLinkHoverExit,
            child: Listener(
              onPointerDown: _handleLinkPointerDown,
              onPointerUp: _handleLinkPointerUp,
              child: ScrollConfiguration(
                behavior: widget.edgeToEdge
                    ? const _NoScrollbarBehavior()
                    : ScrollConfiguration.of(context),
                child: QwTextField(
                  key: widget.fieldKey,
                  controller: widget.controller,
                  focusNode: widget.focusNode,
                  readOnly: widget.readOnly,
                  mouseCursor: _isHoveringLink ? SystemMouseCursors.click : SystemMouseCursors.text,
                  maxLines: widget.maxLines,
                  minLines: widget.minLines ?? 1,
                  strutStyle: widget.strutStyle,
                  style: widget.textStyle ??
                      TextStyle(
                        fontFamily: SettingsService.instance.outlineFontFamily,
                        fontSize: widget.fontSize,
                        height: widget.lineHeightFactor,
                        color: widget.node.foregroundColor ?? widget.colorScheme.onSurface,
                      ),
                  decoration: widget.edgeToEdge
                      ? null
                      : const InputDecoration(
                          border: InputBorder.none,
                          focusedBorder: InputBorder.none,
                          enabledBorder: InputBorder.none,
                          filled: false,
                          isCollapsed: true,
                          isDense: true,
                        ),
                  cursorColor: ColorUtils.getCursorColorOn(widget.cursorBackgroundColor, widget.colorScheme),
                  selectionColor: selectionColor,
                  scrollPadding: EdgeInsets.zero,
                  selectAllOnFocus: false,
                  scrollPhysics: widget.maxLines != null ? const NeverScrollableScrollPhysics() : null,
                  selectionControls: Theme.of(context).platform == TargetPlatform.android
                      ? outlineNodeSelectionControls
                      : null,
                  contextMenuBuilder: PlatformCapabilities.isMobile
                      ? _buildMobileSelectionToolbar
                      : (context, editableTextState) => const SizedBox.shrink(),
                  onChanged: widget.onChanged,
                  inputFormatters: widget.onImeNewline == null && widget.onMultilineText == null
                      ? null
                      : <TextInputFormatter>[
                          _ImeNewlineFormatter(
                            _handleImeNewline,
                            onMultilineText: widget.onMultilineText,
                          ),
                        ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildMobileSelectionToolbar(BuildContext context, EditableTextState editableTextState) {
    final bool hasSelection =
        editableTextState.textEditingValue.selection.isValid &&
        !editableTextState.textEditingValue.selection.isCollapsed;
    return AdaptiveTextSelectionToolbar.buttonItems(
      anchors: editableTextState.contextMenuAnchors,
      buttonItems: [
        if (!widget.readOnly && hasSelection)
          ContextMenuButtonItem(
            type: ContextMenuButtonType.cut,
            onPressed: () => editableTextState.cutSelection(SelectionChangedCause.toolbar),
          ),
        if (hasSelection)
          ContextMenuButtonItem(
            type: ContextMenuButtonType.copy,
            onPressed: () => editableTextState.copySelection(SelectionChangedCause.toolbar),
          ),
        if (!widget.readOnly)
          ContextMenuButtonItem(
            type: ContextMenuButtonType.paste,
            onPressed: () {
              final VoidCallback? onPaste = widget.onPaste;
              if (onPaste != null) {
                editableTextState.hideToolbar();
                onPaste();
              } else {
                editableTextState.pasteText(SelectionChangedCause.toolbar);
              }
            },
          ),
        ContextMenuButtonItem(
          type: ContextMenuButtonType.selectAll,
          onPressed: () => editableTextState.selectAll(SelectionChangedCause.toolbar),
        ),
      ],
    );
  }
}

/// 拦截移动端输入法直接提交的换行与多行文本，避免换行符留在节点文本内。
class _ImeNewlineFormatter extends TextInputFormatter {
  _ImeNewlineFormatter(this._onNewline, {this.onMultilineText});

  final VoidCallback _onNewline;
  final ValueChanged<String>? onMultilineText;

  @override
  TextEditingValue formatEditUpdate(TextEditingValue oldValue, TextEditingValue newValue) {
    if (!PlatformCapabilities.isMobile) return newValue;
    final int prefix = _commonPrefix(oldValue.text, newValue.text);
    final int suffix = _commonSuffix(oldValue.text, newValue.text, prefix);
    final String inserted = newValue.text.substring(prefix, newValue.text.length - suffix);
    final String normalized = inserted.replaceAll('\r\n', '\n').replaceAll('\r', '\n');

    if (normalized == '\n') {
      final String text = newValue.text.substring(0, prefix) + newValue.text.substring(prefix + inserted.length);
      _onNewline();
      return TextEditingValue(
        text: text,
        selection: TextSelection.collapsed(offset: prefix),
        composing: TextRange.empty,
      );
    }

    final ValueChanged<String>? onMultilineText = this.onMultilineText;
    if (onMultilineText != null && normalized.contains('\n')) {
      // 多行内容不写入当前节点，保持原光标选区并在帧末拆分为节点
      WidgetsBinding.instance.addPostFrameCallback((_) => onMultilineText(inserted));
      return oldValue;
    }
    return newValue;
  }

  static int _commonPrefix(String a, String b) {
    final int limit = a.length < b.length ? a.length : b.length;
    int i = 0;
    while (i < limit && a[i] == b[i]) {
      i++;
    }
    return i;
  }

  static int _commonSuffix(String a, String b, int prefix) {
    final int limitA = a.length - prefix;
    final int limitB = b.length - prefix;
    final int limit = limitA < limitB ? limitA : limitB;
    int i = 0;
    while (i < limit && a[a.length - 1 - i] == b[b.length - 1 - i]) {
      i++;
    }
    return i;
  }
}

/// 导图编辑框不显示滚动条
class _NoScrollbarBehavior extends MaterialScrollBehavior {
  const _NoScrollbarBehavior();

  @override
  Widget buildScrollbar(BuildContext context, Widget child, ScrollableDetails details) => child;
}

/// Android 上折叠光标不显示拖动手柄
class _OutlineNodeSelectionControls extends MaterialTextSelectionControls with TextSelectionHandleControls {
  @override
  Widget buildHandle(BuildContext context, TextSelectionHandleType type, double textHeight, [VoidCallback? onTap]) {
    if (type == TextSelectionHandleType.collapsed) return const SizedBox.shrink();
    return super.buildHandle(context, type, textHeight, onTap);
  }
}

final TextSelectionControls outlineNodeSelectionControls = _OutlineNodeSelectionControls();
