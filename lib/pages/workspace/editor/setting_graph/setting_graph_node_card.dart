import 'dart:io';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/clean_scroll.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'package:quick_write/shared/widgets/qw_tooltip.dart';
import 'setting_graph_node.dart';
import 'setting_graph_outline_data.dart';
import 'setting_graph_outline_preview.dart';
import 'setting_graph_text_editor.dart';

/// 隐藏标题栏时保留的拖动条高度
const double settingGraphDragGripHeight = 18;

/// 设定图谱节点卡片
class SettingGraphNodeCard extends StatefulWidget {
  const SettingGraphNodeCard({
    super.key,
    required this.node,
    required this.state,
    this.imageFilePath,
    this.sourcePreview,
    this.onTitleChanged,
    this.onTextContentChanged,
    this.onContentDoubleTap,
    this.onEditBegin,
    this.onEditEnd,
    this.onUndo,
    this.onRedo,
    this.onRecordSnapshot,
    this.restoreState,
    this.historyVersion = 0,
  });

  final GraphNode node;
  final NodeRenderState state;

  /// 图片节点的绝对路径
  final String? imageFilePath;

  /// 设定或节点卡片引用的大纲内容
  final SettingGraphOutlineNode? sourcePreview;

  final ValueChanged<String>? onTitleChanged;
  final SettingGraphTextChanged? onTextContentChanged;

  /// 内容区双击回调，仅内容区响应，标题与底部来源区不触发
  final VoidCallback? onContentDoubleTap;
  final VoidCallback? onEditBegin;
  final VoidCallback? onEditEnd;
  final VoidCallback? onUndo;
  final VoidCallback? onRedo;
  final SettingGraphTextUndoRecorder? onRecordSnapshot;
  final SettingGraphTextSnapshot? restoreState;
  final int historyVersion;

  @override
  State<SettingGraphNodeCard> createState() => _SettingGraphNodeCardState();
}

class _SettingGraphNodeCardState extends State<SettingGraphNodeCard> {
  late final TextEditingController _titleController = TextEditingController(
    text: settingGraphNodeTitle(widget.node),
  );
  final FocusNode _titleFocusNode = FocusNode();
  final ScrollController _contentScrollController = ScrollController();

  bool _isEditingTitle = false;
  DateTime? _lastTitleTapAt;

  /// 内容区最近一次有效点击的位置与时间，用于识别双击
  Offset? _lastContentTapPosition;
  DateTime? _lastContentTapAt;
  Offset? _contentPointerDownPosition;

  @override
  void initState() {
    super.initState();
    _titleFocusNode.addListener(_handleTitleFocusChanged);
  }

