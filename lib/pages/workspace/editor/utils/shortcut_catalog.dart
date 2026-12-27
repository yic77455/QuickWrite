import 'package:quick_write/core/utils/platform_capabilities.dart';

/// 查找替换快捷键文案
///
/// macOS 使用 Command+Option+F，其他平台沿用 Ctrl+H
String get findReplaceShortcutKeys =>
    PlatformCapabilities.isMacOS ? '⌘⌥F' : 'Ctrl+H';

/// 将快捷键文案中的修饰键转换为当前平台的书写方式
///
/// macOS 使用 ⌘ / ⌥ / ⇧ 符号，其他平台沿用 Ctrl / Alt / Shift 文字。
/// 这里只处理书写差异；按键组合本身不同的快捷键应使用专用文案
String formatShortcutKeys(String keys) {
  if (!PlatformCapabilities.isMacOS) return keys;
  return keys
      .replaceAll('Ctrl', '⌘')
      .replaceAll('Alt', '⌥')
      .replaceAll('Shift', '⇧');
}

/// 全文搜索快捷键文案
///
/// Windows/Linux 使用 Ctrl+Shift+F，macOS 使用 Command+Shift+F
String get globalSearchShortcutKeys =>
    PlatformCapabilities.isMacOS ? '⌘⇧F' : 'Ctrl+Shift+F';

/// 编辑区全屏快捷键文案
///
/// macOS 键盘上的 F11 通常被系统占用，改用 Control+Command+F
String get editorFullscreenShortcutKeys =>
    PlatformCapabilities.isMacOS ? '⌃⌘F' : 'F11';

/// 快捷键说明条目
///
/// 一条快捷键由功能描述与按键说明两部分组成，列表中以左右两列展示。
class ShortcutEntry {
  /// 功能描述（左列）
  final String description;

  /// 按键说明（右列，等宽字体展示）
  final String keys;

  /// macOS 上的按键说明
  ///
  /// 仅在 macOS 上按键组合与 Windows 不同时填写，
  /// 为空时沿用 [keys] 并只转换修饰键符号
  final String? macOSKeys;

  const ShortcutEntry({
    required this.description,
    required this.keys,
    this.macOSKeys,
  });

  /// 当前平台实际展示的按键说明
  String get displayKeys => PlatformCapabilities.isMacOS
      ? (macOSKeys ?? formatShortcutKeys(keys))
      : keys;
}

/// 快捷键分组
///
/// 将同类快捷键归为一组，列表按组展示，组内条目以分隔线区分。
class ShortcutGroup {
  /// 分组标题
  final String title;

  /// 组内快捷键条目
  final List<ShortcutEntry> entries;

  const ShortcutGroup({required this.title, required this.entries});
}

/// 正文编辑器快捷键分组列表
///
/// 由 re_editor 的内置快捷键与工作台覆盖实现共同决定。
const List<ShortcutGroup> bodyEditorShortcutGroups = [
  ShortcutGroup(title: '基础编辑', entries: [
    ShortcutEntry(description: '全选', keys: 'Ctrl+A'),
    ShortcutEntry(description: '剪切选中/当前行', keys: 'Ctrl+X'),
    ShortcutEntry(description: '复制选中/当前行', keys: 'Ctrl+C'),
    ShortcutEntry(description: '粘贴', keys: 'Ctrl+V'),
    ShortcutEntry(description: '撤销', keys: 'Ctrl+Z'),
    ShortcutEntry(description: '重做', keys: 'Ctrl+Y / Ctrl+Shift+Z', macOSKeys: '⌘⇧Z'),
  ]),
  ShortcutGroup(title: '行与缩进', entries: [
    ShortcutEntry(description: '缩进', keys: 'Tab'),
    ShortcutEntry(description: '选中当前行', keys: 'Ctrl+L'),
    ShortcutEntry(description: '删除当前行', keys: 'Ctrl+D'),
    ShortcutEntry(description: '移动当前行', keys: 'Alt+↑/↓'),
  ]),
  ShortcutGroup(title: '光标移动', entries: [
    ShortcutEntry(description: '移动光标（按标点断句）', keys: 'Alt+←/→'),
    ShortcutEntry(description: '移动到页首/页尾', keys: 'Ctrl+↑/↓'),
  ]),
  ShortcutGroup(title: '查找与保存', entries: [
    ShortcutEntry(description: '查找', keys: 'Ctrl+F'),
    ShortcutEntry(description: '全文搜索', keys: 'Ctrl+Shift+F', macOSKeys: '⌘⇧F'),
    ShortcutEntry(description: '替换', keys: 'Ctrl+H', macOSKeys: '⌘⌥F'),
    ShortcutEntry(description: '保存', keys: 'Ctrl+S'),
  ]),
  ShortcutGroup(title: '窗口', entries: [
    ShortcutEntry(description: '全屏', keys: 'F11', macOSKeys: '⌃⌘F'),
    ShortcutEntry(description: '退出全屏', keys: 'Esc'),
  ]),
];

