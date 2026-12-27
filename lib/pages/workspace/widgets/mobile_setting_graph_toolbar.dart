import 'package:fl_nodes_v2/fl_nodes_v2.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/material_icons.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/cache_services/custom_color_cache_service.dart';
import 'package:quick_write/core/utils/platform_capabilities.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_editor.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_node.dart';
import 'package:quick_write/pages/workspace/editor/widgets/outline_color_palette.dart';
import 'package:quick_write/pages/workspace/widgets/mobile_editor_toolbar_kit.dart';
import 'package:quick_write/shared/widgets/qw_snackbar.dart';

/// 快捷栏当前操作对象
enum _GraphToolbarMode {
  none,
  card,
  batchCard,
  comment,
  batchComment,
  connection,
  group,
  port,
}

/// 快捷栏展开的二级面板
enum _GraphToolbarPanel {
  /// 卡片与注释：颜色
  cardColor,

  /// 卡片：风格
  cardStyle,

  /// 卡片与注释：透明度
  cardOpacity,

  /// 卡片与注释：添加锚点的方向
  portDirection,

  /// 连线：定位起点与终点
  connectionLocate,

  /// 连线：颜色
  connectionColor,

  /// 编组：颜色
  groupColor,

  /// 编组：添加卡片
  groupAdd,
}

/// 移动端设定图谱底部快捷栏
class MobileSettingGraphToolbar extends StatefulWidget {
  const MobileSettingGraphToolbar({super.key});

  @override
  State<MobileSettingGraphToolbar> createState() =>
      _MobileSettingGraphToolbarState();
}

class _MobileSettingGraphToolbarState extends State<MobileSettingGraphToolbar> {
  /// 当前展开的二级面板，null 表示未展开
  _GraphToolbarPanel? _panel;

  /// 上一次构建时的操作对象，切换对象时收起二级面板
  _GraphToolbarMode _mode = _GraphToolbarMode.none;

  /// 当前图谱编辑器状态，供二级面板展开状态回传
  SettingGraphEditorState? _state;

  /// 当前标签页的图谱编辑器状态，非图谱标签页返回 null
  SettingGraphEditorState? _currentEditorState() {
    final EditorTab? tab = context.read<WorkspaceProvider>().currentTab;
    if (tab == null || tab.type != EditorTabType.settingGraph) return null;
    final State? state = tab.editorKey.currentState;
    return state is SettingGraphEditorState ? state : null;
  }

  /// 当前选区对应的操作对象
  _GraphToolbarMode _resolveMode(SettingGraphEditorState state) {
    if (state.isBatchSelectionMode) {
      final List<GraphNode> nodes = state.selectedNodes;
      if (nodes.isEmpty) return _GraphToolbarMode.none;
      final bool allComments = nodes.every(NodeComment.isComment);
      return allComments
          ? _GraphToolbarMode.batchComment
          : _GraphToolbarMode.batchCard;
    }
    if (state.selectedPort != null) return _GraphToolbarMode.port;
    if (state.selectedConnection != null) return _GraphToolbarMode.connection;
    if (state.selectedGroup != null) return _GraphToolbarMode.group;
    final List<GraphNode> nodes = state.selectedNodes;
    if (nodes.isEmpty) return _GraphToolbarMode.none;
    final bool allComments = nodes.every(NodeComment.isComment);
    return allComments ? _GraphToolbarMode.comment : _GraphToolbarMode.card;
  }

