import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/constants.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/core/models/setting_group.dart';
import 'package:quick_write/core/models/outline_view_mode.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/cache_services/misc_cache_service.dart';
import 'package:quick_write/core/utils/ime_cursor_fixer.dart';
import 'package:quick_write/core/utils/setting_group_tree.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/shared/widgets/widgets.dart';
import 'package:quick_write/shared/widgets/qw_text_field.dart';

/// 新建设定的类型
enum NewSettingType {
  outline('大纲', Icons.format_list_bulleted_rounded),
  mindMap('思维导图', MaterialIcons.account_tree),
  settingGraph('设定图谱', MaterialIcons.scatter_plot);

  const NewSettingType(this.label, this.icon);

  final String label;
  final IconData icon;

  /// 对应的大纲编辑器视图模式
  OutlineViewMode get viewMode =>
      this == NewSettingType.mindMap ? OutlineViewMode.mindMap : OutlineViewMode.outline;
}

/// 显示新建设定/分组对话框
///
/// [workspaceProvider] 工作台 Provider，从调用方传入以避免 Provider 找不到的问题
/// [groups] 当前书籍的设定分组列表，从调用方传入以避免 Provider 找不到的问题
/// [initialGroupUuid] 初始选中的分组 UUID，空字符串表示未分组
/// [onCreated] 设定创建成功后的回调，参数为新建的设定项模型和创建类型
Future<void> showNewSettingDialog({
  required BuildContext context,
  required WorkspaceProvider workspaceProvider,
  required List<SettingGroupModel> groups,
  String initialGroupUuid = '',
  bool isNotes = false,
  void Function(SettingItemModel, NewSettingType)? onCreated,
}) async {
  final titleNotifier = ValueNotifier<String>(isNotes ? '新建笔记' : '新建设定');
  try {
    await showDialogBase(
      context: context,
      title: isNotes ? '新建笔记' : '新建设定',
      titleNotifier: titleNotifier,
      width: 400,
      height: 500,
      adaptiveHeight: true,
      anchorTop: true,
      content: _NewSettingDialogContent(
        workspaceProvider: workspaceProvider,
        groups: groups,
        initialGroupUuid: initialGroupUuid,
        isNotes: isNotes,
        titleNotifier: titleNotifier,
        onCreated: onCreated,
      ),
    );
  } finally {
    titleNotifier.dispose();
  }
}

/// 新建设定/分组对话框内容
class _NewSettingDialogContent extends StatefulWidget {
  /// 工作台 Provider
  final WorkspaceProvider workspaceProvider;
  /// 当前书籍的设定分组列表
  final List<SettingGroupModel> groups;
  /// 初始选中的分组 UUID
  final String initialGroupUuid;
  /// 是否为全局笔记
  final bool isNotes;
  /// 动态标题
  final ValueNotifier<String> titleNotifier;
  /// 设定创建成功后的回调
  final void Function(SettingItemModel, NewSettingType)? onCreated;

  const _NewSettingDialogContent({
    required this.workspaceProvider,
    required this.groups,
    required this.titleNotifier,
    this.initialGroupUuid = '',
    this.isNotes = false,
    this.onCreated,
  });

  @override
  State<_NewSettingDialogContent> createState() => _NewSettingDialogContentState();
}

