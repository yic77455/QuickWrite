import 'dart:async';
import 'dart:math' as math;
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'setting_graph_lock_badge.dart';
import 'setting_graph_node.dart';
import 'setting_graph_search.dart';

/// 注释字号与行高，卡片宽度按同一套排版测量
const double _commentFontSize = 12;
const double _commentLineHeight = 1.35;
const double _commentHorizontalInset = 24;
const double _commentBorder = 2;

/// 注释卡片宽度：随最长一行文字在一个字宽与默认宽度之间伸缩
double settingGraphCommentWidthForText(String text) {
  final TextStyle style = settingGraphTextStyle(
    TextStyle(height: _commentLineHeight),
    fontSize: _commentFontSize,
  );
  final double minText = _measureCommentText('字', style);
  final double maxText =
      NodeComment.defaultWidth - _commentHorizontalInset - _commentBorder;
  double widest = 0;
  for (final String line in text.split('\n')) {
    widest = math.max(
      widest,
      _measureCommentText(line.replaceAll('\t', '    '), style),
    );
  }
  final double content = widest.clamp(minText, maxText);
  return (content + _commentHorizontalInset + _commentBorder).clamp(
    minText + _commentHorizontalInset + _commentBorder,
    NodeComment.defaultWidth,
  );
}

double _measureCommentText(String text, TextStyle style) {
  final TextPainter painter = TextPainter(
    text: TextSpan(text: text, style: style),
    textDirection: TextDirection.ltr,
  )..layout();
  final double width = painter.width;
  painter.dispose();
  return width;
}

/// 让选中的注释卡片进入编辑的一次性请求
///
/// 图谱级快捷键无法直接触达卡片内部，编辑器通过它在两者之间传递请求。
class SettingGraphCommentEditRequest extends ChangeNotifier {
  String? _targetId;

  /// 当前请求的目标注释节点 ID，仅在通知期间有值
  String? get targetId => _targetId;

  /// 请求 [nodeId] 对应的注释进入编辑
  void request(String nodeId) {
    _targetId = nodeId;
    notifyListeners();
    _targetId = null;
  }
}

/// 设定图谱注释节点
///
/// 非编辑态整块可拖动，双击或快捷键进入编辑。
class SettingGraphCommentView extends StatefulWidget {
  const SettingGraphCommentView({
    super.key,
    required this.node,
    required this.controller,
    required this.editRequest,
    this.isSelected = false,
    this.isHovered = false,
    this.searchHit,
    this.onEditBegin,
    this.onEditEnd,
    this.editable = true,
    this.editInDialog = false,
    this.onEditInDialog,
    this.onUnlock,
  });

  final GraphNode node;
  final NodeEditorController controller;

  /// 编辑器发出的编辑请求
  final SettingGraphCommentEditRequest editRequest;

  /// 是否为当前选中的注释
  final bool isSelected;

  /// 鼠标是否悬停在注释上
  final bool isHovered;

  /// 查找或全文搜索命中，用于高亮关键词
  final SettingGraphSearchHit? searchHit;

  /// 编辑状态变化回调，供宿主切换底部工具栏
  final VoidCallback? onEditBegin;
  final VoidCallback? onEditEnd;

  /// false 时只用于选择，不进入编辑
  final bool editable;

  /// 为 true 时不进入内联编辑，改为弹窗编辑
  final bool editInDialog;

  /// 请求在弹窗中编辑注释
  final VoidCallback? onEditInDialog;

  /// 点击注释右上角的小锁解除锁定
  final VoidCallback? onUnlock;

  @override
  State<SettingGraphCommentView> createState() =>
      _SettingGraphCommentViewState();
}

/// 注释遮板配色，按画布明暗各取一套
class _CommentPalette {
  const _CommentPalette({
    required this.fill,
    required this.edge,
    required this.ink,
    required this.placeholder,
  });

  final Color fill;
  final Color edge;
  final Color ink;
  final Color placeholder;

  static const _CommentPalette dark = _CommentPalette(
    fill: Color.fromARGB(127, 109, 114, 124),
    edge: Color(0xFF868C96),
    ink: Color(0xFFF2F3F5),
    placeholder: Color(0xFFBEC3CB),
  );

  static const _CommentPalette light = _CommentPalette(
    fill: Color.fromARGB(64, 109, 114, 124),
    edge: Color(0xFF9EA5B0),
    ink: Color(0xFF1B1E24),
    placeholder: Color(0xFF6B7280),
  );

  static _CommentPalette forCanvas(Color background) =>
      background.computeLuminance() > 0.5 ? light : dark;

  /// 自定义底色按明暗重算文字与描边，保证对比度
  static _CommentPalette forColor(Color fill) {
    final Color ink = fill.computeLuminance() > 0.5
        ? const Color(0xFF1B1E24)
        : const Color(0xFFF2F3F5);
    return _CommentPalette(
      fill: fill,
      edge: ink.withValues(alpha: 0.3),
      ink: ink,
      placeholder: ink.withValues(alpha: 0.65),
    );
  }
}

