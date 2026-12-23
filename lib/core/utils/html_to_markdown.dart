import 'dart:math' as math;
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;

/// HTML 转 Markdown 的结果
class HtmlMarkdownResult {
  const HtmlMarkdownResult({
    required this.markdown,
    required this.hasTextOutsideImages,
  });

  /// 转换后的 Markdown 文本
  final String markdown;

  /// 选区除去图片后是否包含实质文字（区分图文选区与单图复制）
  final bool hasTextOutsideImages;
}

/// 剪贴板 HTML 转 Markdown
///
/// 保留标题、粗斜体、下划线、删除线、颜色与背景色（`<span>` 内联样式）、列表、
/// 引用、代码块、链接、图片与表格，输出与项目 Markdown 渲染器对齐的语法。
class HtmlToMarkdown {
  HtmlToMarkdown._();

  static const Set<String> _ignoredTags = <String>{
    'script', 'style', 'noscript', 'svg', 'canvas', 'template', 'head',
    'meta', 'link', 'title', 'base', 'iframe', 'object', 'embed',
    'input', 'button', 'select', 'textarea',
  };

  static const Set<String> _blockTags = <String>{
    'p', 'div', 'section', 'article', 'main', 'aside', 'header', 'footer',
    'figure', 'figcaption', 'center', 'address', 'blockquote', 'pre',
    'ul', 'ol', 'dl', 'dt', 'dd', 'table', 'thead', 'tbody', 'tfoot', 'tr',
    'h1', 'h2', 'h3', 'h4', 'h5', 'h6', 'hr', 'details', 'summary', 'li',
  };

  static const Map<String, String> _namedColors = <String, String>{
    'black': '#000000', 'white': '#FFFFFF', 'red': '#FF0000', 'blue': '#0000FF',
    'green': '#008000', 'yellow': '#FFFF00', 'orange': '#FFA500', 'purple': '#800080',
    'gray': '#808080', 'grey': '#808080', 'brown': '#A52A2A', 'pink': '#FFC0CB',
  };

  /// 将剪贴板 HTML 片段转换为 Markdown；sourceUrl 用于补全相对链接与图片地址
  static HtmlMarkdownResult convert(String html, {String? sourceUrl}) {
    final String baseUrl = _normalizeBaseUrl(sourceUrl);
    final dom.DocumentFragment fragment = html_parser.parseFragment(html);
    final List<dom.Element> toRemove = fragment
        .querySelectorAll(_ignoredTags.join(','))
        .toList(growable: false);
    for (final dom.Element el in toRemove) {
      el.remove();
    }

    final bool hasText = _hasTextOutsideImages(fragment.nodes);
    final List<String> blocks = _renderBlocks(fragment.nodes, baseUrl);
    final String markdown = _collapseBlankLines(blocks.join('\n\n')).trim();
    return HtmlMarkdownResult(
      markdown: markdown,
      hasTextOutsideImages: hasText,
    );
  }

  static bool _hasTextOutsideImages(List<dom.Node> nodes) {
    for (final dom.Node node in nodes) {
      if (node is dom.Text) {
        if (_cleanText(node.text).trim().isNotEmpty) return true;
      } else if (node is dom.Element) {
        final String tag = node.localName?.toLowerCase() ?? '';
        if (tag == 'img' || _ignoredTags.contains(tag)) continue;
        if (_hasTextOutsideImages(node.nodes)) return true;
      }
    }
    return false;
  }

