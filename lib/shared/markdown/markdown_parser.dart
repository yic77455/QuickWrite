import 'package:dart_markdown/dart_markdown.dart';

/// 项目统一的 Markdown 解析器
///
/// 开启 CommonMark / GFM 的全部语法，并保留每个节点与标记的源码位置。
Markdown createQwMarkdown() {
  return Markdown(
    enableAtxHeading: true,
    enableBlankLine: true,
    enableBlockquote: true,
    enableIndentedCodeBlock: true,
    enableFencedBlockquote: true,
    enableFencedCodeBlock: true,
    enableList: true,
    enableParagraph: true,
    enableSetextHeading: true,
    enableTable: true,
    enableHtmlBlock: true,
    enableLinkReferenceDefinition: true,
    enableThematicBreak: true,
    enableAutolinkExtension: true,
    enableAutolink: true,
    enableBackslashEscape: true,
    enableCodeSpan: true,
    enableEmoji: true,
    enableEmphasis: true,
    enableHardLineBreak: true,
    enableImage: true,
    enableLink: true,
    enableKbd: true,
    enableRawHtml: true,
    enableSoftLineBreak: true,
    enableStrikethrough: true,
    enableHighlight: true,
    enableSubscript: true,
    enableSuperscript: true,
    enableFootnote: true,
    enableTaskList: true,
    forceTightList: false,
  );
}

/// 解析 Markdown，返回带源码区间的 AST
///
/// 行首全角空格会被块解析器当作空白裁掉，先替换成等长私有字符保护起来，
/// 渲染时再还原成 emsp，源码偏移保持不变。
List<Node> parseQwMarkdown(String source) {
  final List<Node>? cached = _parseCache.remove(source);
  if (cached != null) {
    // LRU：命中后移到末尾
    _parseCache[source] = cached;
    return cached;
  }

  final List<Node> nodes = createQwMarkdown().parse(
    protectMarkdownFullWidthSpaces(source),
  );
  _parseCache[source] = nodes;
  if (_parseCache.length > _parseCacheLimit) {
    _parseCache.remove(_parseCache.keys.first);
  }
  return nodes;
}

const int _parseCacheLimit = 24;
final Map<String, List<Node>> _parseCache = <String, List<Node>>{};

const String markdownFullWidthSpaceSentinel = '\uE000';

String protectMarkdownFullWidthSpaces(String source) {
  if (!source.contains('\u3000')) return source;
  return source.replaceAll('\u3000', markdownFullWidthSpaceSentinel);
}

String restoreMarkdownFullWidthSpaces(String text) {
  if (!text.contains(markdownFullWidthSpaceSentinel)) return text;
  return text.replaceAll(markdownFullWidthSpaceSentinel, '\u2003');
}