class _NewSettingDialogContentState extends State<_NewSettingDialogContent>
    with SingleTickerProviderStateMixin {
  // 当前页面索引：0=新建设定，1=新建分组
  int _pageIndex = 0;
  // 当前选择的新建类型
  NewSettingType _settingType = NewSettingType.outline;

  // 设定标题控制器
  final TextEditingController _settingTitleController = TextEditingController();
  // 设定标题焦点节点
  final FocusNode _settingTitleFocusNode = FocusNode();
  // 当前选中的分组 UUID，空字符串表示未分组
  String _selectedGroupUuid = '';

  // 分组名称控制器
  final TextEditingController _groupNameController = TextEditingController();
  // 分组名称焦点节点
  final FocusNode _groupNameFocusNode = FocusNode();
  // 新建分组的上级分组 UUID，空字符串表示顶层分组
  String _selectedParentGroupUuid = '';

  // 错误信息
  String? _errorMessage;
  // 是否正在加载
  bool _isLoading = false;

  @override
  void initState() {
    super.initState();
    _selectedGroupUuid = widget.initialGroupUuid;
    // 从分组入口打开时，新建分组默认以该分组为上级分组
    if (SettingGroupTree(widget.groups).byUuid(widget.initialGroupUuid) != null) {
      _selectedParentGroupUuid = widget.initialGroupUuid;
    }
    // autofocus 会触发全选，需要在下一帧将光标定位到末尾
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        _settingTitleController.selection = TextSelection.collapsed(
          offset: _settingTitleController.text.length,
        );
      });
    });
  }

  @override
  void dispose() {
    _settingTitleController.dispose();
    _settingTitleFocusNode.dispose();
    _groupNameController.dispose();
    _groupNameFocusNode.dispose();
    super.dispose();
  }

  /// 处理创建设定
  Future<void> _handleCreateSetting() async {
    final title = _settingTitleController.text.trim();

    // 标题必填校验
    if (title.isEmpty) {
      setState(() => _errorMessage = widget.isNotes ? '请输入笔记名称' : '请输入设定名称');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    // 在 async gap 之前获取 Provider 引用
    final workspaceProvider = widget.workspaceProvider;

    final settingItem = await workspaceProvider.addSettingItem(
      title: title,
      groupUuid: _selectedGroupUuid,
      isGraph: _settingType == NewSettingType.settingGraph,
      isNote: widget.isNotes,
    );

    if (!mounted) return;

    if (settingItem != null) {
      // 创建成功，保存分组选择记忆
      final cacheKey = widget.isNotes
          ? GlobalConstants.notesBookUuid
          : workspaceProvider.currentBook?.uuid;
      if (cacheKey != null) {
        MiscCacheService.instance.saveLastSelectedSettingGroup(cacheKey, _selectedGroupUuid);
      }
      widget.onCreated?.call(settingItem, _settingType);
      Navigator.of(context).pop();
      SnackBarService.show(context, widget.isNotes ? '笔记创建成功' : '设定创建成功');
    } else {
      // 创建失败（同名设定已存在）
      setState(() {
        _errorMessage = widget.isNotes ? '已存在同名笔记' : '已存在同名设定';
        _isLoading = false;
      });
    }
  }

  /// 处理创建分组
  Future<void> _handleCreateGroup() async {
    final groupName = _groupNameController.text.trim();

    // 分组名称必填校验
    if (groupName.isEmpty) {
      setState(() => _errorMessage = '请输入分组名称');
      return;
    }

    // 同级分组不允许重名
    final tree = SettingGroupTree(widget.groups);
    if (widget.groups.any(
      (g) => tree.parentUuidOf(g.uuid) == _selectedParentGroupUuid && g.name == groupName,
    )) {
      setState(() => _errorMessage = '同级已存在同名分组');
      return;
    }

    setState(() {
      _isLoading = true;
      _errorMessage = null;
    });

    // 在 async gap 之前获取 Provider 引用
    final workspaceProvider = widget.workspaceProvider;

    final newGroup = await workspaceProvider.addSettingGroup(
      name: groupName,
      parentUuid: _selectedParentGroupUuid,
      isNote: widget.isNotes,
    );

    if (!mounted) return;

    if (newGroup != null) {
      // 创建成功，保存分组选择记忆
      final cacheKey = widget.isNotes
          ? GlobalConstants.notesBookUuid
          : workspaceProvider.currentBook?.uuid;
      if (cacheKey != null) {
        MiscCacheService.instance.saveLastSelectedSettingGroup(cacheKey, newGroup.uuid);
      }
      Navigator.of(context).pop();
      SnackBarService.show(context, '分组创建成功');
    } else {
      setState(() {
        _errorMessage = '同级已存在同名分组';
        _isLoading = false;
      });
    }
  }

  /// 执行创建操作
  void _handleCreate() {
    if (_pageIndex == 0) {
      _handleCreateSetting();
    } else {
      _handleCreateGroup();
    }
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedSize(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeInOut,
      alignment: Alignment.topCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 16, 12, 20),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // 页面切换分段选择器
            SegmentedControl(
              labels: [widget.isNotes ? '新建笔记' : '新建设定', '新建分组'],
              selectedIndex: _pageIndex,
              onChanged: (index) {
                setState(() {
                  _pageIndex = index;
                  _errorMessage = null;
                });
                widget.titleNotifier.value = index == 0
                    ? (widget.isNotes ? '新建笔记' : '新建设定')
                    : '新建分组';
                // 切换后自动聚焦对应输入框，并将光标定位到末尾
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  if (index == 0) {
                    _settingTitleFocusNode.requestFocus();
                    WidgetsBinding.instance.addPostFrameCallback((_) {
                      if (!mounted) return;
                      _settingTitleController.selection = TextSelection.collapsed(
                        offset: _settingTitleController.text.length,
                      );
                    });
                  } else {
                    _groupNameFocusNode.requestFocus();
                  }
                });
              },
            ),
            const SizedBox(height: 20),
            // 页面内容
            _pageIndex == 0 ? _buildSettingPage() : _buildGroupPage(),
            const SizedBox(height: 20),
            // 底部按钮
            _buildButtonRow(),
          ],
        ),
      ),
    );
  }

  /// 构建设定类型按钮
  Widget _buildTypeButton(NewSettingType type) {
    final colorScheme = Theme.of(context).colorScheme;
    final isSelected = _settingType == type;
    final iconColor = isSelected ? colorScheme.primary : colorScheme.onSurface.withValues(alpha: 0.7);
    final textColor = isSelected ? colorScheme.primary : colorScheme.onSurface;
    return Material(
      color: isSelected
          ? colorScheme.primaryContainer.withValues(alpha: 0.5)
          : colorScheme.surfaceContainerHighest.withValues(alpha: 0.3),
      borderRadius: BorderRadius.circular(10),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => setState(() => _settingType = type),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected
                  ? colorScheme.primary.withValues(alpha: 0.5)
                  : colorScheme.outline.withValues(alpha: 0.2),
            ),
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(type.icon, size: 28, color: iconColor),
              const SizedBox(height: 6),
              Text(
                type.label,
                maxLines: 1,
                textAlign: TextAlign.center,
                style: context.bodySmall?.copyWith(color: textColor),
              ),
            ],
          ),
        ),
      ),
    );
  }

  /// 构建新建设定页面
  Widget _buildSettingPage() {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.isNotes ? '笔记类型' : '设定类型',
          style: context.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (final type in NewSettingType.values) ...[
              if (type != NewSettingType.values.first) const SizedBox(width: 12),
              SizedBox(
                width: 78,
                height: 74,
                child: _buildTypeButton(type),
              ),
            ],
          ],
        ),
        const SizedBox(height: 16),
        // 设定名称输入框
        ImeCursorFixerWrapper(
          controller: _settingTitleController,
          focusNode: _settingTitleFocusNode,
          child: QwTextField(
            controller: _settingTitleController,
            focusNode: _settingTitleFocusNode,
            autofocus: true,
            decoration: InputDecoration(
              labelText: widget.isNotes ? '笔记名称' : '设定名称',
              hintText: widget.isNotes ? '请输入笔记名称' : '请输入设定名称',
              errorText: _pageIndex == 0 ? _errorMessage : null,
            ),
            onChanged: (_) {
              // 输入时清除错误信息
              if (_errorMessage != null) {
                setState(() => _errorMessage = null);
              }
            },
            onSubmitted: (_) => _handleCreate(),
          ),
        ),
        const SizedBox(height: 16),
        // 分组选择下拉框
        _buildGroupDropdown(),
      ],
    );
  }

  /// 构建分组选择下拉框
  Widget _buildGroupDropdown() {
    final colorScheme = Theme.of(context).colorScheme;
    final tree = SettingGroupTree(widget.groups);

    // 构建下拉选项列表：未分组 + 已有分组（显示完整层级路径）
    final dropdownItems = <DropdownItem>[
      const DropdownItem(displayText: '未分组', value: ''),
      for (final group in tree.flattenPreorder())
        DropdownItem(displayText: tree.fullNameOf(group.uuid), value: group.uuid),
    ];

    // 确定下拉框当前值
    String dropdownValue;
    if (_selectedGroupUuid.isEmpty || widget.groups.any((g) => g.uuid == _selectedGroupUuid)) {
      dropdownValue = _selectedGroupUuid;
    } else {
      // 之前选中的分组已不存在，重置为未分组
      _selectedGroupUuid = '';
      dropdownValue = '';
    }

    return Row(
      children: [
        Text(
          '选择分组',
          style: context.bodyMedium?.copyWith(
            color: colorScheme.onSurface.withValues(alpha: 0.7),
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: CustomDropdown(
            width: double.infinity,
            value: dropdownValue,
            items: dropdownItems,
            onChanged: (value) {
              setState(() {
                _selectedGroupUuid = value;
              });
            },
          ),
        ),
      ],
    );
  }

  /// 构建新建分组页面
  Widget _buildGroupPage() {
    final colorScheme = Theme.of(context).colorScheme;
    final tree = SettingGroupTree(widget.groups);
    final parentItems = <DropdownItem>[
      const DropdownItem(displayText: '无', value: ''),
      for (final group in tree.flattenPreorder())
        DropdownItem(displayText: tree.fullNameOf(group.uuid), value: group.uuid),
    ];
    final parentValue = parentItems.any((item) => item.value == _selectedParentGroupUuid)
        ? _selectedParentGroupUuid
        : '';
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ImeCursorFixerWrapper(
          controller: _groupNameController,
          focusNode: _groupNameFocusNode,
          child: QwTextField(
            controller: _groupNameController,
            focusNode: _groupNameFocusNode,
            autofocus: false,
            decoration: InputDecoration(
              labelText: '分组名称',
              hintText: '请输入分组名称',
              errorText: _pageIndex == 1 ? _errorMessage : null,
            ),
            onChanged: (_) {
              // 输入时清除错误信息
              if (_errorMessage != null) {
                setState(() => _errorMessage = null);
              }
            },
            onSubmitted: (_) => _handleCreate(),
          ),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            Text(
              '上级分组',
              style: context.bodyMedium?.copyWith(
                color: colorScheme.onSurface.withValues(alpha: 0.7),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: CustomDropdown(
                width: double.infinity,
                value: parentValue,
                items: parentItems,
                onChanged: (value) {
                  setState(() {
                    _selectedParentGroupUuid = value;
                  });
                },
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// 构建底部按钮行
  Widget _buildButtonRow() {
    return Row(
      mainAxisAlignment: MainAxisAlignment.end,
      children: [
        SizedBox(
          width: 80,
          height: 36,
          child: TextButton(
            onPressed: _isLoading ? null : () => Navigator.of(context).pop(),
            child: const Text('取消'),
          ),
        ),
        const SizedBox(width: 12),
        SizedBox(
          width: 80,
          height: 36,
          child: FilledButton(
            onPressed: _isLoading ? null : _handleCreate,
            child: _isLoading
                ? const SizedBox(
                    width: 16,
                    height: 16,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('创建', textAlign: TextAlign.center),
          ),
        ),
      ],
    );
  }
}
