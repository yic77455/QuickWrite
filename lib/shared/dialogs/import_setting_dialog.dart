import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/setting_group.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/setting_import_service.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/core/utils/setting_group_tree.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';
import 'package:quick_write/shared/widgets/widgets.dart';

/// 显示导入设定对话框
///
/// [provider] 由调用方传入，避免弹窗路由上下文中找不到工作台 Provider
Future<void> showImportSettingDialog(
  BuildContext context,
  WorkspaceProvider provider, {
  bool isNotes = false,
}) {
  final interactiveNotifier = ValueNotifier<bool>(true);
  return showDialogBase(
    context: context,
    title: isNotes ? '导入笔记' : '导入设定',
    width: 480,
    height: 600,
    adaptiveHeight: true,
    anchorTop: true,
    dialogInteractiveNotifier: interactiveNotifier,
    content: _ImportSettingDialogContent(
      interactiveNotifier: interactiveNotifier,
      provider: provider,
      isNotes: isNotes,
    ),
  );
}

/// 文件夹导入中的同名冲突
class _ImportConflict {
  /// 对应扫描结果中的下标
  final int itemIndex;

  /// 分组显示名
  final String groupName;

  /// 设定标题
  final String title;

  /// 是否为图谱
  final bool isGraph;

  /// 已存在的设定项 UUID
  final String existingUuid;

  const _ImportConflict({
    required this.itemIndex,
    required this.groupName,
    required this.title,
    required this.isGraph,
    required this.existingUuid,
  });
}

class _ImportSettingDialogContent extends StatefulWidget {
  final ValueNotifier<bool> interactiveNotifier;
  final WorkspaceProvider provider;
  final bool isNotes;

  const _ImportSettingDialogContent({
    required this.interactiveNotifier,
    required this.provider,
    this.isNotes = false,
  });

  @override
  State<_ImportSettingDialogContent> createState() => _ImportSettingDialogContentState();
}

class _ImportSettingDialogContentState extends State<_ImportSettingDialogContent> {
  /// 0：文件导入，1：文件夹导入
  int _currentPageIndex = 0;

  // 文件导入状态
  String? _sourcePath;
  SettingImportPreview? _preview;
  late final TextEditingController _titleController;
  final FocusNode _titleFocusNode = FocusNode();
  String _groupUuid = '';

  // 文件夹导入状态
  String? _folderPath;
  SettingFolderImportPlan? _folderPlan;

  // 通用状态
  bool _isImporting = false;
  int _progress = 0;
  String _statusText = '';
  String? _errorMessage;

  /// 是否显示文件夹导入分页（移动端无法读取系统目录树）
  bool get _canImportFolder => PlatformCapabilities.isDesktop;

  @override
  void initState() {
    super.initState();
    _titleController = TextEditingController();
  }

  @override
  void dispose() {
    _titleController.dispose();
    _titleFocusNode.dispose();
    super.dispose();
  }

  /// 切换分页时清除当前提示
  void _onPageChanged(int index) {
    if (_currentPageIndex == index || _isImporting) return;
    setState(() {
      _currentPageIndex = index;
      _errorMessage = null;
    });
  }