  /// 当前操作对象下应当展开的面板，其它对象不保留面板
  _GraphToolbarPanel? _effectivePanel(_GraphToolbarMode mode) {
    final _GraphToolbarPanel? panel = _panel;
    if (panel == null) return null;
    final Set<_GraphToolbarPanel> available = switch (mode) {
      _GraphToolbarMode.card => const <_GraphToolbarPanel>{
        _GraphToolbarPanel.cardColor,
        _GraphToolbarPanel.cardStyle,
        _GraphToolbarPanel.cardOpacity,
        _GraphToolbarPanel.portDirection,
      },
      _GraphToolbarMode.batchCard => const <_GraphToolbarPanel>{
        _GraphToolbarPanel.cardColor,
        _GraphToolbarPanel.cardStyle,
        _GraphToolbarPanel.cardOpacity,
      },
      _GraphToolbarMode.comment => const <_GraphToolbarPanel>{
        _GraphToolbarPanel.cardColor,
        _GraphToolbarPanel.cardOpacity,
        _GraphToolbarPanel.portDirection,
      },
      _GraphToolbarMode.batchComment => const <_GraphToolbarPanel>{
        _GraphToolbarPanel.cardColor,
        _GraphToolbarPanel.cardOpacity,
      },
      _GraphToolbarMode.connection => const <_GraphToolbarPanel>{
        _GraphToolbarPanel.connectionLocate,
        _GraphToolbarPanel.connectionColor,
      },
      _GraphToolbarMode.group => const <_GraphToolbarPanel>{
        _GraphToolbarPanel.groupColor,
        _GraphToolbarPanel.groupAdd,
      },
      _GraphToolbarMode.port => const <_GraphToolbarPanel>{},
      _GraphToolbarMode.none => const <_GraphToolbarPanel>{},
    };
    return available.contains(panel) ? panel : null;
  }

  /// 切换二级面板，点击已展开面板的入口时收起
  void _togglePanel(_GraphToolbarPanel panel) {
    final next = _panel == panel ? null : panel;
    setState(() => _panel = next);
    _state?.setSecondaryPanelVisible(next != null);
  }

  /// 执行操作并刷新按钮的点亮状态
  void _runAction(VoidCallback action) {
    action();
    if (mounted) setState(() {});
  }

  void _copySelection(SettingGraphEditorState state, String label, int count) {
    if (!state.copySelection()) {
      SnackBarService.showError(context, '没有可复制的$label');
      return;
    }
    SnackBarService.showSuccess(
      context,
      count > 1 ? '已复制 $count 个$label' : '已复制$label',
    );
  }

  void _deleteSelection(SettingGraphEditorState state, String label, int count) {
    state.deleteSelection();
    SnackBarService.showSuccess(
      context,
      count > 1 ? '已删除 $count 个$label' : '已删除$label',
    );
  }

