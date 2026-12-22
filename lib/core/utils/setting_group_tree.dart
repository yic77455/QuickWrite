import 'package:quick_write/core/models/setting_group.dart';

/// 设定分组树
///
/// 将扁平分组列表按 parentUuid 组装为树，提供层级、路径与后代查询；
/// 父分组缺失或形成环路的节点按顶层分组处理。
class SettingGroupTree {
  SettingGroupTree(List<SettingGroupModel> groups) {
    for (final group in groups) {
      if (group.uuid.isEmpty) continue;
      _byUuid.putIfAbsent(group.uuid, () => group);
    }
    for (final group in _byUuid.values) {
      final parent = _resolveParent(group);
      _parentByUuid[group.uuid] = parent;
      _childrenByParent.putIfAbsent(parent, () => []).add(group);
    }
    for (final children in _childrenByParent.values) {
      children.sort(_compareOrder);
    }
  }

  final Map<String, SettingGroupModel> _byUuid = {};
  final Map<String, String> _parentByUuid = {};
  final Map<String, List<SettingGroupModel>> _childrenByParent = {};

  static int _compareOrder(SettingGroupModel a, SettingGroupModel b) {
    final result = a.orderIndex.compareTo(b.orderIndex);
    return result != 0 ? result : a.uuid.compareTo(b.uuid);
  }

  /// 解析有效父分组，父分组不存在或父链成环时归为顶层
  String _resolveParent(SettingGroupModel group) {
    final String parentUuid = group.parentUuid;
    if (parentUuid.isEmpty || !_byUuid.containsKey(parentUuid)) return '';
    final visited = <String>{group.uuid};
    String cursor = parentUuid;
    while (cursor.isNotEmpty) {
      if (!visited.add(cursor)) return '';
      final SettingGroupModel? node = _byUuid[cursor];
      if (node == null) break;
      final String next = node.parentUuid;
      cursor = _byUuid.containsKey(next) ? next : '';
    }
    return parentUuid;
  }

  /// 全部分组（按 uuid 去重）
  List<SettingGroupModel> get groups => _byUuid.values.toList(growable: false);

  SettingGroupModel? byUuid(String uuid) => _byUuid[uuid];

  /// 有效父分组 UUID，顶层或未知分组返回空字符串
  String parentUuidOf(String uuid) => _parentByUuid[uuid] ?? '';

  List<SettingGroupModel> rootGroups() => _childrenByParent[''] ?? const [];

  List<SettingGroupModel> childrenOf(String parentUuid) => _childrenByParent[parentUuid] ?? const [];

  /// 分组深度，顶层为 0
  int depthOf(String uuid) {
    var depth = 0;
    final visited = <String>{uuid};
    var cursor = _parentByUuid[uuid] ?? '';
    while (cursor.isNotEmpty && visited.add(cursor)) {
      depth++;
      cursor = _parentByUuid[cursor] ?? '';
    }
    return depth;
  }

  /// 从顶层到当前分组的分组 UUID 路径（含自身），未知分组返回空列表
  List<String> pathUuidsOf(String uuid) {
    if (!_byUuid.containsKey(uuid)) return const [];
    final path = <String>[uuid];
    final visited = <String>{uuid};
    var cursor = _parentByUuid[uuid] ?? '';
    while (cursor.isNotEmpty && visited.add(cursor)) {
      path.add(cursor);
      cursor = _parentByUuid[cursor] ?? '';
    }
    return path.reversed.toList();
  }

  /// 从顶层到当前分组的名称路径（含自身）
  List<String> pathNamesOf(String uuid) =>
      [for (final id in pathUuidsOf(uuid)) _byUuid[id]!.name];

  /// 完整路径显示名，如「角色 / 主角」
  String fullNameOf(String uuid, {String separator = ' / '}) =>
      pathNamesOf(uuid).join(separator);

  /// 后代分组 UUID（不含自身），按树的先序排列
  List<String> descendantUuidsOf(String uuid) {
    final result = <String>[];
    void visit(String parentUuid) {
      for (final child in childrenOf(parentUuid)) {
        result.add(child.uuid);
        visit(child.uuid);
      }
    }
    visit(uuid);
    return result;
  }

  /// 自身及全部后代分组 UUID，按树的先序排列
  List<String> subtreeUuidsOf(String uuid) {
    if (!_byUuid.containsKey(uuid)) return const [];
    return [uuid, ...descendantUuidsOf(uuid)];
  }

  /// [uuid] 是否为 [ancestorUuid] 的后代
  bool isDescendantOf(String uuid, String ancestorUuid) {
    if (ancestorUuid.isEmpty) return false;
    final visited = <String>{uuid};
    var cursor = _parentByUuid[uuid] ?? '';
    while (cursor.isNotEmpty && visited.add(cursor)) {
      if (cursor == ancestorUuid) return true;
      cursor = _parentByUuid[cursor] ?? '';
    }
    return false;
  }

  /// 全部分组按树的先序排列
  List<SettingGroupModel> flattenPreorder() {
    final result = <SettingGroupModel>[];
    void visit(String parentUuid) {
      for (final child in childrenOf(parentUuid)) {
        result.add(child);
        visit(child.uuid);
      }
    }
    visit('');
    return result;
  }

  /// 指定分组及其后代按先序排列，未知分组返回空列表
  List<SettingGroupModel> subtreePreorderOf(String uuid) {
    final group = _byUuid[uuid];
    if (group == null) return const [];
    final result = <SettingGroupModel>[group];
    void visit(String parentUuid) {
      for (final child in childrenOf(parentUuid)) {
        result.add(child);
        visit(child.uuid);
      }
    }
    visit(uuid);
    return result;
  }

  /// 分组能否移动到 [newParentUuid] 下（不能移入自身或后代）
  bool canMoveTo(String uuid, String newParentUuid) {
    if (!_byUuid.containsKey(uuid)) return false;
    if (newParentUuid.isEmpty) return true;
    if (!_byUuid.containsKey(newParentUuid)) return false;
    return newParentUuid != uuid && !isDescendantOf(newParentUuid, uuid);
  }
}
