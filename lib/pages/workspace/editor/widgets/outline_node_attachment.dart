import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:quick_write/core/models/outline_table.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/persistent_selection.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_table_block.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 大纲节点的附加备注区
///
/// 图片在备注上方显示缩略图，表格位于备注下方，三者共同构成节点的附加内容。
/// 备注未编辑时只显示首行并以省略号收尾；图片点击后进入选中态，选中蒙版中央
/// 提供放大按钮，右上角按钮或删除键可移除图片。指针进入缩略图外侧下角时
/// 浮出三角手柄，拖动可按原始比例调整尺寸，双击手柄恢复默认尺寸。
/// 图片、备注与表格均不存在且未处于备注编辑状态时不显示本区域。
class OutlineNodeAttachment extends StatefulWidget {
  /// 备注文本
  final String note;

  /// 图片文件的绝对路径（空字符串表示没有图片）
  final String imagePath;

  /// 图片缩略图的显示宽度（逻辑像素，0 表示按默认尺寸自适应）
  final double imageWidth;

  /// 开始拖动调整图片尺寸
  final VoidCallback? onImageResizeStart;

  /// 拖动过程中图片宽度变化
  final ValueChanged<double>? onImageWidthChanged;

  /// 结束拖动调整图片尺寸
  final VoidCallback? onImageResizeEnd;

  /// 图片允许的最大宽度（null 表示跟随当前可用宽度）
  ///
  /// 导图卡片宽度随图片撑开，需传入卡片上限，避免拖动被当前宽度反复截断。
  final double? maxImageWidth;

  /// 缩略图外框占用的宽度（左右各 2 边框 + 2 内边距）
  static const double thumbnailFrameWidth = 8.0;

  /// 颜色方案
  final ColorScheme colorScheme;

  /// 附加内容下方的实际背景色，用于派生可见的光标颜色
  final Color backgroundColor;

  /// 备注文字字号
  final double noteFontSize;

  /// 节点文字相对输入框左边缘的水平偏移
  ///
  /// 附加备注区据此与节点文字左边缘对齐，而不是与输入框边缘对齐。
  final double textLeftInset;

  /// 是否只读
  final bool readOnly;

  /// 是否正在编辑备注
  ///
  /// 为 true 时备注区显示完整的多行输入框并自动获取焦点。
  final bool isEditingNote;

  /// 备注内容变化回调
  ///
  /// 传入输入框的完整编辑值，供外部区分组字态与已提交文本。
  final ValueChanged<TextEditingValue> onNoteChanged;

  /// 开始编辑备注回调
  final VoidCallback onStartNoteEdit;

  /// 结束编辑备注回调
  final VoidCallback onStopNoteEdit;

  /// 删除图片回调
  final VoidCallback onDeleteImage;

  /// 节点附加表格（null 表示没有表格）
  final OutlineTableData? table;

  /// 表格内容或结构变化回调
  final VoidCallback onTableChanged;

  /// 表格数据即将变化回调
  ///
  /// 在表格被修改之前调用，供编辑器记录撤销所需的前置状态。
  final VoidCallback? onTableWillChange;

  /// 删除表格回调
  final VoidCallback onDeleteTable;

  /// 表格区域的全局键
  ///
  /// 供编辑器判断指针是否落在表格上，从而把右键菜单让给单元格格式栏。
  final Key? tableKey;

  const OutlineNodeAttachment({
    super.key,
    required this.note,
    required this.imagePath,
    this.imageWidth = 0,
    this.onImageResizeStart,
    this.onImageWidthChanged,
    this.onImageResizeEnd,
    this.maxImageWidth,
    required this.colorScheme,
    required this.backgroundColor,
    required this.noteFontSize,
    required this.textLeftInset,
    required this.readOnly,
    required this.isEditingNote,
    required this.onNoteChanged,
    required this.onStartNoteEdit,
    required this.onStopNoteEdit,
    required this.onDeleteImage,
    this.table,
    required this.onTableChanged,
    this.onTableWillChange,
    required this.onDeleteTable,
    this.tableKey,
  });

  @override
  State<OutlineNodeAttachment> createState() => OutlineNodeAttachmentState();
}

class OutlineNodeAttachmentState extends State<OutlineNodeAttachment> {
  /// 图片缩略图的默认最大宽度
  static const double _thumbnailMaxWidth = 200.0;

  /// 图片缩略图的默认最大高度
  static const double _thumbnailMaxHeight = 200.0;

  /// 调整尺寸后允许的最大高度
  static const double _resizedMaxHeight = 480.0;

  /// 调整尺寸后允许的最小宽度
  static const double _resizedMinWidth = 72.0;

  /// 图片缩略图向左补偿的像素
  static const double _thumbnailBorderInset = 4.0;

  /// 放大按钮的尺寸
  static const double _zoomButtonSize = 56.0;

  /// 删除按钮的尺寸
  static const double _deleteButtonSize = 24.0;

  /// 缩放手柄的命中区域尺寸
  static const double _resizeHandleHitSize = 30.0;

  /// 三角手柄的直角边长
  static const double _resizeGripSize = 14.0;

  /// 是否正在拖动调整图片尺寸
  bool _isResizing = false;

  /// 指针是否停在缩放手柄上
  bool _isResizeHandleHovered = false;

  /// 开始拖动时的图片宽度
  double _resizeStartWidth = 0;

  /// 开始拖动时的指针横向位置
  double _resizeStartGlobalX = 0;

