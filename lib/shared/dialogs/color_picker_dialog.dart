import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_colorpicker/flutter_colorpicker.dart';
import 'package:quick_write/core/utils/color_utils.dart';
import 'package:quick_write/core/utils/mobile_layout.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 颜色选择器对话框
class ColorPickerDialog {
  /// 显示颜色选择器对话框
  ///
  /// [context] - BuildContext
  /// [title] - 对话框标题
  /// [initialColorHex] - 初始颜色的十六进制字符串（#RRGGBB 格式，null 表示使用主题默认颜色）
  /// [onColorSelected] - 颜色选择完成后的回调，参数为选择的颜色（十六进制字符串格式）
  static Future<void> show({
    required BuildContext context,
    required String title,
    required String? initialColorHex,
    required ValueChanged<String> onColorSelected,
  }) async {
    // 获取初始颜色，既作为色板的起始颜色，也用于初始化文本控制器
    final Color initColor = ColorUtils.parseHexOrGetDefault(initialColorHex, context);

    final String? selectedHex = await showDialogBase<String>(
      context: context,
      title: title,
      subtitle: '输入十六进制色值或拖动色板选择颜色',
      titleIcon: Icons.palette_outlined,
      width: 360,
      // 高度随内容自适应，超出该高度时内容整体滚动
      height: 520,
      landscapeWidth: 550,
      adaptiveHeight: true,
      content: _ColorPickerDialogContent(initialColor: initColor),
    );

    // 仅在用户确认颜色后回传，取消或直接关闭弹窗时不触发回调
    if (selectedHex != null) onColorSelected(selectedHex);
  }

  /// 私有构造函数，防止实例化
  ColorPickerDialog._();
}

/// 色板区域宽度
const double _pickerWidth = 300;

/// 色板区域高度
const double _pickerAreaHeight = 240;

/// 色板与色块、色相条行之间的间距
const double _pickerRowGap = 16;

/// 色块行与下方输入框之间的间距
const double _pickerBottomGap = 16;

/// 横屏色板区域高度
const double _landscapePickerAreaHeight = 160;

/// 横屏色板与下方控件的间距
const double _landscapePickerBottomGap = 12;

/// 横屏右侧色值与按钮区域的宽度
const double _landscapeControlWidth = 190;

/// 颜色选择器对话框内容
class _ColorPickerDialogContent extends StatefulWidget {
  /// 初始颜色
  final Color initialColor;

  const _ColorPickerDialogContent({required this.initialColor});

  @override
  State<_ColorPickerDialogContent> createState() => _ColorPickerDialogContentState();
}

class _ColorPickerDialogContentState extends State<_ColorPickerDialogContent> {
  /// HEX 文本控制器（不含 # 号）
  late final TextEditingController _textController;

  /// 当前选中的 HSV 颜色
  late HSVColor _hsvColor;

  /// 色板回写文本框时置为 true，避免监听器重复解析
  bool _syncingText = false;

  /// 当前颜色十六进制值，文本框为空时作为兜底取值
  String? _confirmedHex;

  @override
  void initState() {
    super.initState();
    _hsvColor = HSVColor.fromColor(widget.initialColor);
    _textController = TextEditingController(text: ColorUtils.toHex(widget.initialColor).substring(1));
    _textController.addListener(_onHexTextChanged);
  }

  @override
  void dispose() {
    _textController.removeListener(_onHexTextChanged);
    _textController.dispose();
    super.dispose();
  }

  /// 文本框输入合法色值时同步色板
  void _onHexTextChanged() {
    if (_syncingText) return;
    final Color? color = colorFromHex(_textController.text, enableAlpha: false);
    if (color == null) return;
    setState(() {
      _hsvColor = HSVColor.fromColor(color);
      _confirmedHex = ColorUtils.toHex(color);
    });
  }

