import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// 文档标题节点的固定 ID，布局与拖拽共用
const String kMindMapTitleNodeId = '__title__';

/// 导图节点命令，编辑、右键菜单与移动快捷栏共用同一入口
enum MindMapNodeAction {
  edit,
  createSibling,
  createChild,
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

/// 导图视图控制器
///
/// 供编辑器在右键菜单关闭等场景主动把键盘焦点交还画布，
/// 视图挂载后通过 [bind] 注册焦点请求与布局操作入口。
class OutlineMindMapController {
  VoidCallback? _requestFocus;
  VoidCallback? _rebalanceLayout;
  void Function(String nodeId)? _revealNode;

  /// 请求画布获取键盘焦点
  void requestFocus() => _requestFocus?.call();

  /// 按两侧高度重新分配一级主题
  void rebalanceLayout() => _rebalanceLayout?.call();

  /// 把画布居中到指定节点（查找替换与全文搜索定位）
  void revealNode(String nodeId) => _revealNode?.call(nodeId);

  /// 视图挂载时注册焦点请求与布局操作入口
  void bind({
    required VoidCallback requestFocus,
    required VoidCallback rebalanceLayout,
    void Function(String nodeId)? revealNode,
  }) {
    _requestFocus = requestFocus;
    _rebalanceLayout = rebalanceLayout;
    _revealNode = revealNode;
  }

  /// 视图卸载时解除绑定
  void unbind() {
    _requestFocus = null;
    _rebalanceLayout = null;
    _revealNode = null;
  }
}

/// 导图节点附加内容与编辑器的交互接口
///
/// 图片、备注与表格直接复用大纲的节点附加区组件，
/// 由编辑器提供数据、焦点状态与撤销所需的写回入口。
class OutlineMindMapAttachmentDelegate {
  /// 节点图片的绝对路径（空字符串表示没有图片）
  final String Function(String nodeId) imagePathFor;

  /// 节点图片缩略图的显示宽度（0 表示默认尺寸）
  final double Function(String nodeId) imageWidthFor;

  /// 开始拖动调整图片尺寸
  final void Function(String nodeId) onImageResizeStart;

  /// 拖动过程中图片宽度变化
  final void Function(String nodeId, double width) onImageWidthChanged;

  /// 结束拖动调整图片尺寸
  final void Function(String nodeId) onImageResizeEnd;

  /// 节点是否正在编辑备注
  final bool Function(String nodeId) isNoteEditing;

  final void Function(String nodeId, TextEditingValue note) onNoteChanged;
  final void Function(String nodeId) onStartNoteEdit;
  final void Function(String nodeId) onStopNoteEdit;
  final void Function(String nodeId) onDeleteImage;
  final void Function(String nodeId) onTableChanged;
  final VoidCallback? onTableWillChange;
  final void Function(String nodeId) onDeleteTable;

  const OutlineMindMapAttachmentDelegate({
    required this.imagePathFor,
    required this.imageWidthFor,
    required this.onImageResizeStart,
    required this.onImageWidthChanged,
    required this.onImageResizeEnd,
    required this.isNoteEditing,
    required this.onNoteChanged,
    required this.onStartNoteEdit,
    required this.onStopNoteEdit,
    required this.onDeleteImage,
    required this.onTableChanged,
    required this.onTableWillChange,
    required this.onDeleteTable,
  });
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

  /// 失焦时是否保留文字选区：右键菜单显示期间需要保留，供文字操作使用
  final bool Function(String nodeId)? shouldPersistSelectionOnFocusLoss;

  /// 点击关键词标签（打开关键词卡片）
  final ValueChanged<String>? onKeywordTap;

  /// 点击中心主题（打开文件级主题设置），回调参数为卡片在屏幕上的矩形
  final ValueChanged<Rect>? onTitleTap;

  /// 节点附加内容的读写入口
  final OutlineMindMapAttachmentDelegate? attachments;

  /// 是否有节点正在编辑备注：备注输入框聚焦时导图不处理任何快捷键
  final bool noteEditingActive;

  /// 当前挂载行内输入框的节点 ID，由编辑器在请求节点焦点时设置
  final String? editingNodeId;

  /// 退出行内编辑
  final VoidCallback onExitEdit;

  /// 粘贴已复制的导图主题
  final VoidCallback? onPaste;

  /// 移动端底部胶囊与二级面板展开状态，供画布浮层避让
  final ValueListenable<bool>? bottomCapsuleVisible;
  final ValueListenable<bool>? secondaryPanelVisible;

  /// 直接读取底部胶囊是否应当显示，避免浮层依赖工具栏通知的时序
  final bool Function()? isBottomCapsuleActive;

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
    this.onPaste,
    this.bottomCapsuleVisible,
    this.secondaryPanelVisible,
    this.isBottomCapsuleActive,
    this.onSecondaryTap,
    this.onLinkTap,
    this.shouldPersistSelectionOnFocusLoss,
    this.onKeywordTap,
    this.onTitleTap,
    this.attachments,
    this.noteEditingActive = false,
  });
}
