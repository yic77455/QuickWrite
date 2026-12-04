import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:quick_write/core/constants/material_icons.dart';

/// 设定图谱节点类型
enum SettingGraphNodeType {
  setting('setting', '设定', Icons.menu_book_outlined),
  outline('outline', '大纲节点', MaterialIcons.account_tree),
  chapter('chapter', '正文', Icons.article_outlined),
  text('text', '文本', Icons.notes_rounded),
  image('image', '图片', Icons.image_outlined);

  const SettingGraphNodeType(this.value, this.label, this.icon);

  /// 写入图谱文件的稳定类型标识
  final String value;

  /// 界面显示的类别名称
  final String label;

  final IconData icon;

  /// 由图谱节点解析回类型，未知类型按文本处理
  static SettingGraphNodeType fromValue(String? value) {
    for (final type in values) {
      if (type.value == value) return type;
    }
    return text;
  }
}

/// 节点统一使用的输入端口 ID
const String settingGraphInputPort = 'in';

/// 节点统一使用的输出端口 ID
const String settingGraphOutputPort = 'out';

/// 节点统一端口：左右各一个，任意节点之间都可建立关联
const List<NodePort> settingGraphPorts = [
  NodePort.input(id: settingGraphInputPort),
  NodePort.output(id: settingGraphOutputPort),
];

/// 节点定义：开启右下角拖拽缩放
final NodeDefinitionRegistry settingGraphDefinitions = NodeDefinitionRegistry([
  for (final type in SettingGraphNodeType.values)
    NodeDefinition(
      type: type.value,
      defaultWidth: 268,
      resizable: true,
      minWidth: 220,
      maxWidth: 520,
      maxHeight: 900,
    ),
]);

/// 创建图谱节点
///
/// [content] 存完整文本，卡片只展示预览；[imageFileName] 为图谱同目录 image 文件夹下的文件名。
GraphNode createSettingGraphNode({
  required String id,
  required SettingGraphNodeType type,
  required Offset position,
  required String title,
  String content = '',
  String sourceId = '',
  String sourceLabel = '',
  String imageFileName = '',
}) {
  return GraphNode(
    id: id,
    type: type.value,
    position: position,
    width: 268,
    height: type == SettingGraphNodeType.image ? 220 : 180,
    ports: settingGraphPorts,
    data: <String, Object?>{
      'title': title,
      'content': content,
      'sourceId': sourceId,
      'sourceLabel': sourceLabel,
      'imageFileName': imageFileName,
    },
  );
}

/// 节点标题
String settingGraphNodeTitle(GraphNode node) => node.fieldOr('title', '未命名');

/// 节点正文
String settingGraphNodeContent(GraphNode node) => node.fieldOr('content', '');

/// 图片来源文件名
String settingGraphNodeImageFileName(GraphNode node) =>
    node.fieldOr('imageFileName', '');

/// 来源说明（如「设定 · 主角」）
String settingGraphNodeSourceLabel(GraphNode node) =>
    node.fieldOr('sourceLabel', '');
