import 'dart:io';
import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/clean_scroll.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'package:quick_write/shared/widgets/qw_tooltip.dart';
import 'setting_graph_node.dart';

/// 设定图谱节点卡片
class SettingGraphNodeCard extends StatefulWidget {
  const SettingGraphNodeCard({
    super.key,
    required this.node,
    required this.state,
    this.imageFilePath,
    this.onTitleChanged,
    this.onContentChanged,
    this.onEditBegin,
    this.onEditEnd,
  });

  final GraphNode node;
  final NodeRenderState state;

  /// 图片节点的绝对路径
  final String? imageFilePath;

  final ValueChanged<String>? onTitleChanged;
  final ValueChanged<String>? onContentChanged;
  final VoidCallback? onEditBegin;
  final VoidCallback? onEditEnd;

  @override
  State<SettingGraphNodeCard> createState() => _SettingGraphNodeCardState();
}

class _SettingGraphNodeCardState extends State<SettingGraphNodeCard> {
  late final TextEditingController _titleController = TextEditingController(
    text: settingGraphNodeTitle(widget.node),
  );
  late final TextEditingController _contentController = TextEditingController(
    text: settingGraphNodeContent(widget.node),
  );
  final FocusNode _titleFocusNode = FocusNode();
  final FocusNode _contentFocusNode = FocusNode();
  final ScrollController _contentScrollController = ScrollController();

  bool _isEditingTitle = false;
  DateTime? _lastTitleTapAt;

  @override
  void initState() {
    super.initState();
    _titleFocusNode.addListener(_handleTitleFocusChanged);
    _contentFocusNode.addListener(_handleContentFocusChanged);
  }

  @override
  void didUpdateWidget(covariant SettingGraphNodeCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_titleFocusNode.hasFocus) {
      final String title = settingGraphNodeTitle(widget.node);
      if (_titleController.text != title) _titleController.text = title;
    }
    if (!_contentFocusNode.hasFocus) {
      final String content = settingGraphNodeContent(widget.node);
      if (_contentController.text != content) _contentController.text = content;
    }
  }

  @override
  void dispose() {
    if (_titleFocusNode.hasFocus || _contentFocusNode.hasFocus) {
      widget.onEditEnd?.call();
    }
    _titleFocusNode.removeListener(_handleTitleFocusChanged);
    _contentFocusNode.removeListener(_handleContentFocusChanged);
    _titleController.dispose();
    _contentController.dispose();
    _contentScrollController.dispose();
    _titleFocusNode.dispose();
    _contentFocusNode.dispose();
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

  void _handleContentFocusChanged() {
    if (_contentFocusNode.hasFocus) {
      widget.onEditBegin?.call();
    } else {
      widget.onEditEnd?.call();
    }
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
    final Color accent = _accentOf(type);
    final bool highlighted =
        widget.state.isSelected || widget.state.isConnectionTarget;

    return LayoutBuilder(
      builder: (context, constraints) {
        final double fallback = widget.node.height ?? 180;
        final double height = constraints.hasBoundedHeight
            ? constraints.maxHeight
            : (constraints.minHeight > fallback
                  ? constraints.minHeight
                  : fallback);

        return SizedBox(
          height: height,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOut,
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: colorScheme.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: highlighted
                    ? colorScheme.primary
                    : widget.state.isHovered
                    ? accent.withValues(alpha: 0.55)
                    : colorScheme.outlineVariant.withValues(alpha: 0.65),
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
                _buildHeader(context, type, accent),
                Divider(
                  height: 1,
                  color: colorScheme.outlineVariant.withValues(alpha: 0.45),
                ),
                Expanded(child: _buildBody(context, type)),
                if (settingGraphNodeSourceLabel(widget.node).isNotEmpty)
                  _buildSource(
                    context,
                    accent,
                    settingGraphNodeSourceLabel(widget.node),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildHeader(
    BuildContext context,
    SettingGraphNodeType type,
    Color accent,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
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
          Expanded(child: _buildTitle(context)),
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
              style: context.labelSmall?.copyWith(
                color: accent,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTitle(BuildContext context) {
    if (_isEditingTitle) {
      return ImeCursorFixerWrapper(
        controller: _titleController,
        focusNode: _titleFocusNode,
        child: QwTextField(
          controller: _titleController,
          focusNode: _titleFocusNode,
          maxLines: 1,
          style: context.titleSmall?.copyWith(fontWeight: FontWeight.w600),
          decoration: _silentDecoration(context, hintText: '未命名'),
          onSubmitted: (_) => _titleFocusNode.unfocus(),
        ),
      );
    }

    return Listener(
      behavior: HitTestBehavior.opaque,
      onPointerUp: _handleTitlePointerUp,
      child: Text(
        settingGraphNodeTitle(widget.node),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: context.titleSmall?.copyWith(
          fontWeight: FontWeight.w600,
          color: Theme.of(context).colorScheme.onSurface,
        ),
      ),
    );
  }

  Widget _buildBody(BuildContext context, SettingGraphNodeType type) {
    if (type == SettingGraphNodeType.image) {
      return _buildImage(context);
    }

    if (type == SettingGraphNodeType.text) {
      return _HoverScrollbar(
        controller: _contentScrollController,
        child: ImeCursorFixerWrapper(
          controller: _contentController,
          focusNode: _contentFocusNode,
          child: QwTextField(
            controller: _contentController,
            focusNode: _contentFocusNode,
            scrollController: _contentScrollController,
            expands: true,
            maxLines: null,
            minLines: null,
            textAlignVertical: TextAlignVertical.top,
            style: context.bodySmall?.copyWith(
              color: Theme.of(context).colorScheme.onSurfaceVariant,
              height: 1.55,
            ),
            decoration: _silentDecoration(
              context,
              hintText: '输入文本内容',
              padding: const EdgeInsets.fromLTRB(12, 8, 8, 10),
            ),
            onChanged: (value) => widget.onContentChanged?.call(value),
          ),
        ),
      );
    }

    final String content = settingGraphNodeContent(widget.node).trim();
    return _HoverScrollView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
      child: Text(
        content.isEmpty ? '（空内容）' : content,
        style: context.bodySmall?.copyWith(
          color: Theme.of(context).colorScheme.onSurfaceVariant,
          height: 1.55,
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
      hintStyle: context.bodySmall?.copyWith(
        color: Theme.of(
          context,
        ).colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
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

  Widget _buildSource(BuildContext context, Color accent, String label) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 7, 12, 8),
      decoration: BoxDecoration(
        border: Border(
          top: BorderSide(
            color: colorScheme.outlineVariant.withValues(alpha: 0.35),
          ),
        ),
      ),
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
              style: context.labelSmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  static Color _accentOf(SettingGraphNodeType type) {
    return switch (type) {
      SettingGraphNodeType.setting => const Color(0xFF5B8DEF),
      SettingGraphNodeType.outline => const Color(0xFF2FAE7A),
      SettingGraphNodeType.chapter => const Color(0xFFE08A3C),
      SettingGraphNodeType.text => const Color(0xFF8A7BEF),
      SettingGraphNodeType.image => const Color(0xFFD264A8),
    };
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
            GestureBinding.instance.pointerSignalResolver.register(event, (_) {});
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
