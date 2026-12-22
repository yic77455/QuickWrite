import 'package:flutter/material.dart';
import 'package:quick_write/core/models/chapter.dart';
import 'package:quick_write/core/models/outline_link.dart';
import 'package:quick_write/core/models/setting_item.dart';
import 'package:quick_write/pages/workspace/editor/widgets/file_position_picker.dart';

/// 大纲关联目标选择弹窗
///
/// 复用文件与位置选择器：先选择被关联的文件（正文、大纲或图谱），
/// 再选择正文中的段落、大纲中的节点或图谱中的节点，选择完成后返回关联目标，
/// 由调用方写入节点文本。
class OutlineLinkDialog {
  OutlineLinkDialog._();

  /// 弹出关联目标选择弹窗，取消时返回 null
  static Future<OutlineLinkTarget?> show({
    required BuildContext context,
    required List<ChapterModel> chapters,
    required List<SettingItemModel> settingItems,
    required String currentSettingItemUuid,
    required ChapterContentReader readChapterContent,
    required OutlineContentReader readSettingItemContent,
    required GraphNodeReader readSettingGraphNodes,
    required String Function(String volumeUuid) volumeNameOf,
    required String Function(String groupUuid) groupNameOf,
    String outlineLabel = '设定',
  }) async {
    final FilePositionPick? pick = await FilePositionPickerDialog.show(
      context: context,
      title: '添加关联',
      subtitle: '选择要关联的文件与位置',
      titleIcon: Icons.link,
      chapters: chapters,
      // 当前文件自身不出现在可选列表中，避免关联到自身
      settingItems: [
        for (final item in settingItems)
          if (item.uuid != currentSettingItemUuid) item,
      ],
      readChapterContent: readChapterContent,
      readSettingItemContent: readSettingItemContent,
      readSettingGraphNodes: readSettingGraphNodes,
      volumeNameOf: volumeNameOf,
      groupNameOf: groupNameOf,
      includeWholeFile: false,
      outlineLabel: outlineLabel,
    );
    if (pick == null) return null;

    return OutlineLinkTarget(
      type: switch (pick.type) {
        FilePickType.chapter => OutlineLinkTargetType.chapter,
        FilePickType.outline => OutlineLinkTargetType.setting,
        FilePickType.graph => OutlineLinkTargetType.graphNode,
      },
      targetUuid: pick.fileUuid,
      targetTitle: pick.fileTitle,
      nodeId: pick.nodeId,
      nodePath: pick.nodePath,
      paragraphIndex: pick.paragraphIndex,
      paragraphCount: pick.paragraphCount,
      anchorText: pick.text,
    );
  }
}