/// 大纲与导图共用的快捷键分组
const textStyleShortcutGroup = ShortcutGroup(title: '文字样式', entries: [
  ShortcutEntry(description: '加粗', keys: 'Ctrl+B'),
  ShortcutEntry(description: '斜体', keys: 'Ctrl+I'),
  ShortcutEntry(description: '下划线', keys: 'Ctrl+U'),
  ShortcutEntry(description: '删除线', keys: 'Ctrl+Enter'),
  ShortcutEntry(description: '作用于全部同级节点', keys: 'Ctrl+='),
]);
const headingLevelShortcutGroup = ShortcutGroup(title: '标题级别', entries: [
  ShortcutEntry(description: '设为一级标题', keys: 'Alt+1'),
  ShortcutEntry(description: '设为二级标题', keys: 'Alt+2'),
  ShortcutEntry(description: '设为三级标题', keys: 'Alt+3'),
  ShortcutEntry(description: '设为正文', keys: 'Alt+4'),
  ShortcutEntry(description: '作用于全部同级节点', keys: 'Shift+Alt+数字'),
]);
const colorShortcutGroup = ShortcutGroup(title: '颜色', entries: [
  ShortcutEntry(description: '设置字体颜色（红橙黄绿青蓝紫）', keys: 'Alt+R/O/Y/G/C/B/P'),
  ShortcutEntry(description: '清除字体颜色', keys: 'Alt+D'),
  ShortcutEntry(description: '设置字底颜色', keys: 'Ctrl+Alt+字母'),
  ShortcutEntry(description: '清除字底颜色', keys: 'Ctrl+Alt+D'),
  ShortcutEntry(description: '作用于全部同级节点', keys: 'Ctrl+='),
]);
const contentToolShortcutGroup = ShortcutGroup(title: '内容工具', entries: [
  ShortcutEntry(description: '绑定关键词', keys: 'Ctrl+K'),
  ShortcutEntry(description: '添加关联', keys: 'Ctrl+L'),
  ShortcutEntry(description: '添加备注', keys: 'Shift+Enter'),
  ShortcutEntry(description: '插入图片', keys: 'Alt+Enter'),
  ShortcutEntry(description: '插入表格', keys: 'Ctrl+Alt+T'),
]);
const undoRedoShortcutGroup = ShortcutGroup(title: '撤销重做', entries: [
  ShortcutEntry(description: '撤销', keys: 'Ctrl+Z'),
  ShortcutEntry(description: '重做', keys: 'Ctrl+Y / Ctrl+Shift+Z', macOSKeys: '⌘⇧Z'),
]);
const findSaveShortcutGroup = ShortcutGroup(title: '查找与保存', entries: [
  ShortcutEntry(description: '查找', keys: 'Ctrl+F'),
  ShortcutEntry(description: '全文搜索', keys: 'Ctrl+Shift+F', macOSKeys: '⌘⇧F'),
  ShortcutEntry(description: '替换', keys: 'Ctrl+H', macOSKeys: '⌘⌥F'),
  ShortcutEntry(description: '保存', keys: 'Ctrl+S'),
]);
const clipboardShortcutGroup = ShortcutGroup(title: '剪贴板', entries: [
  ShortcutEntry(description: '复制', keys: 'Ctrl+C'),
  ShortcutEntry(description: '剪切', keys: 'Ctrl+X'),
  ShortcutEntry(description: '粘贴', keys: 'Ctrl+V'),
]);
const windowShortcutGroup = ShortcutGroup(title: '窗口', entries: [
  ShortcutEntry(description: '全屏', keys: 'F11', macOSKeys: '⌃⌘F'),
  ShortcutEntry(description: '退出全屏', keys: 'Esc'),
]);

