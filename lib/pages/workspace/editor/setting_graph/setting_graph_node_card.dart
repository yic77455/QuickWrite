import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:quick_write/core/utils/clean_scroll.dart';
import 'package:quick_write/core/utils/find_match_highlighter.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/rich_text_controller.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'package:quick_write/shared/widgets/qw_tooltip.dart';
import 'setting_graph_lock_badge.dart';
import 'setting_graph_node.dart';
import 'setting_graph_outline_data.dart';
import 'setting_graph_outline_preview.dart';
import 'setting_graph_search.dart';
import 'setting_graph_text_editor.dart';

/// 隐藏标题栏时保留的拖动条高度
const double settingGraphDragGripHeight = 18;

/// 图片右上角颜色缓存
final Map<String, Color?> _imageLockBackdropCache = <String, Color?>{};

/// 设定图谱节点卡片
class SettingGraphNodeCard extends StatefulWidget {
  const SettingGraphNodeCard({
    super.key,
    required this.node,
    required this.state,
    this.imageFilePath,
    this.sourcePreview,
    this.searchHit,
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
    this.editable = true,
    this.editInDialog = false,
    this.onEditInDialog,
    this.previewScrollOffset,
    this.previewScrollVersion = 0,
    this.onUnlock,
    this.onToggleCollapsed,
  });

  final GraphNode node;
  final NodeRenderState state;

  /// 图片节点的绝对路径
  final String? imageFilePath;

  /// 设定或节点卡片引用的大纲内容
  final SettingGraphOutlineNode? sourcePreview;

  /// 查找或全文搜索命中，用于高亮关键词
  final SettingGraphSearchHit? searchHit;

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

  /// false 时卡片只用于选择，不进入标题或内容编辑
  final bool editable;

  /// 为 true 时文本内容改为弹窗编辑
  final bool editInDialog;

  /// 请求在弹窗中编辑文本内容，参数为点击处的源码偏移
  final ValueChanged<int>? onEditInDialog;

  /// 弹窗编辑结束后要回显的源码偏移
  final int? previewScrollOffset;

  /// 预览态定位请求版本号，递增即触发一次定位
  final int previewScrollVersion;

  /// 点击卡片右上角的小锁解除锁定
  final VoidCallback? onUnlock;

  /// 点击标题栏的折叠图标收起或展开卡片
  final VoidCallback? onToggleCollapsed;

  @override
  State<SettingGraphNodeCard> createState() => _SettingGraphNodeCardState();
}

class _SettingGraphNodeCardState extends State<SettingGraphNodeCard> {
  late final TextEditingController _titleController = TextEditingController(
    text: settingGraphNodeTitle(widget.node),
  );
  final FocusNode _titleFocusNode = FocusNode();
  final ScrollController _contentScrollController = ScrollController();

  /// 内容区键，用于在文字卡片中定位查找命中
  final GlobalKey _bodyKey = GlobalKey();

  /// 内容区控件缓存，避免悬停、选中时重建整棵内容树
  Widget? _cachedBody;
  GraphNode? _bodyNode;
  SettingGraphOutlineNode? _bodyPreview;
  SettingGraphSearchHit? _bodyHit;
  bool _bodyEditable = true;
  bool _bodyEditInDialog = false;
  int? _bodyPreviewScrollOffset;
  int _bodyPreviewScrollVersion = 0;
  ColorScheme? _bodyScheme;
  int _bodyHistoryVersion = 0;
  SettingGraphTextSnapshot? _bodyRestore;

  bool _isEditingTitle = false;
  DateTime? _lastTitleTapAt;

  /// 内容区最近一次有效点击的位置与时间，用于识别双击
  Offset? _lastContentTapPosition;
  DateTime? _lastContentTapAt;
  Offset? _contentPointerDownPosition;

  /// 小锁下方图片区域的颜色
  Color? _imageLockBackdrop;
  String? _imageLockBackdropPath;

  /// 移动端点击或拖动画布后临时显示小锁
  bool _lockBadgeRevealed = false;
  Timer? _lockBadgeTimer;

  @override
  void initState() {
    super.initState();
    _titleFocusNode.addListener(_handleTitleFocusChanged);
    _scheduleScrollToHit();
    _scheduleImageLockBackdrop();
  }