  @override
  void didUpdateWidget(covariant SettingGraphNodeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.historyVersion != oldWidget.historyVersion) {
      _titleController.text = settingGraphNodeTitle(widget.node);
      return;
    }
    if (_titleFocusNode.hasFocus) return;
    final String title = settingGraphNodeTitle(widget.node);
    if (_titleController.text != title) _titleController.text = title;
  }

  @override
  void dispose() {
    if (_titleFocusNode.hasFocus) widget.onEditEnd?.call();
    _titleFocusNode.removeListener(_handleTitleFocusChanged);
    _titleController.dispose();
    _contentScrollController.dispose();
    _titleFocusNode.dispose();
    super.dispose();
  }

  void _handleTitleFocusChanged() {
    if (_titleFocusNode.hasFocus) {
      widget.onEditBegin?.call();
      return;
    }
    if (!_isEditingTitle) return;
    _commitTitle();
    widget.onEditEnd?.call();
  }

  void _handleTitlePointerUp(PointerUpEvent event) {
    final DateTime now = DateTime.now();
    final DateTime? last = _lastTitleTapAt;
    if (last != null && now.difference(last) <= kDoubleTapTimeout) {
      _lastTitleTapAt = null;
      _startTitleEdit();
      return;
    }
    _lastTitleTapAt = now;
  }

  /// 内容区按下时只记录左键起点，拖动与滚动不参与双击判断
  void _handleContentPointerDown(PointerDownEvent event) {
    _contentPointerDownPosition = (event.buttons & kPrimaryButton) == 0
        ? null
        : event.position;
  }

  /// 内容区抬手时识别双击并触发跳转
  void _handleContentPointerUp(PointerUpEvent event) {
    final Offset? downPosition = _contentPointerDownPosition;
    _contentPointerDownPosition = null;
    final VoidCallback? onDoubleTap = widget.onContentDoubleTap;
    if (onDoubleTap == null || downPosition == null) return;
    if ((event.position - downPosition).distance > 8) return;

    final DateTime now = DateTime.now();
    final DateTime? last = _lastContentTapAt;
    final Offset? lastPosition = _lastContentTapPosition;
    if (last != null &&
        lastPosition != null &&
        now.difference(last) <= kDoubleTapTimeout &&
        (event.position - lastPosition).distance <= 16) {
      _lastContentTapAt = null;
      _lastContentTapPosition = null;
      onDoubleTap();
      return;
    }
    _lastContentTapAt = now;
    _lastContentTapPosition = event.position;
  }

  void _startTitleEdit() {
    if (_isEditingTitle || widget.onTitleChanged == null) return;
    setState(() => _isEditingTitle = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _titleFocusNode.requestFocus();
      _titleController.selection = TextSelection.collapsed(
        offset: _titleController.text.length,
      );
    });
  }

  void _commitTitle() {
    if (!_isEditingTitle) return;
    setState(() => _isEditingTitle = false);

    final String title = _titleController.text.trim();
    if (title.isEmpty) {
      _titleController.text = settingGraphNodeTitle(widget.node);
      return;
    }
    if (title != settingGraphNodeTitle(widget.node)) {
      widget.onTitleChanged?.call(title);
    }
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final SettingGraphNodeType type = SettingGraphNodeType.fromValue(
      widget.node.type,
    );
    final Color accent = settingGraphNodeAccent(type);
    final bool highlighted =
        widget.state.isSelected || widget.state.isConnectionTarget;
    final bool chromeHidden = settingGraphNodeChromeHidden(widget.node);
    final SettingGraphCardStyle cardStyle = settingGraphNodeCardStyle(
      widget.node,
    );
    final bool minimal = cardStyle == SettingGraphCardStyle.minimal;
    // 极简风格不画标题栏与来源栏，标题改以标题块呈现
    final bool showChrome = !chromeHidden && !minimal;
    final bool showTitleBlock = minimal && !chromeHidden;
    final String sourceLabel = settingGraphNodeSourceLabel(widget.node);
    final Color? customColor = settingGraphNodeCardColor(widget.node);
    final double opacity = settingGraphNodeOpacity(widget.node);
    final bool isMobile = PlatformCapabilities.isMobile;
    final bool isTextCard = type == SettingGraphNodeType.text;
    // 移动端只从标题区拖动；桌面文本卡片从标题与底部来源区拖动，其余整卡可拖
    final bool limitedDragZones = isMobile || isTextCard;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double fallback = widget.node.height ?? 180;
        final double height = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : (constraints.minHeight > fallback
                  ? constraints.minHeight
                  : fallback);

        Widget card = Builder(
          builder: (cardContext) {
            final ColorScheme scheme = Theme.of(cardContext).colorScheme;
            final Color cardColor = _cardColor(type, scheme, customColor);
            Widget body = _buildBody(cardContext, type, accent);
            Widget? header;
            if (showChrome) {
              header = _buildHeader(cardContext, type, accent);
              if (limitedDragZones) header = NodeDragHandle(child: header);
            }
            Widget? title;
            if (showTitleBlock) {
              title = _buildMinimalTitle(cardContext);
              if (limitedDragZones) title = NodeDragHandle(child: title);
            }
            Widget? footer;
            if (showChrome && sourceLabel.isNotEmpty) {
              footer = _buildSource(
                cardContext,
                accent,
                cardColor,
                sourceLabel,
                cardStyle,
              );
              if (isTextCard && !isMobile) {
                footer = NodeDragHandle(child: footer);
              }
            }
            if (widget.onContentDoubleTap != null) {
              body = Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handleContentPointerDown,
                onPointerUp: _handleContentPointerUp,
                child: body,
              );
            }

            return AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              clipBehavior: Clip.antiAlias,
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: highlighted
                      ? scheme.primary
                      : widget.state.isHovered
                      ? accent.withValues(alpha: 0.55)
                      : type == SettingGraphNodeType.text
                      ? accent.withValues(alpha: 0.28)
                      : scheme.outlineVariant.withValues(alpha: 0.65),
                  width: highlighted ? 1.6 : 1,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(
                      alpha: widget.state.isDragging ? 0.18 : 0.07,
                    ),
                    blurRadius: widget.state.isDragging ? 22 : 10,
                    offset: Offset(0, widget.state.isDragging ? 10 : 3),
                  ),
                ],
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (header != null) ...[
                    header,
                    _buildDividerLine(cardColor, cardStyle),
                  ] else if (limitedDragZones && title == null)
                    NodeDragHandle(child: _buildDragGrip(cardContext)),
                  ?title,
                  Expanded(child: body),
                  ?footer,
                ],
              ),
            );
          },
        );

        if (customColor != null) {
          final Color onColor = customColor.computeLuminance() > 0.5
              ? const Color(0xFF1F1F1F)
              : Colors.white;
          card = Theme(
            data: Theme.of(context).copyWith(
              colorScheme: colorScheme.copyWith(
                surface: customColor,
                onSurface: onColor,
                onSurfaceVariant: onColor.withValues(alpha: 0.75),
                outlineVariant: onColor.withValues(alpha: 0.25),
              ),
            ),
            child: card,
          );
        }
        if (opacity < 1) card = Opacity(opacity: opacity, child: card);

        Widget result = SizedBox(height: height, child: card);
        if (!limitedDragZones) result = NodeDragHandle(child: result);
        return result;
      },
    );
  }

  Widget _buildDragGrip(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: settingGraphDragGripHeight,
      child: Center(
        child: Container(
          width: 32,
          height: 3,
          decoration: BoxDecoration(
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
            borderRadius: BorderRadius.circular(2),
          ),
        ),
      ),
    );
  }

  /// 极简风格的标题块：没有图标与类型标签，只留一行加粗大标题
  Widget _buildMinimalTitle(BuildContext context) {
    final TextStyle style = settingGraphTextStyle(
      (context.titleLarge ?? const TextStyle()).copyWith(
        fontWeight: FontWeight.w700,
        height: 1.25,
        color: Theme.of(context).colorScheme.onSurface,
      ),
    );

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
      child: _buildTitle(context, style),
    );
  }

  /// 一像素分隔线：默认两端渐隐，无分隔线风格下留空
  Widget _buildDividerLine(Color cardColor, SettingGraphCardStyle style) {
    if (style == SettingGraphCardStyle.noDivider) {
      return const SizedBox(height: settingGraphCardDividerHeight);
    }

    final Color color = _dividerColor(cardColor);
    return Container(
      height: settingGraphCardDividerHeight,
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            color.withValues(alpha: 0),
            color,
            color,
            color.withValues(alpha: 0),
          ],
          stops: const [0, 0.14, 0.86, 1],
        ),
      ),
    );
  }

  /// 分隔线颜色：浅色卡压深、深色卡提亮，自定义底色下同样柔和
  static Color _dividerColor(Color cardColor) {
    return cardColor.computeLuminance() > 0.45
        ? Colors.black.withValues(alpha: 0.085)
        : Colors.white.withValues(alpha: 0.1);
  }

  Widget _buildHeader(
    BuildContext context,
    SettingGraphNodeType type,
    Color accent,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final TextStyle titleStyle = settingGraphTextStyle(
      (context.titleSmall ?? const TextStyle()).copyWith(
        fontWeight: FontWeight.w600,
        color: colorScheme.onSurface,
      ),
    );

    return SizedBox(
      height: settingGraphCardHeaderHeight,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: Row(
          children: [
            Container(
              width: 26,
              height: 26,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.12),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(type.icon, size: 15, color: accent),
            ),
            const SizedBox(width: 9),
            Expanded(child: _buildTitle(context, titleStyle)),
            if (widget.state.isHovered || widget.state.isSelected) ...[
              const SizedBox(width: 4),
              CursorTooltipTarget(
                tooltipContent: const Text('编辑标题'),
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(5),
                  child: InkWell(
                    onTap: _startTitleEdit,
                    borderRadius: BorderRadius.circular(5),
                    child: Padding(
                      padding: const EdgeInsets.all(3),
                      child: Icon(
                        Icons.edit_outlined,
                        size: 14,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ),
              ),
            ],
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                type.label,
                style: settingGraphTextStyle(
                  (context.labelSmall ?? const TextStyle()).copyWith(
                    color: accent,
                    fontWeight: FontWeight.w500,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildTitle(BuildContext context, TextStyle style) {
    if (_isEditingTitle) {
      return ImeCursorFixerWrapper(
        controller: _titleController,
        focusNode: _titleFocusNode,
        child: QwTextField(
          controller: _titleController,
          focusNode: _titleFocusNode,
          maxLines: 1,
          style: style,
          decoration: _silentDecoration(context, hintText: '未命名'),
          onSubmitted: (_) => _titleFocusNode.unfocus(),
        ),
      );
    }

    final String title = settingGraphNodeTitle(widget.node);

    Widget titleWidget = Text(
      title,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: style,
    );

    final SettingGraphOutlineNode? preview = widget.sourcePreview;
    if (preview != null &&
        preview.styleRanges.isNotEmpty &&
        preview.text.trim() == title.trim()) {
      final List<TextSpan>? spans = buildTextSpanFromRanges(
        text: preview.text,
        baseStyle: style,
        ranges: preview.styleRanges,
        resolveStyle: defaultStyleResolver,
      );
      if (spans != null) {
        titleWidget = Text.rich(
          TextSpan(style: style, children: spans),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        );
      }
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerUp: _handleTitlePointerUp,
      child: titleWidget,
    );
  }

  Widget _buildBody(
    BuildContext context,
    SettingGraphNodeType type,
    Color accent,
  ) {
    if (type == SettingGraphNodeType.image) {
      return _buildImage(context);
    }

    if (type == SettingGraphNodeType.text) {
      final ColorScheme colorScheme = Theme.of(context).colorScheme;
      return TapRegion(
        groupId: EditableText,
        child: _HoverScrollbar(
          controller: _contentScrollController,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
            child: SettingGraphTextContent(
              node: widget.node,
              textColor: colorScheme.onSurfaceVariant,
              hintColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
              scrollController: _contentScrollController,
              onChanged: widget.onTextContentChanged,
              onEditBegin: widget.onEditBegin,
              onEditEnd: widget.onEditEnd,
              onUndo: widget.onUndo,
              onRedo: widget.onRedo,
              onRecordSnapshot: widget.onRecordSnapshot,
              restoreState: widget.restoreState,
              historyVersion: widget.historyVersion,
            ),
          ),
        ),
      );
    }

    final SettingGraphOutlineNode? preview = widget.sourcePreview;
    if (preview != null &&
        (type == SettingGraphNodeType.setting ||
            type == SettingGraphNodeType.outline)) {
      return _HoverScrollView(
        padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        child: SettingGraphOutlinePreview(
          node: preview,
          accent: accent,
          colorScheme: Theme.of(context).colorScheme,
          showSelfContent: type == SettingGraphNodeType.outline,
        ),
      );
    }

    final String content = settingGraphNodeContent(widget.node).trim();
    return _HoverScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Text(
        content.isEmpty ? '（空内容）' : content,
        style: settingGraphTextStyle(
          (context.bodySmall ?? const TextStyle()).copyWith(
            color: Theme.of(context).colorScheme.onSurfaceVariant,
            height: 1.55,
          ),
        ),
      ),
    );
  }

  /// 卡片底色：自定义色优先，其余按类型轻微着色
  static Color _cardColor(
    SettingGraphNodeType type,
    ColorScheme colorScheme,
    Color? customColor,
  ) {
    if (customColor != null) return customColor;
    return settingGraphNodeDefaultCardColor(type, colorScheme);
  }

  /// 无边框、无背景的内联输入样式
  InputDecoration _silentDecoration(
    BuildContext context, {
    required String hintText,
    EdgeInsetsGeometry padding = EdgeInsets.zero,
  }) {
    return InputDecoration(
      isDense: true,
      filled: false,
      fillColor: Colors.transparent,
      contentPadding: padding,
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      focusedBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      errorBorder: InputBorder.none,
      focusedErrorBorder: InputBorder.none,
      hintText: hintText,
      hintStyle: settingGraphTextStyle(
        (context.bodySmall ?? const TextStyle()).copyWith(
          color: Theme.of(
            context,
          ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
        ),
      ),
    );
  }

  Widget _buildImage(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final String? path = widget.imageFilePath;
    if (path == null || path.isEmpty) {
      return const Center(child: Text('（无图片）'));
    }

    return Container(
      color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
      child: Image.file(
        File(path),
        width: double.infinity,
        fit: BoxFit.contain,
        errorBuilder: (context, error, stackTrace) => Center(
          child: Icon(
            Icons.broken_image_outlined,
            color: colorScheme.onSurfaceVariant,
            size: 28,
          ),
        ),
      ),
    );
  }

  Widget _buildSource(
    BuildContext context,
    Color accent,
    Color cardColor,
    String label,
    SettingGraphCardStyle style,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Container(
      height: settingGraphCardFooterHeight,
      decoration: BoxDecoration(
        color: colorScheme.onSurface.withValues(alpha: 0.03),
      ),
      child: Column(
        children: [
          _buildDividerLine(cardColor, style),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Icon(
                    Icons.bookmark_outline_rounded,
                    size: 13,
                    color: accent.withValues(alpha: 0.8),
                  ),
                  const SizedBox(width: 5),
                  Expanded(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: settingGraphTextStyle(
                        (context.labelSmall ?? const TextStyle()).copyWith(
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

}

/// 只读内容滚动区
class _HoverScrollView extends StatefulWidget {
  const _HoverScrollView({required this.child, this.padding});

  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  State<_HoverScrollView> createState() => _HoverScrollViewState();
}

class _HoverScrollViewState extends State<_HoverScrollView> {
  final ScrollController _controller = ScrollController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return _HoverScrollbar(
      controller: _controller,
      child: SingleChildScrollView(
        controller: _controller,
        padding: widget.padding,
        child: widget.child,
      ),
    );
  }
}

/// 悬停时显示滚动条的滚动容器
class _HoverScrollbar extends StatefulWidget {
  const _HoverScrollbar({required this.controller, required this.child});

  final ScrollController controller;
  final Widget child;

  @override
  State<_HoverScrollbar> createState() => _HoverScrollbarState();
}

class _HoverScrollbarState extends State<_HoverScrollbar> {
  bool _hovered = false;
  bool _canScroll = false;

  @override
  void initState() {
    super.initState();
    _scheduleCheck();
  }

  @override
  void didUpdateWidget(covariant _HoverScrollbar oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleCheck();
  }

  void _scheduleCheck() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.controller.hasClients) return;
      final bool canScroll = widget.controller.position.maxScrollExtent > 0.5;
      if (canScroll != _canScroll) {
        setState(() => _canScroll = canScroll);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) {
        setState(() => _hovered = true);
        _scheduleCheck();
      },
      onExit: (_) => setState(() => _hovered = false),
      child: Listener(
        // 内容滚到边界后仍吞掉滚轮，避免继续滚动触发画布缩放
        onPointerSignal: (event) {
          if (event is PointerScrollEvent) {
            GestureBinding.instance.pointerSignalResolver.register(
              event,
              (_) {},
            );
          }
        },
        child: Scrollbar(
          controller: widget.controller,
          thumbVisibility: _hovered && _canScroll,
          thickness: 5,
          radius: const Radius.circular(3),
          // 屏蔽桌面端自动附带的滚动条，只保留这里的悬停滚动条
          child: ScrollConfiguration(
            behavior: CleanEditorScrollBehavior(),
            child: NotificationListener<ScrollMetricsNotification>(
              onNotification: (_) {
                _scheduleCheck();
                return false;
              },
              child: widget.child,
            ),
          ),
        ),
      ),
    );
  }
}