  /// 选择原格式导出的设定或图谱文件
  Future<void> _pickFile() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['md', 'json'],
        allowMultiple: false,
      );
      final picked = result?.files;
      if (picked == null || picked.isEmpty) return;
      final path = picked.single.path;
      if (path == null || !mounted) return;

      final preview = await SettingImportService.instance.inspect(path);
      if (!mounted) return;
      setState(() {
        _sourcePath = path;
        _preview = preview;
        _titleController.text = preview.title;
        _errorMessage = null;
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '读取文件失败: $e');
    }
  }

  /// 选择设定文件夹并扫描子文件夹
  Future<void> _pickFolder() async {
    try {
      final path = await FilePicker.platform.getDirectoryPath(dialogTitle: '选择设定文件夹');
      if (path == null || !mounted) return;
      final plan = await SettingImportService.instance.scanFolder(path);
      if (!mounted) return;
      setState(() {
        _folderPath = path;
        _folderPlan = plan;
        _errorMessage = null;
      });
    } on FormatException catch (e) {
      if (mounted) setState(() => _errorMessage = e.message);
    } catch (e) {
      if (mounted) setState(() => _errorMessage = '读取文件夹失败: $e');
    }
  }

  /// 开始导入
  Future<void> _startImport() async {
    if (_currentPageIndex == 0) {
      await _startFileImport();
    } else {
      await _startFolderImport();
    }
  }

  /// 单文件导入
  Future<void> _startFileImport() async {
    final sourcePath = _sourcePath;
    if (sourcePath == null) {
      setState(() => _errorMessage = '请先选择设定文件');
      return;
    }
    final title = _titleController.text.trim();
    if (title.isEmpty) {
      setState(() => _errorMessage = '请输入设定名称');
      return;
    }

    final existing = widget.provider.settingItemsOf(widget.isNotes)
        .where((i) => i.title == title && i.groupUuid == _groupUuid)
        .firstOrNull;
    String? targetUuid;
    if (existing != null) {
      final kindText = _preview?.isGraph == true ? '图谱' : (widget.isNotes ? '笔记' : '设定');
      final overwrite = await showConfirmDialog(
        context: context,
        title: '同名$kindText',
        description: '当前分组已存在同名$kindText「$title」，是否覆盖？',
        type: ConfirmType.warning,
        confirmText: '覆盖',
        cancelText: '跳过',
      );
      if (!mounted) return;
      if (!overwrite) {
        Navigator.of(context).pop();
        SnackBarService.show(context, '已跳过「$title」');
        return;
      }
      targetUuid = existing.uuid;
    }

    widget.interactiveNotifier.value = false;
    setState(() {
      _isImporting = true;
      _progress = 0;
      _statusText = '正在导入...';
      _errorMessage = null;
    });

    final result = await widget.provider.importSettingItem(
      sourceFilePath: sourcePath,
      title: title,
      groupUuid: _groupUuid,
      targetItemUuid: targetUuid,
      isNote: widget.isNotes,
    );
    if (!mounted) return;

    widget.interactiveNotifier.value = true;
    if (!result.success) {
      setState(() {
        _isImporting = false;
        _errorMessage = result.errorMessage ?? '导入失败';
      });
      return;
    }

    Navigator.of(context).pop();
    final details = <String>[];
    if (result.imageCount > 0) details.add('${result.imageCount} 张图片');
    final itemLabel = widget.isNotes ? '笔记' : '设定';
    SnackBarService.show(
      context,
      details.isEmpty
          ? '$itemLabel「$title」导入成功'
          : '$itemLabel「$title」导入成功：${details.join('、')}',
    );
  }

  /// 文件夹批量导入
  Future<void> _startFolderImport() async {
    final plan = _folderPlan;
    if (plan == null || plan.items.isEmpty) {
      setState(() => _errorMessage = '请先选择包含设定文件的文件夹');
      return;
    }

    final existingGroups = widget.provider.settingGroupsOf(widget.isNotes);
    final tree = SettingGroupTree(existingGroups);
    final groupUuidByPath = <String, String>{
      for (final group in tree.flattenPreorder())
        tree.pathNamesOf(group.uuid).join('/'): group.uuid,
    };
    final conflicts = <_ImportConflict>[];
    for (var i = 0; i < plan.items.length; i++) {
      final item = plan.items[i];
      // 目标分组尚未创建时不会与现有设定冲突
      if (item.groupPathKey.isNotEmpty && !groupUuidByPath.containsKey(item.groupPathKey)) continue;
      final groupUuid = groupUuidByPath[item.groupPathKey] ?? '';
      final existing = widget.provider.settingItemsOf(widget.isNotes)
          .where((current) => current.title == item.title && current.groupUuid == groupUuid)
          .firstOrNull;
      if (existing == null) continue;
      conflicts.add(_ImportConflict(
        itemIndex: i,
        groupName: item.groupLabel.isEmpty ? '未分组' : item.groupLabel,
        title: item.title,
        isGraph: item.isGraph,
        existingUuid: existing.uuid,
      ));
    }

    final decisions = <int, bool>{};
    if (conflicts.isNotEmpty) {
      final result = await _showConflictDialog(conflicts);
      if (result == null || !mounted) return;
      decisions.addAll(result);
    }

    widget.interactiveNotifier.value = false;
    setState(() {
      _isImporting = true;
      _progress = 0;
      _statusText = '准备导入...';
      _errorMessage = null;
    });

    final skippedIndexes = conflicts.where((c) => decisions[c.itemIndex] != true).map((c) => c.itemIndex).toSet();
    final targetItemUuids = {for (final c in conflicts) c.itemIndex: c.existingUuid};
    final sourceKeys = <String>{};
    final errors = <String>[];
    final sourceDuplicates = <String>[];
    int successCount = 0;
    int skippedCount = skippedIndexes.length;

    /// 逐级查找或创建分组，返回最终分组 UUID
    Future<String?> ensureGroupForPath(List<String> groupPath) async {
      var parentUuid = '';
      var pathKey = '';
      for (final name in groupPath) {
        pathKey = pathKey.isEmpty ? name : '$pathKey/$name';
        var uuid = groupUuidByPath[pathKey];
        if (uuid == null) {
          final group = await widget.provider.addSettingGroup(
            name: name,
            parentUuid: parentUuid,
            isNote: widget.isNotes,
          );
          if (group == null) return null;
          uuid = group.uuid;
          groupUuidByPath[pathKey] = uuid;
        }
        parentUuid = uuid;
      }
      return parentUuid;
    }

    for (var i = 0; i < plan.items.length; i++) {
      final item = plan.items[i];
      setState(() {
        _statusText = '正在导入: ${item.groupLabel.isEmpty ? item.title : '${item.groupLabel}/${item.title}'}';
      });

      final sourceKey = '${item.groupPathKey}::${item.title}';
      if (!sourceKeys.add(sourceKey)) {
        skippedCount++;
        sourceDuplicates.add(item.title);
        setState(() => _progress = ((i + 1) * 100 / plan.items.length).toInt());
        if (!mounted) return;
        continue;
      }

      if (!skippedIndexes.contains(i)) {
        var canProceed = true;
        var groupUuid = '';
        if (item.groupPath.isNotEmpty) {
          final resolved = await ensureGroupForPath(item.groupPath);
          if (resolved == null) {
            errors.add('分组「${item.groupLabel}」创建失败');
            skippedCount++;
            canProceed = false;
          } else {
            groupUuid = resolved;
          }
        }
        if (canProceed) {
          final result = await widget.provider.importSettingItem(
            sourceFilePath: item.path,
            title: item.title,
            groupUuid: groupUuid,
            targetItemUuid: targetItemUuids[i],
            isNote: widget.isNotes,
          );
          if (result.success) {
            successCount++;
          } else {
            errors.add('${item.title}: ${result.errorMessage ?? '导入失败'}');
          }
        }
      }

      setState(() => _progress = ((i + 1) * 100 / plan.items.length).toInt());
      if (!mounted) return;
    }

    widget.interactiveNotifier.value = true;
    Navigator.of(context).pop();
    final summary = StringBuffer('导入完成：成功 $successCount 项，跳过 $skippedCount 项');
    if (sourceDuplicates.isNotEmpty) {
      summary.write('（其中 ${sourceDuplicates.length} 项因源文件夹内重名）');
    }
    if (errors.isNotEmpty) {
      summary.write('；失败 ${errors.length} 项：${errors.take(3).join('；')}');
      if (errors.length > 3) summary.write(' 等');
    }
    SnackBarService.show(context, summary.toString());
  }

  /// 让用户逐项选择同名内容是覆盖还是跳过
  Future<Map<int, bool>?> _showConflictDialog(List<_ImportConflict> conflicts) async {
    final decisions = <int, bool>{for (final conflict in conflicts) conflict.itemIndex: false};
    final confirmed = await showDialogBase<bool>(
      context: context,
      title: '发现同名内容',
      subtitle: '${conflicts.length} 项与现有设定重名',
      width: 460,
      height: 480,
      adaptiveHeight: true,
      content: StatefulBuilder(
        builder: (context, setDialogState) {
          final colorScheme = Theme.of(context).colorScheme;
          return SingleChildScrollView(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 20),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    '请选择每项的处理方式，默认跳过。',
                    style: context.bodySmall?.copyWith(color: colorScheme.onSurfaceVariant),
                  ),
                  const SizedBox(height: 12),
                  for (final conflict in conflicts)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                        decoration: BoxDecoration(
                          color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.4),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Row(
                          children: [
                            Icon(
                              conflict.isGraph ? Icons.account_tree_outlined : Icons.description_outlined,
                              size: 18,
                              color: colorScheme.primary,
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    conflict.title,
                                    style: context.bodyMedium,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(
                                    '${conflict.groupName} · ${conflict.isGraph ? '图谱' : '设定'}',
                                    style: context.labelSmall?.copyWith(color: colorScheme.onSurfaceVariant),
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 8),
                            SizedBox(
                              width: 92,
                              child: CustomDropdown(
                                width: double.infinity,
                                value: decisions[conflict.itemIndex] == true ? 'overwrite' : 'skip',
                                items: const [
                                  DropdownItem(displayText: '跳过', value: 'skip'),
                                  DropdownItem(displayText: '覆盖', value: 'overwrite'),
                                ],
                                onChanged: (value) => setDialogState(
                                  () => decisions[conflict.itemIndex] = value == 'overwrite',
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      SizedBox(
                        width: 80,
                        height: 36,
                        child: TextButton(
                          onPressed: () => Navigator.of(context).pop(false),
                          child: const Text('取消'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 80,
                        height: 36,
                        child: FilledButton(
                          onPressed: () => Navigator.of(context).pop(true),
                          child: const Text('导入'),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    return confirmed == true ? decisions : null;
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_canImportFolder) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
              child: SegmentedControl(
                labels: const ['文件导入', '文件夹导入'],
                selectedIndex: _currentPageIndex,
                onChanged: _isImporting ? null : _onPageChanged,
              ),
            ),
            const SizedBox(height: 16),
          ],
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
            child: _currentPageIndex == 0
                ? _buildFilePage(colorScheme)
                : _buildFolderPage(colorScheme),
          ),
        ],
      ),
    );
  }

  /// 构建文件导入页
  Widget _buildFilePage(ColorScheme colorScheme) {
    final groups = widget.provider.settingGroupsOf(widget.isNotes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildFileSelector(colorScheme),
        const SizedBox(height: 20),
        _buildTitleInput(colorScheme),
        const SizedBox(height: 20),
        _buildGroupSelector(colorScheme, groups),
        if (_preview != null) ...[const SizedBox(height: 16), _buildPreview(colorScheme, _preview!)],
        if (_shouldShowError()) ...[const SizedBox(height: 12), _buildErrorBox(colorScheme)],
        if (_isImporting) ...[const SizedBox(height: 16), _buildProgressSection(colorScheme)],
        const SizedBox(height: 20),
        _buildButtonRow(canImport: _sourcePath != null),
      ],
    );
  }

  /// 构建文件夹导入页
  Widget _buildFolderPage(ColorScheme colorScheme) {
    final items = _folderPlan?.items ?? const <SettingFolderImportItem>[];
    final warnings = _folderPlan?.warnings ?? const <String>[];
    final folderCount = {for (final item in items) item.groupPathKey}.where((key) => key.isNotEmpty).length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        _buildFolderSelector(colorScheme),
        if (items.isNotEmpty) ...[
          const SizedBox(height: 12),
          _buildFolderSummary(colorScheme, items.length, folderCount),
        ],
        if (warnings.isNotEmpty) ...[const SizedBox(height: 12), _buildWarningBox(colorScheme, warnings)],
        if (_shouldShowError()) ...[const SizedBox(height: 12), _buildErrorBox(colorScheme)],
        if (_isImporting) ...[const SizedBox(height: 16), _buildProgressSection(colorScheme)],
        const SizedBox(height: 20),
        _buildButtonRow(canImport: items.isNotEmpty),
      ],
    );
  }

  /// 当前页面是否显示错误提示
  bool _shouldShowError() => _errorMessage != null;

  /// 构建文件选择区域
  Widget _buildFileSelector(ColorScheme colorScheme) {
    final fileName = _sourcePath == null ? null : File(_sourcePath!).path.split(Platform.pathSeparator).last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('设定文件', style: context.titleSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.7))),
        const SizedBox(height: 8),
        InkWell(
          onTap: _isImporting ? null : _pickFile,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: fileName != null
                    ? colorScheme.primary.withValues(alpha: 0.5)
                    : colorScheme.outline.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  fileName != null ? Icons.insert_drive_file : Icons.upload_file_outlined,
                  size: 22,
                  color: fileName != null ? colorScheme.primary : colorScheme.onSurface.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    fileName ?? '点击选择原格式导出的 .md 或 .graph.json 文件',
                    style: context.bodyLarge?.copyWith(
                      color: fileName != null ? colorScheme.onSurface : colorScheme.onSurface.withValues(alpha: 0.5),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '将一并恢复伴生文件与用到的图片',
          style: context.bodySmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.5)),
        ),
      ],
    );
  }

  /// 构建文件夹选择区域
  Widget _buildFolderSelector(ColorScheme colorScheme) {
    final folderName = _folderPath?.split(Platform.pathSeparator).last;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('设定文件夹', style: context.titleSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.7))),
        const SizedBox(height: 8),
        InkWell(
          onTap: _isImporting ? null : _pickFolder,
          borderRadius: BorderRadius.circular(8),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: folderName != null
                    ? colorScheme.primary.withValues(alpha: 0.5)
                    : colorScheme.outline.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  folderName != null ? Icons.folder : Icons.folder_outlined,
                  size: 22,
                  color: folderName != null ? colorScheme.primary : colorScheme.onSurface.withValues(alpha: 0.5),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        folderName ?? '点击选择文件夹',
                        style: context.bodyLarge?.copyWith(
                          color: folderName != null ? colorScheme.onSurface : colorScheme.onSurface.withValues(alpha: 0.5),
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                      if (_folderPath != null)
                        Text(
                          _folderPath!,
                          style: context.labelSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.5)),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          '每个子文件夹对应一个分组，支持多级文件夹',
          style: context.bodySmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.5)),
        ),
      ],
    );
  }

  /// 构建设定名称输入
  Widget _buildTitleInput(ColorScheme colorScheme) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('设定名称', style: context.titleSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.7))),
        const SizedBox(height: 8),
        ImeCursorFixerWrapper(
          controller: _titleController,
          focusNode: _titleFocusNode,
          child: QwTextField(
            controller: _titleController,
            focusNode: _titleFocusNode,
            enabled: !_isImporting,
            style: context.bodyLarge,
            decoration: const InputDecoration(hintText: '请输入设定名称'),
            onChanged: (_) {
              if (_errorMessage != null) setState(() => _errorMessage = null);
            },
          ),
        ),
      ],
    );
  }

  /// 构建分组选择
  Widget _buildGroupSelector(ColorScheme colorScheme, List<SettingGroupModel> groups) {
    final tree = SettingGroupTree(groups);
    final items = <DropdownItem>[
      const DropdownItem(displayText: '未分组', value: ''),
      for (final group in tree.flattenPreorder())
        DropdownItem(displayText: tree.fullNameOf(group.uuid), value: group.uuid),
    ];
    final groupUuid = items.any((item) => item.value == _groupUuid) ? _groupUuid : '';

    return Row(
      children: [
        Text('导入到分组', style: context.titleSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.7))),
        const SizedBox(width: 12),
        Expanded(
          child: IgnorePointer(
            ignoring: _isImporting,
            child: CustomDropdown(
              width: double.infinity,
              value: groupUuid,
              items: items,
              onChanged: (value) => setState(() => _groupUuid = value),
            ),
          ),
        ),
      ],
    );
  }

  /// 构建检查结果预览
  Widget _buildPreview(ColorScheme colorScheme, SettingImportPreview preview) {
    final parts = <String>[
      preview.isGraph ? '设定图谱' : '大纲设定',
      preview.hasCompanion ? '找到伴生文件' : '未找到伴生文件',
      '${preview.imageCount} 张图片',
    ];
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(parts.join(' · '), style: context.bodyMedium),
          for (final warning in preview.warnings.take(5))
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                '提示：$warning',
                style: context.bodySmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.6)),
              ),
            ),
        ],
      ),
    );
  }

  /// 构建文件夹扫描摘要
  Widget _buildFolderSummary(ColorScheme colorScheme, int fileCount, int groupCount) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Text(
        '找到 $fileCount 个文件 · $groupCount 个文件夹将作为分组',
        style: context.bodyMedium,
      ),
    );
  }

  /// 构建跳过项说明
  Widget _buildWarningBox(ColorScheme colorScheme, List<String> warnings) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final warning in warnings.take(5))
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                '提示：$warning',
                style: context.bodySmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.6)),
              ),
            ),
          if (warnings.length > 5)
            Text(
              '另有 ${warnings.length - 5} 条提示已省略',
              style: context.labelSmall?.copyWith(color: colorScheme.onSurface.withValues(alpha: 0.5)),
            ),
        ],
      ),
    );
  }

  /// 构建进度显示
  Widget _buildProgressSection(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: colorScheme.primaryContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              SizedBox(
                width: 16,
                height: 16,
                child: CircularProgressIndicator(strokeWidth: 2, value: _progress / 100),
              ),
              const SizedBox(width: 10),
              Expanded(child: Text(_statusText, style: context.bodyMedium)),
              Text('$_progress%', style: context.titleSmall?.copyWith(color: colorScheme.primary)),
            ],
          ),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: _progress / 100,
              minHeight: 5,
              backgroundColor: colorScheme.surfaceContainerHighest,
              valueColor: AlwaysStoppedAnimation<Color>(colorScheme.primary),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建错误提示
  Widget _buildErrorBox(ColorScheme colorScheme) {
    return Container(
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: colorScheme.errorContainer.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.error.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          Icon(Icons.error_outline, size: 16, color: colorScheme.error),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              _errorMessage!,
              style: context.titleSmall?.copyWith(color: colorScheme.error),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建底部按钮
  Widget _buildButtonRow({required bool canImport}) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        SizedBox(
          width: 80,
          height: 36,
          child: TextButton(
            onPressed: _isImporting ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 80,
          height: 36,
          child: FilledButton(
            onPressed: _isImporting || !canImport ? null : _startImport,
            child: _isImporting
                ? const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2))
                : const Text('导入'),
          ),
        ),
      ],
    );
  }
}
