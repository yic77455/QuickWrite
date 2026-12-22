import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/services/workspace/setting_graph_store.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/outline_markdown_codec.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 读取章节正文
typedef ChapterContentReader = Future<String> Function(ChapterModel chapter);

/// 读取大纲内容
typedef OutlineContentReader = Future<String> Function(SettingItemModel item);

/// 读取设定图谱的节点
typedef GraphNodeReader =
    Future<List<SettingGraphNodeSummary>> Function(SettingItemModel item);

/// 可选文件类型
enum FilePickType {
  /// 正文
  chapter,

  /// 大纲
  outline,

  /// 设定图谱
  graph,
}

/// 文件与位置选择结果
class FilePositionPick {
  /// 文件类型
  final FilePickType type;

  /// 文件 UUID（章节或大纲）
  final String fileUuid;

  /// 文件标题
  final String fileTitle;

  /// 是否选取整个文件而非其中某个位置
  final bool wholeFile;

  /// 大纲节点稳定 ID（仅大纲使用）
  final String nodeId;

  /// 大纲节点层级路径，老文件兜底（仅大纲使用）
  final String nodePath;

  /// 段落序号（仅正文使用）
  final int paragraphIndex;

  /// 段落总数，供跳转时判断序号是否可信（仅正文使用）
  final int paragraphCount;

  /// 选中的段落或节点文本
  final String text;

  /// 可直接写入的完整内容
  final String content;

  const FilePositionPick({
    required this.type,
    required this.fileUuid,
    required this.fileTitle,
    this.wholeFile = false,
    this.nodeId = '',
    this.nodePath = '',
    this.paragraphIndex = 0,
    this.paragraphCount = 0,
    this.text = '',
    this.content = '',
  });
}

/// 文件与位置选择弹窗
///
/// 分两步选择：先选文件（正文或大纲），再选文件中的位置（段落或节点）。
/// 选择后立即返回结果。
class FilePositionPickerDialog extends StatefulWidget {
  /// 可选章节列表
  final List<ChapterModel> chapters;

  /// 可选大纲列表
  final List<SettingItemModel> settingItems;

  /// 读取章节正文
  final ChapterContentReader readChapterContent;

  /// 读取大纲内容
  final OutlineContentReader readSettingItemContent;

  /// 读取设定图谱的节点，为空时不展示图谱文件
  final GraphNodeReader? readSettingGraphNodes;

  /// 获取分卷名称
  final String Function(String volumeUuid) volumeNameOf;

  /// 获取大纲分组名称
  final String Function(String groupUuid) groupNameOf;

  /// 是否提供「整个文件」选项
  final bool includeWholeFile;

  /// 是否隐藏空节点（引入内容时不需要空节点）
  final bool hideEmptyNodes;

  /// 大纲类型标签（设定或笔记）
  final String outlineLabel;

  /// 图谱类型标签
  final String graphLabel;

  const FilePositionPickerDialog({
    super.key,
    required this.chapters,
    required this.settingItems,
    required this.readChapterContent,
    required this.readSettingItemContent,
    this.readSettingGraphNodes,
    required this.volumeNameOf,
    required this.groupNameOf,
    required this.includeWholeFile,
    this.hideEmptyNodes = false,
    this.outlineLabel = '设定',
    this.graphLabel = '图谱',
  });

  /// 弹出选择器，取消时返回 null
  static Future<FilePositionPick?> show({
    required BuildContext context,
    required String title,
    required IconData titleIcon,
    required List<ChapterModel> chapters,
    required List<SettingItemModel> settingItems,
    required ChapterContentReader readChapterContent,
    required OutlineContentReader readSettingItemContent,
    GraphNodeReader? readSettingGraphNodes,
    required String Function(String volumeUuid) volumeNameOf,
    required String Function(String groupUuid) groupNameOf,
    required bool includeWholeFile,
    bool hideEmptyNodes = false,
    String? subtitle,
    String outlineLabel = '设定',
    String graphLabel = '图谱',
  }) {
    return showDialogBase<FilePositionPick>(
      context: context,
      title: title,
      subtitle: subtitle,
      titleIcon: titleIcon,
      titleFontSize: 15,
      width: 520,
      height: 560,
      content: FilePositionPickerDialog(
        chapters: chapters,
        settingItems: settingItems,
        readChapterContent: readChapterContent,
        readSettingItemContent: readSettingItemContent,
        readSettingGraphNodes: readSettingGraphNodes,
        volumeNameOf: volumeNameOf,
        groupNameOf: groupNameOf,
        includeWholeFile: includeWholeFile,
        hideEmptyNodes: hideEmptyNodes,
        outlineLabel: outlineLabel,
        graphLabel: graphLabel,
      ),
    );
  }