  /// 色板或色相条变化时同步文本框与当前颜色
  void _onHsvColorChanged(HSVColor color) {
    final Color rgb = color.toColor();
    _confirmedHex = ColorUtils.toHex(rgb);
    _syncingText = true;
    _textController.text = colorToHex(rgb, enableAlpha: false);
    _syncingText = false;
    setState(() => _hsvColor = color);
  }

  /// 构建色板、色块与色相条
  Widget _buildPicker({
    double width = _pickerWidth,
    double areaHeight = _pickerAreaHeight,
    double bottomGap = _pickerBottomGap,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: width,
          height: areaHeight,
          child: ColorPickerArea(_hsvColor, _onHsvColorChanged, PaletteType.hsvWithHue),
        ),
        const SizedBox(height: _pickerRowGap),
        Padding(
          padding: const EdgeInsets.fromLTRB(15, 0, 10, 0),
          child: Row(
            children: [
              ColorIndicator(_hsvColor),
              Expanded(
                child: Center(
                  child: SizedBox(
                    width: math.max(0, width - 75),
                    height: 40,
                    child: ColorPickerSlider(
                      TrackType.hue,
                      _hsvColor,
                      _onHsvColorChanged,
                      displayThumbColor: true,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        SizedBox(height: bottomGap),
      ],
    );
  }

  /// 确认选择并回传颜色
  ///
  /// 优先使用文本框中的值，其次使用当前追踪的颜色
  void _confirm() {
    final String hex = _textController.text.isNotEmpty
        ? '#${_textController.text}'
        : (_confirmedHex ?? ColorUtils.toHex(widget.initialColor));
    Navigator.of(context).pop(hex);
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final bool landscape = PlatformCapabilities.isMobile && MobileLayout.isLandscape(context);
    if (landscape) return _buildLandscapeLayout(colorScheme);

    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _buildPicker(),
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 0, 8, 20),
            child: _buildHexField(colorScheme),
          ),
          _buildActionButtons(),
        ],
      ),
    );
  }

  /// 横屏布局：左侧色板、右侧色值与操作按钮
  Widget _buildLandscapeLayout(ColorScheme colorScheme) {
    final double pickerHeight = _landscapePickerAreaHeight + _pickerRowGap + 40 + _landscapePickerBottomGap;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 10),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final double controlWidth = math.min(_landscapeControlWidth, constraints.maxWidth * 0.4);
          final double pickerWidth = math.min(_pickerWidth, constraints.maxWidth - controlWidth - 20);
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _buildPicker(
                width: pickerWidth,
                areaHeight: _landscapePickerAreaHeight,
                bottomGap: _landscapePickerBottomGap,
              ),
              const SizedBox(width: 20),
              SizedBox(
                width: controlWidth,
                height: pickerHeight,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _buildHexField(colorScheme),
                    const Spacer(),
                    _buildActionButtons(),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  /// 构建十六进制色值输入框
  Widget _buildHexField(ColorScheme colorScheme) {
    return QwTextField(
      controller: _textController,
      autofocus: false,
      maxLines: 1,
      textAlignVertical: TextAlignVertical.center,
      maxLength: 6,
      inputFormatters: [
        UpperCaseTextFormatter(),
        // 仅保留十六进制字符，粘贴带 # 的色值时自动去除 #
        FilteringTextInputFormatter.allow(RegExp('[0-9a-fA-F]')),
      ],
      decoration: InputDecoration(
        isDense: true,
        hintText: '颜色值',
        counterText: '',
        prefixIcon: const Icon(Icons.tag, size: 18),
        prefixIconConstraints: const BoxConstraints(minWidth: 40),
        filled: true,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide.none,
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(10),
          borderSide: BorderSide(color: colorScheme.primary, width: 1.4),
        ),
      ),
    );
  }

  /// 构建操作按钮：取消 / 确定
  Widget _buildActionButtons() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: const Text('取消')),
        const SizedBox(width: 12),
        FilledButton(onPressed: _confirm, child: const Text('确定')),
      ],
    );
  }
}
