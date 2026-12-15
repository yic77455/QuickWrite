import 'package:flutter/widgets.dart';
import 'package:quick_write/core/utils/text_style_range.dart';

/// 富文本编辑控制器
///
/// 在 [TextEditingController] 基础上增加样式区间支持，
/// 重写 [buildTextSpan] 根据 [styleRanges] 生成带样式的 [TextSpan]。
///
/// 样式区间维护由外部（编辑器）完成，本类只负责渲染。
class RichTextEditingController extends TextEditingController {
  // 透明画笔：copyWith(background: ...) 会顺带清空 backgroundColor
  static final Paint _transparentBackground = Paint()
    ..color = const Color(0x00000000);

  /// 样式区间列表
  ///
  /// 由外部维护并设置，应为不重叠、按 start 排序的规范形式。
  List<TextStyleRange> _styleRanges = const [];

  /// 样式应用器
  ///
  /// 接收基础样式（来自 TextField 的 style）和区间标记位，
  /// 返回叠加样式后的最终 [TextStyle]。
  /// 由外部设置，因为需要访问主题色等上下文信息。
  TextStyle Function(TextStyle baseStyle, TextStyleFlags flags) styleResolver;

  RichTextEditingController({
    required this.styleResolver,
    super.text,
  });

  /// 获取样式区间列表
  List<TextStyleRange> get styleRanges => _styleRanges;

  /// 设置样式区间列表并触发重建
  set styleRanges(List<TextStyleRange> ranges) {
    _styleRanges = ranges;
    notifyListeners();
  }

  /// 查找匹配范围列表（相对于本节点控制器文本的偏移量）
  ///
  /// 由外部（大纲编辑器）设置，用于在节点文本上叠加查找匹配高亮。
  /// 该属性通常在父组件的 build 阶段赋值，父组件重建会带动内部 TextField 重建，
  /// 从而调用 [buildTextSpan] 读取最新值，因此赋值时无需通知监听者。
  List<TextSelection> findMatches = const [];

  /// 当前选中匹配在 [findMatches] 中的索引（-1 表示无选中）
  int currentMatchIndex = -1;

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    TextStyle? style,
    required bool withComposing,
  }) {
    final text = this.text;
    final baseStyle = (style ?? const TextStyle()).copyWith(
      background: _transparentBackground,
    );
    final hasFindMatches = findMatches.isNotEmpty;

    // 无样式区间且无查找匹配时，使用默认构建
    if (_styleRanges.isEmpty && !hasFindMatches) {
      return super.buildTextSpan(
        context: context,
        style: baseStyle,
        withComposing: withComposing,
      );
    }

    if (text.isEmpty) {
      return TextSpan(text: '', style: baseStyle);
    }

    final List<TextSpan>? children = buildTextSpanFromRanges(
      text: text,
      baseStyle: baseStyle,
      ranges: _styleRanges,
      // 字底色改由 QwTextFieldPainter 在选区之前绘制
      resolveStyle: (base, flags) =>
          styleResolver(base, flags).copyWith(background: _transparentBackground),
    );
    if (children == null) {
      return super.buildTextSpan(
        context: context,
        style: style,
        withComposing: withComposing,
      );
    }

    final bool hasComposing =
        withComposing && value.composing.isValid && !value.composing.isCollapsed;
    final List<TextSpan> effectiveChildren = hasComposing
        ? _applyComposingUnderline(children, value.composing, text.length, baseStyle)
        : children;

    // 查找匹配底色改由 QwTextFieldPainter 绘制
    return TextSpan(style: baseStyle, children: effectiveChildren);
  }

  /// 给组合文本叠加点状下划线，保留各分段原有样式
  List<TextSpan> _applyComposingUnderline(
    List<TextSpan> spans,
    TextRange composing,
    int textLength,
    TextStyle baseStyle,
  ) {
    final int start = composing.start.clamp(0, textLength);
    final int end = composing.end.clamp(start, textLength);
    if (end <= start) return spans;

    final List<TextSpan> result = <TextSpan>[];
    int offset = 0;
    for (final TextSpan span in spans) {
      final String spanText = span.text ?? '';
      final int spanEnd = offset + spanText.length;
      if (spanText.isEmpty || spanEnd <= start || offset >= end) {
        result.add(span);
        offset = spanEnd;
        continue;
      }
      final int localStart = start > offset ? start - offset : 0;
      final int localEnd = end < spanEnd ? end - offset : spanText.length;
      if (localStart > 0) {
        result.add(TextSpan(
          text: spanText.substring(0, localStart),
          style: span.style,
        ));
      }
      result.add(TextSpan(
        text: spanText.substring(localStart, localEnd),
        style: _composingStyle(span.style ?? baseStyle, baseStyle),
      ));
      if (localEnd < spanText.length) {
        result.add(TextSpan(
          text: spanText.substring(localEnd),
          style: span.style,
        ));
      }
      offset = spanEnd;
    }
    return result;
  }

  TextStyle _composingStyle(TextStyle style, TextStyle baseStyle) {
    final TextDecoration decoration =
        style.decoration ?? baseStyle.decoration ?? TextDecoration.none;
    return style.copyWith(
      decoration: TextDecoration.combine(<TextDecoration>[
        decoration,
        TextDecoration.underline,
      ]),
      decorationStyle: TextDecorationStyle.dotted,
    );
  }
}