class _SettingGraphCommentViewState extends State<SettingGraphCommentView> {
  static const double _radius = 8;
  static const EdgeInsets _padding = EdgeInsets.fromLTRB(12, 8, 12, 8);
  static const double _fontSize = _commentFontSize;
  static const double _lineHeight = _commentLineHeight;
  static const double _minHeight = _fontSize * _lineHeight;

  late final TextEditingController _textController = TextEditingController(
    text: NodeComment.textOf(widget.node),
  );
  final FocusNode _focusNode = FocusNode(debugLabel: 'SettingGraphComment');

  bool _isEditing = false;
  DateTime? _lastTapAt;
  Offset? _pressPosition;
  bool _focusGuard = false;

  /// 移动端点击或拖动后临时显示小锁
  bool _lockBadgeRevealed = false;
  Timer? _lockBadgeTimer;

  @override
  void initState() {
    super.initState();
    _focusNode.onKeyEvent = _handleKeyEvent;
    _focusNode.addListener(_handleFocusChanged);
    widget.editRequest.addListener(_handleEditRequest);
  }

  @override
  void didUpdateWidget(covariant SettingGraphCommentView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (_focusNode.hasFocus) return;
    final String text = NodeComment.textOf(widget.node);
    if (_textController.text != text) _textController.text = text;
  }

