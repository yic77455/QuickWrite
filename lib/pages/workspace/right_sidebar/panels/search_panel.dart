import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/search_query_parser.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/qw_tooltip.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 全文搜索面板
///
/// 在右侧边栏中提供全文搜索功能，支持跨章节搜索关键词，
/// 并可选择同时搜索大纲文件，显示匹配结果列表，
/// 点击可跳转到对应文件的匹配位置
class SearchPanel extends StatefulWidget {
  const SearchPanel({super.key});

  @override
  State<SearchPanel> createState() => _SearchPanelState();
}

class _SearchPanelState extends State<SearchPanel> {
  /// 搜索输入控制器
  final TextEditingController _searchController = TextEditingController();

  /// 搜索输入焦点节点
  final FocusNode _searchFocusNode = FocusNode();

  /// 防抖定时器
  Timer? _debounceTimer;

  /// 已响应的聚焦请求序号，避免同一请求重复聚焦
  int _handledFocusToken = 0;

  @override
  void initState() {
    super.initState();
    // 初始化时填充已有的搜索关键词
    final provider = context.read<WorkspaceProvider>();
    _searchController.text = provider.globalSearchQuery;
    // 面板首次打开时聚焦搜索输入框（仅桌面端）
    _handledFocusToken = provider.globalSearchFocusToken;
    _focusIfDesktop();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final provider = context.watch<WorkspaceProvider>();
    // 再次呼出面板时同步预填的关键词，并按递增的请求序号重新聚焦
    final token = provider.globalSearchFocusToken;
    if (token != _handledFocusToken) {
      _handledFocusToken = token;
      _searchController.text = provider.globalSearchQuery;
      _focusIfDesktop();
    }
  }

  /// 移动端软键盘会打断阅读，仅桌面端自动聚焦
  void _focusIfDesktop() {
    if (!PlatformCapabilities.isDesktop) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    _debounceTimer?.cancel();
    super.dispose();
  }

  /// 处理搜索输入变化
  void _onSearchChanged(String value) {
    _debounceTimer?.cancel();
    _debounceTimer = Timer(const Duration(milliseconds: 300), () {
      if (mounted) {
        context.read<WorkspaceProvider>().updateGlobalSearchQuery(value);
      }
    });
  }