/// 将文本按样式区间切分为 TextSpan 列表
///
/// 区间覆盖的部分交给 [resolveStyle] 生成样式，其余部分使用 [baseStyle]。
/// 无有效区间时返回 null，由调用方决定回退方式。
List<TextSpan>? buildTextSpanFromRanges({
  required String text,
  required TextStyle baseStyle,
  required List<TextStyleRange> ranges,
  required TextStyle Function(TextStyle baseStyle, TextStyleFlags flags) resolveStyle,
}) {
  if (text.isEmpty) return null;

  // 按 start 排序，确保分段顺序正确
  final sortedRanges = List<TextStyleRange>.from(ranges)
    ..sort((a, b) => a.start.compareTo(b.start));

  final children = <TextSpan>[];
  var currentPos = 0;

  for (final range in sortedRanges) {
    // 跳过无效区间
    if (range.start >= range.end || range.flags.isEmpty) continue;

    // 裁剪到文本长度范围内
    final start = range.start.clamp(0, text.length);
    final end = range.end.clamp(0, text.length);
    if (start >= end) continue;

    // 添加无样式的前导段
    if (currentPos < start) {
      children.add(TextSpan(
        text: text.substring(currentPos, start),
        style: baseStyle,
      ));
    }

    // 添加带样式的段
    children.add(TextSpan(
      text: text.substring(start, end),
      style: resolveStyle(baseStyle, range.flags),
    ));
    currentPos = end;
  }

  // 添加尾部无样式段
  if (currentPos < text.length) {
    children.add(TextSpan(
      text: text.substring(currentPos),
      style: baseStyle,
    ));
  }

  return children.isEmpty ? null : children;
}

/// 默认样式解析器：将样式标记位叠加到基础样式
///
/// 处理加粗、斜体、下划线、删除线四种标记：
/// - 加粗/斜体：直接设置 fontWeight/fontStyle
/// - 下划线/删除线：合并到 decoration
/// - 删除线状态下叠加半透明灰色到原文字颜色，保留原色基调
/// - 字体颜色/字底颜色：直接覆盖基础样式的 color/backgroundColor
/// - 关联文本：使用 [linkColor] 着色、字号缩小两号、字重略微加粗
TextStyle defaultStyleResolver(
  TextStyle baseStyle,
  TextStyleFlags flags, {
  Color? linkColor,
}) {
  var style = baseStyle;
  if (flags.bold) {
    style = style.copyWith(fontWeight: FontWeight.bold);
  }
  if (flags.italic) {
    style = style.copyWith(fontStyle: FontStyle.italic);
  }
  // 文字颜色：优先使用区间标记的字体颜色，其次基础样式颜色
  // 删除线状态下叠加灰色，保留原色基调
  var color = flags.foregroundColor ?? baseStyle.color ?? const Color(0xFF000000);
  if (flags.strikethrough) {
    color = Color.alphaBlend(
      const Color.fromARGB(128, 128, 128, 128),
      color,
    );
  }
  // 装饰：下划线 + 删除线合并
  final decorations = <TextDecoration>[];
  if (flags.underline) decorations.add(TextDecoration.underline);
  if (flags.strikethrough) decorations.add(TextDecoration.lineThrough);
  var resolved = style.copyWith(
    color: color,
    backgroundColor: flags.backgroundColor ?? baseStyle.backgroundColor,
    decoration: TextDecoration.combine(decorations),
    decorationColor: color,
    // 普通下划线保持实线，点状只用于输入法组合文本
    decorationStyle:
        decorations.isEmpty ? style.decorationStyle : TextDecorationStyle.solid,
  );

  // 关联文本：主题色着色、字号缩小两号、略粗于常规但弱于加粗
  if (flags.linkId != null) {
    final double? baseFontSize = baseStyle.fontSize;
    final double? linkFontSize = baseFontSize == null
        ? null
        : (baseFontSize - 2 < 8 ? 8.0 : baseFontSize - 2);
    resolved = resolved.copyWith(
      color: linkColor ?? resolved.color,
      fontSize: linkFontSize,
      fontWeight: resolved.fontWeight == FontWeight.bold ? FontWeight.bold : FontWeight.w600,
    );
  }

  return resolved;
}