  @override
  State<FilePositionPickerDialog> createState() =>
      _FilePositionPickerDialogState();
}

class _FilePositionPickerDialogState extends State<FilePositionPickerDialog> {
  /// 允许选择的最大大纲层级
  static const int _maxDepth = 20;

  /// 当前筛选的文件类型
  late FilePickType _mode;

  /// 文件或位置的搜索关键词
  String _query = '';

  /// 已选择的文件（为空时展示文件列表）
  _PickedFile? _picked;

  /// 已选择文件中的可选取位置
  List<_TargetOption> _targets = const [];

  /// 已选择文件的原始内容
  String _fileContent = '';

  /// 是否正在读取已选择文件的内容
  bool _loading = false;

  /// 读取失败时的提示
  String? _message;

  /// 内容读取请求序号，用于丢弃切换文件后返回的过期结果
  int _requestSeq = 0;

  /// 文件列表搜索框控制器
  final TextEditingController _fileSearchController = TextEditingController();

  /// 位置列表搜索框控制器
  final TextEditingController _targetSearchController = TextEditingController();

  /// 文件列表搜索框焦点
  final FocusNode _fileSearchFocusNode = FocusNode();

  /// 位置列表搜索框焦点
  final FocusNode _targetSearchFocusNode = FocusNode();

  /// 可选的图谱设定项
  List<SettingItemModel> get _graphItems => [
    for (final SettingItemModel item in widget.settingItems)
      if (item.isGraph) item,
  ];

  /// 可选的普通大纲设定项
  List<SettingItemModel> get _outlineItems => [
    for (final SettingItemModel item in widget.settingItems)
      if (!item.isGraph) item,
  ];

