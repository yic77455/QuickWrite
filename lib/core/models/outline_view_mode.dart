/// 大纲编辑器的展示模式
enum OutlineViewMode {
  /// 树形节点列表
  outline('outline'),

  /// 思维导图
  mindMap('mindmap');

  const OutlineViewMode(this.value);

  /// 持久化到视图状态文件与设置中的字符串值
  final String value;

  /// 解析字符串值，无法识别时回退为节点树模式
  static OutlineViewMode fromValue(String? value) =>
      value == mindMap.value ? mindMap : outline;
}
