import 'package:flutter/material.dart';
import 'package:quick_write/core/utils/typography_extension.dart';
import 'package:quick_write/pages/workspace/editor/utils/shortcut_catalog.dart';
import 'package:quick_write/pages/workspace/editor/widgets/shortcut_entry_tile.dart';
import 'package:quick_write/pages/workspace/right_sidebar/widgets/right_sidebar_widgets.dart';
import 'package:quick_write/shared/widgets/qw_dialogs.dart';
import 'package:quick_write/shared/widgets/segmented_control.dart';

/// 显示快捷键列表对话框
Future<void> showShortcutDialog({required BuildContext context}) {
  return showDialogBase(
    context: context,
    title: '快捷键',
    width: 480,
    height: 820,
    content: const _ShortcutDialogContent(),
  );
}

/// 快捷键列表对话框内容：分段切换各级编辑器的分组快捷键
class _ShortcutDialogContent extends StatefulWidget {
  const _ShortcutDialogContent();

  @override
  State<_ShortcutDialogContent> createState() => _ShortcutDialogContentState();
}

class _ShortcutDialogContentState extends State<_ShortcutDialogContent> {
  /// 分段选项与快捷键分组一一对应
  static const List<String> _editorLabels = [
    '正文编辑器',
    '大纲编辑器',
    '思维导图',
    '设定图谱',
  ];
  static const List<List<ShortcutGroup>> _editorGroups = [
    bodyEditorShortcutGroups,
    outlineEditorShortcutGroups,
    mindMapEditorShortcutGroups,
    settingGraphShortcutGroups,
  ];

  /// 当前选中的编辑器索引
  int _selectedIndex = 0;

  /// 快捷键分组列表的滚动控制器，供细滚动条共用
  final ScrollController _scrollController = ScrollController();

  @override
  void dispose() {
    _scrollController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: SegmentedControl(
              labels: _editorLabels,
              selectedIndex: _selectedIndex,
              onChanged: (index) => setState(() => _selectedIndex = index),
            ),
          ),
          const SizedBox(height: 16),
          Expanded(
            child: Scrollbar(
              controller: _scrollController,
              thickness: 6,
              radius: Radius.circular(3),
              child: _buildGroupList(context, _editorGroups[_selectedIndex]),
            ),
          ),
        ],
      ),
    );
  }

  /// 构建分组列表：按功能分组，每组标题 + 卡片化的条目
  Widget _buildGroupList(BuildContext context, List<ShortcutGroup> groups) {
    return SingleChildScrollView(
      controller: _scrollController,
      // 左右对称留白：卡片与分段选择器同宽，细滚动条落在右侧留白区
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final group in groups)
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.only(left: 4, bottom: 6),
                    child: Text(
                      group.title,
                      style: context.labelMedium?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  _buildEntryCard(context, group.entries),
                ],
              ),
            ),
        ],
      ),
    );
  }

  /// 构建单个分组的条目卡片
  Widget _buildEntryCard(BuildContext context, List<ShortcutEntry> entries) {
    return _buildCard(context, [
      for (int i = 0; i < entries.length; i++) ...[
        ShortcutEntryTile(entry: entries[i]),
        if (i < entries.length - 1) const SettingDivider(),
      ],
    ]);
  }

  /// 构建条目卡片容器（圆角背景 + 边框）
  Widget _buildCard(BuildContext context, List<Widget> children) {
    final colorScheme = Theme.of(context).colorScheme;

    return Container(
      decoration: BoxDecoration(
        color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.35),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: colorScheme.outlineVariant.withValues(alpha: 0.3)),
      ),
      child: Column(children: children),
    );
  }
}
