import 'dart:async';
import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/url_opener.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_node.dart';
import 'package:quick_write/shared/markdown/markdown_style.dart';
import 'package:quick_write/shared/markdown/markdown_view.dart';

/// 文本卡片的 Markdown 预览
class SettingGraphMarkdownPreview extends StatefulWidget {
  const SettingGraphMarkdownPreview({
    super.key,
    required this.source,
    required this.textColor,
    required this.hintColor,
    this.highlightKeyword,
    this.highlightOccurrence = 0,
    this.onTapSourceOffset,
  });

  final String source;
  final Color textColor;
  final Color hintColor;

  /// 需要在预览文本中高亮的关键词
  final String? highlightKeyword;

  /// 当前命中是关键词的第几次出现
  final int highlightOccurrence;
  final ValueChanged<int?>? onTapSourceOffset;

  @override
  State<SettingGraphMarkdownPreview> createState() =>
      SettingGraphMarkdownPreviewState();
}

class SettingGraphMarkdownPreviewState
    extends State<SettingGraphMarkdownPreview> {
  static const List<String> _monoFallback = <String>[
    'Consolas',
    'Cascadia Mono',
    'Menlo',
    'Courier New',
  ];

  final GlobalKey<QwMarkdownViewState> _viewKey =
      GlobalKey<QwMarkdownViewState>();

  QwMarkdownStyle? _style;
  ThemeData? _styleTheme;
  Color? _styleTextColor;

  @override
  Widget build(BuildContext context) {
    return QwMarkdownView(
      key: _viewKey,
      source: widget.source,
      style: _resolveStyle(context),
      highlightKeyword: widget.highlightKeyword,
      highlightOccurrence: widget.highlightOccurrence,
      onTapSourceOffset: widget.onTapSourceOffset,
      onTapLink: (String href) => unawaited(UrlOpener.open(href)),
      placeholder: Text(
        '输入文本内容',
        style: settingGraphTextStyle(
          TextStyle(color: widget.hintColor, height: 1.55),
          fontSize: 13,
        ),
      ),
    );
  }

  /// 把预览中的点击位置换算回 Markdown 源码偏移
  int? sourceOffsetAt(Offset globalPosition) {
    return _viewKey.currentState?.sourceOffsetAt(globalPosition);
  }

  /// 当前命中在预览中的局部纵坐标，供滚动定位
  double? highlightLocalY(int occurrence) {
    return _viewKey.currentState?.highlightLocalY(occurrence);
  }

  /// 按源码偏移反查预览中的纵坐标，供退出编辑时还原视口
  double? localYForSourceOffset(int sourceOffset) {
    return _viewKey.currentState?.localYForSourceOffset(sourceOffset);
  }

  QwMarkdownStyle _resolveStyle(BuildContext context) {
    final ThemeData theme = Theme.of(context);
    final QwMarkdownStyle? cached = _style;
    if (cached != null &&
        identical(_styleTheme, theme) &&
        _styleTextColor == widget.textColor) {
      return cached;
    }
    _styleTheme = theme;
    _styleTextColor = widget.textColor;

    final ColorScheme scheme = theme.colorScheme;
    final TextStyle base = settingGraphTextStyle(
      TextStyle(color: widget.textColor, height: 1.55),
      fontSize: 13,
    );
    return _style = QwMarkdownStyle.fromTheme(theme).copyWith(
      paragraph: base,
      h1: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.35,
          fontWeight: FontWeight.w700,
        ),
        fontSize: 19,
      ),
      h2: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.4,
          fontWeight: FontWeight.w700,
        ),
        fontSize: 16,
      ),
      h3: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.45,
          fontWeight: FontWeight.w700,
        ),
        fontSize: 14,
      ),
      h4: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.5,
          fontWeight: FontWeight.w600,
        ),
        fontSize: 13,
      ),
      h5: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.5,
          fontWeight: FontWeight.w600,
        ),
        fontSize: 13,
      ),
      h6: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.5,
          fontWeight: FontWeight.w600,
        ),
        fontSize: 13,
      ),
      emphasis: base.copyWith(fontStyle: FontStyle.italic),
      strong: base.copyWith(fontWeight: FontWeight.w700),
      codeSpan: base.copyWith(
        fontFamily: 'monospace',
        fontFamilyFallback: _monoFallback,
        fontSize: settingGraphFontSize(12),
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.7),
      ),
      codeBlock: TextStyle(
        color: widget.textColor,
        fontFamily: 'monospace',
        fontFamilyFallback: _monoFallback,
        height: 1.45,
        fontSize: settingGraphFontSize(12),
      ),
      blockquote: base.copyWith(
        color: widget.textColor.withValues(alpha: 0.78),
      ),
      tableHead: settingGraphTextStyle(
        TextStyle(
          color: widget.textColor,
          height: 1.45,
          fontWeight: FontWeight.w600,
        ),
        fontSize: 12.5,
      ),
      tableBody: settingGraphTextStyle(
        TextStyle(color: widget.textColor, height: 1.45),
        fontSize: 12.5,
      ),
      link: base.copyWith(color: scheme.primary),
      bullet: base.copyWith(color: widget.textColor.withValues(alpha: 0.6)),
      highlightColor: Colors.amber.withValues(alpha: 0.45),
      kbd: base.copyWith(
        fontFamily: 'monospace',
        fontFamilyFallback: _monoFallback,
        fontSize: settingGraphFontSize(11),
        fontWeight: FontWeight.w600,
        backgroundColor: scheme.surfaceContainerHighest.withValues(alpha: 0.8),
      ),
      mathInline: TextStyle(
        color: widget.textColor,
        fontFamily: 'serif',
        fontStyle: FontStyle.italic,
        fontSize: settingGraphFontSize(14),
      ),
      mathBlock: TextStyle(
        color: widget.textColor,
        fontFamily: 'serif',
        fontStyle: FontStyle.italic,
        fontSize: settingGraphFontSize(16),
        height: 1.5,
      ),
      codeBlockDecoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: scheme.outlineVariant.withValues(alpha: 0.7)),
      ),
      blockquoteDecoration: BoxDecoration(
        border: Border(
          left: BorderSide(
            color: scheme.primary.withValues(alpha: 0.75),
            width: 3,
          ),
        ),
      ),
      blockquotePadding: const EdgeInsets.only(left: 10),
      tableBorder: TableBorder.all(
        color: scheme.outlineVariant.withValues(alpha: 0.6),
        width: 0.8,
      ),
      tableCellPadding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
      horizontalRuleColor: scheme.outlineVariant.withValues(alpha: 0.6),
      blockSpacing: 6,
      softBreakAsNewline: true,
    );
  }
}
