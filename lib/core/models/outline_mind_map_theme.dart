/// 单个设定文件的导图主题配置
///
/// 随大纲伴生文件保存在顶层 `mindMap` 字段中，不进入大纲正文。
library;

import 'package:quick_write/core/models/app_settings.dart';

/// 导图结构：思维导图使用曲线主干，逻辑图各层级统一使用折线，时间轴沿横线展开
enum MindMapStructure { mindMap, logic, timeline }

/// 一级主题的平衡方式
enum MindMapBalance { unbalanced, clockwise, topDown }

/// 导图主题配置，与文件一一对应
class OutlineMindMapTheme {
  final MindMapStructure structure;
  final MindMapBalance balance;
  final String colorScheme;
  final String? rootColorHex;

  const OutlineMindMapTheme({
    this.structure = MindMapStructure.mindMap,
    this.balance = MindMapBalance.clockwise,
    this.colorScheme = AppSettings.mindMapColorSchemeDefault,
    this.rootColorHex,
  });

  /// 默认配置：不写入伴生文件
  static const OutlineMindMapTheme defaults = OutlineMindMapTheme();

  /// 全部为默认值时无需落盘
  bool get isDefault =>
      structure == MindMapStructure.mindMap &&
      balance == MindMapBalance.clockwise &&
      colorScheme == AppSettings.mindMapColorSchemeDefault &&
      rootColorHex == null;

  OutlineMindMapTheme copyWith({
    MindMapStructure? structure,
    MindMapBalance? balance,
    String? colorScheme,
    Object? rootColorHex = _unset,
  }) {
    return OutlineMindMapTheme(
      structure: structure ?? this.structure,
      balance: balance ?? this.balance,
      colorScheme: colorScheme ?? this.colorScheme,
      rootColorHex:
          rootColorHex == _unset ? this.rootColorHex : rootColorHex as String?,
    );
  }

  static const Object _unset = Object();

  factory OutlineMindMapTheme.fromJson(Map<String, dynamic> json) {
    return OutlineMindMapTheme(
      structure: MindMapStructure.values.firstWhere(
        (value) => value.name == json['structure'],
        orElse: () => MindMapStructure.mindMap,
      ),
      balance: MindMapBalance.values.firstWhere(
        (value) => value.name == json['balance'],
        orElse: () => MindMapBalance.clockwise,
      ),
      colorScheme: json['scheme'] is String
          ? json['scheme'] as String
          : AppSettings.mindMapColorSchemeDefault,
      rootColorHex: json['rootColor'] is String ? json['rootColor'] as String : null,
    );
  }

  Map<String, dynamic> toJson() => {
    'structure': structure.name,
    'balance': balance.name,
    'scheme': colorScheme,
    if (rootColorHex != null) 'rootColor': rootColorHex,
  };

  @override
  bool operator ==(Object other) =>
      other is OutlineMindMapTheme &&
      other.structure == structure &&
      other.balance == balance &&
      other.colorScheme == colorScheme &&
      other.rootColorHex == rootColorHex;

  @override
  int get hashCode => Object.hash(structure, balance, colorScheme, rootColorHex);
}