  /// 清空搜索内容
  void _clearSearch() {
    _searchController.clear();
    _searchFocusNode.unfocus();
    context.read<WorkspaceProvider>().updateGlobalSearchQuery('');
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      color: colorScheme.surface.withValues(alpha: 0.3),
      child: Column(
        children: [
          // 搜索输入区域
          _buildSearchInput(context),

          // 分隔线
          Divider(height: 1, thickness: 1, color: colorScheme.outlineVariant.withValues(alpha: 0.3)),

          // 搜索结果区域
          Expanded(child: _buildSearchResults(context)),
        ],
      ),
    );
  }

  /// 构建搜索输入区域
  Widget _buildSearchInput(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final provider = context.watch<WorkspaceProvider>();

    return Container(
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          // 搜索输入框
          ImeCursorFixerWrapper(
            controller: _searchController,
            focusNode: _searchFocusNode,
            child: QwTextField(
              controller: _searchController,
              focusNode: _searchFocusNode,
              onChanged: _onSearchChanged,
              style: context.bodyMedium,
              decoration: InputDecoration(
                hintText: provider.isNotesWorkspace
                    ? '搜索全部笔记...'
                    : provider.globalSearchIncludeOutlines
                    ? '搜索全部章节与设定...'
                    : '搜索全部章节...',
                hintStyle: context.bodyMedium?.copyWith(
                  color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
                  height: 1.8,
                ),
                prefixIcon: Icon(Icons.search_rounded, size: 16, color: colorScheme.onSurfaceVariant),
                suffixIcon: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // 多关键词搜索提示图标：桌面悬停显示，移动端点击切换显示
                    _buildMultiKeywordHint(colorScheme),
                    // 清空按钮（仅有输入内容时显示）
                    if (_searchController.text.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.all(8),
                        child: SizedBox(
                          width: 16,
                          height: 16,
                          child: IconButton(
                            onPressed: _clearSearch,
                            tooltip: '清空内容',
                            icon: Icon(Icons.close_rounded, size: 16),
                            padding: EdgeInsets.zero,
                            color: colorScheme.onSurfaceVariant,
                            hoverColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
                            highlightColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.12),
                          ),
                        ),
                      ),
                  ],
                ),
                isDense: true,
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colorScheme.outlineVariant.withValues(alpha: 0.5)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(8),
                  borderSide: BorderSide(color: colorScheme.primary, width: 1.5),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          // 底部行：左侧为搜索范围复选开关，右侧为结果统计
          Row(
            children: [
              _buildIncludeOutlinesCheckbox(context, provider),
              const SizedBox(width: 8),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.only(right: 6),
                  child: _buildResultSummary(context, provider),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  /// 构建多关键词提示图标
  Widget _buildMultiKeywordHint(ColorScheme colorScheme) {
    final hintMessage = '可用 && 连接多个关键词进行交集搜索\n例如：张三 && 李四\n表示搜索同时包含"张三"和"李四"的文件';
    final isMobile = PlatformCapabilities.isMobile;
    final icon = Icon(
      Icons.info_outline_rounded,
      size: isMobile ? 18 : 16,
      color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
    );
    final child = Padding(
      padding: EdgeInsets.only(right: isMobile ? 0 : 4),
      child: SizedBox(
        width: isMobile ? 32 : 16,
        height: isMobile ? 32 : 16,
        child: Center(child: icon),
      ),
    );

    if (isMobile) {
      return TapTooltipTarget(
        tooltipContent: Text(hintMessage),
        child: child,
      );
    }
    return Tooltip(message: hintMessage, child: child);
  }

  /// 构建搜索范围复选框（是否包含设定文件）
  ///
  /// 勾选后全文搜索会同时搜索设定文件（设定项），取消勾选则只搜索正文文件；
  /// 笔记工作台下始终搜索全部笔记，复选框仅作展示且不可操作。
  Widget _buildIncludeOutlinesCheckbox(
    BuildContext context,
    WorkspaceProvider provider,
  ) {
    final colorScheme = Theme.of(context).colorScheme;
    final bool enabled = !provider.isNotesWorkspace;
    final checked = enabled && provider.globalSearchIncludeOutlines;
    final Color iconColor = checked
        ? colorScheme.primary
        : colorScheme.onSurfaceVariant.withValues(alpha: enabled ? 0.5 : 0.28);
    final Color labelColor = colorScheme.onSurfaceVariant.withValues(alpha: enabled ? 1 : 0.45);

    return CursorTooltipTarget(
      tooltipContent: Text(enabled ? '同时搜索设定文件' : '笔记工作台始终搜索全部笔记'),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: enabled ? () => provider.setGlobalSearchIncludeOutlines(!checked) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            // 复选框图标：选中显示实心圆勾，未选中显示空心圆圈
            Padding(
              padding: const EdgeInsets.only(right: 1),
              child: SizedBox(
                width: 24,
                height: 24,
                child: Material(
                  color: Colors.transparent,
                  borderRadius: BorderRadius.circular(24),
                  child: InkWell(
                    onTap: enabled ? () => provider.setGlobalSearchIncludeOutlines(!checked) : null,
                    hoverColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.08),
                    highlightColor: colorScheme.onSurfaceVariant.withValues(alpha: 0.12),
                    splashColor: Colors.transparent,
                    borderRadius: BorderRadius.circular(24),
                    child: Center(
                      child: Icon(
                        checked ? Icons.check_circle_rounded : Icons.radio_button_unchecked_rounded,
                        size: 16,
                        color: iconColor,
                      ),
                    ),
                  ),
                ),
              ),
            ),
            Text(
              '设定',
              style: context.labelSmall?.copyWith(color: labelColor),
            ),
          ],
        ),
      ),
    );
  }

  /// 构建结果统计文本
  Widget _buildResultSummary(BuildContext context, WorkspaceProvider provider) {
    final colorScheme = Theme.of(context).colorScheme;
    final totalMatches = provider.globalSearchResults.fold<int>(0, (sum, r) => sum + r.totalMatches);
    final fileCount = provider.globalSearchResults.length;

    return Text(
      '共搜索到 $fileCount 个文件 / $totalMatches 处',
      textAlign: TextAlign.right,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
    );
  }

  /// 构建搜索结果区域
  Widget _buildSearchResults(BuildContext context) {
    final provider = context.watch<WorkspaceProvider>();

    // 搜索中
    if (provider.isGlobalSearching) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: CircularProgressIndicator(strokeWidth: 2, color: Theme.of(context).colorScheme.primary),
            ),
            const SizedBox(height: 12),
            Text('正在搜索...', style: context.bodySmall?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant)),
          ],
        ),
      );
    }

    // 未输入关键词
    if (provider.globalSearchQuery.isEmpty) {
      return _buildEmptyState(context, icon: Icons.search_rounded, text: '输入关键词开始搜索');
    }

    // 无匹配结果
    if (provider.globalSearchResults.isEmpty) {
      return _buildEmptyState(context, icon: Icons.search_off_rounded, text: '未找到匹配结果');
    }

    // 显示搜索结果列表
    return _buildResultList(context, provider);
  }

  /// 构建空状态提示
  Widget _buildEmptyState(BuildContext context, {required IconData icon, required String text}) {
    final colorScheme = Theme.of(context).colorScheme;

    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(icon, size: 36, color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4)),
          const SizedBox(height: 12),
          Text(text, style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6))),
        ],
      ),
    );
  }

  /// 构建搜索结果列表
  Widget _buildResultList(BuildContext context, WorkspaceProvider provider) {
    final colorScheme = Theme.of(context).colorScheme;
    // 解析多关键词一次，复用给下游高亮逻辑
    final keywords = SearchQueryParser.parse(provider.globalSearchQuery);

    return ListView.builder(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      itemCount: provider.globalSearchResults.length,
      itemBuilder: (context, index) {
        final result = provider.globalSearchResults[index];
        return _buildFileResultItem(context, result, keywords, colorScheme, provider);
      },
    );
  }

  /// 构建单个文件的搜索结果项
  Widget _buildFileResultItem(
    BuildContext context,
    GlobalSearchResult result,
    List<String> keywords,
    ColorScheme colorScheme,
    WorkspaceProvider provider,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // 文件标题行
        GestureDetector(
          onTap: () {
            // 点击文件标题，跳转到第一个匹配行
            if (result.matchLines.isNotEmpty) {
              provider.navigateToGlobalSearchResult(result, result.matchLines.first);
            }
          },
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
              decoration: BoxDecoration(
                color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Row(
                children: [
                  // 文件图标（章节、大纲文件或设定图谱）
                  Icon(
                    result.isGraph
                        ? MaterialIcons.scatter_plot
                        : result.isOutline
                        ? Icons.account_tree_outlined
                        : Icons.description_outlined,
                    size: 14,
                    color: colorScheme.primary,
                  ),
                  const SizedBox(width: 6),
                  // 卷名或设定分组名（如有）
                  if (result.groupName.isNotEmpty) ...[
                    Text(
                      '${result.groupName} · ',
                      style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                    ),
                  ],
                  // 文件标题
                  Expanded(
                    child: Text(
                      result.title,
                      style: context.titleSmall?.copyWith(color: colorScheme.onSurface, fontWeight: FontWeight.w600),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  // 匹配数
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: colorScheme.primary.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      '${result.totalMatches}',
                      style: context.labelSmall?.copyWith(color: colorScheme.primary, fontWeight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),

        // 匹配行列表（最多显示3行）
        ...result.matchLines
            .take(3)
            .map((matchLine) => _buildMatchLineItem(context, result, matchLine, keywords, colorScheme, provider)),

        // 如果还有更多匹配行
        if (result.matchLines.length > 3)
          Padding(
            padding: const EdgeInsets.only(left: 16, bottom: 4),
            child: Text(
              '还有 ${result.matchLines.length - 3} 处匹配...',
              style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6)),
            ),
          ),

        const SizedBox(height: 4),
      ],
    );
  }

  /// 构建单个匹配行项
  Widget _buildMatchLineItem(
    BuildContext context,
    GlobalSearchResult result,
    GlobalSearchMatchLine matchLine,
    List<String> keywords,
    ColorScheme colorScheme,
    WorkspaceProvider provider,
  ) {
    return GestureDetector(
      onTap: () {
        provider.navigateToGlobalSearchResult(result, matchLine);
      },
      child: MouseRegion(
        cursor: SystemMouseCursors.click,
        child: Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          margin: const EdgeInsets.only(left: 8),
          decoration: BoxDecoration(borderRadius: BorderRadius.circular(4)),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // 行号；备注与表格命中显示来源标签
              Container(
                width: 28,
                margin: const EdgeInsets.only(right: 6, top: 1),
                child: Text(
                  matchLine.attachmentLabel ?? 'L${matchLine.lineNumber}',
                  style: context.labelSmall?.copyWith(
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                    fontFeatures: [const FontFeature.tabularFigures()],
                  ),
                  textAlign: TextAlign.right,
                ),
              ),
              // 行内容（高亮关键词）
              Expanded(child: _buildHighlightedText(matchLine.lineContent, keywords, colorScheme)),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建带关键词高亮的文本
  ///
  /// 支持多关键词同时高亮：收集所有关键词在文本中的命中区间，
  /// 按起始位置排序后合并重叠部分，依次输出普通文本与高亮文本。
  Widget _buildHighlightedText(String text, List<String> keywords, ColorScheme colorScheme) {
    // 无关键词时直接返回普通文本
    if (keywords.isEmpty) {
      return RichText(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        text: TextSpan(
          style: context.bodySmall?.copyWith(color: colorScheme.onSurface),
          text: text,
        ),
      );
    }

    final sourceText = text.toLowerCase();

    // 收集所有关键词的命中区间（以小写比较，区间端点基于原始索引）
    final matches = <({int start, int end})>[];
    for (final keyword in keywords) {
      final k = keyword.toLowerCase();
      if (k.isEmpty) continue;
      int searchStart = 0;
      while (true) {
        final index = sourceText.indexOf(k, searchStart);
        if (index == -1) break;
        matches.add((start: index, end: index + k.length));
        searchStart = index + k.length;
      }
    }

    // 无命中时直接返回普通文本
    if (matches.isEmpty) {
      return RichText(
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        text: TextSpan(
          style: context.bodySmall?.copyWith(color: colorScheme.onSurface),
          text: text,
        ),
      );
    }

    // 起始位置升序排序，起始相同时较长的区间优先，确保包含关系下保留更完整的高亮
    matches.sort((a, b) {
      final cmp = a.start.compareTo(b.start);
      if (cmp != 0) return cmp;
      return b.end.compareTo(a.end);
    });

    // 顺序遍历，跳过与前一段重叠的区间，拼装 TextSpan
    final spans = <TextSpan>[];
    int cursor = 0;
    for (final m in matches) {
      if (m.start < cursor) continue; // 跳过已被前一段覆盖的重叠区间
      // 匹配前的普通文本
      if (m.start > cursor) {
        spans.add(TextSpan(text: text.substring(cursor, m.start)));
      }
      // 高亮匹配文本
      spans.add(
        TextSpan(
          text: text.substring(m.start, m.end),
          style: TextStyle(
            color: colorScheme.primary,
            fontWeight: FontWeight.w600,
            backgroundColor: colorScheme.primary.withValues(alpha: 0.15),
          ),
        ),
      );
      cursor = m.end;
    }
    // 末尾剩余普通文本
    if (cursor < text.length) {
      spans.add(TextSpan(text: text.substring(cursor)));
    }

    return RichText(
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      text: TextSpan(
        style: context.bodySmall?.copyWith(color: colorScheme.onSurface),
        children: spans,
      ),
    );
  }
}