  @override
  Widget build(BuildContext context) {
    // 切换标签页时重新判断显隐
    context.watch<WorkspaceProvider>();
    if (!PlatformCapabilities.isMobile) {
      _state?.setSecondaryPanelVisible(false);
      _state = null;
      return const SizedBox.shrink();
    }
    final SettingGraphEditorState? state = _currentEditorState();
    if (state == null || state.isEditingTextCard) {
      _state?.setSecondaryPanelVisible(false);
      _state = null;
      return const SizedBox.shrink();
    }
    _state = state;

    return ValueListenableBuilder<int>(
      valueListenable: state.selectionChange,
      builder: (context, _, _) {
        final _GraphToolbarMode mode = _resolveMode(state);
        if (mode == _GraphToolbarMode.none) {
          _mode = mode;
          _panel = null;
          state.setSecondaryPanelVisible(false);
          return const SizedBox.shrink();
        }
        // 操作对象换了，旧面板不再适用
        if (_mode != mode) {
          _mode = mode;
          _panel = null;
        }

        final _GraphToolbarPanel? panel = _effectivePanel(mode);
        state.setSecondaryPanelVisible(panel != null);
        // 与卡片内输入框同属一个点击区域组，点击工具栏不会收起键盘
        return Padding(
          padding: const EdgeInsets.fromLTRB(10, 8, 10, 12),
          child: TextFieldTapRegion(
            child: ExcludeFocus(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (panel != null) ...[
                    Flexible(
                      fit: FlexFit.loose,
                      child: _buildPanel(context, state, panel),
                    ),
                    const SizedBox(height: 8),
                  ],
                  Flexible(
                    fit: FlexFit.loose,
                    child: _buildMainBar(context, state, mode, panel),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  /// 构建一级操作栏
  Widget _buildMainBar(
    BuildContext context,
    SettingGraphEditorState state,
    _GraphToolbarMode mode,
    _GraphToolbarPanel? panel,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final ({List<Widget> left, List<Widget> right}) actions = switch (mode) {
      _GraphToolbarMode.card => _buildCardActions(state, panel),
      _GraphToolbarMode.batchCard =>
        _buildCardActions(state, panel, batch: true),
      _GraphToolbarMode.comment => _buildCommentActions(state, panel),
      _GraphToolbarMode.batchComment =>
        _buildCommentActions(state, panel, batch: true),
      _GraphToolbarMode.connection => _buildConnectionActions(state, panel),
      _GraphToolbarMode.group => _buildGroupActions(state, panel),
      _GraphToolbarMode.port => _buildPortActions(state),
      _GraphToolbarMode.none => (left: const <Widget>[], right: const <Widget>[]),
    };
    // 左侧按钮可横向滚动，复制与删除等收尾操作固定在右侧
    return MobileToolbarShell(
      capsule: true,
      fillWidth: true,
      child: Row(
        children: [
          Expanded(child: MobileToolbarList(children: actions.left)),
          MobileToolbarDivider(colorScheme: colorScheme),
          ...actions.right,
          const SizedBox(width: 2),
        ],
      ),
    );
  }

  // ================= 一级按钮 =================

  /// 卡片颜色按钮的指示色：自定义色优先，否则取类型强调色
  Color? _selectedCardColor(SettingGraphEditorState state) {
    final List<GraphNode> nodes = state.selectedNodes;
    if (nodes.isEmpty) return null;
    final GraphNode node = nodes.first;
    return settingGraphNodeCardColor(node) ??
        settingGraphNodeAccent(SettingGraphNodeType.fromValue(node.type));
  }

  ({List<Widget> left, List<Widget> right}) _buildCardActions(
    SettingGraphEditorState state,
    _GraphToolbarPanel? panel, {
    bool batch = false,
  }) {
    final bool chromeHidden = state.selectedCardsChromeHidden;
    return (
      left: [
        // 批量模式以编组替换添加锚点，其余操作与单卡片一致
        if (batch)
          _buildActionButton(
            icon: Icons.select_all,
            tooltip: '编组',
            enabled: state.canGroupSelection,
            onPressed: state.groupSelection,
          )
        else
          _buildPanelButton(
            MaterialIcons.conversion_path,
            '添加锚点',
            _GraphToolbarPanel.portDirection,
            panel,
          ),
        _buildPanelButton(
          Icons.format_color_fill_rounded,
          '卡片颜色',
          _GraphToolbarPanel.cardColor,
          panel,
          indicatorColor: _selectedCardColor(state),
        ),
        _buildPanelButton(
          Icons.style_outlined,
          '卡片风格',
          _GraphToolbarPanel.cardStyle,
          panel,
        ),
        _buildPanelButton(
          Icons.opacity_outlined,
          '透明度',
          _GraphToolbarPanel.cardOpacity,
          panel,
        ),
        _buildActionButton(
          icon: MaterialIcons.ad_off,
          tooltip: '隐藏标题栏及底边',
          isSelected: chromeHidden,
          onPressed: state.toggleSelectedNodeChrome,
        ),
        _buildLockButton(state),
      ],
      right: [
        _buildActionButton(
          icon: Icons.copy_outlined,
          tooltip: '复制',
          onPressed: () => _copySelection(state, '卡片', state.selectedNodes.length),
        ),
        _buildActionButton(
          icon: Icons.delete_outline,
          tooltip: '删除',
          iconColor: Colors.redAccent,
          onPressed: () => _deleteSelection(state, '卡片', state.selectedNodes.length),
        ),
      ],
    );
  }

  /// 注释与卡片一致，但不提供卡片风格和标题栏显隐
  ({List<Widget> left, List<Widget> right}) _buildCommentActions(
    SettingGraphEditorState state,
    _GraphToolbarPanel? panel, {
    bool batch = false,
  }) {
    return (
      left: [
        if (batch)
          _buildActionButton(
            icon: Icons.select_all,
            tooltip: '编组',
            enabled: state.canGroupSelection,
            onPressed: state.groupSelection,
          )
        else
          _buildPanelButton(
            MaterialIcons.conversion_path,
            '添加锚点',
            _GraphToolbarPanel.portDirection,
            panel,
          ),
        _buildPanelButton(
          Icons.format_color_fill_rounded,
          '卡片颜色',
          _GraphToolbarPanel.cardColor,
          panel,
          indicatorColor: _selectedCardColor(state),
        ),
        _buildPanelButton(
          Icons.opacity_outlined,
          '透明度',
          _GraphToolbarPanel.cardOpacity,
          panel,
        ),
        _buildLockButton(state),
      ],
      right: [
        _buildActionButton(
          icon: Icons.copy_outlined,
          tooltip: '复制',
          onPressed: () => _copySelection(state, '注释', state.selectedNodes.length),
        ),
        _buildActionButton(
          icon: Icons.delete_outline,
          tooltip: '删除',
          iconColor: Colors.redAccent,
          onPressed: () => _deleteSelection(state, '注释', state.selectedNodes.length),
        ),
      ],
    );
  }

  ({List<Widget> left, List<Widget> right}) _buildConnectionActions(
    SettingGraphEditorState state,
    _GraphToolbarPanel? panel,
  ) {
    final NodeConnection? connection = state.selectedConnection;
    final bool hasWaypoints = connection?.waypoints.isNotEmpty ?? false;
    return (
      left: [
        _buildActionButton(
          icon: Icons.label_outline,
          tooltip: '标签',
          onPressed: () {
            if (connection != null) state.editConnectionLabel(connection);
          },
        ),
        _buildPanelButton(
          Icons.format_color_fill_rounded,
          '连线颜色',
          _GraphToolbarPanel.connectionColor,
          panel,
          indicatorColor:
              connection?.color ?? Theme.of(context).colorScheme.outline,
        ),
        _buildPanelButton(
          Icons.my_location_outlined,
          '定位',
          _GraphToolbarPanel.connectionLocate,
          panel,
        ),
        _buildActionButton(
          icon: Icons.swap_horiz_outlined,
          tooltip: '反向',
          onPressed: state.reverseSelectedConnection,
        ),
        _buildActionButton(
          icon: Icons.add_circle_outline,
          tooltip: '添加折点',
          onPressed: state.addWaypointToSelectedConnection,
        ),
        _buildActionButton(
          icon: Icons.linear_scale,
          tooltip: '清除折点',
          enabled: hasWaypoints,
          onPressed: state.clearSelectedConnectionWaypoints,
        ),
      ],
      right: [
        _buildActionButton(
          icon: Icons.delete_outline,
          tooltip: '删除',
          iconColor: Colors.redAccent,
          onPressed: () {
            state.deleteSelectedConnection();
            SnackBarService.showSuccess(context, '已删除连线');
          },
        ),
      ],
    );
  }

  ({List<Widget> left, List<Widget> right}) _buildGroupActions(
    SettingGraphEditorState state,
    _GraphToolbarPanel? panel,
  ) {
    return (
      left: [
        _buildPanelButton(
          Icons.library_add_outlined,
          '添加',
          _GraphToolbarPanel.groupAdd,
          panel,
        ),
        _buildActionButton(
          icon: Icons.grid_off_outlined,
          tooltip: '解散',
          onPressed: state.disbandSelectedGroup,
        ),
        _buildPanelButton(
          Icons.format_color_fill_rounded,
          '颜色',
          _GraphToolbarPanel.groupColor,
          panel,
          indicatorColor: state.selectedGroup?.effectiveColor,
        ),
      ],
      right: [
        _buildActionButton(
          icon: Icons.copy_outlined,
          tooltip: '复制',
          onPressed: () => _copySelection(state, '编组', 1),
        ),
        _buildActionButton(
          icon: Icons.delete_outline,
          tooltip: '删除',
          iconColor: Colors.redAccent,
          onPressed: () => _deleteSelection(state, '编组', 1),
        ),
      ],
    );
  }

  ({List<Widget> left, List<Widget> right}) _buildPortActions(
    SettingGraphEditorState state,
  ) {
    return (
      left: [
        _buildActionButton(
          icon: Icons.link_off,
          tooltip: '断开连线',
          enabled: state.selectedPortWireCount > 0,
          onPressed: state.disconnectSelectedPort,
        ),
      ],
      right: [
        _buildActionButton(
          icon: Icons.delete_outline,
          tooltip: '删除',
          iconColor: Colors.redAccent,
          onPressed: () {
            state.deleteSelectedPort();
            SnackBarService.showSuccess(context, '已删除锚点');
          },
        ),
      ],
    );
  }

  // ================= 二级面板 =================

  Widget _buildPanel(
    BuildContext context,
    SettingGraphEditorState state,
    _GraphToolbarPanel panel,
  ) {
    switch (panel) {
      case _GraphToolbarPanel.cardColor:
        return _buildNodeColorPanel(context, state);
      case _GraphToolbarPanel.cardStyle:
        return _buildCardStylePanel(context, state);
      case _GraphToolbarPanel.cardOpacity:
        return _buildNodeOpacityPanel(context, state);
      case _GraphToolbarPanel.portDirection:
        return _buildPortDirectionPanel(state);
      case _GraphToolbarPanel.connectionLocate:
        return _buildConnectionLocatePanel(state);
      case _GraphToolbarPanel.connectionColor:
        return _buildConnectionColorPanel(state);
      case _GraphToolbarPanel.groupColor:
        return _buildGroupColorPanel(state);
      case _GraphToolbarPanel.groupAdd:
        return _buildGroupAddPanel(state);
    }
  }

  /// 面板容器，与主栏保持一致的栏体、留白与宽度
  Widget _buildPanelContainer(Widget child) {
    final Widget panelChild = child is MobileToolbarList
        ? Row(children: [Expanded(child: child)])
        : child;
    return MobileToolbarShell(
      capsule: true,
      fillWidth: true,
      child: panelChild,
    );
  }

  Widget _buildNodeColorPanel(
    BuildContext context,
    SettingGraphEditorState state,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<GraphNode> nodes = state.selectedNodes;
    final Color? currentColor = nodes.isEmpty
        ? null
        : settingGraphNodeCardColor(nodes.first);
    final bool colorUniform = nodes.every(
      (node) => settingGraphNodeCardColor(node) == currentColor,
    );
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          MobileToolbarColorStrip(
            currentColor: currentColor,
            isMixed: !colorUniform,
            presets: settingGraphCardColorPresets,
            scene: CustomColorCacheService.sceneSettingGraphCard,
            pickerInitialColor: currentColor ?? colorScheme.surface,
            pickerTitle: '自定义卡片颜色',
            onSelected: (color) =>
                _runAction(() => state.setSelectedNodesColor(color)),
          ),
        ],
      ),
    );
  }

  Widget _buildCardStylePanel(
    BuildContext context,
    SettingGraphEditorState state,
  ) {
    final List<GraphNode> cards = state.selectedCards;
    final SettingGraphCardStyle? currentStyle = cards.isEmpty
        ? null
        : settingGraphNodeCardStyle(cards.first);
    final bool styleUniform = cards.every(
      (node) => settingGraphNodeCardStyle(node) == currentStyle,
    );
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          for (final style in SettingGraphCardStyle.values)
            MobileToolbarTextChoice(
              label: style.label,
              selected: styleUniform && style == currentStyle,
              onTap: () => _runAction(() => state.setSelectedCardsStyle(style)),
            ),
        ],
      ),
    );
  }

  Widget _buildNodeOpacityPanel(
    BuildContext context,
    SettingGraphEditorState state,
  ) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<GraphNode> nodes = state.selectedNodes;
    final double opacity = nodes.isEmpty
        ? 1
        : nodes.map(settingGraphNodeOpacity).reduce((a, b) => a + b) /
              nodes.length;
    return _buildPanelContainer(
      Row(
        children: [
          const SizedBox(width: 6),
          Icon(
            Icons.opacity_outlined,
            size: 16,
            color: colorScheme.onSurfaceVariant,
          ),
          const SizedBox(width: 6),
          Expanded(
            child: SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
                thumbShape: const RoundSliderThumbShape(
                  enabledThumbRadius: 7,
                ),
                overlayShape: const RoundSliderOverlayShape(
                  overlayRadius: 14,
                ),
              ),
              child: Slider(
                value: opacity
                    .clamp(settingGraphNodeMinOpacity, 1.0)
                    .toDouble(),
                min: settingGraphNodeMinOpacity,
                max: 1,
                onChangeStart: (_) =>
                    state.beginSelectedCardsOpacityEdit(),
                onChanged: (next) {
                  state.setSelectedNodesOpacity(next);
                  setState(() {});
                },
                onChangeEnd: (_) {
                  state.endSelectedCardsOpacityEdit();
                  setState(() {});
                },
              ),
            ),
          ),
          SizedBox(
            width: 42,
            child: Text(
              '${(opacity * 100).round()}%',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                color: colorScheme.onSurfaceVariant,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPortDirectionPanel(SettingGraphEditorState state) {
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          for (final option in settingGraphPortSideOptions)
            _buildActionButton(
              icon: option.icon,
              tooltip: option.label,
              onPressed: () => state.addPortsForSelected(option.side),
            ),
        ],
      ),
    );
  }

  Widget _buildConnectionLocatePanel(SettingGraphEditorState state) {
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          _buildActionButton(
            icon: Icons.arrow_back,
            tooltip: '定位起点',
            onPressed: () => state.goToSelectedConnectionEndpoint(source: true),
          ),
          _buildActionButton(
            icon: Icons.arrow_forward,
            tooltip: '定位终点',
            onPressed: () =>
                state.goToSelectedConnectionEndpoint(source: false),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionColorPanel(SettingGraphEditorState state) {
    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final Color? current = state.selectedConnection?.color;
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          MobileToolbarColorStrip(
            currentColor: current,
            isMixed: false,
            presets: settingGraphConnectionColorPresets,
            scene: CustomColorCacheService.sceneSettingGraphConnection,
            pickerInitialColor: current ?? colorScheme.outline,
            pickerTitle: '自定义连线颜色',
            onSelected: (color) {
              final NodeConnection? connection = state.selectedConnection;
              if (connection != null) {
                state.setConnectionColor(connection.id, color);
              }
            },
          ),
        ],
      ),
    );
  }