  @override
  void initState() {
    super.initState();
    // 正文优先，其次大纲，最后图谱
    if (widget.chapters.isNotEmpty) {
      _mode = FilePickType.chapter;
    } else if (_outlineItems.isNotEmpty) {
      _mode = FilePickType.outline;
    } else if (_graphItems.isNotEmpty) {
      _mode = FilePickType.graph;
    } else {
      _mode = FilePickType.outline;
    }
    // 打开弹窗后直接聚焦搜索框，便于快速筛选文件
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _fileSearchFocusNode.requestFocus();
    });
  }

  @override
  void dispose() {
    _fileSearchController.dispose();
    _targetSearchController.dispose();
    _fileSearchFocusNode.dispose();
    _targetSearchFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 20, 0),
          child: _picked == null
              ? _buildFileSearch(colorScheme)
              : _buildTargetSearch(colorScheme),
        ),
        const SizedBox(height: 10),
        Divider(
          height: 1,
          color: colorScheme.outlineVariant.withValues(alpha: 0.5),
        ),
        Expanded(
          child: _picked == null
              ? _buildFileList(colorScheme)
              : _buildTargetList(colorScheme),
        ),
      ],
    );
  }

  /// 文件列表阶段的搜索框与类型筛选
  Widget _buildFileSearch(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildSearchField(
          controller: _fileSearchController,
          focusNode: _fileSearchFocusNode,
          hintText: '搜索文件',
          onChanged: (value) => setState(() => _query = value),
          colorScheme: colorScheme,
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            if (widget.chapters.isNotEmpty) ...[
              _buildModeChip(
                type: FilePickType.chapter,
                label: '正文',
                icon: Icons.article_outlined,
                colorScheme: colorScheme,
              ),
              const SizedBox(width: 8),
            ],
            _buildModeChip(
              type: FilePickType.outline,
              label: widget.outlineLabel,
              icon: Icons.account_tree_outlined,
              colorScheme: colorScheme,
            ),
            if (_graphItems.isNotEmpty) ...[
              const SizedBox(width: 8),
              _buildModeChip(
                type: FilePickType.graph,
                label: widget.graphLabel,
                icon: MaterialIcons.scatter_plot,
                colorScheme: colorScheme,
              ),
            ],
          ],
        ),
      ],
    );
  }

  /// 位置列表阶段的搜索框与已选文件标题
  Widget _buildTargetSearch(ColorScheme colorScheme) {
    final _PickedFile picked = _picked!;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            IconButton(
              onPressed: _backToFileList,
              icon: const Icon(Icons.arrow_back, size: 18),
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
              color: colorScheme.onSurfaceVariant,
              tooltip: '返回文件列表',
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                picked.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                  color: colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        _buildSearchField(
          controller: _targetSearchController,
          focusNode: _targetSearchFocusNode,
          hintText: picked.type == FilePickType.chapter ? '搜索段落' : '搜索节点',
          onChanged: (value) => setState(() => _query = value),
          colorScheme: colorScheme,
        ),
      ],
    );
  }

  /// 通用搜索框
  Widget _buildSearchField({
    required TextEditingController controller,
    required FocusNode focusNode,
    required String hintText,
    required ValueChanged<String> onChanged,
    required ColorScheme colorScheme,
  }) {
    return ImeCursorFixerWrapper(
      controller: controller,
      focusNode: focusNode,
      child: QwTextField(
        controller: controller,
        focusNode: focusNode,
        onChanged: onChanged,
        style: const TextStyle(fontSize: 13),
        decoration: InputDecoration(
          isDense: true,
          hintText: hintText,
          hintStyle: TextStyle(
            fontSize: 13,
            color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
          ),
          prefixIcon: Icon(
            Icons.search,
            size: 18,
            color: colorScheme.onSurfaceVariant,
          ),
          prefixIconConstraints: const BoxConstraints(
            minWidth: 34,
            minHeight: 34,
          ),
          filled: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(8),
            borderSide: BorderSide.none,
          ),
          contentPadding: const EdgeInsets.symmetric(
            horizontal: 12,
            vertical: 8,
          ),
        ),
      ),
    );
  }

  /// 文件类型筛选标签
  Widget _buildModeChip({
    required FilePickType type,
    required String label,
    required IconData icon,
    required ColorScheme colorScheme,
  }) {
    final bool selected = _mode == type;
    return InkWell(
      onTap: () => setState(() => _mode = type),
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? colorScheme.primary.withValues(alpha: 0.12)
              : colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected
                ? colorScheme.primary.withValues(alpha: 0.4)
                : Colors.transparent,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 15,
              color: selected
                  ? colorScheme.primary
                  : colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                fontWeight: selected ? FontWeight.w600 : FontWeight.normal,
                color: selected
                    ? colorScheme.primary
                    : colorScheme.onSurfaceVariant,
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 文件列表
  Widget _buildFileList(ColorScheme colorScheme) {
    final List<_FileOption> files = _filteredFiles();
    if (files.isEmpty) {
      return _buildEmptyHint(
        _query.isEmpty ? '没有可选的文件' : '没有匹配的文件',
        colorScheme,
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: files.length,
      itemBuilder: (context, index) =>
          _buildFileItem(files[index], colorScheme),
    );
  }

  /// 单个文件条目
  Widget _buildFileItem(_FileOption file, ColorScheme colorScheme) {
    return InkWell(
      onTap: () => _selectFile(file),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 9),
        child: Row(
          children: [
            Icon(
              switch (file.type) {
                FilePickType.chapter => Icons.article_outlined,
                FilePickType.outline => Icons.account_tree_outlined,
                FilePickType.graph => MaterialIcons.scatter_plot,
              },
              size: 18,
              color: colorScheme.onSurfaceVariant,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    file.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      color: colorScheme.onSurface,
                    ),
                  ),
                  if (file.subtitle.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: Text(
                        file.subtitle,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: 11,
                          color: colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right,
              size: 16,
              color: colorScheme.onSurfaceVariant.withValues(alpha: 0.6),
            ),
          ],
        ),
      ),
    );
  }

  /// 位置列表
  Widget _buildTargetList(ColorScheme colorScheme) {
    if (_loading) {
      return Center(
        child: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2,
            color: colorScheme.primary,
          ),
        ),
      );
    }

    if (_message != null) {
      return _buildEmptyHint(_message!, colorScheme);
    }

    final bool showWholeFile = _showsWholeFile;
    final List<_TargetOption> targets = _filteredTargets();
    if (targets.isEmpty && !showWholeFile) {
      return _buildEmptyHint(
        _query.isEmpty ? '没有可选择的位置' : '没有匹配的位置',
        colorScheme,
      );
    }

    final int offset = showWholeFile ? 1 : 0;
    return ListView.builder(
      padding: const EdgeInsets.symmetric(vertical: 6),
      itemCount: targets.length + offset,
      itemBuilder: (context, index) {
        if (showWholeFile && index == 0) {
          return _buildWholeFileItem(colorScheme);
        }
        return _buildTargetItem(targets[index - offset], colorScheme);
      },
    );
  }

  /// 引入整个文件的条目
  Widget _buildWholeFileItem(ColorScheme colorScheme) {
    final bool isChapter = _picked!.type == FilePickType.chapter;
    return InkWell(
      onTap: _confirmWholeFile,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 9),
        child: Row(
          children: [
            Icon(
              isChapter ? Icons.article_outlined : Icons.account_tree_outlined,
              size: 18,
              color: colorScheme.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    isChapter ? '整章内容' : '整篇设定',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w500,
                      color: colorScheme.primary,
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      isChapter ? '引入整篇正文' : '引入全部节点',
                      style: TextStyle(
                        fontSize: 11,
                        color: colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 单个位置条目
  Widget _buildTargetItem(_TargetOption target, ColorScheme colorScheme) {
    final FilePickType? pickedType = _picked?.type;
    final bool isChapter = pickedType == FilePickType.chapter;
    final bool isGraph = pickedType == FilePickType.graph;
    return InkWell(
      onTap: () => _confirmTarget(target),
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          20 + (isChapter ? 0 : target.depth * 14.0),
          8,
          20,
          8,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (isChapter)
              Container(
                margin: const EdgeInsets.only(top: 1),
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                decoration: BoxDecoration(
                  color: colorScheme.primary.withValues(alpha: 0.1),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text(
                  '${target.paragraphIndex + 1}',
                  style: TextStyle(
                    fontSize: 10,
                    color: colorScheme.primary,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              )
            else if (isGraph)
              Padding(
                padding: const EdgeInsets.only(top: 1),
                child: Icon(
                  _graphNodeIcon(target.kind),
                  size: 15,
                  color: colorScheme.onSurfaceVariant,
                ),
              )
            else
              Padding(
                padding: const EdgeInsets.only(top: 5),
                child: Container(
                  width: 4,
                  height: 4,
                  decoration: BoxDecoration(
                    color: colorScheme.onSurfaceVariant.withValues(alpha: 0.5),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                target.text.isEmpty ? '（空节点）' : target.text,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  height: 1.4,
                  color: target.text.isEmpty
                      ? colorScheme.onSurfaceVariant.withValues(alpha: 0.6)
                      : colorScheme.onSurface,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 图谱节点类型对应的图标
  IconData _graphNodeIcon(String type) => switch (type) {
    'setting' => MaterialIcons.account_tree,
    'outline' => MaterialIcons.polyline,
    'chapter' => Icons.article_outlined,
    'image' => Icons.image_outlined,
    _ => Icons.notes_rounded,
  };

  /// 空状态提示
  Widget _buildEmptyHint(String text, ColorScheme colorScheme) {
    return Center(
      child: Text(
        text,
        textAlign: TextAlign.center,
        style: TextStyle(fontSize: 12.5, color: colorScheme.onSurfaceVariant),
      ),
    );
  }

  /// 是否展示「整个文件」条目
  bool get _showsWholeFile =>
      widget.includeWholeFile &&
      _query.isEmpty &&
      _picked?.type != FilePickType.graph;

  /// 当前类型与关键词筛选后的文件列表
  List<_FileOption> _filteredFiles() {
    final String query = _query.trim().toLowerCase();
    if (_mode == FilePickType.chapter) {
      return [
        for (final ChapterModel chapter in widget.chapters)
          if (query.isEmpty ||
              chapter.title.toLowerCase().contains(query) ||
              widget
                  .volumeNameOf(chapter.volumeUuid)
                  .toLowerCase()
                  .contains(query))
            _FileOption(
              type: FilePickType.chapter,
              uuid: chapter.uuid,
              title: chapter.title,
              subtitle: widget.volumeNameOf(chapter.volumeUuid),
              chapter: chapter,
            ),
      ];
    }

    if (_mode == FilePickType.graph) {
      return [
        for (final SettingItemModel item in _graphItems)
          if (query.isEmpty ||
              item.title.toLowerCase().contains(query) ||
              widget.groupNameOf(item.groupUuid).toLowerCase().contains(query))
            _FileOption(
              type: FilePickType.graph,
              uuid: item.uuid,
              title: item.title,
              subtitle: _groupSubtitle(widget.graphLabel, item),
              settingItem: item,
            ),
      ];
    }

    return [
      for (final SettingItemModel item in _outlineItems)
        if (query.isEmpty ||
            item.title.toLowerCase().contains(query) ||
            widget.groupNameOf(item.groupUuid).toLowerCase().contains(query))
          _FileOption(
            type: FilePickType.outline,
            uuid: item.uuid,
            title: item.title,
            subtitle: widget.groupNameOf(item.groupUuid),
            settingItem: item,
          ),
    ];
  }

  /// 图谱文件的副标题，带上所在分组
  String _groupSubtitle(String label, SettingItemModel item) {
    final String group = widget.groupNameOf(item.groupUuid);
    return group.isEmpty ? label : '$label · $group';
  }

  /// 位置列表按关键词筛选后的结果
  List<_TargetOption> _filteredTargets() {
    final String query = _query.trim().toLowerCase();
    return [
      for (final _TargetOption target in _targets)
        if ((!widget.hideEmptyNodes || target.text.isNotEmpty) &&
            (query.isEmpty || target.text.toLowerCase().contains(query)))
          target,
    ];
  }

  /// 返回文件列表并清空已选文件状态
  void _backToFileList() {
    _requestSeq++;
    _targetSearchController.clear();
    setState(() {
      _picked = null;
      _targets = const [];
      _fileContent = '';
      _loading = false;
      _message = null;
      _query = '';
      _fileSearchController.clear();
    });
  }

  /// 选择文件并读取其可选取位置
  Future<void> _selectFile(_FileOption file) async {
    final int seq = ++_requestSeq;
    _targetSearchController.clear();
    setState(() {
      _picked = _PickedFile(
        type: file.type,
        uuid: file.uuid,
        title: file.title,
      );
      _targets = const [];
      _fileContent = '';
      _loading = true;
      _message = null;
      _query = '';
    });

    List<_TargetOption> targets;
    String content;
    try {
      if (file.type == FilePickType.chapter) {
        content = await widget.readChapterContent(file.chapter!);
        targets = _parseParagraphs(content);
      } else if (file.type == FilePickType.graph) {
        content = '';
        targets = await _readGraphNodes(file.settingItem!);
      } else {
        content = await widget.readSettingItemContent(file.settingItem!);
        targets = _parseOutlineNodes(content);
      }
    } catch (_) {
      if (!mounted || seq != _requestSeq) return;
      setState(() {
        _loading = false;
        _message = '内容读取失败';
      });
      return;
    }

    if (!mounted || seq != _requestSeq) return;
    setState(() {
      _loading = false;
      _targets = targets;
      _fileContent = content;
    });
  }

  /// 确认选择整个文件
  void _confirmWholeFile() {
    final _PickedFile picked = _picked!;
    final bool isChapter = picked.type == FilePickType.chapter;
    Navigator.of(context).pop(
      FilePositionPick(
        type: picked.type,
        fileUuid: picked.uuid,
        fileTitle: picked.title,
        wholeFile: true,
        paragraphCount: isChapter ? _targets.length : 0,
        content: isChapter ? _fileContent : _outlineText(),
      ),
    );
  }

  /// 确认选择位置
  void _confirmTarget(_TargetOption target) {
    final _PickedFile picked = _picked!;
    final bool isChapter = picked.type == FilePickType.chapter;
    final bool isGraph = picked.type == FilePickType.graph;
    Navigator.of(context).pop(
      FilePositionPick(
        type: picked.type,
        fileUuid: picked.uuid,
        fileTitle: picked.title,
        nodeId: isChapter ? '' : target.nodeId,
        nodePath: isChapter || isGraph ? '' : target.nodePath,
        paragraphIndex: isChapter ? target.paragraphIndex : 0,
        paragraphCount: isChapter ? _targets.length : 0,
        text: target.text,
        content: isChapter || isGraph ? target.text : _subtreeText(target),
      ),
    );
  }

  /// 将章节正文解析为段落列表
  ///
  /// 仅保留非空行，段落序号以非空段落为基准，与跳转时的定位规则保持一致。
  List<_TargetOption> _parseParagraphs(String content) {
    final List<_TargetOption> targets = [];
    for (final String line in content.split('\n')) {
      final String text = line.trim();
      if (text.isEmpty) continue;
      targets.add(_TargetOption(paragraphIndex: targets.length, text: text));
    }
    return targets;
  }

  /// 将大纲 Markdown 解析为节点列表
  ///
  /// 与大纲编辑器的解析规则保持一致：每行对应一个节点（文件末尾换行
  /// 产生的空行除外），即使节点文本为空也保留，
  /// 否则后续节点的层级路径会与编辑器错位。
  /// 节点 ID 来自行尾注释，老文件仍用各级索引拼成的路径兜底。
  List<_TargetOption> _parseOutlineNodes(String content) {
    final List<_TargetOption> targets = [];
    // 每个树层级当前已使用的同级索引
    final List<int> counters = [];
    // 每个树层级对应的原始缩进深度，用于把缩进映射到实际的树层级
    final List<int> levelDepths = [];

    final List<String> rawLines = content.split('\n');
    // 文件以换行结尾时最后一项为空字符串，不代表任何节点，需剔除
    if (rawLines.isNotEmpty && rawLines.last.isEmpty) {
      rawLines.removeLast();
    }
    for (final String rawLine in rawLines) {
      String line = rawLine;
      int depth = 0;
      while (line.startsWith('\t')) {
        if (depth < _maxDepth) depth++;
        line = line.substring(1);
      }
      while (line.startsWith('    ')) {
        if (depth < _maxDepth) depth++;
        line = line.substring(4);
      }

      // 弹出深度不小于当前深度的层级，得到本节点在树中的层级
      while (levelDepths.isNotEmpty && levelDepths.last >= depth) {
        levelDepths.removeLast();
      }
      final int treeDepth = levelDepths.length;

      while (counters.length <= treeDepth) {
        counters.add(-1);
      }
      if (counters.length > treeDepth + 1) {
        counters.removeRange(treeDepth + 1, counters.length);
      }
      counters[treeDepth]++;

      final lineParts = OutlineMarkdownCodec.splitNodeId(line);
      targets.add(
        _TargetOption(
          nodeId: lineParts.nodeId ?? '',
          nodePath: counters.join('.'),
          depth: treeDepth,
          text: OutlineMarkdownCodec.deserialize(lineParts.text).text.trim(),
        ),
      );

      levelDepths.add(depth);
    }
    return targets;
  }

  /// 读取设定图谱中的节点，仅使用节点标题作为位置文本
  Future<List<_TargetOption>> _readGraphNodes(SettingItemModel item) async {
    final GraphNodeReader? reader = widget.readSettingGraphNodes;
    if (reader == null) return const [];
    final List<SettingGraphNodeSummary> nodes = await reader(item);
    return [
      for (final SettingGraphNodeSummary node in nodes)
        _TargetOption(
          nodeId: node.id,
          text: node.displayTitle,
          kind: node.type,
        ),
    ];
  }

  /// 整篇大纲的纯文本（按层级缩进，忽略空节点）
  String _outlineText() {
    return [
      for (final _TargetOption target in _targets)
        if (target.text.isNotEmpty) '${'  ' * target.depth}${target.text}',
    ].join('\n');
  }

  /// 选中节点及其全部子节点的纯文本
  String _subtreeText(_TargetOption selected) {
    final int index = _targets.indexOf(selected);
    if (index < 0) return selected.text;

    final StringBuffer buffer = StringBuffer(selected.text);
    for (int i = index + 1; i < _targets.length; i++) {
      final _TargetOption line = _targets[i];
      if (line.depth <= selected.depth) break;
      if (line.text.isEmpty) continue;
      final String indent = '  ' * (line.depth - selected.depth - 1);
      buffer.write('\n$indent• ${line.text}');
    }
    return buffer.toString();
  }
}

/// 文件列表中的可选项
class _FileOption {
  final FilePickType type;
  final String uuid;
  final String title;
  final String subtitle;
  final ChapterModel? chapter;
  final SettingItemModel? settingItem;

  const _FileOption({
    required this.type,
    required this.uuid,
    required this.title,
    required this.subtitle,
    this.chapter,
    this.settingItem,
  });
}

/// 已选择的文件
class _PickedFile {
  final FilePickType type;
  final String uuid;
  final String title;

  const _PickedFile({
    required this.type,
    required this.uuid,
    required this.title,
  });
}

/// 文件中的可选取位置
class _TargetOption {
  /// 段落序号（仅正文使用）
  final int paragraphIndex;

  /// 稳定节点 ID（仅大纲使用）
  final String nodeId;

  /// 节点路径，老文件兜底（仅大纲使用）
  final String nodePath;

  /// 节点层级深度（仅大纲使用）
  final int depth;

  /// 图谱节点类型标识（仅图谱使用）
  final String kind;

  /// 位置文本
  final String text;

  const _TargetOption({
    this.paragraphIndex = 0,
    this.nodeId = '',
    this.nodePath = '',
    this.depth = 0,
    this.kind = '',
    required this.text,
  });
}