  /// 拖动过程中的图片宽度，用于尺寸提示
  double _resizeWidth = 0;

  /// 图片右下角的采样像素（null 表示尚未解析）
  _CornerSample? _cornerSample;

  /// 已发起角落采样的图片路径
  String? _cornerSamplePath;

  /// 角落采样缓存（图片路径 → 像素样本），避免列表滚动重建时重复解码
  static final Map<String, _CornerSample> _cornerSampleCache = {};

  /// 角落采样缓存条目上限
  static const int _cornerSampleCacheLimit = 128;

  /// 图片原始像素尺寸（null 表示尚未解析完成）
  Size? _imagePixelSize;

  /// 正在监听的图片流
  ImageStream? _imageStream;

  /// 图片流监听器
  ImageStreamListener? _imageStreamListener;

  /// 备注输入框控制器
  final TextEditingController _noteController = TextEditingController();

  /// 备注输入框的全局键
  ///
  /// 用于在进入编辑状态后把点击位置换算成文字偏移量。
  final GlobalKey _noteFieldKey = GlobalKey();

  /// 备注输入框焦点节点
  final FocusNode _noteFocusNode = FocusNode();

  /// 图片区域焦点节点
  ///
  /// 图片被选中时获取焦点，从而接收删除键与退格键。
  final FocusNode _imageFocusNode = FocusNode();

  /// 图片是否处于选中状态
  bool _isImageSelected = false;

  /// 点击备注文字时的全局坐标
  ///
  /// 进入编辑状态后据此把光标放到点击位置，而不是固定放在文末。
  Offset? _pendingCaretGlobalPosition;

  /// 撤销/恢复定位时待设置的光标偏移
  int? _pendingCaretOffset;

  /// 备注是否因右键菜单临时失焦
  ///
  /// 菜单接管焦点期间保持编辑状态与选区，等焦点真正移走后再结束编辑。
  bool _focusLostToMenu = false;

