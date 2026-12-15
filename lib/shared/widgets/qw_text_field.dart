import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/persistent_selection.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/context_menu.dart';
import 'package:quick_write/shared/widgets/qw_text_field_painter.dart';

Widget _qwDefaultContextMenuBuilder(
  BuildContext context,
  EditableTextState state,
) {
  if (SystemContextMenu.isSupportedByField(state)) {
    return SystemContextMenu.editableText(editableTextState: state);
  }
  if (PlatformCapabilities.isDesktop) {
    return _QwTextContextMenu(state: state);
  }
  return AdaptiveTextSelectionToolbar.editableText(editableTextState: state);
}

/// 桌面端输入框右键菜单，复用应用统一的 ContextMenu 样式
class _QwTextContextMenu extends StatefulWidget {
  const _QwTextContextMenu({required this.state});

  final EditableTextState state;

  @override
  State<_QwTextContextMenu> createState() => _QwTextContextMenuState();
}

class _QwTextContextMenuState extends State<_QwTextContextMenu> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final EditableTextState state = widget.state;
      ContextMenu.showMenuAt(
        context: context,
        position: state.contextMenuAnchors.primaryAnchor,
        fontSize: 13,
        menuItems: [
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

/// 带统一选区与字底色绘制的 TextField 封装
///
/// 内置选区色置透明，改由 [QwTextFieldPainter] 绘制，参数与 TextField 一一对应。
class QwTextField extends StatefulWidget {
  const QwTextField({
    super.key,
    this.groupId = EditableText,
    this.controller,
    this.focusNode,
    this.undoController,
    this.decoration = const InputDecoration(),
    this.keyboardType,
    this.textInputAction,
    this.textCapitalization = TextCapitalization.none,
    this.style,
    this.strutStyle,
    this.textAlign = TextAlign.start,
    this.textAlignVertical,
    this.textDirection,
    this.readOnly = false,
    this.showCursor,
    this.autofocus = false,
    this.statesController,
    this.obscuringCharacter = '•',
    this.obscureText = false,
    this.autocorrect,
    this.smartDashesType,
    this.smartQuotesType,
    this.enableSuggestions = true,
    this.maxLines = 1,
    this.minLines,
    this.expands = false,
    this.maxLength,
    this.maxLengthEnforcement,
    this.onChanged,
    this.onEditingComplete,
    this.onSubmitted,
    this.onAppPrivateCommand,
    this.inputFormatters,
    this.enabled,
    this.ignorePointers,
    this.cursorWidth = 2.0,
    this.cursorHeight,
    this.cursorRadius,
    this.cursorOpacityAnimates,
    this.cursorColor,
    this.cursorErrorColor,
    this.selectionColor,
    this.selectionHeightStyle,
    this.selectionWidthStyle,
    this.keyboardAppearance,
    this.scrollPadding = const EdgeInsets.all(20.0),
    this.dragStartBehavior = DragStartBehavior.start,
    this.enableInteractiveSelection,
    this.selectAllOnFocus,
    this.selectionControls,
    this.onTap,
    this.onTapAlwaysCalled = false,
    this.onTapOutside,
    this.onTapUpOutside,
    this.mouseCursor,
    this.buildCounter,
    this.scrollController,
    this.scrollPhysics,
    this.autofillHints = const <String>[],
    this.contentInsertionConfiguration,
    this.clipBehavior = Clip.hardEdge,
    this.restorationId,
    this.stylusHandwritingEnabled =
        EditableText.defaultStylusHandwritingEnabled,
    this.enableIMEPersonalizedLearning = true,
    this.contextMenuBuilder = _qwDefaultContextMenuBuilder,
    this.canRequestFocus = true,
    this.spellCheckConfiguration,
    this.magnifierConfiguration,
    this.hintLocales,
    this.strictDoubleTap = false,
  });

  final Object groupId;
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final UndoHistoryController? undoController;
  final InputDecoration? decoration;
  final TextInputType? keyboardType;
  final TextInputAction? textInputAction;
  final TextCapitalization textCapitalization;
  final TextStyle? style;
  final StrutStyle? strutStyle;
  final TextAlign textAlign;
  final TextAlignVertical? textAlignVertical;
  final TextDirection? textDirection;
  final bool readOnly;
  final bool? showCursor;
  final bool autofocus;
  final WidgetStatesController? statesController;
  final String obscuringCharacter;
  final bool obscureText;
  final bool? autocorrect;
  final SmartDashesType? smartDashesType;
  final SmartQuotesType? smartQuotesType;
  final bool enableSuggestions;
  final int? maxLines;
  final int? minLines;
  final bool expands;
  final int? maxLength;
  final MaxLengthEnforcement? maxLengthEnforcement;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onEditingComplete;
  final ValueChanged<String>? onSubmitted;
  final AppPrivateCommandCallback? onAppPrivateCommand;
  final List<TextInputFormatter>? inputFormatters;
  final bool? enabled;
  final bool? ignorePointers;
  final double cursorWidth;
  final double? cursorHeight;
  final Radius? cursorRadius;
  final bool? cursorOpacityAnimates;
  final Color? cursorColor;
  final Color? cursorErrorColor;
  final Color? selectionColor;
  final ui.BoxHeightStyle? selectionHeightStyle;
  final ui.BoxWidthStyle? selectionWidthStyle;
  final Brightness? keyboardAppearance;
  final EdgeInsets scrollPadding;
  final DragStartBehavior dragStartBehavior;
  final bool? enableInteractiveSelection;
  final bool? selectAllOnFocus;
  final TextSelectionControls? selectionControls;
  final GestureTapCallback? onTap;
  final bool onTapAlwaysCalled;
  final TapRegionCallback? onTapOutside;
  final TapRegionUpCallback? onTapUpOutside;
  final MouseCursor? mouseCursor;
  final InputCounterWidgetBuilder? buildCounter;
  final ScrollController? scrollController;
  final ScrollPhysics? scrollPhysics;
  final Iterable<String>? autofillHints;
  final ContentInsertionConfiguration? contentInsertionConfiguration;
  final Clip clipBehavior;
  final String? restorationId;
  final bool stylusHandwritingEnabled;
  final bool enableIMEPersonalizedLearning;
  final EditableTextContextMenuBuilder? contextMenuBuilder;
  final bool canRequestFocus;
  final SpellCheckConfiguration? spellCheckConfiguration;
  final TextMagnifierConfiguration? magnifierConfiguration;
  final List<Locale>? hintLocales;

  /// 收紧双击判定：间隔时间短但落点距离远时按单击处理
  final bool strictDoubleTap;

  @override
  State<QwTextField> createState() => _QwTextFieldState();
}

class _QwTextFieldState extends State<QwTextField> {
  final GlobalKey _anchorKey = GlobalKey();
  final QwCaretPainter _caretPainter = QwCaretPainter();
  late final QwTextFieldPainter _painter;

  Offset? _strictTapDown;
  Offset? _lastStrictTapDown;
  DateTime? _lastStrictTapUpAt;
  bool _lastTapWasFar = false;

  FocusNode? _boundFocusNode;
  FocusOnKeyEventCallback? _previousKeyEventCallback;
  TextEditingController? _boundController;

  Color _focusedColor(BuildContext context) =>
      widget.selectionColor ??
      computeFocusedSelectionColor(Theme.of(context).colorScheme);

  Color _unfocusedColor(BuildContext context) =>
      computePersistentSelectionColor(
        context,
        Theme.of(context).colorScheme.primary,
      );

  @override
  void initState() {
    super.initState();
    _painter = QwTextFieldPainter(
      controller: widget.controller,
      focusedColor: Colors.transparent,
      unfocusedColor: Colors.transparent,
      matchColor: Colors.transparent,
      currentMatchColor: Colors.transparent,
      showUnfocusedSelection: ContextMenu.showingListenable.value,
    );
    ContextMenu.showingListenable.addListener(_syncUnfocusedSelection);
    _bindImeBackspacePause();
    _bindImeCompositionListener();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncPainterColors();
  }

  @override
  void didUpdateWidget(covariant QwTextField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      _unbindImeBackspacePause();
      _bindImeBackspacePause();
    }
    if (oldWidget.controller != widget.controller) {
      _unbindImeCompositionListener();
      _bindImeCompositionListener();
    }
    _syncPainterColors();
  }

  void _bindImeBackspacePause() {
    final FocusNode? node = widget.focusNode;
    if (node == null || identical(node, _boundFocusNode)) return;
    _boundFocusNode = node;
    _previousKeyEventCallback = node.onKeyEvent;
    node.onKeyEvent = (FocusNode focusNode, KeyEvent event) {
      final KeyEventResult result = ImeBackspacePause.handle(
        focusNode,
        event,
        isComposing: () {
          final TextRange? composing = widget.controller?.value.composing;
          return composing != null && composing.isValid && !composing.isCollapsed;
        },
      );
      if (result == KeyEventResult.handled) return result;
      return _previousKeyEventCallback?.call(focusNode, event) ??
          KeyEventResult.ignored;
    };
  }

  void _unbindImeBackspacePause() {
    final FocusNode? node = _boundFocusNode;
    if (node == null) return;
    node.onKeyEvent = _previousKeyEventCallback;
    ImeBackspacePause.reset(node);
    _boundFocusNode = null;
    _previousKeyEventCallback = null;
  }

  void _bindImeCompositionListener() {
    final TextEditingController? controller = widget.controller;
    if (controller == null || identical(controller, _boundController)) return;
    _boundController = controller;
    controller.addListener(_onImeCompositionChanged);
  }

  void _unbindImeCompositionListener() {
    _boundController?.removeListener(_onImeCompositionChanged);
    _boundController = null;
  }

  void _onImeCompositionChanged() {
    final FocusNode? node = _boundFocusNode;
    final TextEditingController? controller = widget.controller;
    if (node == null || controller == null) return;
    ImeBackspacePause.noteComposition(
      node,
      controller.value.composing,
      controller.text.length,
    );
  }

  void _syncPainterColors() {
    _painter.update(
      controller: widget.controller,
      focusedColor: _focusedColor(context),
      unfocusedColor: _unfocusedColor(context),
      matchColor: FindMatchHighlighter.getMatchColor(context),
      currentMatchColor: FindMatchHighlighter.getCurrentMatchColor(context),
      showUnfocusedSelection: ContextMenu.showingListenable.value,
    );
  }

  /// 菜单开合时刷新失焦选区的绘制状态
  ///
  /// 失焦选区只在菜单显示期间可见，菜单关闭后立即消失。
  void _syncUnfocusedSelection() {
    _painter.update(
      showUnfocusedSelection: ContextMenu.showingListenable.value,
    );
  }

  /// 框外点击：先取消选区，再沿用默认失焦行为
  ///
  /// 右键保留选区，供上下文菜单复制/剪切；移动端触摸由平台管理焦点，不处理。
  void _handleTapOutside(PointerDownEvent event) {
    final bool ignoreTouch =
        event.kind == PointerDeviceKind.touch && PlatformCapabilities.isMobile;
    if (!ignoreTouch && (event.buttons & kSecondaryButton) == 0) {
      _collapseSelection();
    }
    final TapRegionCallback? onTapOutside = widget.onTapOutside;
    if (onTapOutside != null) {
      onTapOutside(event);
    } else if (!ignoreTouch) {
      FocusManager.instance.primaryFocus?.unfocus();
    }
  }

  /// 将非折叠选区折叠为光标，取消选区高亮
  void _collapseSelection() {
    final TextEditingController? controller = widget.controller;
    if (controller == null) return;
    final TextSelection selection = controller.selection;
    if (!selection.isValid || selection.isCollapsed) return;
    controller.selection = TextSelection.collapsed(
      offset: selection.baseOffset.clamp(0, controller.text.length),
    );
  }

  void _handleStrictTapDown(PointerDownEvent event) {
    if (event.kind == PointerDeviceKind.touch ||
        (event.buttons & kPrimaryButton) == 0) {
      _strictTapDown = null;
      return;
    }
    _strictTapDown = event.position;
  }

  /// 远距快速连点后，撤销框架按双击选中的词，落到本次点击位置
  void _handleStrictTapUp(PointerUpEvent event) {
    final Offset? down = _strictTapDown;
    _strictTapDown = null;
    if (down == null || (event.position - down).distance > 8) return;

    final DateTime now = DateTime.now();
    final Offset? lastDown = _lastStrictTapDown;
    final DateTime? lastUp = _lastStrictTapUpAt;
    final bool isFarTap =
        lastDown != null &&
        lastUp != null &&
        now.difference(lastUp) <= kDoubleTapTimeout &&
        ((down - lastDown).distance > 16 || _lastTapWasFar);
    _lastStrictTapDown = down;
    _lastStrictTapUpAt = now;
    _lastTapWasFar = isFarTap;
    if (!isFarTap) return;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final TextEditingController? controller = widget.controller;
      if (controller == null || controller.selection.isCollapsed) return;
      final RenderEditable? editable = findPersistentRenderEditable(_anchorKey);
      if (editable == null) return;
      final int offset = editable
          .getPositionForPoint(down)
          .offset
          .clamp(0, controller.text.length);
      controller.selection = TextSelection.collapsed(offset: offset);
    });
  }

  @override
  void dispose() {
    ContextMenu.showingListenable.removeListener(_syncUnfocusedSelection);
    _unbindImeCompositionListener();
    _unbindImeBackspacePause();
    _painter.dispose();
    _caretPainter.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final renderEditable = findPersistentRenderEditable(_anchorKey);
      if (renderEditable == null) return;
      if (!identical(renderEditable.painter, _painter)) {
        renderEditable.painter = _painter;
      }
      _caretPainter.attach(renderEditable);
      if (!identical(renderEditable.foregroundPainter, _caretPainter)) {
        renderEditable.foregroundPainter = _caretPainter;
      }
    });

    // 组合文本的点状下划线由 EditableText 合并基础样式生成，
    // 普通下划线在各处显式指定为实线，避免被这里带成点状。
    final TextStyle imeStyle =
        (widget.style ?? const TextStyle()).copyWith(
      decorationStyle: TextDecorationStyle.dotted,
    );

    final Widget field = KeyedSubtree(
      key: _anchorKey,
      child: DefaultSelectionStyle.merge(
        selectionColor: Colors.transparent,
        child: TextField(
          groupId: widget.groupId,
          controller: widget.controller,
          focusNode: widget.focusNode,
          undoController: widget.undoController,
          decoration: widget.decoration,
          keyboardType: widget.keyboardType,
          textInputAction: widget.textInputAction,
          textCapitalization: widget.textCapitalization,
          style: imeStyle,
          strutStyle: widget.strutStyle,
          textAlign: widget.textAlign,
          textAlignVertical: widget.textAlignVertical,
          textDirection: widget.textDirection,
          readOnly: widget.readOnly,
          showCursor: widget.showCursor,
          autofocus: widget.autofocus,
          statesController: widget.statesController,
          obscuringCharacter: widget.obscuringCharacter,
          obscureText: widget.obscureText,
          autocorrect: widget.autocorrect,
          smartDashesType: widget.smartDashesType,
          smartQuotesType: widget.smartQuotesType,
          enableSuggestions: widget.enableSuggestions,
          maxLines: widget.maxLines,
          minLines: widget.minLines,
          expands: widget.expands,
          maxLength: widget.maxLength,
          maxLengthEnforcement: widget.maxLengthEnforcement,
          onChanged: widget.onChanged,
          onEditingComplete: widget.onEditingComplete,
          onSubmitted: widget.onSubmitted,
          onAppPrivateCommand: widget.onAppPrivateCommand,
          inputFormatters: widget.inputFormatters,
          enabled: widget.enabled,
          ignorePointers: widget.ignorePointers,
          cursorWidth: widget.cursorWidth,
          cursorHeight: widget.cursorHeight,
          cursorRadius: widget.cursorRadius,
          cursorOpacityAnimates: widget.cursorOpacityAnimates,
          cursorColor: widget.cursorColor,
          cursorErrorColor: widget.cursorErrorColor,
          selectionHeightStyle: widget.selectionHeightStyle,
          selectionWidthStyle: widget.selectionWidthStyle,
          keyboardAppearance: widget.keyboardAppearance,
          scrollPadding: widget.scrollPadding,
          dragStartBehavior: widget.dragStartBehavior,
          enableInteractiveSelection: widget.enableInteractiveSelection,
          selectAllOnFocus: widget.selectAllOnFocus,
          selectionControls: widget.selectionControls,
          onTap: widget.onTap,
          onTapAlwaysCalled: widget.onTapAlwaysCalled,
          onTapOutside: _handleTapOutside,
          onTapUpOutside: widget.onTapUpOutside,
          mouseCursor: widget.mouseCursor,
          buildCounter: widget.buildCounter,
          scrollController: widget.scrollController,
          scrollPhysics: widget.scrollPhysics,
          autofillHints: widget.autofillHints,
          contentInsertionConfiguration: widget.contentInsertionConfiguration,
          clipBehavior: widget.clipBehavior,
          restorationId: widget.restorationId,
          stylusHandwritingEnabled: widget.stylusHandwritingEnabled,
          enableIMEPersonalizedLearning: widget.enableIMEPersonalizedLearning,
          contextMenuBuilder: widget.contextMenuBuilder,
          canRequestFocus: widget.canRequestFocus,
          spellCheckConfiguration: widget.spellCheckConfiguration,
          magnifierConfiguration: widget.magnifierConfiguration,
          hintLocales: widget.hintLocales,
        ),
      ),
    );
    if (!widget.strictDoubleTap) return field;
    return Listener(
      behavior: HitTestBehavior.deferToChild,
      onPointerDown: _handleStrictTapDown,
      onPointerUp: _handleStrictTapUp,
      child: field,
    );
  }
}
