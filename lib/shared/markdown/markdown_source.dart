import 'package:flutter/material.dart';
// ignore: implementation_imports
import 'package:dart_markdown/src/assets/html_entities.dart';

/// 行内样式标记
class MarkdownInlineStyle {
  const MarkdownInlineStyle({
    this.bold = false,
    this.italic = false,
    this.strike = false,
    this.underline = false,
    this.code = false,
    this.kbd = false,
    this.highlight = false,
    this.subscript = false,
    this.superscript = false,
    this.math = false,
    this.colorHex,
    this.backgroundHex,
    this.linkHref,
  });

  final bool bold;
  final bool italic;
  final bool strike;
  final bool underline;
  final bool code;
  final bool kbd;
  final bool highlight;
  final bool subscript;
  final bool superscript;
  final bool math;
  final String? colorHex;
  final String? backgroundHex;
  final String? linkHref;

  MarkdownInlineStyle copyWith({
    bool? bold,
    bool? italic,
    bool? strike,
    bool? underline,
    bool? code,
    bool? kbd,
    bool? highlight,
    bool? subscript,
    bool? superscript,
    bool? math,
    String? colorHex,
    String? backgroundHex,
    String? linkHref,
  }) {
    return MarkdownInlineStyle(
      bold: bold ?? this.bold,
      italic: italic ?? this.italic,
      strike: strike ?? this.strike,
      underline: underline ?? this.underline,
      code: code ?? this.code,
      kbd: kbd ?? this.kbd,
      highlight: highlight ?? this.highlight,
      subscript: subscript ?? this.subscript,
      superscript: superscript ?? this.superscript,
      math: math ?? this.math,
      colorHex: colorHex ?? this.colorHex,
      backgroundHex: backgroundHex ?? this.backgroundHex,
      linkHref: linkHref ?? this.linkHref,
    );
  }
}

/// 行内文本片段，显示文字与源码区间一一对应
class MarkdownTextSpan {
  const MarkdownTextSpan({
    required this.text,
    required this.sourceStart,
    required this.sourceEnd,
    this.sourceOffsets,
    this.style = const MarkdownInlineStyle(),
    this.linkHref,
    this.widget,
  });

  final String text;
  final int sourceStart;
  final int sourceEnd;

  /// 显示字符下标 → 源码偏移；null 表示逐字符对齐
  final List<int>? sourceOffsets;
  final MarkdownInlineStyle style;
  final String? linkHref;

  /// 非空时渲染为 WidgetSpan（例如图片）
  final Widget? widget;

  int get length => text.length;

  int sourceOffsetAt(int flatOffset) {
    final int index = flatOffset.clamp(0, text.length);
    final List<int>? offsets = sourceOffsets;
    if (offsets == null) {
      return (sourceStart + index).clamp(sourceStart, sourceEnd);
    }
    return offsets[index];
  }

  int flatOffsetForSource(int sourceOffset) {
    final List<int>? offsets = sourceOffsets;
    if (offsets == null) {
      return (sourceOffset - sourceStart).clamp(0, text.length);
    }
    int best = 0;
    int bestDistance = 1 << 30;
    for (int i = 0; i < offsets.length; i++) {
      final int distance = (offsets[i] - sourceOffset).abs();
      if (distance < bestDistance) {
        bestDistance = distance;
        best = i;
      }
    }
    return best;
  }
}

/// 同一段连续排版的文字
class MarkdownTextRun {
  MarkdownTextRun({
    required this.spans,
    required this.sourceStart,
    required this.sourceEnd,
  });

  final List<MarkdownTextSpan> spans;
  final int sourceStart;
  final int sourceEnd;
  final GlobalKey key = GlobalKey();

  late final String text = spans.map((span) => span.text).join();

  int get length => text.length;

  int sourceOffsetAt(int flatOffset) {
    if (spans.isEmpty) return sourceStart;
    int cursor = 0;
    for (final MarkdownTextSpan span in spans) {
      if (flatOffset < cursor + span.length) {
        return span.sourceOffsetAt(flatOffset - cursor);
      }
      cursor += span.length;
    }
    return sourceEnd;
  }

  int flatOffsetForSource(int sourceOffset) {
    if (spans.isEmpty) return 0;
    int cursor = 0;
    for (final MarkdownTextSpan span in spans) {
      if (sourceOffset < span.sourceStart) return cursor;
      if (sourceOffset <= span.sourceEnd) {
        return cursor + span.flatOffsetForSource(sourceOffset);
      }
      cursor += span.length;
    }
    return length;
  }
}

