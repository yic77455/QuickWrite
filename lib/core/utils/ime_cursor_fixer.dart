import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 组合态退格结束后的短暂停顿，避免删空拼音后立刻删正文。
class ImeBackspacePause {
  ImeBackspacePause._();

  static const Duration pause = Duration(milliseconds: 350);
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
    final DateTime now = DateTime.now();
    if (ImeCursorFixer.debugLog) {
      debugPrint('[IME] backspacePause: event=${event.runtimeType} '
          'composing=${isComposing()} suppress=${state.suppressUntil}');
    }

    if (isComposing()) {
      state.backspaceInComposition = true;
      return KeyEventResult.ignored;
    }

    if (state.suppressUntil != null && now.isBefore(state.suppressUntil!)) {
      debugPrint('[IME] backspacePause: swallow until='
          '${state.suppressUntil!.microsecondsSinceEpoch} now=${now.microsecondsSinceEpoch}');
      return KeyEventResult.handled;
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
      state.suppressUntil = DateTime.now().add(pause);
      debugPrint('[IME] backspacePause: armed ${state.suppressUntil}');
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
}

/// 核心工具类：解决 Flutter Windows 平台下 IME 候选框位置不跟随光标的 BUG
///
/// 问题背景：
/// 在 Flutter Windows 桌面端，当使用中文输入法（如微软拼音、搜狗、RIME小狼毫等）时，候选框经常会出现在窗口左上角（0,0）或者发生跳动闪烁。
/// 这是由于 Flutter 引擎底层对WM_IME_STARTCOMPOSITION 和 WM_IME_COMPOSITION 消息处理存在缺陷导致的。
///
/// 解决原理：
/// 1. Dart 侧（此类）：精确计算输入框内真实的光标/组合文本矩形（通过 RenderEditable），
///    一方面通过 MethodChannel 发送给 C++ 侧，另一方面回填给引擎的光标矩形缓存。
/// 2. C++ 侧：通过 Win32 Subclass 劫持 Flutter 子窗口的 IME 消息，在 Flutter 引擎设置了错误坐标后，同步覆盖为正确的坐标。
class ImeCursorFixer {
  ImeCursorFixer._();

  /// 与 C++ 侧通信的通道
  static const MethodChannel _channel = MethodChannel('ime_cursor_channel');

  // 首帧候选框跳位排查日志；定位后改回 false
  static const bool debugLog = true;
  static int _sequence = 0;

  /// 同时写到 Dart 控制台和 native 日志，便于按时间线对照
  static Future<void> log(String tag, Map<String, Object?> fields) async {
    if (!debugLog) return;
    final StringBuffer buffer = StringBuffer('[IME][$tag]');
    fields.forEach((String key, Object? value) {
      buffer.write(' $key=$value');
    });
    final String message = buffer.toString();
    debugPrint(message);
    if (!PlatformCapabilities.needsImeCursorFix) return;
    try {
      await _channel.invokeMethod<void>('log', <String, Object?>{
        'message': message,
        'time': DateTime.now().microsecondsSinceEpoch,
      });
    } catch (_) {
      // 日志通道失败不影响输入
    }
  }

  /// Windows 原生通道（ime_cursor_channel）仅在 Windows 端注册，
  /// Linux runner 没有该通道，向其发消息只会得到 MissingPluginException。
  static bool get _enabled => PlatformCapabilities.needsImeCursorFix;

  /// 引擎光标矩形回填：Windows 与 Linux 都需要，只走 SystemChannels.textInput
  static bool get _engineRectSyncEnabled =>
      PlatformCapabilities.needsImeEngineRectSync;