/// 大纲编辑器快捷键分组列表
///
/// 内容与大纲编辑器节点级键盘事件处理器及编辑器级键盘事件处理器中
/// 已实现的快捷键保持一致，并包含工作台统一提供的全局快捷键。
const List<ShortcutGroup> outlineEditorShortcutGroups = [
  ShortcutGroup(
    title: '节点编辑',
    entries: [
      ShortcutEntry(description: '新建节点', keys: 'Enter'),
      ShortcutEntry(description: '缩进为子节点', keys: 'Tab'),
      ShortcutEntry(description: '提升层级', keys: 'Shift+Tab'),
    ],
  ),
  textStyleShortcutGroup,
  headingLevelShortcutGroup,
  colorShortcutGroup,
  contentToolShortcutGroup,
  clipboardShortcutGroup,
  undoRedoShortcutGroup,
  findSaveShortcutGroup,
  windowShortcutGroup,
];

/// 设定图谱快捷键分组列表
///
/// 内容与 fl_nodes_v2 画布内置快捷键、图谱编辑器补充的快捷键及文本卡片输入框的快捷键保持一致。
const List<ShortcutGroup> settingGraphShortcutGroups = [
  ShortcutGroup(
    title: '节点操作',
    entries: [
      ShortcutEntry(description: '编组选中节点', keys: 'Ctrl+G'),
      ShortcutEntry(description: '编辑选中的注释', keys: '空格'),
      ShortcutEntry(description: '锁定卡片', keys: 'Ctrl+L'),
      ShortcutEntry(description: '显示/隐藏标题与底部区', keys: 'H'),
      ShortcutEntry(description: '在对应方向添加锚点', keys: 'Alt+↑/↓/←/→'),
      ShortcutEntry(description: '删除节点或连线', keys: 'Delete / X'),
      ShortcutEntry(description: '移动节点', keys: '↑↓←→（Shift 微调）'),
      ShortcutEntry(description: '创建副本', keys: 'Ctrl+D'),
      ShortcutEntry(description: '拖动复制副本', keys: 'Ctrl+拖动'),
    ],
  ),
  ShortcutGroup(
    title: 'Markdown 输入',
    entries: [
      ShortcutEntry(description: '加粗', keys: 'Ctrl+B'),
      ShortcutEntry(description: '斜体', keys: 'Ctrl+I'),
      ShortcutEntry(description: '插入链接', keys: 'Ctrl+K'),
      ShortcutEntry(description: '一级/二级/三级标题', keys: 'Alt+1/2/3'),
      ShortcutEntry(description: '完成编辑', keys: 'Ctrl+Enter'),
      ShortcutEntry(description: '设置字体颜色（红橙黄绿青蓝紫）', keys: 'Alt+R/O/Y/G/C/B/P'),
      ShortcutEntry(description: '设置字底颜色', keys: 'Ctrl+Alt+R/O/Y/G/C/B/P'),
    ],
  ),
  clipboardShortcutGroup,
  undoRedoShortcutGroup,
  ShortcutGroup(title: '保存', entries: [
    ShortcutEntry(description: '保存图谱', keys: 'Ctrl+S'),
  ]),
  windowShortcutGroup
];

/// 思维导图编辑器快捷键分组列表
///
/// 按导图选中态的按键语义编写：回车新建主题，选中主题时新建子主题。
const List<ShortcutGroup> mindMapEditorShortcutGroups = [
  ShortcutGroup(title: '主题编辑', entries: [
    ShortcutEntry(description: '编辑选中主题', keys: 'F2 / 空格'),
    ShortcutEntry(description: '新建同级主题', keys: 'Enter'),
    ShortcutEntry(description: '新建子主题', keys: 'Tab'),
    ShortcutEntry(description: '删除选中主题', keys: 'Delete / X'),
  ]),
  textStyleShortcutGroup,
  headingLevelShortcutGroup,
  colorShortcutGroup,
  contentToolShortcutGroup,
  clipboardShortcutGroup,
  undoRedoShortcutGroup,
  findSaveShortcutGroup,
  windowShortcutGroup,
];