/// 把一段源码文字转换成显示文字，并记录逐字符源码偏移
MarkdownTextSpan buildMarkdownTextSpan({
  required String sourceText,
  required int sourceStart,
  required MarkdownInlineStyle style,
  bool decodeEntities = true,
  bool collapseLineEndings = true,
  String? linkHref,
  Widget? widget,
}) {
  final bool needsDecode = decodeEntities && sourceText.contains('&');
  final bool needsLineEnding =
      sourceText.contains('\n') || sourceText.contains('\r');
  final bool needsFullWidthSpace =
      sourceText.contains('\uE000') || sourceText.contains('\u3000');
  if (!needsDecode && !needsLineEnding && !needsFullWidthSpace) {
    return MarkdownTextSpan(
      text: sourceText,
      sourceStart: sourceStart,
      sourceEnd: sourceStart + sourceText.length,
      style: style,
      linkHref: linkHref,
      widget: widget,
    );
  }

  final StringBuffer buffer = StringBuffer();
  final List<int> offsets = <int>[];
  int i = 0;
  while (i < sourceText.length) {
    final String ch = sourceText[i];
    if (ch == '\r' || ch == '\n') {
      final bool crlf =
          ch == '\r' && i + 1 < sourceText.length && sourceText[i + 1] == '\n';
      buffer.write(collapseLineEndings ? ' ' : '\n');
      offsets.add(sourceStart + i);
      i += crlf ? 2 : 1;
      continue;
    }
    if (ch == '\u3000' || ch == '\uE000') {
      // 全角空格按 emsp 显示，保证缩进宽度不随字体回退变化
      buffer.write('\u2003');
      offsets.add(sourceStart + i);
      i++;
      continue;
    }
    if (needsDecode && ch == '&') {
      final Match? match = _entityPattern.matchAsPrefix(sourceText, i);
      if (match != null) {
        final String entity = match.group(0)!;
        final String? decoded = _decodeEntity(entity);
        if (decoded != null) {
          for (int k = 0; k < decoded.length; k++) {
            buffer.write(decoded[k]);
            offsets.add(sourceStart + i);
          }
          i = match.end;
          continue;
        }
      }
    }
    buffer.write(ch);
    offsets.add(sourceStart + i);
    i++;
  }
  offsets.add(sourceStart + sourceText.length);

  final String text = buffer.toString();
  final bool identity = text.length == sourceText.length && text == sourceText;
  return MarkdownTextSpan(
    text: text,
    sourceStart: sourceStart,
    sourceEnd: sourceStart + sourceText.length,
    sourceOffsets: identity ? null : offsets,
    style: style,
    linkHref: linkHref,
    widget: widget,
  );
}

/// 把 HTML 片段转换成可显示的纯文本，跳过标签并保留源码偏移
MarkdownTextSpan buildMarkdownHtmlTextSpan({
  required String sourceText,
  required int sourceStart,
  required MarkdownInlineStyle style,
  bool collapseLineEndings = true,
}) {
  final StringBuffer buffer = StringBuffer();
  final List<int> offsets = <int>[];
  int i = 0;
  while (i < sourceText.length) {
    final String ch = sourceText[i];
    if (ch == '<') {
      if (sourceText.startsWith('<!--', i)) {
        final int end = sourceText.indexOf('-->', i + 4);
        i = end < 0 ? sourceText.length : end + 3;
        continue;
      }
      final RegExpMatch? br = RegExp(
        r'^<br\s*/?>',
        caseSensitive: false,
      ).firstMatch(sourceText.substring(i));
      if (br != null) {
        buffer.write('\n');
        offsets.add(sourceStart + i);
        i += br.end;
        continue;
      }
      final int close = sourceText.indexOf('>', i + 1);
      if (close < 0) break;
      i = close + 1;
      continue;
    }
    if (ch == '\r' || ch == '\n') {
      final bool crlf =
          ch == '\r' && i + 1 < sourceText.length && sourceText[i + 1] == '\n';
      buffer.write(collapseLineEndings ? ' ' : '\n');
      offsets.add(sourceStart + i);
      i += crlf ? 2 : 1;
      continue;
    }
    if (ch == '\u3000' || ch == '\uE000') {
      buffer.write('\u2003');
      offsets.add(sourceStart + i);
      i++;
      continue;
    }
    if (ch == '&') {
      final Match? match = _entityPattern.matchAsPrefix(sourceText, i);
      if (match != null) {
        final String? decoded = _decodeEntity(match.group(0)!);
        if (decoded != null) {
          for (int k = 0; k < decoded.length; k++) {
            buffer.write(decoded[k]);
            offsets.add(sourceStart + i);
          }
          i = match.end;
          continue;
        }
      }
    }
    buffer.write(ch);
    offsets.add(sourceStart + i);
    i++;
  }
  offsets.add(sourceStart + sourceText.length);
  final String text = buffer.toString();
  final bool identity = text.length == sourceText.length && text == sourceText;
  return MarkdownTextSpan(
    text: text,
    sourceStart: sourceStart,
    sourceEnd: sourceStart + sourceText.length,
    sourceOffsets: identity ? null : offsets,
    style: style,
  );
}

final RegExp _entityPattern = RegExp(
  r'&(?:[a-zA-Z][a-zA-Z0-9]{1,31}|#[0-9]{1,7}|#[xX][0-9a-fA-F]{1,6});',
);

String? _decodeEntity(String entity) {
  final String? mapped = htmlEntitiesMap[entity];
  if (mapped != null) return mapped;
  if (!entity.startsWith('&#')) return null;

  final bool hex = entity.length > 2 && (entity[2] == 'x' || entity[2] == 'X');
  final String body = entity.substring(hex ? 3 : 2, entity.length - 1);
  final int? code = int.tryParse(body, radix: hex ? 16 : 10);
  if (code == null) return null;
  if (code == 0 || code > 0x10FFFF || (code >= 0xD800 && code <= 0xDFFF)) {
    return '\uFFFD';
  }
  return String.fromCharCodes(<int>[code]);
}