  /// 上报输入法跟随区域到 C++ 侧缓存
  ///
  /// [globalRect] 光标或组合文本在屏幕上的绝对逻辑矩形。
  /// [textHeight] 文字字形高度（通常取字号），用于把组字窗口锚定在文字行底部，
  /// 使候选框出现在整行文字下方而不是压在行中间。
  ///
  /// 这里保留亚像素精度，不做取整：C++ 侧与引擎使用相同的「先乘 DPI 再截断」
  /// 换算方式，两者才能得到完全一致的物理像素，避免输入法窗口上下抖动。
  static Future<void> reportRect(
    Rect globalRect, {
    required double textHeight,
    String source = '',
  }) async {
    if (!_enabled) return;
    final int sequence = ++_sequence;
    try {
      await _channel.invokeMethod('updateCursorPosition', {
        'x': globalRect.left,
        'y': globalRect.top,
        'height': globalRect.height,
        'textHeight': textHeight,
        'source': source,
        'sequence': sequence,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer channel error: $e');
    }
    log('nativeRect', {
      'seq': sequence,
      'source': source,
      'x': globalRect.left.toStringAsFixed(1),
      'y': globalRect.top.toStringAsFixed(1),
      'w': globalRect.width.toStringAsFixed(1),
      'h': globalRect.height.toStringAsFixed(1),
      'textHeight': textHeight.toStringAsFixed(1),
    });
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
    final int sequence = ++_sequence;
    try {
      await SystemChannels.textInput.invokeMethod<void>('TextInput.setEditableSizeAndTransform', {
        'width': size.width,
        'height': size.height,
        'transform': transform,
      });
    } catch (e) {
      debugPrint('ImeCursorFixer transform channel error: $e');
    }
    log('transform', {
      'seq': sequence,
      'size': '${size.width.toStringAsFixed(0)}x${size.height.toStringAsFixed(0)}',
      'dx': transform.length > 12 ? transform[12].toStringAsFixed(1) : '?',
      'dy': transform.length > 13 ? transform[13].toStringAsFixed(1) : '?',
    });
  }

  /// 用真实光标或组合区域矩形覆盖引擎缓存
  ///
  /// 引擎按这份矩形定位输入法窗口。组字时传组合区域，候选框会锚定在拼音起点；
  /// 无组字时传光标矩形，保证下一次组字从正确位置开始。
  ///
  /// [localRect] 渲染层局部坐标系下的矩形，与引擎的编辑区变换配套使用。
  static Future<void> reportCaretRectToEngine(Rect localRect) async {
    if (!_engineRectSyncEnabled || !localRect.isFinite) return;
    final int sequence = ++_sequence;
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
    log('engineRect', {
      'seq': sequence,
      'x': localRect.left.toStringAsFixed(1),
      'y': localRect.top.toStringAsFixed(1),
      'w': localRect.width.toStringAsFixed(1),
      'h': localRect.height.toStringAsFixed(1),
    });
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
    if (!PlatformCapabilities.needsImeCursorFix) return;
    final TextRange composing = widget.controller.value.composing;
    ImeBackspacePause.noteComposition(
      widget.focusNode,
      composing,
      widget.controller.text.length,
    );
    _tryReportNow();
    // 文本变化会改变排版，帧后再核对一次最终位置
    _scheduleReport();
  }

  /// 触发来源 1：文字或光标位置发生变化
  /// 使用 addPostFrameCallback 是因为当前帧的布局可能还未完成，
  /// 需要等待 Flutter 渲染树排版完毕后，才能拿到最准确的光标屏幕坐标。
  void _scheduleReport() {
    // 当前平台不需要修正输入法候选框时，跳过整个上报流程
    if (!PlatformCapabilities.needsImeCursorFix) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _tryReportNow());
  }

  /// 触发来源 2：焦点获取
  /// 用于修复微软拼音等输入法在输入第一个键时的候选框错位问题。
  void _onFocusChanged() {
    // 当前平台不需要修正输入法候选框时，跳过整个上报流程
    if (!PlatformCapabilities.needsImeCursorFix) return;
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
    final String source = isComposing ? 'composing' : 'caret';

    // 字号决定文字字形高度；缺少样式信息时按行高的 70% 估算
    final double textHeight = renderEditable.text?.style?.fontSize ?? rect.height * 0.7;
    ImeCursorFixer.log('fieldRect', {
      'source': source,
      'composing': '${composing.start}-${composing.end}',
      'local': rect.toString(),
      'global': globalRect.toString(),
    });
    ImeCursorFixer.reportRect(
      globalRect,
      textHeight: textHeight,
      source: source,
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