  Widget _buildGroupColorPanel(SettingGraphEditorState state) {
    final Color? current = state.selectedGroup?.color;
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          MobileToolbarSwatch(
            color: NodeGroup.neutralColor,
            tooltip: '灰色',
            selected: current == null,
            onTap: () => _runAction(() => state.setSelectedGroupColor(null)),
          ),
          for (int i = 0; i < NodeGroup.palette.length; i++)
            MobileToolbarSwatch(
              color: NodeGroup.palette[i],
              tooltip: settingGraphGroupColorNames[i],
              selected: current == NodeGroup.palette[i],
              onTap: () => _runAction(
                () => state.setSelectedGroupColor(NodeGroup.palette[i]),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildGroupAddPanel(SettingGraphEditorState state) {
    return _buildPanelContainer(
      MobileToolbarList(
        children: [
          _buildActionButton(
            icon: MaterialIcons.markdown_document,
            tooltip: '添加文本',
            onPressed: state.addTextToSelectedGroup,
          ),
          _buildActionButton(
            icon: Icons.image_outlined,
            tooltip: '添加图片',
            onPressed: state.addImageToSelectedGroup,
          ),
          _buildActionButton(
            icon: MaterialIcons.note_stack_add,
            tooltip: '引入内容',
            onPressed: state.importToSelectedGroup,
          ),
          _buildActionButton(
            icon: Icons.sticky_note_2_outlined,
            tooltip: '添加注释',
            onPressed: state.addCommentToSelectedGroup,
          ),
        ],
      ),
    );
  }

  // ================= 通用控件 =================

  /// 二级面板入口，对应面板展开时点亮
  ///
  /// [indicatorColor] 用于颜色类入口，在图标底部显示当前颜色条。
  Widget _buildPanelButton(
    IconData icon,
    String tooltip,
    _GraphToolbarPanel entry,
    _GraphToolbarPanel? current, {
    Color? indicatorColor,
  }) {
    return MobileToolbarPanelEntry(
      icon: icon,
      iconBuilder: indicatorColor == null
          ? null
          : (color) => OutlineColorPalette.buildColorBarIcon(
              icon,
              color,
              indicatorColor,
            ),
      tooltip: tooltip,
      isSelected: current == entry,
      onTap: () => _togglePanel(entry),
    );
  }

  /// 锁定选中卡片
  Widget _buildLockButton(SettingGraphEditorState state) {
    return _buildActionButton(
      icon: Icons.lock_outline_rounded,
      tooltip: '锁定',
      onPressed: state.lockSelectedNodes,
    );
  }

  /// 单次操作按钮，不可执行时置灰且不响应点击
  Widget _buildActionButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    bool enabled = true,
    bool isSelected = false,
    Color? iconColor,
  }) {
    return MobileToolbarIconButton(
      icon: icon,
      tooltip: tooltip,
      enabled: enabled,
      isSelected: isSelected,
      iconColor: iconColor,
      onPressed: () => _runAction(onPressed),
    );
  }

}
