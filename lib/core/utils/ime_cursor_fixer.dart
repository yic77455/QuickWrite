import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 组合态退格结束后的短暂停顿，避免长按删空拼音后立刻删正文。
class ImeBackspacePause {
  ImeBackspacePause._();

  static const Duration pause = Duration(milliseconds: 350);

  /// 删空后仍视为同一次长按的最大间隔
  static const Duration _holdGap = Duration(milliseconds: 100);

  static final Map<FocusNode, _ImeBackspaceState> _states =
      <FocusNode, _ImeBackspaceState>{};

  static KeyEventResult handle(
    FocusNode node,
    KeyEvent event, {
    required bool Function() isComposing,
  }) {
    if (event.logicalKey != LogicalKeyboardKey.backspace) {
      return KeyEventResult.ignored;
    }

    final _ImeBackspaceState state =
        _states.putIfAbsent(node, _ImeBackspaceState.new);
    if (isComposing()) {
      state.backspaceInComposition = true;
      return KeyEventResult.ignored;
    }

    final DateTime now = DateTime.now();
    final DateTime? suppressUntil = state.suppressUntil;
    if (suppressUntil == null || !now.isBefore(suppressUntil)) {
      return KeyEventResult.ignored;
    }

    // 停顿只拦长按的延续：重复事件，或删空后紧接着到达的按下事件
    // （组字期间按键被引擎丢弃，长按的后续消息会以按下事件形式发出）
    final DateTime? pauseStart = state.pauseStartedAt;
    final bool isHold = event is KeyRepeatEvent ||
        (event is KeyDownEvent &&
            pauseStart != null &&
            now.difference(pauseStart) <= _holdGap);
    if (isHold) {
      return KeyEventResult.handled;
    }

    // 窗口内的新按下视为主动删除，清除停顿
    if (event is KeyDownEvent) {
      state.suppressUntil = null;
    }
    return KeyEventResult.ignored;
  }

  /// 组合结束时记录状态：拼音删空才停顿，候选词上屏不停顿。
  static void noteComposition(
    FocusNode node,
    TextRange composing,
    int textLength,
  ) {
    final _ImeBackspaceState state =
        _states.putIfAbsent(node, _ImeBackspaceState.new);
    final bool isComposing = composing.isValid && !composing.isCollapsed;
    if (isComposing) {
      state
        ..baselineLength = textLength - (composing.end - composing.start)
        ..suppressUntil = null
        ..wasComposing = true;
      return;
    }
    if (state.wasComposing && textLength <= state.baselineLength) {
      final DateTime now = DateTime.now();
      state
        ..suppressUntil = now.add(pause)
        ..pauseStartedAt = now;
    }
    state
      ..wasComposing = false
      ..backspaceInComposition = false;
  }

  static void reset(FocusNode node) => _states.remove(node);
}

class _ImeBackspaceState {
  bool wasComposing = false;
  bool backspaceInComposition = false;
  int baselineLength = 0;
  DateTime? suppressUntil;
  DateTime? pauseStartedAt;
}

/// 组字态屏蔽会改写正文的快捷键，避免拼音被撤销后候选框仍在导致上屏错位。
class ImeCompositionShortcutGuard {
  ImeCompositionShortcutGuard._();

  /// 组字态下命中撤销/恢复/剪切/粘贴快捷键时返回 true，调用方应消费该事件。
  static bool shouldBlock(KeyEvent event, {required bool Function() isComposing}) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) return false;
    final LogicalKeyboardKey key = event.logicalKey;
    if (key != LogicalKeyboardKey.keyZ &&
        key != LogicalKeyboardKey.keyY &&
        key != LogicalKeyboardKey.keyX &&
        key != LogicalKeyboardKey.keyV) {
      return false;
    }
    if (!isComposing()) return false;
    return HardwareKeyboard.instance.isControlPressed ||
        HardwareKeyboard.instance.isMetaPressed;
  }
}

