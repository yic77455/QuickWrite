import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// 图谱画布的中文文案
class ChineseNodeEditorLocalizations extends DefaultNodeEditorLocalizations {
  const ChineseNodeEditorLocalizations();

  @override
  String get cut => '剪切';
  @override
  String get copy => '复制';
  @override
  String get paste => '粘贴';
  @override
  String get delete => '删除';
  @override
  String get deleteWithContents => '删除并清空内容';
  @override
  String get description => '说明';
  @override
  String get group => '编组';
  @override
  String get addToGroup => '加入编组';
  @override
  String get disband => '解散编组';
  @override
  String get rename => '重命名';
  @override
  String get colour => '颜色';
  @override
  String get neutralColour => '默认';
  @override
  String cutLinks(int count) => count == 1 ? '断开连线' : '断开 $count 条连线';
  @override
  String get goToSource => '定位起点';
  @override
  String get goToDestination => '定位终点';
  @override
  String get removeWaypoint => '删除折点';
  @override
  String get addWaypointHere => '在此添加折点';
  @override
  String get clearWaypoints => '清除折点';
  @override
  String get centerView => '居中显示';
  @override
  String get resetZoom => '重置缩放';
  @override
  String get create => '新建节点';
  @override
  String get addComment => '添加注释';
  @override
  String get project => '图谱';
  @override
  String get undo => '撤销';
  @override
  String get redo => '重做';
  @override
  String get open => '打开';
  @override
  String get save => '保存';
  @override
  String get newProject => '新建图谱';
  @override
  String get aboutThisNode => '节点说明';
  @override
  String get close => '关闭';
  @override
  String get cancel => '取消';
  @override
  String get groupNameTitle => '编组名称';
  @override
  String groupNameHint(String defaultName) => '留空则使用「$defaultName」';
  @override
  String get renameConfirm => '重命名';
  @override
  String get linkLabelTitle => '连线标题';
  @override
  String get linkLabelHint => '留空则移除标题';
  @override
  String get saveConfirm => '保存';
  @override
  String get discardChangesTitle => '放弃未保存的修改？';
  @override
  String get discardChangesMessage => '当前图谱有尚未保存的修改。';
  @override
  String get discardConfirm => '放弃';
  @override
  String get minimapTitle => '图谱导航';
  @override
  String get minimapMinimise => '收起';
  @override
  String get minimapRestore => '展开';
  @override
  String get minimapZoomCap => '缩放上限';
  @override
  String get minimapSize => '尺寸';
  @override
  String get minimapShow => '显示';
  @override
  String get minimapWhenIdle => '闲置时';
  @override
  String get minimapConnections => '连线';
  @override
  String get minimapGroupFrames => '编组框';
  @override
  String get minimapComments => '注释';
  @override
  String minimapSizePresetLabel(Size size) =>
      '${size.width.round()} × ${size.height.round()}';
  @override
  String minimapZoomCapLabel(double scale) => '${(scale * 100).round()}%';
  @override
  String minimapIdleOpacityLabel(double opacity) =>
      '${(opacity * 100).round()}%';
  @override
  String get commentHint => '输入注释…';
}

/// 图谱画布本地化代理
class ChineseNodeEditorLocalizationsDelegate
    extends LocalizationsDelegate<NodeEditorLocalizations> {
  const ChineseNodeEditorLocalizationsDelegate();

  @override
  bool isSupported(Locale locale) => true;

  @override
  Future<NodeEditorLocalizations> load(Locale locale) =>
      SynchronousFuture<NodeEditorLocalizations>(
        const ChineseNodeEditorLocalizations(),
      );

  @override
  bool shouldReload(ChineseNodeEditorLocalizationsDelegate old) => false;
}
