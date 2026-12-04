import 'package:flutter/material.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/outline_markdown_codec.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/workspace/left_sidebar/widgets/contents_list_widgets.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'setting_graph_node.dart';

/// 导入到图谱的内容
class SettingGraphImportResult {
  const SettingGraphImportResult({
    required this.type,
    required this.title,
    required this.content,
    this.sourceId = '',
    this.sourceLabel = '',
  });

  final SettingGraphNodeType type;
  final String title;
  final String content;
  final String sourceId;
  final String sourceLabel;
}

/// 显示导入到图谱的弹窗
Future<SettingGraphImportResult?> showSettingGraphImportDialog({
  required BuildContext context,
  required WorkspaceProvider provider,
}) {
  return showDialogBase<SettingGraphImportResult>(
    context: context,
    title: '导入到图谱',
    titleIcon: Icons.library_add_outlined,
    width: 520,
    height: 580,
    content: _SettingGraphImportDialog(provider: provider),
  );
}

enum _ImportMode { setting, outline, chapter }

/// 大纲节点行
typedef _OutlineLine = ({int depth, String text});

class _SettingGraphImportDialog extends StatefulWidget {
  const _SettingGraphImportDialog({required this.provider});

  final WorkspaceProvider provider;

  @override
  State<_SettingGraphImportDialog> createState() =>
      _SettingGraphImportDialogState();
}