  static List<String> _renderBlocks(List<dom.Node> nodes, String baseUrl) {
    final List<String> blocks = <String>[];
    final StringBuffer inlineBuffer = StringBuffer();

    void flushInline() {
      if (inlineBuffer.isEmpty) return;
      final String text = inlineBuffer.toString().trim();
      inlineBuffer.clear();
      if (text.isNotEmpty) blocks.add(_collapseBlankLines(text));
    }

    for (final dom.Node node in nodes) {
      if (node is dom.Text) {
        inlineBuffer.write(_escapeText(_cleanText(node.text)));
        continue;
      }
      if (node is! dom.Element) continue;
      final String tag = node.localName?.toLowerCase() ?? '';
      if (!_blockTags.contains(tag)) {
        inlineBuffer.write(_renderInlineElement(node, baseUrl));
        continue;
      }

      flushInline();
      switch (tag) {
        case 'hr':
          blocks.add('---');
        case 'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6':
          final int level = int.parse(tag.substring(1));
          final String text =
              _renderInline(node.nodes, baseUrl).replaceAll('\n', ' ').trim();
          if (text.isNotEmpty) blocks.add('${'#' * level} $text');
        case 'pre':
          String code = node.text
              .replaceAll('\r\n', '\n')
              .replaceAll('\r', '\n');
          while (code.endsWith('\n')) {
            code = code.substring(0, code.length - 1);
          }
          if (code.startsWith('\n')) code = code.substring(1);
          if (code.trim().isNotEmpty) {
            final String fence = code.contains('```') ? '````' : '```';
            blocks.add('$fence\n$code\n$fence');
          }
        case 'blockquote':
          final String inner = _renderBlocks(node.nodes, baseUrl).join('\n\n');
          if (inner.isNotEmpty) {
            blocks.add(
              inner
                  .split('\n')
                  .map((String line) => line.isEmpty ? '>' : '> $line')
                  .join('\n'),
            );
          }
        case 'ul' || 'ol':
          final String list = _renderList(node, tag == 'ol', 0, baseUrl);
          if (list.isNotEmpty) blocks.add(list);
        case 'table':
          final String table = _renderTable(node, baseUrl);
          if (table.isNotEmpty) blocks.add(table);
        default:
          blocks.addAll(_renderBlocks(node.nodes, baseUrl));
      }
    }
    flushInline();
    return blocks.where((String block) => block.trim().isNotEmpty).toList();
  }

  static String _renderInline(List<dom.Node> nodes, String baseUrl) {
    final StringBuffer buffer = StringBuffer();
    for (final dom.Node node in nodes) {
      if (node is dom.Text) {
        buffer.write(_escapeText(_cleanText(node.text)));
      } else if (node is dom.Element) {
        buffer.write(_renderInlineElement(node, baseUrl));
      }
    }
    return buffer.toString();
  }

  static String _renderInlineElement(dom.Element el, String baseUrl) {
    final String tag = el.localName?.toLowerCase() ?? '';
    if (_ignoredTags.contains(tag)) return '';

    switch (tag) {
      case 'br':
        return '<br>';
      case 'img':
        return _renderImage(el, baseUrl);
      case 'a':
        return _renderLink(el, baseUrl);
      case 'code':
        final String code = el.text.replaceAll('\n', ' ').trim();
        if (code.isEmpty) return '';
        return code.contains('`') ? '`` $code ``' : '`$code`';
      case 'kbd':
        final String text = _inlinePlainText(el, baseUrl).trim();
        return text.isEmpty ? '' : '<kbd>$text</kbd>';
      case 'u':
        return _wrapInline('<u>', _renderInline(el.nodes, baseUrl), '</u>');
      case 'mark':
        return _wrapInline('<mark>', _renderInline(el.nodes, baseUrl), '</mark>');
      case 'sub':
        return _wrapInline('<sub>', _renderInline(el.nodes, baseUrl), '</sub>');
      case 'sup':
        return _wrapInline('<sup>', _renderInline(el.nodes, baseUrl), '</sup>');
      case 'del' || 's' || 'strike':
        return _wrapInline('~~', _renderInline(el.nodes, baseUrl), '~~');
      case 'b' || 'strong':
        return _applyInlineStyles(
          el,
          _renderInline(el.nodes, baseUrl),
          forceBold: true,
          baseUrl: baseUrl,
        );
      case 'i' || 'em':
        return _applyInlineStyles(
          el,
          _renderInline(el.nodes, baseUrl),
          forceItalic: true,
          baseUrl: baseUrl,
        );
      default:
        if (_blockTags.contains(tag)) {
          final String content = _renderInline(el.nodes, baseUrl)
              .replaceAll('\n', ' ')
              .trim();
          return content.isEmpty ? '' : ' $content ';
        }
        return _applyInlineStyles(
          el,
          _renderInline(el.nodes, baseUrl),
          baseUrl: baseUrl,
        );
    }
  }

  static String _applyInlineStyles(
    dom.Element el,
    String inner, {
    bool forceBold = false,
    bool forceItalic = false,
    required String baseUrl,
  }) {
    if (inner.trim().isEmpty) return inner;

    final Map<String, String> css = _parseCssStyle(el.attributes['style']);
    bool bold = forceBold;
    bool italic = forceItalic;
    bool underline = false;
    bool strike = false;

    final String weight = (css['font-weight'] ?? '').toLowerCase();
    if (weight == 'bold' || weight == 'bolder' || (int.tryParse(weight) ?? 0) >= 600) {
      bold = true;
    }
    final String fontStyle = (css['font-style'] ?? '').toLowerCase();
    if (fontStyle.contains('italic') || fontStyle.contains('oblique')) {
      italic = true;
    }
    final String decoration =
        '${css['text-decoration'] ?? ''} ${css['text-decoration-line'] ?? ''}'
            .toLowerCase();
    if (decoration.contains('underline')) underline = true;
    if (decoration.contains('line-through')) strike = true;

    String? color = _parseColor(css['color'] ?? '');
    String? bg = _parseColor(css['background-color'] ?? css['background'] ?? '');
    final String? fontColorAttr = el.attributes['color'];
    if (color == null && fontColorAttr != null) {
      color = _parseColor(fontColorAttr);
    }

    String result = inner;
    if (bold) result = _wrapInline('**', result, '**');
    if (italic) result = _wrapInline('*', result, '*');
    if (strike) result = _wrapInline('~~', result, '~~');
    if (underline) result = _wrapInline('<u>', result, '</u>');
    if (color != null || bg != null) {
      final StringBuffer style = StringBuffer('style="');
      if (color != null) style.write('color:$color;');
      if (bg != null) style.write('background-color:$bg;');
      style.write('"');
      result = _wrapInline('<span $style>', result, '</span>');
    }
    return result;
  }

  static String _renderLink(dom.Element el, String baseUrl) {
    final String inner = _renderInline(el.nodes, baseUrl);
    final String? href = _resolveLinkUrl(el.attributes['href'], baseUrl);
    if (href == null || href.startsWith('#')) return inner;
    final String text = inner.replaceAll('\n', ' ').trim();
    if (text.isEmpty) return href;
    if (text == href && (href.startsWith('http://') || href.startsWith('https://'))) {
      return href;
    }
    return '[$text]($href)';
  }

  static String _renderImage(dom.Element el, String baseUrl) {
    String? src;
    for (final String key in const <String>[
      'data-src', 'data-original', 'data-url', 'src',
    ]) {
      final String? value = el.attributes[key]?.trim();
      if (value != null && value.isNotEmpty && value != 'about:blank') {
        src = value;
        break;
      }
    }
    final String alt = (el.attributes['alt'] ?? '')
        .replaceAll('[', '')
        .replaceAll(']', '')
        .trim();
    final String? url = _resolveImageUrl(src, baseUrl);
    if (url == null) return alt;
    return '![$alt]($url)';
  }

  static String _renderList(
    dom.Element listEl,
    bool ordered,
    int depth,
    String baseUrl,
  ) {
    final String indent = '    ' * depth;
    final List<String> lines = <String>[];
    int index = 0;
    for (final dom.Element li in listEl.children) {
      if ((li.localName ?? '').toLowerCase() != 'li') continue;
      index++;
      final String marker = ordered ? '$index. ' : '- ';

      final List<dom.Node> contentNodes = <dom.Node>[];
      final List<dom.Element> subLists = <dom.Element>[];
      for (final dom.Node child in li.nodes) {
        if (child is dom.Element) {
          final String childTag = (child.localName ?? '').toLowerCase();
          if (childTag == 'ul' || childTag == 'ol') {
            subLists.add(child);
            continue;
          }
        }
        contentNodes.add(child);
      }

      final List<String> textBlocks = _renderBlocks(contentNodes, baseUrl);
      if (textBlocks.isEmpty) {
        lines.add('$indent$marker'.trimRight());
      } else {
        final List<String> itemLines =
            textBlocks.join('\n').split('\n');
        lines.add('$indent$marker${itemLines.first}'.trimRight());
        for (int i = 1; i < itemLines.length; i++) {
          final String line = itemLines[i];
          lines.add(line.isEmpty ? '' : '$indent    $line');
        }
      }

      for (final dom.Element subList in subLists) {
        final String subTag = (subList.localName ?? '').toLowerCase();
        final String rendered =
            _renderList(subList, subTag == 'ol', depth + 1, baseUrl);
        if (rendered.isNotEmpty) lines.add(rendered);
      }
    }
    return lines.join('\n').trimRight();
  }

  static String _renderTable(dom.Element table, String baseUrl) {
    final List<List<String>> rows = <List<String>>[];
    for (final dom.Element tr in table.querySelectorAll('tr')) {
      final List<String> cells = <String>[];
      for (final dom.Element cell in tr.children) {
        final String cellTag = (cell.localName ?? '').toLowerCase();
        if (cellTag != 'th' && cellTag != 'td') continue;
        cells.add(
          _renderInline(cell.nodes, baseUrl)
              .replaceAll('\n', ' ')
              .replaceAll('|', r'\|')
              .trim(),
        );
      }
      if (cells.isNotEmpty) rows.add(cells);
    }
    if (rows.isEmpty) return '';

    final int cols = rows.fold<int>(
      1,
      (int maxCols, List<String> row) => math.max(maxCols, row.length),
    );
    final List<String> lines = <String>[];
    for (int i = 0; i < rows.length; i++) {
      final List<String> row = List<String>.from(rows[i])
        ..addAll(List<String>.filled(cols - rows[i].length, ''));
      lines.add('| ${row.join(' | ')} |');
      if (i == 0) {
        lines.add('| ${List<String>.filled(cols, '---').join(' | ')} |');
      }
    }
    return lines.join('\n');
  }

  static String _inlinePlainText(dom.Element el, String baseUrl) =>
      _renderInline(el.nodes, baseUrl);

  static String _cleanText(String text) => text
      .replaceAll('\u00A0', ' ')
      .replaceAll('\r\n', '\n')
      .replaceAll('\r', '\n');
  static String _escapeText(String text) {
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < text.length; i++) {
      final String ch = text[i];
      switch (ch) {
        case '\\':
          buffer.write(r'\\');
        case '`':
          buffer.write(r'\`');
        case '*':
          buffer.write(r'\*');
        case '_':
          buffer.write(r'\_');
        case '[':
          buffer.write(r'\[');
        case ']':
          buffer.write(r'\]');
        case '~':
          buffer.write(r'\~');
        case '<':
          buffer.write(r'\<');
        case '>':
          buffer.write(r'\>');
        default:
          buffer.write(ch);
      }
    }
    return buffer.toString();
  }