  /// 备注文字样式
  TextStyle get _noteTextStyle => TextStyle(
        fontFamily: SettingsService.instance.outlineFontFamily,
        fontSize: widget.noteFontSize,
        height: 1.45,
        color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.65),
      );

  @override
  void initState() {
    super.initState();
    _noteController.text = widget.note;
    _noteFocusNode.addListener(_handleNoteFocusChanged);
    _imageFocusNode.addListener(_handleImageFocusChanged);
    FocusManager.instance.addListener(_handleGlobalFocusChanged);
    // 备注区可能因进入编辑状态才首次创建，需要在挂载后主动获取焦点
    if (widget.isEditingNote) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusNoteEditor());
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _resolveImageSize();
    _resolveCornerSample();
  }

  @override
  void didUpdateWidget(covariant OutlineNodeAttachment oldWidget) {
    super.didUpdateWidget(oldWidget);

    // 外部内容变化（撤销恢复等）时同步输入框，正在输入的内容与外部一致时不受影响
    if (_noteController.text != widget.note) {
      _applyExternalNote(widget.note);
    }

    // 进入编辑状态时补全输入框内容并把焦点交给输入框
    if (widget.isEditingNote && !oldWidget.isEditingNote) {
      _noteController.text = widget.note;
      WidgetsBinding.instance.addPostFrameCallback((_) => _focusNoteEditor());
    }

    // 退出编辑状态时收起输入法焦点
    if (!widget.isEditingNote && oldWidget.isEditingNote) {
      _pendingCaretGlobalPosition = null;
      _focusLostToMenu = false;
      if (_noteFocusNode.hasFocus) _noteFocusNode.unfocus();
    }

    // 图片被替换或移除后不再保持选中态，正在进行的尺寸调整也一并作废
    if (widget.imagePath != oldWidget.imagePath) {
      if (_isImageSelected) _isImageSelected = false;
      _isResizing = false;
      _isResizeHandleHovered = false;
      _imagePixelSize = null;
      _cornerSample = null;
      _cornerSamplePath = null;
      _disposeImageStream();
      _resolveImageSize();
      _resolveCornerSample();
    }
  }

  @override
  void dispose() {
    _disposeImageStream();
    FocusManager.instance.removeListener(_handleGlobalFocusChanged);
    _noteFocusNode.removeListener(_handleNoteFocusChanged);
    _imageFocusNode.removeListener(_handleImageFocusChanged);
    _noteController.dispose();
    _noteFocusNode.dispose();
    _imageFocusNode.dispose();
    super.dispose();
  }

  /// 解析图片原始尺寸
  ///
  /// 用于判断缩略图是否被缩放、是否需要展示放大入口。
  void _resolveImageSize() {
    final String path = widget.imagePath;
    if (path.isEmpty || _imagePixelSize != null || _imageStream != null) return;

    final ImageStream stream = FileImage(File(path)).resolve(createLocalImageConfiguration(context));
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (ImageInfo info, bool synchronousCall) {
        _disposeImageStream();
        if (!mounted || widget.imagePath != path) return;
        final Size size = Size(info.image.width.toDouble(), info.image.height.toDouble());
        if (synchronousCall) {
          // 同步回调发生在构建之前，直接记录尺寸即可
          _imagePixelSize = size;
        } else {
          setState(() => _imagePixelSize = size);
        }
      },
      onError: (Object error, StackTrace? stackTrace) {
        _disposeImageStream();
      },
    );
    _imageStream = stream;
    _imageStreamListener = listener;
    stream.addListener(listener);
  }

  /// 移除图片流监听
  void _disposeImageStream() {
    final ImageStream? stream = _imageStream;
    final ImageStreamListener? listener = _imageStreamListener;
    if (stream != null && listener != null) {
      stream.removeListener(listener);
    }
    _imageStream = null;
    _imageStreamListener = null;
  }

  /// 采样图片右下角区域
  ///
  /// 手柄压在图片上，只按编辑区背景判断会误判，这里把图片角落本身也当作背景。
  void _resolveCornerSample() {
    final String path = widget.imagePath;
    if (path.isEmpty) return;

    final _CornerSample? cached = _cornerSampleCache[path];
    if (cached != null) {
      _cornerSample = cached;
      return;
    }
    if (_cornerSamplePath == path) return;
    _cornerSamplePath = path;
    unawaited(_decodeCornerSample(path));
  }

  /// 小尺寸解码后保留右下角像素，避免读取整张原图
  Future<void> _decodeCornerSample(String path) async {
    ui.ImmutableBuffer? buffer;
    ui.ImageDescriptor? descriptor;
    ui.Codec? codec;
    ui.Image? image;
    try {
      buffer = await ui.ImmutableBuffer.fromFilePath(path);
      descriptor = await ui.ImageDescriptor.encoded(buffer);
      codec = await descriptor.instantiateCodec(targetWidth: 32);
      image = (await codec.getNextFrame()).image;
      final ByteData? data = await image.toByteData(format: ui.ImageByteFormat.rawRgba);
      if (data == null) return;

      final _CornerSample sample = _CornerSample(
        data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes),
        image.width,
        image.height,
      );
      _cornerSampleCache[path] = sample;
      if (_cornerSampleCache.length > _cornerSampleCacheLimit) {
        _cornerSampleCache.remove(_cornerSampleCache.keys.first);
      }
      if (mounted && widget.imagePath == path) {
        setState(() => _cornerSample = sample);
      }
    } catch (e) {
      debugPrint('解析图片角落颜色失败: $e');
    } finally {
      image?.dispose();
      codec?.dispose();
      descriptor?.dispose();
      buffer?.dispose();
    }
  }

  /// 角落区域的平均亮度
  ///
  /// 透明像素按当前背景色合成，得到的才是用户实际看到的颜色。
  double _cornerLuminanceOf(_CornerSample sample, Color background) {
    final double bgR = background.r;
    final double bgG = background.g;
    final double bgB = background.b;
    // 贴近手柄实际覆盖的角落，取右下角约 20% 区域
    final int startX = (sample.width * 0.8).floor();
    final int startY = (sample.height * 0.8).floor();
    double sum = 0;
    int count = 0;
    for (int y = startY; y < sample.height; y++) {
      for (int x = startX; x < sample.width; x++) {
        final int offset = (y * sample.width + x) * 4;
        final double alpha = sample.pixels[offset + 3] / 255;
        // rawRgba 为预乘 alpha，补上背景色即为实际显示颜色
        final double r = sample.pixels[offset] / 255 + bgR * (1 - alpha);
        final double g = sample.pixels[offset + 1] / 255 + bgG * (1 - alpha);
        final double b = sample.pixels[offset + 2] / 255 + bgB * (1 - alpha);
        sum += 0.2126 * r + 0.7152 * g + 0.0722 * b;
        count++;
      }
    }
    return count == 0 ? background.computeLuminance() : sum / count;
  }

  /// 用外部备注内容刷新输入框（撤销/恢复）
  ///
  /// 光标按文本差异平移：恢复删除的文字时回到改动位置，
  /// 只做长度截断会因为后面的段落仍在而落到错误的位置。
  void _applyExternalNote(String note) {
    final String oldNote = _noteController.text;
    final TextSelection selection = _noteController.selection;
    final int caret = selection.isValid ? selection.baseOffset : oldNote.length;
    _noteController.value = TextEditingValue(
      text: note,
      selection: TextSelection.collapsed(offset: _shiftCaretAfterTextChange(oldNote, note, caret)),
    );
  }

  /// 计算文本变化后光标应处的偏移
  ///
  /// 光标位于改动点之前时不变，位于改动点之后时按长度差平移，
  /// 落在被修改的区间内时收敛到改动起点。
  int _shiftCaretAfterTextChange(String oldText, String newText, int caret) {
    if (oldText == newText) return caret.clamp(0, newText.length);

    final int minLength = oldText.length < newText.length ? oldText.length : newText.length;
    int prefixLength = 0;
    while (prefixLength < minLength && oldText[prefixLength] == newText[prefixLength]) {
      prefixLength++;
    }
    int suffixLength = 0;
    while (suffixLength < minLength - prefixLength &&
        oldText[oldText.length - 1 - suffixLength] == newText[newText.length - 1 - suffixLength]) {
      suffixLength++;
    }

    final int delta = newText.length - oldText.length;
    if (caret < prefixLength) return caret;
    // 光标正好落在改动点：恢复新增文字时移到新增内容之后，删除时留在原处
    if (caret == prefixLength) return prefixLength + (delta > 0 ? delta : 0);
    if (caret >= oldText.length - suffixLength) return caret + delta;
    return prefixLength;
  }

  /// 备注输入框失焦时结束编辑
  ///
  /// 焦点事件中直接通知父级重建可能触发重复布局，延后到帧末处理。
  void _handleNoteFocusChanged() {
    if (_noteFocusNode.hasFocus) {
      _focusLostToMenu = false;
      return;
    }
    if (!widget.isEditingNote) return;
    // 右键菜单会接管焦点，属临时失焦：保留编辑状态与选区，等焦点真正移走再结束
    if (ContextMenu.isMenuShowing()) {
      _focusLostToMenu = true;
      return;
    }
    _stopEditingSoon();
  }

  /// 焦点真正落到其他控件时结束编辑
  ///
  /// 菜单关闭后焦点可能先回到根焦点作用域，此时保持编辑状态；
  /// 只有焦点被其他控件接过才结束，避免选中文字后点菜单项把备注收起。
  void _handleGlobalFocusChanged() {
    if (!_focusLostToMenu || !widget.isEditingNote || _noteFocusNode.hasFocus) return;
    if (ContextMenu.isMenuShowing()) return;
    final FocusNode? primary = FocusManager.instance.primaryFocus;
    if (primary == null || primary is FocusScopeNode) return;
    _focusLostToMenu = false;
    _stopEditingSoon();
  }

  /// 延后到帧末结束编辑，避免在焦点回调中直接重建
  void _stopEditingSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.isEditingNote && !_noteFocusNode.hasFocus) {
        widget.onStopNoteEdit();
      }
    });
  }

  /// 把焦点交给备注输入框，并把光标放到点击位置
  ///
  /// 从收起状态点击进入编辑时，优先按点击坐标换算文字偏移量；
  /// 撤销/恢复定位时使用外部指定的偏移；其余情况光标落在文本末尾。
  void _focusNoteEditor() {
    if (!mounted || !widget.isEditingNote) return;
    _noteFocusNode.requestFocus();

    int offset = _noteController.text.length;
    final Offset? caretPosition = _pendingCaretGlobalPosition;
    _pendingCaretGlobalPosition = null;
    if (caretPosition != null) {
      final RenderEditable? renderEditable = findPersistentRenderEditable(_noteFieldKey);
      if (renderEditable != null && renderEditable.attached) {
        offset = renderEditable.getPositionForPoint(caretPosition).offset;
      }
    } else if (_pendingCaretOffset != null) {
      offset = _pendingCaretOffset!;
      _pendingCaretOffset = null;
    }

    offset = offset.clamp(0, _noteController.text.length);
    _noteController.selection = TextSelection.collapsed(offset: offset);
  }

  /// 把焦点交给备注输入框并定位光标（撤销/恢复时由编辑器调用）
  void focusNoteAt(int offset) {
    if (!mounted || !widget.isEditingNote) return;
    _pendingCaretOffset = offset;
    _focusNoteEditor();
  }

  /// 图片区域失焦时取消选中
  void _handleImageFocusChanged() {
    if (_imageFocusNode.hasFocus || !_isImageSelected) return;
    setState(() => _isImageSelected = false);
  }

  /// 处理图片区域的键盘事件
  ///
  /// 选中态下删除键与退格键移除图片，Esc 取消选中。
  KeyEventResult _handleImageKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    if (event.logicalKey == LogicalKeyboardKey.escape) {
      setState(() => _isImageSelected = false);
      return KeyEventResult.handled;
    }

    final bool isDeleteKey = event.logicalKey == LogicalKeyboardKey.delete ||
        event.logicalKey == LogicalKeyboardKey.backspace;
    if (isDeleteKey && !widget.readOnly) {
      _deleteImage();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  /// 点击图片：未选中时进入选中态，已选中时由蒙版按钮负责预览
  void _handleImageTap() {
    if (widget.readOnly || _isImageSelected) return;
    setState(() => _isImageSelected = true);
    _imageFocusNode.requestFocus();
  }

  /// 删除当前节点的图片
  void _deleteImage() {
    if (widget.readOnly) return;
    setState(() => _isImageSelected = false);
    widget.onDeleteImage();
  }

  @override
  Widget build(BuildContext context) {
    final bool hasImage = widget.imagePath.isNotEmpty;
    final bool hasNote = widget.note.isNotEmpty;
    final bool hasTable = widget.table != null;
    // 图片、备注与表格都不存在且未在编辑备注时不占用任何空间
    if (!hasImage && !hasNote && !hasTable && !widget.isEditingNote) {
      return const SizedBox.shrink();
    }

    // 表格左侧为拖拽手柄预留了空白，整体左移该宽度，使表格边框与备注文字对齐；
    // 图片与备注补回同样的缩进，保持原有对齐
    final double tableGutter = hasTable ? OutlineTableBlock.handleGutter : 0.0;

    return Padding(
      padding: EdgeInsets.only(
        top: 6,
        left: (widget.textLeftInset - tableGutter).clamp(0.0, widget.textLeftInset),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (hasImage)
            Padding(
              padding: EdgeInsets.only(left: tableGutter),
              child: _buildImageArea(),
            ),
          if (hasImage && (hasNote || widget.isEditingNote)) const SizedBox(height: 6),
          if (hasNote || widget.isEditingNote)
            Padding(
              padding: EdgeInsets.only(left: tableGutter),
              child: _buildNoteArea(),
            ),
          // 表格位于备注下方，与图片、备注同属附加内容
          if (hasTable) ...[
            if (hasImage || hasNote || widget.isEditingNote) const SizedBox(height: 8),
            OutlineTableBlock(
              key: widget.tableKey,
              table: widget.table!,
              colorScheme: widget.colorScheme,
              backgroundColor: widget.backgroundColor,
              fontSize: (widget.noteFontSize + 1).clamp(10.0, 40.0).toDouble(),
              readOnly: widget.readOnly,
              onChanged: widget.onTableChanged,
              onBeforeChange: widget.onTableWillChange,
              onDeleteTable: widget.onDeleteTable,
            ),
          ],
        ],
      ),
    );
  }

  /// 构建图片区域：缩略图、选中边框、缩放与删除按钮
  Widget _buildImageArea() {
    final ColorScheme colorScheme = widget.colorScheme;

    return LayoutBuilder(
      builder: (context, constraints) {
        // 缩略图在窄屏或深层缩进下按可用宽度收缩，避免横向溢出
        final double availableWidth = constraints.maxWidth.isFinite
            ? math.max(24.0, constraints.maxWidth - OutlineNodeAttachment.thumbnailFrameWidth)
            : _thumbnailMaxWidth;
        // 导图卡片宽度由图片撑开，上限取卡片允许的最大宽度而不是当前宽度
        final double horizontalLimit = widget.maxImageWidth ?? availableWidth;

        final Size? pixelSize = _imagePixelSize;
        final double aspect = (pixelSize != null && pixelSize.width > 0 && pixelSize.height > 0)
            ? pixelSize.width / pixelSize.height
            : 0;

        // 默认尺寸：原始尺寸等比缩放，且不超过 200×200
        double autoWidth = availableWidth;
        if (pixelSize != null && aspect > 0) {
          final double scale = math.min(
            1.0,
            math.min(_thumbnailMaxWidth / pixelSize.width, _thumbnailMaxHeight / pixelSize.height),
          );
          autoWidth = math.min(pixelSize.width * scale, availableWidth);
        }

        // 调整后的尺寸上限：可用宽度与最大高度共同限制，避免竖图拖出过长的一条
        final double maxByHeight = aspect > 0 ? _resizedMaxHeight * aspect : availableWidth;
        final double upperWidth = math.max(1.0, math.min(horizontalLimit, maxByHeight));
        final double lowerWidth = math.min(_resizedMinWidth, upperWidth);
        final double displayWidth = widget.imageWidth > 0
            ? widget.imageWidth.clamp(lowerWidth, upperWidth).toDouble()
            : autoWidth;
        final double displayHeight = aspect > 0 ? displayWidth / aspect : 0;

        // 图片被缩小时才需要放大查看；展示区域放不下放大按钮时同样不显示
        final bool showZoom = pixelSize != null &&
            (displayWidth < pixelSize.width - 0.5 || displayHeight < pixelSize.height - 0.5) &&
            displayWidth >= _zoomButtonSize &&
            displayHeight >= _zoomButtonSize;
        // 命中区域常驻，指针进入下角后三角手柄才浮出
        final bool canResize = !widget.readOnly && aspect > 0;

        return MouseRegion(
          // 拖动期间指针移出手柄仍保持缩放光标
          cursor: _isResizing
              ? SystemMouseCursors.resizeUpLeftDownRight
              : MouseCursor.defer,
          child: Transform.translate(
            // 向左补偿边框与内边距的宽度，让图片本体与节点文字左对齐
            offset: const Offset(-_thumbnailBorderInset, 0),
            child: Focus(
              focusNode: _imageFocusNode,
              onKeyEvent: _handleImageKey,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: _handleImageTap,
                child: Stack(
                  clipBehavior: Clip.none,
                  children: [
                    // 选中时显示主题色描边，未选中时描边透明，尺寸保持一致避免跳动
                    Container(
                      padding: const EdgeInsets.all(2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: _isImageSelected ? colorScheme.primary : Colors.transparent,
                          width: 2,
                        ),
                      ),
                      child: _buildThumbnail(
                        width: displayWidth,
                        height: displayHeight,
                        sized: aspect > 0,
                      ),
                    ),
                    if (_isImageSelected) ...[
                      // 选中蒙版：压暗图片，突出居中的放大入口
                      Positioned.fill(
                        child: IgnorePointer(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(8),
                            ),
                          ),
                        ),
                      ),
                      if (showZoom)
                        Positioned.fill(child: Center(child: _buildZoomButton())),
                      // 删除按钮让出右下角，避免与缩放手柄争抢同一处位置
                      Positioned(top: 4, right: 4, child: _buildDeleteButton()),
                    ],
                    if (canResize)
                      _buildResizeHandle(
                        startWidth: displayWidth,
                        minWidth: lowerWidth,
                        maxWidth: upperWidth,
                        autoWidth: autoWidth,
                      ),
                    if (_isResizing) _buildSizeBadge(aspect),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 构建下角的三角缩放手柄
  ///
  /// 命中区域常驻，指针进入后三角才浮出；直角贴住图片角落，斜边朝内。
  /// 移动端没有悬停，改为选中图片后常显，否则用户无法触达。
  Widget _buildResizeHandle({
    required double startWidth,
    required double minWidth,
    required double maxWidth,
    required double autoWidth,
  }) {
    final bool visible = _isResizeHandleHovered ||
        _isResizing ||
        (!PlatformCapabilities.supportsHover && _isImageSelected);
    // 深色背景用浅色三角，浅色背景用深色三角；图片角落（含透明部分）优先
    final _CornerSample? sample = _cornerSample;
    final double luminance = sample == null
        ? widget.backgroundColor.computeLuminance()
        : _cornerLuminanceOf(sample, widget.backgroundColor);
    final Color gripColor = luminance > 0.5
        ? Colors.black.withValues(alpha: 0.5)
        : Colors.white.withValues(alpha: 0.9);

    return Positioned(
      right: 4,
      bottom: 4,
      child: MouseRegion(
        cursor: SystemMouseCursors.resizeUpLeftDownRight,
        onEnter: (_) {
          if (!_isResizeHandleHovered) setState(() => _isResizeHandleHovered = true);
        },
        onExit: (_) {
          if (_isResizeHandleHovered) setState(() => _isResizeHandleHovered = false);
        },
        child: CursorTooltipTarget(
          // 移动端的长按提示会和拖拽抢手势，只在有鼠标的平台启用
          showTooltip: PlatformCapabilities.supportsHover,
          tooltipContent: const Text('拖动调整大小 · 双击恢复默认'),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            // 点按角落仍按点击图片处理，避免双击识别器吞掉选中
            onTap: _handleImageTap,
            onDoubleTap: _resetImageWidth,
            child: RawGestureDetector(
              behavior: HitTestBehavior.opaque,
              gestures: {
                _EagerHorizontalDragGestureRecognizer:
                    GestureRecognizerFactoryWithHandlers<_EagerHorizontalDragGestureRecognizer>(
                  () => _EagerHorizontalDragGestureRecognizer(),
                  (instance) {
                    // 从按下位置起算位移，触摸端起拖阈值内的移动也能体现在尺寸上
                    instance.dragStartBehavior = DragStartBehavior.down;
                    instance.onStart = (details) => _handleResizeStart(details, startWidth);
                    instance.onUpdate = (details) => _handleResizeUpdate(
                          details,
                          minWidth: minWidth,
                          maxWidth: maxWidth,
                          autoWidth: autoWidth,
                        );
                    instance.onEnd = (_) => _handleResizeEnd();
                    instance.onCancel = _handleResizeEnd;
                  },
                ),
              },
              child: SizedBox(
                width: _resizeHandleHitSize,
                height: _resizeHandleHitSize,
                child: Align(
                  alignment: Alignment.bottomRight,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: const Duration(milliseconds: 120),
                    child: AnimatedScale(
                      scale: _isResizing ? 1.12 : 1,
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.easeOut,
                      child: CustomPaint(
                        size: const Size.square(_resizeGripSize),
                        painter: _ResizeCornerPainter(color: gripColor),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 拖动过程中的尺寸提示
  Widget _buildSizeBadge(double aspect) {
    final String sizeText = aspect > 0
        ? '${_resizeWidth.round()} × ${(_resizeWidth / aspect).round()}'
        : '${_resizeWidth.round()}';
    return Positioned(
      left: 0,
      right: 0,
      bottom: 6,
      child: IgnorePointer(
        // 窄图时提示按内容宽度居中溢出，不被图片宽度截断
        child: SizedBox(
          height: 20,
          child: OverflowBox(
            minWidth: 0,
            maxWidth: double.infinity,
            minHeight: 0,
            maxHeight: double.infinity,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: Colors.black.withValues(alpha: 0.66),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                sizeText,
                maxLines: 1,
                softWrap: false,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 11,
                  height: 1.2,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 开始拖动缩放：记录起点并通知编辑器开启一次撤销记录
  void _handleResizeStart(DragStartDetails details, double startWidth) {
    if (widget.readOnly) return;
    setState(() {
      _isResizing = true;
      _resizeStartWidth = startWidth;
      _resizeStartGlobalX = details.globalPosition.dx;
      _resizeWidth = startWidth;
    });
    widget.onImageResizeStart?.call();
  }

  /// 拖动缩放：按指针位移换算宽度，拖回默认尺寸附近时吸附为自适应
  void _handleResizeUpdate(
    DragUpdateDetails details, {
    required double minWidth,
    required double maxWidth,
    required double autoWidth,
  }) {
    if (!_isResizing) return;
    final double delta = details.globalPosition.dx - _resizeStartGlobalX;
    final double target = _resizeStartWidth + delta;
    final double clamped = target.clamp(minWidth, maxWidth).toDouble();
    final bool snapToAuto = (clamped - autoWidth).abs() <= 2;
    final double displayWidth = snapToAuto ? autoWidth : clamped;

    if ((displayWidth - _resizeWidth).abs() >= 0.5) {
      setState(() => _resizeWidth = displayWidth);
    }
    widget.onImageWidthChanged?.call(snapToAuto ? 0 : clamped);
  }

  /// 结束拖动缩放：交给编辑器记录撤销并触发保存
  void _handleResizeEnd() {
    if (!_isResizing) return;
    setState(() => _isResizing = false);
    widget.onImageResizeEnd?.call();
  }

  /// 双击手柄恢复默认尺寸
  void _resetImageWidth() {
    if (widget.readOnly || widget.imageWidth <= 0) return;
    widget.onImageResizeStart?.call();
    widget.onImageWidthChanged?.call(0);
    widget.onImageResizeEnd?.call();
  }

  /// 构建放大按钮
  ///
  /// 选中图片后覆盖在图片中央，点击打开大图预览。
  Widget _buildZoomButton() {
    return CursorTooltipTarget(
      tooltipContent: const Text('查看大图'),
      child: Material(
        color: Colors.black.withValues(alpha: 0.55),
        elevation: 4,
        shadowColor: Colors.black.withValues(alpha: 0.5),
        shape: CircleBorder(
          side: BorderSide(color: Colors.white.withValues(alpha: 0.3)),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          canRequestFocus: false,
          hoverColor: Colors.white.withValues(alpha: 0.18),
          splashColor: Colors.white.withValues(alpha: 0.2),
          onTap: () => showOutlineImagePreview(context, widget.imagePath),
          child: const SizedBox(
            width: _zoomButtonSize,
            height: _zoomButtonSize,
            child: Icon(Icons.zoom_in_rounded, color: Colors.white, size: 38),
          ),
        ),
      ),
    );
  }

  /// 构建删除按钮
  Widget _buildDeleteButton() {
    return CursorTooltipTarget(
      tooltipContent: const Text('删除图片'),
      child: Material(
        color: Colors.black.withValues(alpha: 0.62),
        elevation: 3,
        shadowColor: Colors.black.withValues(alpha: 0.45),
        shape: CircleBorder(
          side: BorderSide(color: Colors.white.withValues(alpha: 0.28)),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          // 删除按钮不参与焦点争夺，避免点击时图片区域失焦导致按钮提前消失
          canRequestFocus: false,
          hoverColor: Colors.white.withValues(alpha: 0.12),
          splashColor: Colors.white.withValues(alpha: 0.2),
          onTap: _deleteImage,
          child: const SizedBox(
            width: _deleteButtonSize,
            height: _deleteButtonSize,
            child: Icon(Icons.delete_outline_rounded, size: 16, color: Colors.white),
          ),
        ),
      ),
    );
  }

  /// 构建图片缩略图
  ///
  /// [sized] 为 true 时按已知宽高比铺满给定尺寸，否则只在默认宽高范围内等比缩放；
  /// 图片文件可能尚未同步到本机或已被外部删除，读取失败时显示丢失占位。
  Widget _buildThumbnail({
    required double width,
    required double height,
    required bool sized,
  }) {
    // 尺寸未解析前退回默认上限，避免图片加载完成前先撑满整行
    final double fallbackWidth = math.min(width, _thumbnailMaxWidth);
    final Widget image = Image.file(
      File(widget.imagePath),
      fit: BoxFit.contain,
      errorBuilder: (context, error, stackTrace) => _buildMissingImage(fallbackWidth),
    );

    return ClipRRect(
      borderRadius: BorderRadius.circular(6),
      child: sized
          ? SizedBox(width: width, height: height, child: image)
          : ConstrainedBox(
              constraints: BoxConstraints(maxWidth: fallbackWidth, maxHeight: _thumbnailMaxHeight),
              child: image,
            ),
    );
  }

  /// 图片文件缺失时的占位
  Widget _buildMissingImage(double width) {
    return SizedBox(
      width: width,
      height: 90,
      child: ColoredBox(
        color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              Icons.broken_image_outlined,
              size: 28,
              color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            ),
            const SizedBox(height: 6),
            Text(
              '图片丢失',
              style: TextStyle(
                fontSize: 12,
                color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建备注区域
  ///
  /// 编辑状态下显示多行输入框，非编辑状态下只显示首行内容。
  Widget _buildNoteArea() {
    if (widget.isEditingNote) {
      return SizedBox(
        width: double.infinity,
        child: ImeCursorFixerWrapper(
          controller: _noteController,
          focusNode: _noteFocusNode,
          child: QwTextField(
            key: _noteFieldKey,
            controller: _noteController,
            focusNode: _noteFocusNode,
            readOnly: widget.readOnly,
            maxLines: null,
            minLines: 1,
            style: _noteTextStyle,
            cursorColor: ColorUtils.getCursorColorOn(widget.backgroundColor, widget.colorScheme),
            selectionColor: ColorUtils.getSelectionColorOn(widget.backgroundColor, widget.colorScheme),
            decoration: InputDecoration(
              isCollapsed: true,
              isDense: true,
              // 关闭主题继承的填充底色，避免输入框额外增加内部间距
              filled: false,
              border: InputBorder.none,
              enabledBorder: InputBorder.none,
              focusedBorder: InputBorder.none,
              // 清除主题继承的内边距，保证进入编辑状态时文字不向右跳
              contentPadding: EdgeInsets.zero,
              hintText: '输入备注…',
              hintStyle: _noteTextStyle.copyWith(
                color: widget.colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
              ),
            ),
            onChanged: (_) => widget.onNoteChanged(_noteController.value),
          ),
        ),
      );
    }

    return MouseRegion(
      // 备注可点击进入编辑，使用文本输入光标而不是手型
      cursor: SystemMouseCursors.text,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        // 记录点击位置，进入编辑状态后据此定位光标
        onTapDown: widget.readOnly
            ? null
            : (details) => _pendingCaretGlobalPosition = details.globalPosition,
        // 手势被取消时丢弃点击位置，避免后续从菜单进入编辑时误用旧坐标
        onTapCancel: () => _pendingCaretGlobalPosition = null,
        onTap: widget.readOnly ? null : widget.onStartNoteEdit,
        child: SizedBox(
          width: double.infinity,
          child: Text(
            _collapsedNoteText(widget.note),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: _noteTextStyle,
          ),
        ),
      ),
    );
  }

  /// 生成收起状态下的备注文字
  ///
  /// 多行备注只保留首行，并在末尾追加省略号提示仍有内容。
  String _collapsedNoteText(String note) {
    final int lineBreakIndex = note.indexOf('\n');
    if (lineBreakIndex < 0) return note;
    return '${note.substring(0, lineBreakIndex)}…';
  }
}

/// 图片右下角的小尺寸采样像素（RGBA，预乘 alpha）
class _CornerSample {
  final Uint8List pixels;
  final int width;
  final int height;

  const _CornerSample(this.pixels, this.width, this.height);
}

/// 水平拖拽识别器：触摸端用更小的阈值抢先于滚动接受手势
///
/// 手柄区域很小，默认触摸 slop（平移 36 / 滚动 18）会让滚动先赢得竞技场。
class _EagerHorizontalDragGestureRecognizer extends HorizontalDragGestureRecognizer {
  @override
  bool hasSufficientGlobalDistanceToAccept(
    PointerDeviceKind pointerDeviceKind,
    double? deviceTouchSlop,
  ) {
    final double slop = pointerDeviceKind == PointerDeviceKind.touch ||
            pointerDeviceKind == PointerDeviceKind.stylus
        ? 8
        : computeHitSlop(pointerDeviceKind, gestureSettings);
    return globalDistanceMoved.abs() > slop;
  }
}

/// 缩放手柄的直角三角形：直角贴住图片右下角，斜边朝内
class _ResizeCornerPainter extends CustomPainter {
  /// 三角填充色（按背景明暗取深色或浅色）
  final Color color;

  const _ResizeCornerPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final Path path = Path()
      ..moveTo(size.width, 0)
      ..lineTo(size.width, size.height)
      ..lineTo(0, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _ResizeCornerPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// 打开图片大图预览
///
/// 深色遮罩上居中展示原图，支持滚轮缩放与拖动查看；
/// 点击图片外的空白区域、关闭按钮或按 Esc 均可关闭。
Future<void> showOutlineImagePreview(BuildContext context, String imagePath) {
  return showGeneralDialog<void>(
    context: context,
    barrierDismissible: true,
    barrierLabel: '关闭图片预览',
    barrierColor: Colors.black.withValues(alpha: 0.9),
    transitionDuration: const Duration(milliseconds: 180),
    pageBuilder: (context, animation, secondaryAnimation) {
      return _ImagePreviewDialog(imagePath: imagePath);
    },
    transitionBuilder: (context, animation, secondaryAnimation, child) {
      final CurvedAnimation curved = CurvedAnimation(
        parent: animation,
        curve: Curves.easeOutCubic,
        reverseCurve: Curves.easeInCubic,
      );
      return FadeTransition(
        opacity: curved,
        child: ScaleTransition(
          scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
          child: child,
        ),
      );
    },
  );
}

/// 图片大图预览弹窗
class _ImagePreviewDialog extends StatelessWidget {
  /// 图片文件路径
  final String imagePath;

  const _ImagePreviewDialog({required this.imagePath});

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: true,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && event.logicalKey == LogicalKeyboardKey.escape) {
          Navigator.of(context).maybePop();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Material(
        color: Colors.transparent,
        child: Stack(
          children: [
            // 点击图片外的空白区域关闭预览
            Positioned.fill(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => Navigator.of(context).maybePop(),
              ),
            ),
            Center(
              child: Padding(
                padding: const EdgeInsets.all(40),
                // 缩放区域占满整个弹窗，放大后图片可以扩散到原图之外的区域
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 5,
                  clipBehavior: Clip.none,
                  child: Center(
                    child: Container(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.5),
                            blurRadius: 36,
                            offset: const Offset(0, 14),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        // 吸收图片上的点击，避免触发遮罩的关闭手势
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {},
                          child: Image.file(
                            File(imagePath),
                            fit: BoxFit.contain,
                            errorBuilder: (context, error, stackTrace) => _buildErrorPlaceholder(),
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 20,
              right: 20,
              child: _buildCloseButton(context),
            ),
            if (!PlatformCapabilities.isMobile)
              Positioned(
                left: 0,
                right: 0,
                bottom: 24,
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: Colors.white.withValues(alpha: 0.10),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
                    ),
                    child: const Text(
                      '滚轮缩放 · 拖动查看',
                      style: TextStyle(color: Colors.white70, fontSize: 12),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }

  /// 构建关闭按钮
  Widget _buildCloseButton(BuildContext context) {
    return CursorTooltipTarget(
      tooltipContent: const Text('关闭 (Esc)'),
      child: Material(
        color: Colors.white.withValues(alpha: 0.12),
        shape: CircleBorder(
          side: BorderSide(color: Colors.white.withValues(alpha: 0.12)),
        ),
        child: InkWell(
          customBorder: const CircleBorder(),
          hoverColor: Colors.white.withValues(alpha: 0.18),
          onTap: () => Navigator.of(context).maybePop(),
          child: const SizedBox(
            width: 40,
            height: 40,
            child: Icon(Icons.close_rounded, color: Colors.white, size: 20),
          ),
        ),
      ),
    );
  }

  /// 构建图片缺失占位
  Widget _buildErrorPlaceholder() {
    return Container(
      width: 320,
      height: 200,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.06),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(Icons.broken_image_outlined, size: 36, color: Colors.white.withValues(alpha: 0.5)),
          const SizedBox(height: 10),
          const Text('图片文件缺失', style: TextStyle(color: Colors.white70, fontSize: 13)),
        ],
      ),
    );
  }
}
