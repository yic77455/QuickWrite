import 'package:flutter/material.dart';

/// 文档标题节点的固定 ID，布局与拖拽共用
const String kMindMapTitleNodeId = '__title__';

/// 导图节点命令，编辑、右键菜单与移动快捷栏共用同一入口
enum MindMapNodeAction {
  edit,
  createSibling,
  createChild,
  indent,
  outdent,
  delete,
  toggleExpand,
  focusTopic,
}

/// 导图拖放落点：落到节点上换父，落到间隙则调整同级顺序
enum MindMapDropPlacement { inside, before, after }

class MindMapDropTarget {
  final String targetNodeId;
  final MindMapDropPlacement placement;
  final int depth;
  final int insertIndex;

  const MindMapDropTarget({
    required this.targetNodeId,
    required this.placement,
    required this.depth,
    this.insertIndex = 0,
  });

  @override
  bool operator ==(Object other) =>
      other is MindMapDropTarget &&
      other.targetNodeId == targetNodeId &&
      other.placement == placement &&
      other.depth == depth &&
      other.insertIndex == insertIndex;

  @override
  int get hashCode => Object.hash(targetNodeId, placement, depth, insertIndex);
}

/// 导图与大纲编辑器之间的窄接口
///
/// 结构操作统一走 [perform]，新增菜单项或快捷操作时无需改动导图视图。
class OutlineMindMapDelegate {
  final bool readOnly;
  final TextEditingController? Function(String nodeId) controllerFor;
  final FocusNode? Function(String nodeId) focusNodeFor;
  final void Function(String nodeId, String text) onTextChanged;
  final ValueChanged<Set<String>> onSelectionChanged;
  final void Function(MindMapNodeAction action, String nodeId) perform;
  final bool Function(String nodeId, MindMapDropTarget target) canDrop;
  final void Function(String nodeId, MindMapDropTarget target) moveNode;
  final void Function(String nodeId, Offset globalPosition)? onSecondaryTap;
  final ValueChanged<String>? onLinkTap;

  /// 当前挂载行内输入框的节点 ID，由编辑器在请求节点焦点时设置
  final String? editingNodeId;

  /// 退出行内编辑
  final VoidCallback onExitEdit;

  const OutlineMindMapDelegate({
    required this.readOnly,
    required this.controllerFor,
    required this.focusNodeFor,
    required this.onTextChanged,
    required this.onSelectionChanged,
    required this.perform,
    required this.canDrop,
    required this.moveNode,
    required this.editingNodeId,
    required this.onExitEdit,
    this.onSecondaryTap,
    this.onLinkTap,
  });
}