  static String _wrapInline(String open, String content, String close) {
    final String trimmed = content.trim();
    if (trimmed.isEmpty) return content;
    final int start = content.indexOf(trimmed);
    final String leading = content.substring(0, math.max(0, start));
    final String trailing = content.substring(
      math.min(content.length, start + trimmed.length),
    );
    return '$leading$open$trimmed$close$trailing';
  }

  static String _collapseBlankLines(String text) =>
      text.replaceAll(RegExp(r'\n[ \t]*\n(\s*\n)+'), '\n\n');

  static String _normalizeBaseUrl(String? sourceUrl) {
    if (sourceUrl == null) return '';
    return sourceUrl.trim();
  }

  static String? _resolveLinkUrl(String? raw, String baseUrl) {
    if (raw == null) return null;
    final String value = raw.trim();
    if (value.isEmpty || value.toLowerCase().startsWith('javascript:')) {
      return null;
    }
    final Uri? uri = Uri.tryParse(value);
    if (uri != null && uri.hasScheme) return value;
    if (baseUrl.isEmpty) return value.startsWith('#') ? null : value;
    final Uri? base = Uri.tryParse(baseUrl);
    if (base == null || !base.hasScheme) return value;
    return base.resolve(value).toString();
  }

  static String? _resolveImageUrl(String? raw, String baseUrl) {
    if (raw == null) return null;
    final String value = raw.trim();
    if (value.isEmpty) return null;
    if (value.startsWith('data:image/')) return value;
    if (value.startsWith('http://') || value.startsWith('https://')) {
      return value;
    }
    if (value.startsWith('//')) return 'https:$value';
    if (baseUrl.isNotEmpty) {
      final Uri? base = Uri.tryParse(baseUrl);
      if (base != null && (base.scheme == 'http' || base.scheme == 'https')) {
        final String resolved = base.resolve(value).toString();
        if (resolved.startsWith('http://') || resolved.startsWith('https://')) {
          return resolved;
        }
      }
    }
    return null;
  }