/// 核心工具类：上报真实光标矩形，修正 IME 候选框不跟随光标的问题
///
/// Windows：通过 MethodChannel 把坐标送到原生层，由 Win32 消息钩子覆盖引擎错误坐标；
/// Linux：把光标矩形与编辑区变换回填给引擎；
/// Android：把坐标送到原生层，补进引擎发给输入法的 CursorAnchorInfo。
class ImeCursorFixer {
  ImeCursorFixer._();

  /// 与原生层通信的通道
  static const MethodChannel _channel = MethodChannel('ime_cursor_channel');

  /// 原生通道仅在 Windows / Android 注册，其他平台发送会得到 MissingPluginException。
  static bool get _enabled =>
      PlatformCapabilities.needsImeCursorFix || PlatformCapabilities.needsImeCursorAnchorSync;

  /// 引擎光标矩形回填：Windows 与 Linux 都需要，只走 SystemChannels.textInput
  static bool get _engineRectSyncEnabled =>
      PlatformCapabilities.needsImeEngineRectSync;

  /// 上报输入法跟随区域到原生层
  ///
  /// [globalRect] 光标或组合文本在 Flutter 视图坐标系下的逻辑矩形。
  /// [textHeight] 文字字形高度（通常取字号），用于把组字窗口锚定在文字行底部。
  /// 选区索引供 Android 侧构造 CursorAnchorInfo；引擎侧信息读取失败时作为兜底。
  ///
  /// 这里保留亚像素精度，不做取整：原生侧按 DPR 换算物理像素。
  static Future<void> reportRect(
    Rect globalRect, {
    required double textHeight,
    int selectionStart = -1,
    int selectionEnd = -1,
    int composingStart = -1,
    int composingEnd = -1,
  }) async {
    if (!_enabled) return;
    try {
      final double dpr = WidgetsBinding.instance.platformDispatcher.views.first.devicePixelRatio;
      await _channel.invokeMethod('updateCursorPosition', {
        'x': globalRect.left,
        'y': globalRect.top,
        'width': globalRect.width,
        'height': globalRect.height,
        'textHeight': textHeight,
        'dpr': dpr,
        'selectionStart': selectionStart,
        'selectionEnd': selectionEnd,
        'composingStart': composingStart,
        'composingEnd': composingEnd,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer channel error: $e');
    }
  }

  /// 同步编辑区尺寸与坐标变换到 Flutter 引擎
  ///
  /// 引擎会用该变换把光标矩形换算成视图坐标，变换中包含滚动位移。
  /// 滚动后必须重新同步，否则换算结果会停留在滚动前的位置，
  /// 表现为候选框偏移一行且不会自行恢复。
  ///
  /// [transform] 渲染对象到根视图的 4x4 变换矩阵（按列主序展开的 16 个值）。
  static Future<void> reportEditableTransform({
    required Size size,
    required List<double> transform,
  }) async {
    if (!_engineRectSyncEnabled) return;
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.setEditableSizeAndTransform', {
        'width': size.width,
        'height': size.height,
        'transform': transform,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer transform channel error: $e');
    }
  }

  /// 用真实光标或组合区域矩形覆盖引擎缓存
  ///
  /// 引擎按这份矩形定位输入法窗口。组字时传组合区域，候选框会锚定在拼音起点；
  /// 无组字时传光标矩形，保证下一次组字从正确位置开始。
  ///
  /// [localRect] 渲染层局部坐标系下的矩形，与引擎的编辑区变换配套使用。
  static Future<void> reportCaretRectToEngine(Rect localRect) async {
    if (!_engineRectSyncEnabled || !localRect.isFinite) return;
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.setMarkedTextRect', {
        'x': localRect.left,
        'y': localRect.top,
        'width': localRect.width,
        'height': localRect.height,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer engine channel error: $e');
    }
  }
}

