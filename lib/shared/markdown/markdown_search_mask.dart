import 'package:dart_markdown/dart_markdown.dart' as md;
import 'markdown_parser.dart';

/// 为查找替换生成与源码等长的文本：可见文字保留，Markdown 语法替换为零宽空格。
///
/// 这样查找不会命中链接地址、图片标题、HTML 标签等不可见内容，同时偏移量与
/// 原始 Markdown 完全一致，替换仍可安全地作用在源码上。
String maskMarkdownSyntaxForSearch(String source) {
  if (source.isEmpty) return source;
  final String? cached = _maskCache.remove(source);
  if (cached != null) {
    _maskCache[source] = cached;
    return cached;
  }

  final String masked = _computeMask(source);
  _maskCache[source] = masked;
  if (_maskCache.length > _maskCacheLimit) {
    _maskCache.remove(_maskCache.keys.first);
  }
  return masked;
}

const int _maskCacheLimit = 32;
final Map<String, String> _maskCache = <String, String>{};

String _computeMask(String source) {
  final List<bool> visible = List<bool>.filled(source.length, false);
  final List<md.Node> nodes = parseQwMarkdown(source);
  for (final md.Node node in nodes) {
    _walk(node, source, visible);
  }

  final StringBuffer buffer = StringBuffer();
  for (int i = 0; i < source.length; i++) {
    buffer.write(visible[i] ? source[i] : '\u200B');
  }
  return buffer.toString();
}

void _walk(md.Node node, String source, List<bool> visible) {
  if (node is md.Text) {
    _mark(visible, node.start.offset, node.end.offset);
    return;
  }
  if (node is! md.Element) return;

  switch (node.type) {
    case 'rawHtml':
    case 'image':
    case 'linkReferenceDefinition':
      return;
    case 'htmlBlock':
      _markHtmlBlock(node, visible);
      return;
    case 'paragraph':
      final String text = node.textContent.trim();
      if (text == '[TOC]') return;
      final String raw = source
          .substring(
            node.start.offset.clamp(0, source.length),
            node.end.offset.clamp(0, source.length),
          )
          .trim();
      if (raw.startsWith(r'$$') && raw.endsWith(r'$$')) return;
      break;
  }

  for (final md.Node child in node.children) {
    _walk(child, source, visible);
  }
}

void _markHtmlBlock(md.Element node, List<bool> visible) {
  for (final md.Node child in node.children) {
    if (child is! md.Text) continue;
    final String text = child.text;
    final int base = child.start.offset;
    int i = 0;
    while (i < text.length) {
      if (text.startsWith('<!--', i)) {
        final int end = text.indexOf('-->', i + 4);
        i = end < 0 ? text.length : end + 3;
        continue;
      }
      if (text[i] == '<') {
        final int end = text.indexOf('>', i + 1);
        if (end < 0) break;
        i = end + 1;
        continue;
      }
      final int start = i;
      while (i < text.length && text[i] != '<') {
        i++;
      }
      _mark(visible, base + start, base + i);
    }
  }
}

void _mark(List<bool> visible, int start, int end) {
  final int from = start.clamp(0, visible.length);
  final int to = end.clamp(0, visible.length);
  for (int i = from; i < to; i++) {
    visible[i] = true;
  }
}
