import 'package:flutter/material.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/pages/workspace/editor/widgets/file_position_picker.dart';
import 'setting_graph_node.dart';

/// 引入到图谱的内容
class SettingGraphImportResult {
  const SettingGraphImportResult({
    required this.type,
    required this.title,
    required this.content,
    this.sourceId = '',
    this.sourceLabel = '',
    this.sourceNodeId = '',
    this.sourceNodePath = '',
    this.sourceParagraphIndex = -1,
    this.sourceParagraphCount = 0,
  });

  final SettingGraphNodeType type;
  final String title;
  final String content;
  final String sourceId;
  final String sourceLabel;

  /// 来源大纲节点的定位信息
  final String sourceNodeId;
  final String sourceNodePath;

  /// 来源正文段落的定位信息
  final int sourceParagraphIndex;
  final int sourceParagraphCount;
}

/// 显示引入内容的弹窗
Future<SettingGraphImportResult?> showSettingGraphImportDialog({
  required BuildContext context,
  required WorkspaceProvider provider,
  bool isNote = false,
}) async {
  final itemLabel = isNote ? '笔记' : '设定';
  // 图谱文件自身不能再作为内容来源；笔记只能引入笔记内的内容
  final outlineItems = [
    for (final item in (isNote ? provider.noteItems : provider.settingItems))
      if (!item.isGraph) item,
  ];

  final FilePositionPick? pick = await FilePositionPickerDialog.show(
    context: context,
    title: '引入内容',
    subtitle: isNote ? '选择要引入的笔记' : '选择要引入的设定或正文',
    titleIcon: Icons.library_add_outlined,
    chapters: isNote ? const [] : provider.chapters,
    settingItems: outlineItems,
    readChapterContent: provider.readChapterContent,
    readSettingItemContent: provider.readSettingItemContent,
    volumeNameOf: provider.getVolumeName,
    groupNameOf: isNote
        ? (uuid) => provider.getSettingGroupFullName(uuid, isNote: true)
        : provider.getSettingGroupFullName,
    includeWholeFile: true,
    hideEmptyNodes: true,
    outlineLabel: itemLabel,
  );
  if (pick == null) return null;

  if (pick.type == FilePickType.chapter) {
    return SettingGraphImportResult(
      type: SettingGraphNodeType.chapter,
      title: pick.wholeFile ? pick.fileTitle : _shortTitle(pick.text),
      content: pick.content,
      sourceId: pick.fileUuid,
      sourceLabel: pick.wholeFile
          ? '正文 · ${pick.fileTitle}'
          : '正文 · ${pick.fileTitle} 第${pick.paragraphIndex + 1}段',
      sourceParagraphIndex: pick.wholeFile ? -1 : pick.paragraphIndex,
      sourceParagraphCount: pick.paragraphCount,
    );
  }

  if (pick.wholeFile) {
    return SettingGraphImportResult(
      type: SettingGraphNodeType.setting,
      title: pick.fileTitle,
      content: pick.content,
      sourceId: pick.fileUuid,
      sourceLabel: _outlineSourceLabel(provider, pick.fileUuid, isNote),
    );
  }

  return SettingGraphImportResult(
    type: SettingGraphNodeType.outline,
    title: pick.text,
    content: pick.content,
    sourceId: pick.fileUuid,
    sourceLabel: '$itemLabel · ${pick.fileTitle}',
    sourceNodeId: pick.nodeId,
    sourceNodePath: pick.nodePath,
  );
}

/// 设定/笔记所在分组的来源说明
String _outlineSourceLabel(WorkspaceProvider provider, String uuid, bool isNote) {
  final String itemLabel = isNote ? '笔记' : '设定';
  for (final item in (isNote ? provider.noteItems : provider.settingItems)) {
    if (item.uuid != uuid) continue;
    final String groupName = provider.getSettingGroupFullName(item.groupUuid, isNote: isNote);
    return groupName.isEmpty ? itemLabel : '$itemLabel · $groupName';
  }
  return itemLabel;
}

String _shortTitle(String text, {int maxLength = 18}) {
  final String trimmed = text.trim();
  return trimmed.length <= maxLength
      ? trimmed
      : '${trimmed.substring(0, maxLength)}…';
}