  @override
  void didUpdateWidget(covariant SettingGraphNodeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    _scheduleImageLockBackdrop();
    if (!identical(widget.searchHit, oldWidget.searchHit)) {
      _scheduleScrollToHit();
    }
    if (widget.historyVersion != oldWidget.historyVersion) {
      _titleController.text = settingGraphNodeTitle(widget.node);
      return;
    }
    if (_titleFocusNode.hasFocus) return;
    final String title = settingGraphNodeTitle(widget.node);
    if (_titleController.text != title) _titleController.text = title;
  }

  /// 查找命中在文字卡片内容中，滚动到对应出现位置
  ///
  /// 仅章节卡片的纯文本内容由卡片自身滚动；文本/设定卡片各自预览内部处理。
  void _scheduleScrollToHit() {
    final SettingGraphSearchHit? hit = widget.searchHit;
    if (hit == null) return;
    if (hit.field != SettingGraphSearchField.importedContent) return;
    if (SettingGraphNodeType.fromValue(widget.node.type) !=
        SettingGraphNodeType.chapter) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _scrollToHit(hit);
    });
  }

  void _scrollToHit(SettingGraphSearchHit hit) {
    final ScrollController scroll = _contentScrollController;
    final RenderObject? root = _bodyKey.currentContext?.findRenderObject();
    if (!scroll.hasClients || root is! RenderBox || !root.attached) return;

    int seen = 0;
    for (final RenderParagraph paragraph in _paragraphsOf(root)) {
      final String text = paragraph.text.toPlainText(
        includeSemanticsLabels: false,
      );
      int from = 0;
      while (true) {
        final int index = text.indexOf(hit.keyword, from);
        if (index < 0) break;
        if (seen == hit.occurrence) {
          final boxes = paragraph.getBoxesForSelection(
            TextSelection(
              baseOffset: index,
              extentOffset: index + hit.keyword.length,
            ),
          );
          if (boxes.isEmpty) return;
          final RenderAbstractViewport viewport =
              RenderAbstractViewport.of(paragraph);
          final double target = viewport
              .getOffsetToReveal(paragraph, 0.5, rect: boxes.first.toRect())
              .offset;
          scroll.animateTo(
            target.clamp(
              scroll.position.minScrollExtent,
              scroll.position.maxScrollExtent,
            ),
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOut,
          );
          return;
        }
        seen++;
        from = index + hit.keyword.length;
      }
    }
  }

  List<RenderParagraph> _paragraphsOf(RenderBox root) {
    final List<RenderParagraph> paragraphs = <RenderParagraph>[];
    void collect(RenderObject node) {
      if (node is RenderParagraph) paragraphs.add(node);
      node.visitChildren(collect);
    }

    collect(root);
    return paragraphs;
  }

  @override
  void dispose() {
    _lockBadgeTimer?.cancel();
    if (_titleFocusNode.hasFocus) widget.onEditEnd?.call();
    _titleFocusNode.removeListener(_handleTitleFocusChanged);
    _titleController.dispose();
    _contentScrollController.dispose();
    _titleFocusNode.dispose();
    super.dispose();
  }

  void _handleTitleFocusChanged() {
    if (_titleFocusNode.hasFocus) {
      if (!widget.editable) {
        _titleFocusNode.unfocus();
        return;
      }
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
    if (!widget.editable || _isEditingTitle || widget.onTitleChanged == null) {
      return;
    }
    setState(() => _isEditingTitle = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !widget.editable) return;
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
    final bool collapsed = showChrome && settingGraphNodeCollapsed(widget.node);
    final String sourceLabel = settingGraphNodeSourceLabel(widget.node);
    final Color? customColor = settingGraphNodeCardColor(widget.node);
    final double opacity = settingGraphNodeOpacity(widget.node);
    final bool isMobile = PlatformCapabilities.isMobile;
    final bool locked = settingGraphNodeLocked(widget.node);
    // 移动端只从标题区拖动；桌面端整卡可拖
    final bool limitedDragZones = isMobile;
    // 移动端隐藏标题栏时拖动柄浮在卡片上，不占内容高度
    final bool overlayDragGrip = isMobile && chromeHidden && !locked;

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
            final Color cardColor =
                customColor ??
                settingGraphNodeDefaultCardColor(type, colorScheme);
            final Color accent = settingGraphCardAccent(type, customColor);
            final Color borderColor = highlighted
                ? scheme.primary
                : !locked && widget.state.isHovered
                ? accent.withValues(alpha: 0.55)
                : customColor != null
                ? scheme.onSurface.withValues(alpha: 0.1)
                : type == SettingGraphNodeType.text
                ? accent.withValues(alpha: 0.28)
                : scheme.outlineVariant.withValues(alpha: 0.65);
            Widget body = _buildBodyCached(cardContext, type, accent);
            Widget? header;
            if (showChrome) {
              header = _buildHeader(
                cardContext,
                type,
                accent,
                cardColor,
                collapsed,
              );
              if (limitedDragZones && !locked) {
                header = NodeDragHandle(child: header);
              }
            }
            Widget? title;
            if (showTitleBlock) {
              title = _buildMinimalTitle(cardContext);
              if (limitedDragZones && !locked) {
                title = NodeDragHandle(child: title);
              }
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
            }
            if (widget.onContentDoubleTap != null) {
              body = Listener(
                behavior: HitTestBehavior.translucent,
                onPointerDown: _handleContentPointerDown,
                onPointerUp: _handleContentPointerUp,
                child: body,
              );
            }
            // 移动端未选中、锁定或批量选择时让出命中，点击穿透给画布
            final bool passThrough =
                isMobile && (!widget.state.isSelected || !widget.editable);
            if (passThrough) body = IgnorePointer(child: body);
            if (passThrough && footer != null) {
              footer = IgnorePointer(child: footer);
            }
            // 高度不足时先让出来源栏与正文的空间，折叠过渡中不产生溢出
            final double contentSpace = header == null
                ? height
                : math.max(
                    0,
                    height -
                        settingGraphCardHeaderHeight -
                        settingGraphCardDividerHeight,
                  );
            final double footerHeight = footer == null
                ? 0
                : math.min(contentSpace, settingGraphCardFooterHeight);
            final bool showDivider =
                header != null &&
                height >=
                    settingGraphCardHeaderHeight +
                        settingGraphCardDividerHeight;

            // 背景单独成层：未选中或锁定时忽略命中，避免挡住画布手势
            final Widget surface = AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              curve: Curves.easeOut,
              decoration: BoxDecoration(
                color: cardColor,
                borderRadius: BorderRadius.circular(12),
                // 线宽保持恒定，选中只换颜色，卡片内容不因边框变粗而位移
                border: Border.all(color: borderColor, width: 1),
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
            );

            return Stack(
              clipBehavior: Clip.none,
              fit: StackFit.expand,
              children: [
                IgnorePointer(
                  ignoring: passThrough || locked,
                  child: surface,
                ),
                IgnorePointer(
                  ignoring: locked,
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        if (header != null) ...[
                          header,
                          if (showDivider)
                            _buildDividerLine(cardColor, cardStyle),
                        ] else if (limitedDragZones &&
                            title == null &&
                            !overlayDragGrip)
                          NodeDragHandle(child: _buildDragGrip(cardContext)),
                        ?title,
                        Expanded(child: body),
                        if (footer != null &&
                            footerHeight >= settingGraphCardDividerHeight)
                          SizedBox(height: footerHeight, child: footer),
                      ],
                    ),
                  ),
                ),
                if (locked && PlatformCapabilities.isMobile)
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.translucent,
                      onPointerDown: (_) => _revealLockBadge(),
                      onPointerMove: (_) => _revealLockBadge(),
                      onPointerUp: (_) => _revealLockBadge(),
                      onPointerCancel: (_) => _revealLockBadge(),
                    ),
                  ),
                if (overlayDragGrip)
                  Positioned(
                    top: 0,
                    left: 0,
                    right: 0,
                    child: Opacity(
                      opacity: widget.state.isSelected ? 1 : 0,
                      child: NodeDragHandle(
                        child: _buildDragGrip(cardContext),
                      ),
                    ),
                  ),
                if (locked) _buildLockBadge(_lockIconColor(cardColor)),
              ],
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
        if (!limitedDragZones && !locked) {
          result = NodeDragHandle(child: result);
        }
        return result;
      },
    );
  }

  /// 图片卡片锁定且隐藏标题栏时，采样图片右上角颜色用于小锁反色
  void _scheduleImageLockBackdrop() {
    final bool need = settingGraphNodeLocked(widget.node) &&
        SettingGraphNodeType.fromValue(widget.node.type) ==
            SettingGraphNodeType.image &&
        settingGraphNodeChromeHidden(widget.node);
    final String path = need ? (widget.imageFilePath ?? '') : '';
    if (path.isEmpty) {
      _imageLockBackdropPath = null;
      _imageLockBackdrop = null;
      return;
    }
    if (path == _imageLockBackdropPath) return;
    _imageLockBackdropPath = path;
    if (_imageLockBackdropCache.containsKey(path)) {
      _imageLockBackdrop = _imageLockBackdropCache[path];
      return;
    }
    unawaited(_loadImageLockBackdrop(path));
  }

  Future<void> _loadImageLockBackdrop(String path) async {
    final Color? color = await _readImageTopRightColor(path);
    if (!mounted || _imageLockBackdropPath != path) return;
    _imageLockBackdropCache[path] = color;
    setState(() => _imageLockBackdrop = color);
  }

  /// 小锁颜色，亮底用黑、深底用白
  Color _lockIconColor(Color cardColor) {
    final bool overImage = SettingGraphNodeType.fromValue(widget.node.type) ==
            SettingGraphNodeType.image &&
        settingGraphNodeChromeHidden(widget.node);
    final Color background = overImage
        ? (_imageLockBackdrop ?? cardColor)
        : cardColor;
    return background.computeLuminance() > 0.5 ? Colors.black : Colors.white;
  }

  /// 移动端点击或拖动画布时临时显示小锁，超时自动隐藏
  void _revealLockBadge() {
    if (!PlatformCapabilities.isMobile) return;
    if (!_lockBadgeRevealed) setState(() => _lockBadgeRevealed = true);
    _lockBadgeTimer?.cancel();
    _lockBadgeTimer = Timer(settingGraphLockBadgeLinger, () {
      if (mounted) setState(() => _lockBadgeRevealed = false);
    });
  }

  /// 锁定卡片右上角的小锁，移动端临时显示，桌面端悬停时显示
  Widget _buildLockBadge(Color color) {
    final bool visible = PlatformCapabilities.isMobile
        ? _lockBadgeRevealed
        : widget.state.isHovered;
    return Positioned(
      top: 0,
      right: 0,
      child: SettingGraphLockBadge(
        onUnlock: widget.onUnlock,
        color: color,
        visible: visible,
      ),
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

  /// 图标悬停底色：沿用卡片色相，浅色卡压深、深色卡提亮
  static Color _cardHoverTint(Color cardColor) {
    final HSLColor hsl = HSLColor.fromColor(cardColor);
    final double lightness = cardColor.computeLuminance() > 0.45
        ? hsl.lightness - 0.12
        : hsl.lightness + 0.12;
    return hsl.withLightness(lightness).toColor().withValues(alpha: 0.5);
  }

  /// 标题栏右侧的小图标按钮
  Widget _buildHeaderIconButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onTap,
    required Color hoverTint,
    required Color color,
  }) {
    return CursorTooltipTarget(
      tooltipContent: Text(tooltip),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(5),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(5),
          hoverColor: hoverTint,
          splashColor: hoverTint,
          highlightColor: hoverTint,
          child: Padding(
            padding: const EdgeInsets.all(3),
            child: Icon(icon, size: 14, color: color),
          ),
        ),
      ),
    );
  }

  Widget _buildHeader(
    BuildContext context,
    SettingGraphNodeType type,
    Color accent,
    Color cardColor,
    bool collapsed,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color hoverTint = _cardHoverTint(cardColor);
    final Color iconColor = colorScheme.onSurfaceVariant.withValues(alpha: 0.8);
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
            if (!settingGraphNodeLocked(widget.node) &&
                (widget.state.isHovered || widget.state.isSelected)) ...[
              const SizedBox(width: 4),
              _buildHeaderIconButton(
                icon: Icons.edit_outlined,
                tooltip: '编辑标题',
                onTap: _startTitleEdit,
                hoverTint: hoverTint,
                color: iconColor,
              ),
              if (widget.editable && widget.onToggleCollapsed != null)
                _buildHeaderIconButton(
                  icon: collapsed
                      ? Icons.keyboard_arrow_down_rounded
                      : Icons.keyboard_arrow_up_rounded,
                  tooltip: collapsed ? '展开卡片' : '折叠卡片',
                  onTap: () => widget.onToggleCollapsed?.call(),
                  hoverTint: hoverTint,
                  color: iconColor,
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
    final SettingGraphSearchHit? hit = widget.searchHit;
    final List<TextSpan>? highlightSpans =
        hit != null && hit.field == SettingGraphSearchField.title
        ? buildSettingGraphKeywordSpans(
            text: title,
            keyword: hit.keyword,
            style: style,
            highlightColor: FindMatchHighlighter.getMatchColor(context),
            currentColor: FindMatchHighlighter.getCurrentMatchColor(context),
            currentOccurrence: hit.occurrence,
          )
        : null;

    Widget titleWidget = highlightSpans != null
        ? Text.rich(
            TextSpan(style: style, children: highlightSpans),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          )
        : Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: style,
          );

    final SettingGraphOutlineNode? preview = widget.sourcePreview;
    if (highlightSpans == null &&
        preview != null &&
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

  /// 复用内容区控件
  ///
  /// 悬停、选中只改外观，内容区不需要重建；返回同一实例可让 Flutter 直接
  /// 跳过这棵子树（大纲预览、Markdown 预览等），避免拖动经过卡片时卡顿。
  Widget _buildBodyCached(
    BuildContext context,
    SettingGraphNodeType type,
    Color accent,
  ) {
    final ColorScheme scheme = Theme.of(context).colorScheme;
    final Widget? cached = _cachedBody;
    if (cached != null &&
        identical(_bodyNode, widget.node) &&
        identical(_bodyPreview, widget.sourcePreview) &&
        identical(_bodyHit, widget.searchHit) &&
        _bodyEditable == widget.editable &&
        _bodyEditInDialog == widget.editInDialog &&
        _bodyPreviewScrollOffset == widget.previewScrollOffset &&
        _bodyPreviewScrollVersion == widget.previewScrollVersion &&
        _bodyScheme == scheme &&
        _bodyHistoryVersion == widget.historyVersion &&
        identical(_bodyRestore, widget.restoreState)) {
      return cached;
    }
    _bodyNode = widget.node;
    _bodyPreview = widget.sourcePreview;
    _bodyHit = widget.searchHit;
    _bodyEditable = widget.editable;
    _bodyEditInDialog = widget.editInDialog;
    _bodyPreviewScrollOffset = widget.previewScrollOffset;
    _bodyPreviewScrollVersion = widget.previewScrollVersion;
    _bodyScheme = scheme;
    _bodyHistoryVersion = widget.historyVersion;
    _bodyRestore = widget.restoreState;
    return _cachedBody = KeyedSubtree(
      key: _bodyKey,
      child: _buildBody(context, type, accent),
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
          child: SettingGraphTextContent(
            node: widget.node,
            textColor: colorScheme.onSurfaceVariant,
            hintColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
            scrollController: _contentScrollController,
            contentPadding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
            searchHit: widget.searchHit,
            onChanged: widget.onTextContentChanged,
            onEditBegin: widget.onEditBegin,
            onEditEnd: widget.onEditEnd,
            onUndo: widget.onUndo,
            onRedo: widget.onRedo,
            onRecordSnapshot: widget.onRecordSnapshot,
            restoreState: widget.restoreState,
            historyVersion: widget.historyVersion,
            editable: widget.editable,
            editInDialog: widget.editInDialog,
            onEditInDialog: widget.onEditInDialog,
            previewScrollOffset: widget.previewScrollOffset,
            previewScrollVersion: widget.previewScrollVersion,
          ),
        ),
      );
    }

    final SettingGraphOutlineNode? preview = widget.sourcePreview;
    if (preview != null &&
        (type == SettingGraphNodeType.setting ||
            type == SettingGraphNodeType.outline)) {
      final SettingGraphSearchHit? hit = widget.searchHit;
      final bool highlight = hit?.field == SettingGraphSearchField.importedContent;
      return _HoverScrollbar(
        controller: _contentScrollController,
        child: SettingGraphOutlinePreview(
          node: preview,
          accent: accent,
          colorScheme: Theme.of(context).colorScheme,
          showSelfContent: type == SettingGraphNodeType.outline,
          scrollController: _contentScrollController,
          highlightKeyword: highlight ? hit?.keyword : null,
          highlightOccurrence: hit?.occurrence ?? 0,
          padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
        ),
      );
    }

    final String content = settingGraphNodeContent(widget.node).trim();
    final SettingGraphSearchHit? hit = widget.searchHit;
    final List<TextSpan>? spans =
        content.isEmpty || hit?.field != SettingGraphSearchField.importedContent
        ? null
        : buildSettingGraphKeywordSpans(
            text: content,
            keyword: hit!.keyword,
            style: settingGraphTextStyle(
              (context.bodySmall ?? const TextStyle()).copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
                height: 1.55,
              ),
            ),
            highlightColor: FindMatchHighlighter.getMatchColor(context),
            currentColor: FindMatchHighlighter.getCurrentMatchColor(context),
            currentOccurrence: hit.occurrence,
          );
    return _HoverScrollView(
      controller: _contentScrollController,
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: spans != null
          ? Text.rich(
              TextSpan(
                style: settingGraphTextStyle(
                  (context.bodySmall ?? const TextStyle()).copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                    height: 1.55,
                  ),
                ),
                children: spans,
              ),
            )
          : Text(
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
        cacheWidth: _imageDecodeWidth(context),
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

  /// 按卡片显示宽度分档解码，避免整张原图进入内存
  ///
  /// 分档是为了拖动缩放时不至于每帧都触发一次重新解码。
  int? _imageDecodeWidth(BuildContext context) {
    final double width = widget.node.width;
    if (!width.isFinite || width <= 0) return null;
    final double pixels = width * MediaQuery.devicePixelRatioOf(context);
    return (pixels.clamp(256, 2048) / 256).ceil() * 256;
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

/// 采样图片右上角区域的平均颜色，失败时为 null
Future<Color?> _readImageTopRightColor(String path) async {
  ui.ImmutableBuffer? buffer;
  ui.ImageDescriptor? descriptor;
  ui.Codec? codec;
  ui.Image? image;
  try {
    buffer = await ui.ImmutableBuffer.fromFilePath(path);
    descriptor = await ui.ImageDescriptor.encoded(buffer);
    const int targetWidth = 32;
    final int targetHeight = (targetWidth * descriptor.height / descriptor.width)
        .round()
        .clamp(4, 64);
    codec = await descriptor.instantiateCodec(
      targetWidth: targetWidth,
      targetHeight: targetHeight,
    );
    image = (await codec.getNextFrame()).image;
    final ByteData? data = await image.toByteData(
      format: ui.ImageByteFormat.rawRgba,
    );
    if (data == null) return null;

    final int width = image.width;
    final int height = image.height;
    final int startX = (width * 0.7).floor();
    final int endY = (height * 0.3).ceil().clamp(1, height);
    int red = 0;
    int green = 0;
    int blue = 0;
    int count = 0;
    for (int y = 0; y < endY; y++) {
      for (int x = startX; x < width; x++) {
        final int offset = (y * width + x) * 4;
        red += data.getUint8(offset);
        green += data.getUint8(offset + 1);
        blue += data.getUint8(offset + 2);
        count++;
      }
    }
    if (count == 0) return null;
    return Color.fromARGB(
      255,
      red ~/ count,
      green ~/ count,
      blue ~/ count,
    );
  } catch (_) {
    return null;
  } finally {
    image?.dispose();
    codec?.dispose();
    descriptor?.dispose();
    buffer?.dispose();
  }
}

/// 只读内容滚动区
class _HoverScrollView extends StatelessWidget {
  const _HoverScrollView({
    required this.controller,
    required this.child,
    this.padding,
  });

  final ScrollController controller;
  final Widget child;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    return _HoverScrollbar(
      controller: controller,
      child: SingleChildScrollView(
        controller: controller,
        padding: padding,
        child: child,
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
        // 不继承系统安全区，避免滚动条轨道上下留出空白
        child: MediaQuery(
          data: MediaQuery.of(context).copyWith(padding: EdgeInsets.zero),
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
      ),
    );
  }
}