  static Map<String, String> _parseCssStyle(String? style) {
    final Map<String, String> result = <String, String>{};
    if (style == null || style.isEmpty) return result;
    for (final String part in style.split(';')) {
      final int colon = part.indexOf(':');
      if (colon <= 0) continue;
      final String key = part.substring(0, colon).trim().toLowerCase();
      final String value = part.substring(colon + 1).trim();
      if (key.isNotEmpty && value.isNotEmpty) result[key] = value;
    }
    return result;
  }

  static String? _parseColor(String raw) {
    final String value = raw.trim().toLowerCase();
    if (value.isEmpty || value == 'transparent' || value == 'inherit' || value == 'initial') {
      return null;
    }
    String? hex;
    if (value.startsWith('#')) {
      final String h = value.substring(1);
      if (h.length == 3) {
        hex = '${h[0]}${h[0]}${h[1]}${h[1]}${h[2]}${h[2]}';
      } else if (h.length == 6 || h.length == 8) {
        hex = h.substring(0, 6);
      }
    } else if (value.startsWith('rgb(') || value.startsWith('rgba(')) {
      final String inner = value.substring(value.indexOf('(') + 1, value.indexOf(')'));
      final List<String> parts = inner.split(',').map((String s) => s.trim()).toList();
      if (parts.length >= 3) {
        final int? r = _channelValue(parts[0]);
        final int? g = _channelValue(parts[1]);
        final int? b = _channelValue(parts[2]);
        if (r != null && g != null && b != null) {
          hex = _toHexByte(r) + _toHexByte(g) + _toHexByte(b);
        }
      }
    } else {
      hex = _namedColors[value]?.substring(1);
    }
    if (hex == null || hex.length != 6) return null;
    return '#${hex.toUpperCase()}';
  }

  static int? _channelValue(String part) {
    if (part.endsWith('%')) {
      final double? pct = double.tryParse(part.substring(0, part.length - 1));
      return pct == null ? null : (pct * 2.55).round().clamp(0, 255);
    }
    return int.tryParse(part)?.clamp(0, 255);
  }

  static String _toHexByte(int value) =>
      value.toRadixString(16).padLeft(2, '0');
}