/// 输入法光标修复包装器 Widget
///
/// 用于包裹 TextField，自动监听光标位置、文字变化、焦点状态和窗口大小变化，
/// 并将最新的光标坐标同步给底层。
///
/// 用法：
/// ```dart
/// ImeCursorFixerWrapper(
///   controller: _controller,
///   focusNode: _focusNode,
///   child: TextField(
///     controller: _controller,
///     focusNode: _focusNode,
///   ),
/// )
/// ```
class ImeCursorFixerWrapper extends StatefulWidget {
  /// 输入法光标修复包装器 Widget
  ///
  /// 用于包裹 TextField，自动监听光标位置、文字变化、焦点状态和窗口大小变化，
  /// 并将最新的光标坐标同步给底层。
  const ImeCursorFixerWrapper({super.key, required this.controller, required this.focusNode, required this.child});

  /// 绑定的文本控制器，用于监听输入文字和光标 Selection 变化
  final TextEditingController controller;

  /// 绑定的焦点节点，必须传入且与 TextField 共用同一个实例。
  final FocusNode focusNode;

  /// 被包裹的输入框组件（如 TextField）
  final Widget child;

  @override
  State<ImeCursorFixerWrapper> createState() => _ImeCursorFixerWrapperState();
}

class _ImeCursorFixerWrapperState extends State<ImeCursorFixerWrapper> with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    // 监听应用生命周期和窗口变化（例如窗口缩放、拖拽）
    WidgetsBinding.instance.addObserver(this);
    // 监听文字/光标变化：先同步上报，再等下一帧核对最终排版
    widget.controller.addListener(_onControllerChanged);
    // 监听焦点变化（获取焦点时立即同步上报）
    widget.focusNode.addListener(_onFocusChanged);
  }

  @override
  void didUpdateWidget(ImeCursorFixerWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.controller != widget.controller) {
      oldWidget.controller.removeListener(_onControllerChanged);
      widget.controller.addListener(_onControllerChanged);
    }
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_onFocusChanged);
      widget.focusNode.addListener(_onFocusChanged);
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.controller.removeListener(_onControllerChanged);
    widget.focusNode.removeListener(_onFocusChanged);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    // 窗口大小或位置改变时，如果当前输入框处于焦点状态，重新计算并上报绝对坐标
    if (widget.focusNode.hasFocus) {
      _scheduleReport();
    }
  }

  /// 光标或文本变化时立即上报，确保下一次按键前 native 已拿到新坐标
  void _onControllerChanged() {
    // 退格停顿是 Windows 下的输入法兼容逻辑，移动端不启用
    if (PlatformCapabilities.needsImeCursorFix) {
      final TextRange composing = widget.controller.value.composing;
      ImeBackspacePause.noteComposition(
        widget.focusNode,
        composing,
        widget.controller.text.length,
      );
    }
    if (!PlatformCapabilities.needsImePositionReport) return;
    _tryReportNow();
    // 文本变化会改变排版，帧后再核对一次最终位置
    _scheduleReport();
  }

  /// 触发来源 1：文字或光标位置发生变化
  /// 使用 addPostFrameCallback 是因为当前帧的布局可能还未完成，
  /// 需要等待 Flutter 渲染树排版完毕后，才能拿到最准确的光标屏幕坐标。
  void _scheduleReport() {
    // 当前平台不需要上报光标位置时，跳过整个流程
    if (!PlatformCapabilities.needsImePositionReport) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryReportNow());
  }

  /// 触发来源 2：焦点获取
  /// 用于修复微软拼音等输入法在输入第一个键时的候选框错位问题。
  void _onFocusChanged() {
    // 当前平台不需要上报光标位置时，跳过整个流程
    if (!PlatformCapabilities.needsImePositionReport) return;
    if (!widget.focusNode.hasFocus) return;

    // 获取焦点时同步上报。
    // 此时文字内容没有变化，layout 是当前帧的，getLocalRectForCaret 结果正确。
    // 目的：在用户按下第一个 IME 键（触发 WM_IME_STARTCOMPOSITION）之前，
    // C++ cache 里就已经存有正确的当前光标坐标，
    // 这样 WM_IME_STARTCOMPOSITION 触发时候选框能直接出现在正确位置。
    final reported = _tryReportNow();
    // 万一同步失败（例如 Widget 刚 build 还没 attach 到渲染树），等下一帧重试
    if (!reported) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _tryReportNow());
    }
  }

  /// 立即尝试读取并上报光标坐标。
  ///
  /// 成功返回 true，失败（RenderEditable 还未 attach）返回 false。
  bool _tryReportNow() {
    if (!mounted) return false;
    // 只有持有焦点的输入框才能决定输入法窗口的锚点：
    // 失焦后控制器仍可能被外部改写，此时上报会把锚点从当前焦点输入框
    // 拉回到这个已失焦的输入框，导致候选框出现在错误的位置
    if (!widget.focusNode.hasFocus) return false;

    // 找到底层的 RenderEditable，它是真正负责文字排版和渲染的节点
    final renderEditable = _findRenderEditable(context as Element);
    if (renderEditable == null || !renderEditable.attached) return false;

    final value = widget.controller.value;
    final selection = value.selection;
    // 输入框刚获得焦点且尚未建立 Selection 时（例如空输入框），
    // 以文本末尾作为光标位置，保证这一次上报不会因为缺少 Selection 而被跳过
    final caret = selection.isValid
        ? selection.extent
        : TextPosition(offset: value.text.length);

    // 与框架上报组合区域的规则保持一致：存在组合文本时取整段组合文本的矩形，
    // 否则取当前光标的矩形。组字窗口锚定矩形左上角，因此候选框不会随着
    // 拼音字符的增加而向右推移，也不会在键起键落时来回震动。
    final composing = value.composing;
    final isComposing = composing.isValid && !composing.isCollapsed;
    Rect? rect;
    if (isComposing) {
      rect = renderEditable.getRectForComposingRange(composing);
    }
    rect ??= renderEditable.getLocalRectForCaret(
      isComposing ? TextPosition(offset: composing.start) : caret,
    );

    // 先同步当前编辑区的尺寸与坐标变换。引擎换算下面的局部光标矩形时使用的是
    // 它最近一次收到的变换，焦点刚切换过来时那还是上一个输入框的变换，
    // 直接上报会让引擎把光标换算到上一个输入框所在的位置。
    final List<double> transform = renderEditable.getTransformTo(null).storage;
    ImeCursorFixer.reportEditableTransform(
      size: renderEditable.size,
      transform: transform,
    );

    // 用真实光标矩形覆盖引擎缓存，使引擎自身的定位始终正确：
    // 无组合文本时框架会按文本起始位置上报，导致组字开始时窗口先闪到文本开头。
    ImeCursorFixer.reportCaretRectToEngine(rect);

    // 用与引擎相同的变换计算 native 坐标，避免两边缓存出现一帧偏差
    final Rect globalRect = _transformRect(transform, rect);

    // 字号决定文字字形高度；缺少样式信息时按行高的 70% 估算
    final double textHeight = renderEditable.text?.style?.fontSize ?? rect.height * 0.7;
    ImeCursorFixer.reportRect(
      globalRect,
      textHeight: textHeight,
      selectionStart: selection.isValid ? selection.start : -1,
      selectionEnd: selection.isValid ? selection.end : -1,
      composingStart: composing.isValid ? composing.start : -1,
      composingEnd: composing.isValid ? composing.end : -1,
    );
    return true;
  }

  /// 按引擎的矩阵乘法规则换算矩形，保证 native 与引擎使用同一坐标
  Rect _transformRect(List<double> transform, Rect rect) {
    final double x = transform[0] * rect.left +
        transform[1] * rect.top +
        transform[12];
    final double y = transform[4] * rect.left +
        transform[5] * rect.top +
        transform[13];
    return Rect.fromLTWH(x, y, rect.width, rect.height);
  }

  /// 递归查找 TextField 内部真正负责文字渲染的 RenderEditable 节点
  RenderEditable? _findRenderEditable(Element root) {
    RenderEditable? result;
    void visitor(Element element) {
      if (result != null) return;
      if (element.renderObject is RenderEditable) {
        result = element.renderObject as RenderEditable;
      } else {
        element.visitChildren(visitor);
      }
    }

    root.visitChildren(visitor);
    return result;
  }

  @override
  Widget build(BuildContext context) {
    return widget.child;
  }
}