class _SettingGraphImportDialogState extends State<_SettingGraphImportDialog> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocusNode = FocusNode();

  _ImportMode _mode = _ImportMode.setting;
  String _search = '';
  bool _isLoading = false;
  String? _error;

  // 设定文件
  String? _selectedSettingUuid;

  // 大纲节点
  SettingItemModel? _outlineSetting;
  List<_OutlineLine> _outlineLines = const [];
  int? _selectedOutlineIndex;

  // 正文
  ChapterModel? _chapter;
  List<String> _paragraphs = const [];

  /// 选中的正文段落；-1 表示整章
  int? _selectedParagraphIndex;

  @override
  void dispose() {
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  /// 可取内容的设定项（图谱文件本身不可再导入）
  List<SettingItemModel> get _textSettings =>
      widget.provider.settingItems.where((item) => !item.isGraph).toList();

  bool _matches(String text) =>
      _search.isEmpty || text.toLowerCase().contains(_search.toLowerCase());

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 18),
      child: Column(
        children: [
          SegmentedControl(
            labels: const ['设定文件', '大纲节点', '正文'],
            selectedIndex: _mode.index,
            onChanged: (index) => _switchMode(_ImportMode.values[index]),
          ),
          const SizedBox(height: 14),
          if (_showsSearch) ...[
            ImeCursorFixerWrapper(
              controller: _searchController,
              focusNode: _searchFocusNode,
              child: QwTextField(
                controller: _searchController,
                focusNode: _searchFocusNode,
                decoration: const InputDecoration(
                  hintText: '搜索内容',
                  prefixIcon: Icon(Icons.search, size: 18),
                  isDense: true,
                ),
                onChanged: (value) => setState(() => _search = value.trim()),
              ),
            ),
            const SizedBox(height: 10),
          ],
          if (_showsSubHeader) ...[
            _buildSubHeader(context),
            const SizedBox(height: 8),
          ],
          Expanded(child: _buildBody(context)),
          if (_error != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: Text(
                _error!,
                style: context.bodySmall?.copyWith(
                  color: Theme.of(context).colorScheme.error,
                ),
              ),
            ),
          ],
          const SizedBox(height: 14),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              SizedBox(
                width: 80,
                height: 36,
                child: TextButton(
                  onPressed: () => Navigator.of(context).pop(),
                  child: const Text('取消'),
                ),
              ),
              const SizedBox(width: 12),
              SizedBox(
                width: 80,
                height: 36,
                child: FilledButton(
                  onPressed: _canImport ? _handleImport : null,
                  child: _isLoading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Text('导入'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  bool get _showsSearch => _outlineSetting == null && _chapter == null;

  bool get _showsSubHeader => _outlineSetting != null || _chapter != null;

  bool get _canImport {
    if (_isLoading) return false;
    return switch (_mode) {
      _ImportMode.setting => _selectedSettingUuid != null,
      _ImportMode.outline => _selectedOutlineIndex != null,
      _ImportMode.chapter => _selectedParagraphIndex != null,
    };
  }

  void _switchMode(_ImportMode mode) {
    if (mode == _mode) return;
    setState(() {
      _mode = mode;
      _search = '';
      _searchController.clear();
      _error = null;
      _outlineSetting = null;
      _outlineLines = const [];
      _selectedOutlineIndex = null;
      _chapter = null;
      _paragraphs = const [];
      _selectedParagraphIndex = null;
    });
  }

  Widget _buildSubHeader(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final String title = _outlineSetting?.title ?? _chapter?.title ?? '';

    return Row(
      children: [
        SmallToolbarButton(
          icon: Icons.arrow_back_rounded,
          tooltip: '返回',
          onPressed: () => setState(() {
            _outlineSetting = null;
            _outlineLines = const [];
            _selectedOutlineIndex = null;
            _chapter = null;
            _paragraphs = const [];
            _selectedParagraphIndex = null;
            _search = '';
            _searchController.clear();
            _error = null;
          }),
        ),
        const SizedBox(width: 4),
        Expanded(
          child: Text(
            title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: context.titleSmall?.copyWith(color: colorScheme.onSurface),
          ),
        ),
      ],
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_isLoading) {
      return const Center(child: CircularProgressIndicator(strokeWidth: 2.4));
    }

    if (_mode == _ImportMode.setting) return _buildSettingList(context);
    if (_mode == _ImportMode.outline) {
      return _outlineSetting == null
          ? _buildOutlineSettingList(context)
          : _buildOutlineLineList(context);
    }
    return _chapter == null
        ? _buildChapterList(context)
        : _buildParagraphList(context);
  }

  Widget _buildSettingList(BuildContext context) {
    final items = _textSettings.where((item) => _matches(item.title)).toList();
    if (items.isEmpty) return _buildEmpty(context, '没有可导入的设定');

    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        final String groupName = widget.provider.getSettingGroupName(
          item.groupUuid,
        );
        return ListItem(
          leading: Icon(
            Icons.menu_book_outlined,
            size: 18,
            color: Theme.of(context).colorScheme.onSurfaceVariant,
          ),
          title: item.title,
          subtitle: groupName.isEmpty ? '未分组' : groupName,
          isSelected: _selectedSettingUuid == item.uuid,
          onTap: () => setState(() {
            _selectedSettingUuid = item.uuid;
            _error = null;
          }),
        );
      },
    );
  }

  Widget _buildOutlineSettingList(BuildContext context) {
    final items = _textSettings.where((item) => _matches(item.title)).toList();
    if (items.isEmpty) return _buildEmpty(context, '没有可导入的设定');

    return ListView.builder(
      itemCount: items.length,
      itemBuilder: (context, index) {
        final item = items[index];
        return ListItem(
          leading: const Icon(Icons.account_tree_outlined, size: 18),
          title: item.title,
          subtitle: '选择后查看大纲节点',
          onTap: () => _loadOutlineSetting(item),
        );
      },
    );
  }

  Widget _buildOutlineLineList(BuildContext context) {
    final lines = _outlineLines
        .asMap()
        .entries
        .where((entry) => _matches(entry.value.text))
        .toList();
    if (lines.isEmpty) return _buildEmpty(context, '没有可导入的大纲节点');

    return ListView.builder(
      itemCount: lines.length,
      itemBuilder: (context, index) {
        final entry = lines[index];
        final line = entry.value;
        return ListItem(
          leftIndent: 8 + line.depth * 14.0,
          leading: const Icon(Icons.subdirectory_arrow_right_rounded, size: 16),
          title: line.text,
          isSelected: _selectedOutlineIndex == entry.key,
          onTap: () => setState(() {
            _selectedOutlineIndex = entry.key;
            _error = null;
          }),
        );
      },
    );
  }

  Widget _buildChapterList(BuildContext context) {
    final chapters = widget.provider.chapters
        .where((chapter) => _matches(chapter.title))
        .toList();
    if (chapters.isEmpty) return _buildEmpty(context, '没有可导入的正文');

    return ListView.builder(
      itemCount: chapters.length,
      itemBuilder: (context, index) {
        final chapter = chapters[index];
        return ListItem(
          leading: const Icon(Icons.article_outlined, size: 18),
          title: chapter.title,
          subtitle: '${chapter.wordCount} 字',
          onTap: () => _loadChapter(chapter),
        );
      },
    );
  }

  Widget _buildParagraphList(BuildContext context) {
    final indexed = _paragraphs
        .asMap()
        .entries
        .where((entry) => _matches(entry.value))
        .toList();
    if (indexed.isEmpty && _search.isNotEmpty) {
      return _buildEmpty(context, '没有匹配的段落');
    }

    return ListView.builder(
      itemCount: indexed.length + (_search.isEmpty ? 1 : 0),
      itemBuilder: (context, index) {
        if (_search.isEmpty && index == 0) {
          return ListItem(
            leading: const Icon(Icons.article_outlined, size: 18),
            title: '导入整章',
            subtitle: _chapter?.title ?? '',
            isSelected: _selectedParagraphIndex == -1,
            onTap: () => setState(() {
              _selectedParagraphIndex = -1;
              _error = null;
            }),
          );
        }
        final entry = indexed[_search.isEmpty ? index - 1 : index];
        return ListItem(
          leading: const Icon(Icons.short_text_rounded, size: 18),
          title: entry.value,
          subtitle: '第 ${entry.key + 1} 段',
          isSelected: _selectedParagraphIndex == entry.key,
          onTap: () => setState(() {
            _selectedParagraphIndex = entry.key;
            _error = null;
          }),
        );
      },
    );
  }

  Widget _buildEmpty(BuildContext context, String text) {
    final colorScheme = Theme.of(context).colorScheme;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(
            Icons.inbox_outlined,
            size: 36,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.4),
          ),
          const SizedBox(height: 10),
          Text(
            text,
            style: context.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }

  /// 读取选定设定的大纲节点
  Future<void> _loadOutlineSetting(SettingItemModel item) async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final String content = await widget.provider.readSettingItemContent(item);
      if (!mounted) return;
      setState(() {
        _outlineSetting = item;
        _outlineLines = _parseOutlineLines(content);
        _selectedOutlineIndex = null;
        _search = '';
        _searchController.clear();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = '读取大纲失败';
      });
    }
  }

  /// 读取选定章节的段落
  Future<void> _loadChapter(ChapterModel chapter) async {
    setState(() {
      _isLoading = true;
      _error = null;
    });
    try {
      final String content = await widget.provider.readChapterContent(chapter);
      if (!mounted) return;
      setState(() {
        _chapter = chapter;
        _paragraphs = content
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.isNotEmpty)
            .toList();
        _selectedParagraphIndex = null;
        _search = '';
        _searchController.clear();
        _isLoading = false;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = '读取正文失败';
      });
    }
  }

  /// 解析大纲文件：按行缩进还原层级，去掉 Markdown 标记后作为节点文本
  List<_OutlineLine> _parseOutlineLines(String content) {
    final List<String> rawLines = content.split('\n');
    if (rawLines.isNotEmpty && rawLines.last.isEmpty) rawLines.removeLast();

    final List<_OutlineLine> lines = [];
    for (final String rawLine in rawLines) {
      int depth = 0;
      int offset = 0;
      while (offset < rawLine.length) {
        if (rawLine.startsWith('\t', offset)) {
          depth++;
          offset++;
        } else if (rawLine.startsWith('    ', offset)) {
          depth++;
          offset += 4;
        } else {
          break;
        }
      }
      final String text = OutlineMarkdownCodec.deserialize(
        rawLine.substring(offset),
      ).text.trim();
      if (text.isEmpty) continue;
      lines.add((depth: depth, text: text));
    }
    return lines;
  }

  Future<void> _handleImport() async {
    setState(() {
      _isLoading = true;
      _error = null;
    });

    try {
      final SettingGraphImportResult result = await _buildResult();
      if (!mounted) return;
      Navigator.of(context).pop(result);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isLoading = false;
        _error = '导入失败，请重试';
      });
    }
  }

  Future<SettingGraphImportResult> _buildResult() async {
    switch (_mode) {
      case _ImportMode.setting:
        final SettingItemModel item = _textSettings.firstWhere(
          (setting) => setting.uuid == _selectedSettingUuid,
        );
        final String content = await widget.provider.readSettingItemContent(
          item,
        );
        final String groupName = widget.provider.getSettingGroupName(
          item.groupUuid,
        );
        return SettingGraphImportResult(
          type: SettingGraphNodeType.setting,
          title: item.title,
          content: _plainOutlineText(content),
          sourceId: item.uuid,
          sourceLabel: groupName.isEmpty ? '设定' : '设定 · $groupName',
        );
      case _ImportMode.outline:
        final int index = _selectedOutlineIndex!;
        final _OutlineLine line = _outlineLines[index];
        final SettingItemModel item = _outlineSetting!;
        return SettingGraphImportResult(
          type: SettingGraphNodeType.outline,
          title: line.text,
          content: _outlineSubtreeContent(index),
          sourceId: item.uuid,
          sourceLabel: '大纲 · ${item.title}',
        );
      case _ImportMode.chapter:
        final ChapterModel chapter = _chapter!;
        final int index = _selectedParagraphIndex!;
        final String content = index == -1
            ? await widget.provider.readChapterContent(chapter)
            : _paragraphs[index];
        return SettingGraphImportResult(
          type: SettingGraphNodeType.chapter,
          title: index == -1 ? chapter.title : _shortTitle(_paragraphs[index]),
          content: content,
          sourceId: chapter.uuid,
          sourceLabel: index == -1
              ? '正文 · ${chapter.title}'
              : '正文 · ${chapter.title} 第${index + 1}段',
        );
    }
  }

  /// 将大纲文件转为带缩进的纯文本
  String _plainOutlineText(String content) {
    final List<_OutlineLine> lines = _parseOutlineLines(content);
    if (lines.isEmpty) return content.trim();
    return lines.map((line) => '${'  ' * line.depth}${line.text}').join('\n');
  }

  /// 读取选中节点及其全部子节点
  String _outlineSubtreeContent(int index) {
    final _OutlineLine selected = _outlineLines[index];
    final StringBuffer buffer = StringBuffer(selected.text);
    for (int i = index + 1; i < _outlineLines.length; i++) {
      final _OutlineLine line = _outlineLines[i];
      if (line.depth <= selected.depth) break;
      final String indent = '  ' * (line.depth - selected.depth - 1);
      buffer.write('\n$indent• ${line.text}');
    }
    return buffer.toString();
  }

  String _shortTitle(String text, {int maxLength = 18}) {
    final String trimmed = text.trim();
    return trimmed.length <= maxLength
        ? trimmed
        : '${trimmed.substring(0, maxLength)}…';
  }
}