  @override
  void dispose() {
    _lockBadgeTimer?.cancel();
    if (_focusNode.hasFocus) {
      widget.onEditEnd?.call();
      widget.controller.endCommentEdit();
    }
    widget.editRequest.removeListener(_handleEditRequest);
    _focusNode.removeListener(_handleFocusChanged);
    _focusNode.dispose();
    _textController.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    if (_focusNode.hasFocus || !_isEditing) return;
    if (_focusGuard) {
      _focusNode.requestFocus();
      return;
    }
    setState(() => _isEditing = false);
    // 先应用退出编辑时的宽度，再结束输入合并，宽度与文字同属一步撤销
    widget.onEditEnd?.call();
    widget.controller.endCommentEdit();
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey != LogicalKeyboardKey.tab) {
      return KeyEventResult.ignored;
    }
    final HardwareKeyboard keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    _insertTab();
    return KeyEventResult.handled;
  }

  void _insertTab() {
    final TextEditingValue value = _textController.value;
    final TextSelection selection = value.selection;
    if (!selection.isValid) return;
    final int start = selection.start;
    final int end = selection.end;
    _textController.value = value.copyWith(
      text: '${value.text.substring(0, start)}\t${value.text.substring(end)}',
      selection: TextSelection.collapsed(offset: start + 1),
      composing: TextRange.empty,
    );
    widget.controller.setCommentText(widget.node.id, _textController.text);
  }

  void _handlePointerDown(PointerDownEvent event) {
    _pressPosition = event.localPosition;
  }

  void _handlePointerUp(PointerUpEvent event) {
    final Offset? press = _pressPosition;
    _pressPosition = null;
    final bool moved = press != null &&
        (event.localPosition - press).distance > kTouchSlop;
    // 移动端选中后单击才进入编辑，拖动不进入
    if (PlatformCapabilities.isMobile && widget.isSelected && !moved) {
      _startEdit();
      return;
    }
    if (moved) return;
    final DateTime now = DateTime.now();
    final DateTime? last = _lastTapAt;
    if (last != null && now.difference(last) <= kDoubleTapTimeout) {
      _lastTapAt = null;
      _startEdit();
      return;
    }
    _lastTapAt = now;
  }

  /// 快捷键请求编辑当前注释
  void _handleEditRequest() {
    if (widget.editRequest.targetId != widget.node.id) return;
    _startEdit();
  }

  void _startEdit() {
    if (!widget.editable || _isEditing) return;
    if (widget.editInDialog) {
      widget.onEditInDialog?.call();
      return;
    }
    _focusGuard = true;
    setState(() => _isEditing = true);
    widget.onEditBegin?.call();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.editable) return;
      _focusNode.requestFocus();
      _textController.selection = TextSelection.collapsed(
        offset: _textController.text.length,
      );
      // 节点点按会在手势结束时抢回画布焦点，稍后补一次以保住输入框焦点
      Future<void>.delayed(const Duration(milliseconds: 80), () {
        if (!mounted) return;
        if (_isEditing && !_focusNode.hasFocus) _focusNode.requestFocus();
        _focusGuard = false;
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    final Color? customColor = settingGraphNodeCardColor(widget.node);
    final _CommentPalette palette = customColor == null
        ? _CommentPalette.forCanvas(NodeEditorScope.of(context).theme.background)
        : _CommentPalette.forColor(customColor);

    Widget content = Material(
      color: palette.fill,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(_radius),
        side: BorderSide(color: palette.edge),
      ),
      child: Padding(
        padding: _padding,
        child: ConstrainedBox(
          constraints: const BoxConstraints(minHeight: _minHeight),
          child: _isEditing
              ? _buildField(context, palette)
              : _buildText(context, palette),
        ),
      ),
    );
    // 移动端未选中或不可编辑时内容不响应点击，点击穿透给画布
    final bool passThrough =
        PlatformCapabilities.isMobile && (!widget.isSelected || !widget.editable);
    if (passThrough) {
      content = IgnorePointer(child: content);
    }
    final bool locked = settingGraphNodeLocked(widget.node);
    // 移动端未选中或批量选择时整块让位给画布拖动
    Widget comment = locked
        ? IgnorePointer(child: content)
        : (passThrough ? content : NodeDragHandle(child: content));
    if (locked) {
      final Color backdrop = Color.alphaBlend(
        palette.fill,
        NodeEditorScope.of(context).theme.background,
      );
      comment = Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          comment,
          if (PlatformCapabilities.isMobile)
            Positioned.fill(
              child: Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: (_) => _revealLockBadge(),
                onPointerMove: (_) => _revealLockBadge(),
                onPointerUp: (_) => _revealLockBadge(),
                onPointerCancel: (_) => _revealLockBadge(),
              ),
            ),
          _buildLockBadge(
            backdrop.computeLuminance() > 0.5 ? Colors.black : Colors.white,
          ),
        ],
      );
    }
    final double opacity = settingGraphNodeOpacity(widget.node);
    if (opacity < 1) comment = Opacity(opacity: opacity, child: comment);
    return comment;
  }

  /// 临时显示小锁，超时自动隐藏
  void _revealLockBadge() {
    if (!PlatformCapabilities.isMobile) return;
    if (!_lockBadgeRevealed) setState(() => _lockBadgeRevealed = true);
    _lockBadgeTimer?.cancel();
    _lockBadgeTimer = Timer(settingGraphLockBadgeLinger, () {
      if (mounted) setState(() => _lockBadgeRevealed = false);
    });
  }

  /// 移动端临时显示，桌面端悬停显示
  Widget _buildLockBadge(Color color) {
    final bool visible = PlatformCapabilities.isMobile
        ? _lockBadgeRevealed
        : widget.isHovered;
    return Positioned(
      top: 0,
      right: 0,
      child: SettingGraphLockBadge(
        onUnlock: widget.onUnlock,
        color: color,
        visible: visible,
      ),
    );
  }

  Widget _buildText(BuildContext context, _CommentPalette palette) {
    final String text = NodeComment.textOf(widget.node);
    final bool empty = text.isEmpty;
    final TextStyle style = settingGraphTextStyle(
      TextStyle(
        color: empty ? palette.placeholder : palette.ink,
        height: _lineHeight,
      ),
      fontSize: _fontSize,
    );

    final SettingGraphSearchHit? hit = widget.searchHit;
    final List<TextSpan>? highlightSpans = !empty &&
            hit != null &&
            hit.field == SettingGraphSearchField.comment
        ? buildSettingGraphKeywordSpans(
            text: text,
            keyword: hit.keyword,
            style: style,
            highlightColor: FindMatchHighlighter.getMatchColor(context),
            currentColor: FindMatchHighlighter.getCurrentMatchColor(context),
            currentOccurrence: hit.occurrence,
          )
        : null;

    final Widget child = highlightSpans != null
        ? Text.rich(TextSpan(style: style, children: highlightSpans))
        : Text(
            empty ? NodeEditorLocalizations.of(context).commentHint : text,
            style: style,
          );

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerDown: _handlePointerDown,
      onPointerUp: _handlePointerUp,
      child: child,
    );
  }

  Widget _buildField(BuildContext context, _CommentPalette palette) {
    return ImeCursorFixerWrapper(
      controller: _textController,
      focusNode: _focusNode,
      child: QwTextField(
        controller: _textController,
        focusNode: _focusNode,
        minLines: 2,
        maxLines: null,
        keyboardType: TextInputType.multiline,
        strictDoubleTap: true,
        style: settingGraphTextStyle(
          TextStyle(color: palette.ink, height: _lineHeight),
          fontSize: _fontSize,
        ),
        // 去掉主题自带的填充与边框，让输入区与遮板融为一体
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
          hintText: NodeEditorLocalizations.of(context).commentHint,
          hintStyle: settingGraphTextStyle(
            TextStyle(color: palette.placeholder),
            fontSize: _fontSize,
          ),
        ),
        onChanged: (value) =>
            widget.controller.setCommentText(widget.node.id, value),
      ),
    );
  }
}
