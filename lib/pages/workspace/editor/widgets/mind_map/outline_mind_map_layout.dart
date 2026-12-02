import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/app_settings.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'outline_mind_map_attachment.dart';
import 'outline_mind_map_delegate.dart';
import 'outline_mind_map_text.dart';

/// 思维导图配色方案及选项
class MindMapBranchPalette {
  MindMapBranchPalette._();

  /// 下拉框选项：方案 ID 与显示名称
  static const List<({String id, String label})> options = [
    (id: AppSettings.mindMapColorSchemeDefault, label: '默认'),
    (id: AppSettings.mindMapColorSchemeRainbow, label: '彩虹'),
    (id: AppSettings.mindMapColorSchemeVivid, label: '鲜艳'),
    (id: AppSettings.mindMapColorSchemeMorandi, label: '莫兰迪'),
    (id: AppSettings.mindMapColorSchemeOcean, label: '海洋'),
    (id: AppSettings.mindMapColorSchemeWarm, label: '暖色'),
  ];

  /// 各方案的一级主题配色，按顺序循环使用
  static const Map<String, List<Color>> colors = {
    AppSettings.mindMapColorSchemeRainbow: [
      Color(0xFFE0574E),
      Color(0xFFE58535),
      Color(0xFFD8A32C),
      Color(0xFF4E9E63),
      Color(0xFF2F9C9C),
      Color(0xFF4B7FC4),
      Color(0xFF9269BC),
    ],
    AppSettings.mindMapColorSchemeVivid: [
      Color(0xFFF5433C),
      Color(0xFFFF7A1A),
      Color(0xFFF2C300),
      Color(0xFF16B24A),
      Color(0xFF00A9A9),
      Color(0xFF2E6FE6),
      Color(0xFF9B30D9),
    ],
    AppSettings.mindMapColorSchemeMorandi: [
      Color(0xFFB07975),
      Color(0xFFAC8B63),
      Color(0xFF8B9B75),
      Color(0xFF72959C),
      Color(0xFF8C82A8),
      Color(0xFFA77F92),
    ],
    AppSettings.mindMapColorSchemeOcean: [
      Color(0xFF3E7CB1),
      Color(0xFF2F9C95),
      Color(0xFF5599C6),
      Color(0xFF4A78A1),
      Color(0xFF357F77),
      Color(0xFF778FB4),
    ],
    AppSettings.mindMapColorSchemeWarm: [
      Color(0xFFD45C4A),
      Color(0xFFDE8A3C),
      Color(0xFFC2A02F),
      Color(0xFFB67443),
      Color(0xFFC46B72),
      Color(0xFFA4694E),
    ],
  };
}

/// 当前方案的一级主题颜色序列
List<Color> mindMapBranchColors(ColorScheme colorScheme) {
  final String scheme = SettingsService.instance.mindMapColorScheme;
  if (scheme == AppSettings.mindMapColorSchemeDefault) return [colorScheme.primary];
  return MindMapBranchPalette.colors[scheme] ?? [colorScheme.primary];
}

/// 取某个一级分支的颜色
Color mindMapBranchColor(ColorScheme colorScheme, int branchIndex) {
  final List<Color> colors = mindMapBranchColors(colorScheme);
  return colors[branchIndex % colors.length];
}

/// 一级卡片用分支实色，二级卡片取同色减淡底色
Color mindMapCardColor(ColorScheme colorScheme, Color branch, {required bool subdued}) {
  if (!subdued) return branch;
  final double amount = colorScheme.brightness == Brightness.dark ? 0.26 : 0.14;
  return Color.lerp(colorScheme.surface, branch, amount) ?? branch;
}

/// 按卡片底色取可读文字色
Color mindMapOnColor(Color background) =>
    background.computeLuminance() < 0.55 ? Colors.white : const Color(0xFF20242C);

/// 一级主题未指定字体颜色时的文字色：与分支实色底色保持对比
Color? mindMapNodeTextColor({
  required ColorScheme colorScheme,
  required OutlineNode? node,
  required int depth,
  required int branchIndex,
}) {
  if (depth != 1 || node?.foregroundColor != null) return null;
  return mindMapOnColor(mindMapBranchColor(colorScheme, branchIndex));
}

/// 思维导图节点布局结果
class MindMapNodeLayout {
  /// 节点 ID；文档标题使用固定 ID
  final String id;

  /// 节点数据；文档标题为 null
  final OutlineNode? node;

  /// 节点富文本
  final TextSpan textSpan;

  /// 相对标题的深度，标题为 0
  final int depth;

  /// 父节点 ID（标题的子节点为标题固定 ID）
  final String parentId;

  /// 在父节点 children 中的索引
  final int siblingIndex;

  /// 所属一级分支索引，用于连接线配色
  final int branchIndex;

  /// 节点在画布中的矩形
  final Rect rect;

  /// 布局测量得到的文本行数，编辑态据此限制输入框行数，避免重排
  final int lineCount;

  /// 卡片内的文本矩形，预览与编辑共用同一个坐标与尺寸
  final Rect textRect;

  /// 文本相对行框中心上移的距离，供卡片内边距还原同一偏移
  final double textOpticalShift;

  /// 是否存在子节点（含已折叠的）
  final bool hasChildren;

  /// 当前是否展开
  final bool isExpanded;

  /// 是否为文档标题
  final bool isTitle;

  /// 是否位于标题左侧
  final bool isLeft;

  const MindMapNodeLayout({
    required this.id,
    required this.node,
    required this.textSpan,
    required this.depth,
    required this.parentId,
    required this.siblingIndex,
    required this.branchIndex,
    required this.rect,
    required this.lineCount,
    required this.textRect,
    required this.textOpticalShift,
    required this.hasChildren,
    required this.isExpanded,
    required this.isTitle,
    required this.isLeft,
  });
}

/// 思维导图连接线
class MindMapEdge {
  final MindMapNodeLayout parent;
  final MindMapNodeLayout child;

  const MindMapEdge({required this.parent, required this.child});
}

/// 思维导图整体布局
class MindMapLayout {
  /// 全部可见节点
  final List<MindMapNodeLayout> nodes;

  /// 节点 ID 到布局结果的映射
  final Map<String, MindMapNodeLayout> byId;

  /// 全部可见连接线
  final List<MindMapEdge> edges;

  /// 画布尺寸
  final Size size;

  const MindMapLayout({
    required this.nodes,
    required this.byId,
    required this.edges,
    required this.size,
  });

  bool get isEmpty => nodes.isEmpty;
}

/// 导图分支排布方向，供后续布局设置切换
enum MindMapLayoutDirection { balanced, right }

/// 思维导图布局参数
class MindMapLayoutConfig {
  MindMapLayoutConfig._();

  /// 文档标题节点的固定 ID
  static const String titleNodeId = kMindMapTitleNodeId;

  /// 相邻层级之间的水平间距（即连接线长度）
  static const double horizontalGap = 24;

  /// 同级节点之间的垂直间距
  static const double verticalGap = 12;

  /// 标题两侧一级分支之间的额外间距
  static const double branchGap = 20;

  /// 画布四周留白
  static const double padding = 56;

  /// 节点最大宽度
  ///
  /// 用户可在思维导图设置中调整；文本、关键词、图片与备注共用同一上限，
  /// 内容够长时卡片先横向撑开，到达该宽度后才换行。
  static double get maxNodeWidth =>
      SettingsService.instance.mindMapTopicWidth.clamp(260.0, 800.0).toDouble();

  /// 含表格的节点最大宽度，尽量完整展示表格列
  static double get tableMaxNodeWidth => maxNodeWidth + 40;

  /// 文本自然宽度的余量
  ///
  /// 卡片宽度取文本自然宽度时若完全相等，亚像素取整会让末字被省略。
  static const double textWidthSlack = 6;

  /// 卡片最小宽度按一个中文字符计算
  static const String minWidthSample = '中';

  static final Map<String, double> _minWidthCache = {};
  static double minNodeWidth(int depth) {
    final SettingsService settings = SettingsService.instance;
    final String key = '${settings.outlineFontFamily}/${settings.outlineFontSize}/$depth';
    return _minWidthCache.putIfAbsent(key, () {
      final double fontSize = math.max(
        10.0,
        settings.outlineFontSize * mindMapDepthFontScale(depth),
      );
      final TextPainter painter = TextPainter(
        text: TextSpan(
          text: minWidthSample,
          style: TextStyle(fontFamily: settings.outlineFontFamily, fontSize: fontSize),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final double width =
          painter.width +
          horizontalPadding(depth) * 2 +
          nodeBorderReserve * 2 +
          textWidthSlack;
      painter.dispose();
      return width;
    });
  }

  /// 节点水平内边距
  static const double nodePaddingH = 12;

  /// 节点垂直内边距
  static const double nodePaddingV = 8;

  /// 二级及更深主题的内边距
  static const double deepNodePaddingH = 8;
  static const double deepNodePaddingV = 5;

  static double horizontalPadding(int depth) => depth >= 2 ? deepNodePaddingH : nodePaddingH;
  static double verticalPadding(int depth) => depth >= 2 ? deepNodePaddingV : nodePaddingV;

  /// 节点边框宽度
  static const double nodeBorderWidth = 1;

  /// 测量时为边框预留的宽度（选中态为 2）
  static const double nodeBorderReserve = 2;

  /// 折叠按钮直径
  static const double collapseButtonSize = 16;

  /// 折叠按钮的点击范围，悬停时压在卡片边框上，向内向外各露一半
  static const double collapseButtonHitSize = 20;

  /// 编辑态输入框为光标预留的宽度（cursorWidth 2 + 1）
  static const double textEditingCaretMargin = 3;

  /// 节点文本最大行数
  static const int maxTextLines = 12;

  /// 文本视觉居中补偿系数：中文字形中心略低于行框中心，按字号比例上移回补
  static const double textOpticalShiftRatio = 0.03;

  /// 文本在卡片内需要上移的距离，使字形在卡片中视觉居中
  static double textOpticalShift(double fontSize) => fontSize * textOpticalShiftRatio;

  /// 由卡片实际宽度反推文本区宽度，供预览与编辑态共用
  static double contentWidth(double cardWidth, {int depth = 0}) => math.max(
    1,
    cardWidth - horizontalPadding(depth) * 2 - nodeBorderReserve * 2,
  ).toDouble();
}

/// 测量后的导图树
///
/// 文本只测量一次，之后的重排（含拖拽试算）只做位置计算。
class MindMapMeasuredTree {
  MindMapMeasuredTree._(this._title, this._byId, this._parentOf);

  final _MeasureNode _title;
  final Map<String, _MeasureNode> _byId;
  final Map<String, _MeasureNode> _parentOf;

  /// 一级分支的左右分配只做一次，拖拽试算沿用原分配
  bool _sidesAssigned = false;

  /// 沿用上次的左右分配；出现新根节点时交回默认均衡
  bool applySides(Map<String, bool> sides) {
    if (!_title.children.every((node) => sides.containsKey(node.id))) return false;
    for (final entry in sides.entries) {
      _byId[entry.key]?.isLeft = entry.value;
    }
    _sidesAssigned = true;
    return true;
  }
}

/// 节点测量缓存
///
/// 文本、样式与附加内容未变化时复用上一次的测量结果，
/// 避免每次布局都为所有节点创建 TextPainter。
class MindMapMeasureCache {
  final Map<String, _CachedMeasure> _entries = {};
  final Set<String> _activeIds = {};

  /// 读取缓存，同时记录本轮测量出现过的节点
  _CachedMeasure? _read(String id, int signature) {
    _activeIds.add(id);
    final _CachedMeasure? cached = _entries[id];
    return cached != null && cached.signature == signature ? cached : null;
  }

  void _write(String id, _CachedMeasure measure) => _entries[id] = measure;

  /// 一轮测量开始
  void beginPass() => _activeIds.clear();

  /// 一轮测量结束，丢弃本轮未出现的节点缓存（删除、折叠等）
  void endPass() => _entries.removeWhere((id, _) => !_activeIds.contains(id));
}

/// 单个节点的测量结果
class _CachedMeasure {
  final int signature;
  final Size size;
  final int lineCount;
  final double textInset;

  const _CachedMeasure({
    required this.signature,
    required this.size,
    required this.lineCount,
    required this.textInset,
  });
}

/// 测量导图节点文本，得到可反复重排的中间结构
///
/// [extraHeights] 为附加内容（关键词、图片、备注、表格）实测高度，
/// 由视图在附加内容完成布局后回传；缺失时按内容估算。
/// [cache] 命中时跳过文本测量，只重建位置。
MindMapMeasuredTree? measureMindMap({
  required List<OutlineNode> roots,
  required String title,
  required String Function(OutlineNode node) textOf,
  required ColorScheme colorScheme,
  Map<String, bool>? previousSides,
  Map<String, double>? extraHeights,
  MindMapMeasureCache? cache,
}) {
  final String trimmedTitle = title.trim();
  if (roots.isEmpty && trimmedTitle.isEmpty) return null;

  cache?.beginPass();
  final String displayTitle = trimmedTitle.isEmpty ? '未命名文档' : trimmedTitle;
  final TextStyle titleStyle = mindMapNodeTextStyle(colorScheme: colorScheme, isTitle: true);
  final TextSpan titleSpan = TextSpan(text: displayTitle, style: titleStyle);
  final int titleSignature = _titleMeasureSignature(displayTitle);
  final _CachedMeasure? cachedTitle = cache?._read(MindMapLayoutConfig.titleNodeId, titleSignature);
  final ({Size size, int lineCount, double textInset}) titleMetrics;
  if (cachedTitle != null) {
    titleMetrics = (
      size: cachedTitle.size,
      lineCount: cachedTitle.lineCount,
      textInset: cachedTitle.textInset,
    );
  } else {
    titleMetrics = _measureSpan(titleSpan);
    cache?._write(
      MindMapLayoutConfig.titleNodeId,
      _CachedMeasure(
        signature: titleSignature,
        size: titleMetrics.size,
        lineCount: titleMetrics.lineCount,
        textInset: titleMetrics.textInset,
      ),
    );
  }

  final _MeasureNode titleMeasure = _MeasureNode(
    id: MindMapLayoutConfig.titleNodeId,
    node: null,
    textSpan: titleSpan,
    depth: 0,
    branchIndex: 0,
    isTitle: true,
    hasChildren: roots.isNotEmpty,
    size: titleMetrics.size,
    lineCount: titleMetrics.lineCount,
    textInset: titleMetrics.textInset,
  );

  for (int i = 0; i < roots.length; i++) {
    titleMeasure.children.add(
      _buildMeasureNode(roots[i], 1, i, textOf, colorScheme, extraHeights, cache),
    );
  }

  final Map<String, _MeasureNode> byId = {titleMeasure.id: titleMeasure};
  final Map<String, _MeasureNode> parentOf = {};
  void register(_MeasureNode parent) {
    for (final child in parent.children) {
      byId[child.id] = child;
      parentOf[child.id] = parent;
      register(child);
    }
  }

  register(titleMeasure);
  cache?.endPass();
  final MindMapMeasuredTree tree = MindMapMeasuredTree._(titleMeasure, byId, parentOf);
  if (previousSides != null) tree.applySides(previousSides);
  return tree;
}

/// 按测量结果计算节点位置
MindMapLayout placeMindMap(
  MindMapMeasuredTree tree, {
  MindMapLayoutDirection direction = MindMapLayoutDirection.balanced,
}) => _placeMindMap(tree, direction: direction);

/// 试算把节点挪到落点后的布局，返回后导图树保持原状
MindMapLayout? placeMindMapWithMove(
  MindMapMeasuredTree tree, {
  required String nodeId,
  required MindMapDropTarget target,
  MindMapLayoutDirection direction = MindMapLayoutDirection.balanced,
}) {
  final _MeasureNode? moved = tree._byId[nodeId];
  final _MeasureNode? oldParent = tree._parentOf[nodeId];
  final _MeasureNode? targetMeasure = tree._byId[target.targetNodeId];
  if (moved == null || oldParent == null || targetMeasure == null) return null;
  if (moved.id == targetMeasure.id) return null;

  final int oldIndex = oldParent.children.indexOf(moved);
  if (oldIndex < 0) return null;
  final int oldDepth = moved.depth;
  final int oldBranch = moved.branchIndex;

  // 先摘除再定位插入点，索引与真实移动保持一致
  oldParent.children.removeAt(oldIndex);

  final _MeasureNode? newParent = target.placement == MindMapDropPlacement.inside
      ? targetMeasure
      : tree._parentOf[targetMeasure.id];
  if (newParent == null) {
    oldParent.children.insert(oldIndex, moved);
    return null;
  }

  int insertIndex;
  if (target.placement == MindMapDropPlacement.inside) {
    insertIndex = target.insertIndex.clamp(0, newParent.children.length);
  } else {
    final int targetIndex = newParent.children.indexOf(targetMeasure);
    if (targetIndex < 0) {
      oldParent.children.insert(oldIndex, moved);
      return null;
    }
    insertIndex = target.placement == MindMapDropPlacement.before ? targetIndex : targetIndex + 1;
  }
  newParent.children.insert(insertIndex.clamp(0, newParent.children.length), moved);
  tree._parentOf[nodeId] = newParent;

  final bool becomesRoot = newParent.id == MindMapLayoutConfig.titleNodeId;
  final int newBranch = becomesRoot ? newParent.children.indexOf(moved) : newParent.branchIndex;
  _rebase(moved, newParent.depth + 1, newBranch);

  final MindMapLayout layout = _placeMindMap(
    tree,
    direction: direction,
    sideOverrideNode: moved,
    sideOverrideLeft: becomesRoot ? moved.isLeft : newParent.isLeft,
  );

  newParent.children.remove(moved);
  oldParent.children.insert(oldIndex.clamp(0, oldParent.children.length), moved);
  tree._parentOf[nodeId] = oldParent;
  _rebase(moved, oldDepth, oldBranch);
  return layout;
}

/// 构建思维导图布局
///
/// 以文档标题为唯一根节点，一级分支按子树高度均衡分配到标题左右两侧。
MindMapLayout buildMindMapLayout({
  required List<OutlineNode> roots,
  required String title,
  required String Function(OutlineNode node) textOf,
  required ColorScheme colorScheme,
  MindMapLayoutDirection direction = MindMapLayoutDirection.balanced,
}) {
  final MindMapMeasuredTree? tree = measureMindMap(
    roots: roots,
    title: title,
    textOf: textOf,
    colorScheme: colorScheme,
  );
  if (tree == null) {
    return const MindMapLayout(nodes: [], byId: {}, edges: [], size: Size.zero);
  }
  return placeMindMap(tree, direction: direction);
}

MindMapLayout _placeMindMap(
  MindMapMeasuredTree tree, {
  required MindMapLayoutDirection direction,
  _MeasureNode? sideOverrideNode,
  bool sideOverrideLeft = false,
}) {
  final _MeasureNode titleMeasure = tree._title;
  final List<_MeasureNode> roots = titleMeasure.children;
  final Size titleSize = titleMeasure.size;

  _recomputeSubtreeHeights(titleMeasure);

  // 一级分支按较矮的一侧堆叠，只分配一次，拖拽期间保持稳定
  if (!tree._sidesAssigned) {
    double leftHeight = 0;
    double rightHeight = 0;
    for (final root in roots) {
      final bool putRight =
          direction == MindMapLayoutDirection.right || rightHeight <= leftHeight;
      root.isLeft = !putRight;
      if (putRight) {
        rightHeight += root.subtreeHeight + (rightHeight > 0 ? MindMapLayoutConfig.branchGap : 0);
      } else {
        leftHeight += root.subtreeHeight + (leftHeight > 0 ? MindMapLayoutConfig.branchGap : 0);
      }
    }
    tree._sidesAssigned = true;
  }

  for (final root in roots) {
    _setSide(root, root.isLeft);
  }
  if (sideOverrideNode != null) _setSide(sideOverrideNode, sideOverrideLeft);

  final List<_MeasureNode> leftRoots = roots.where((r) => r.isLeft).toList();
  final List<_MeasureNode> rightRoots = roots.where((r) => !r.isLeft).toList();
  final double leftHeight = _stackHeight(leftRoots);
  final double rightHeight = _stackHeight(rightRoots);

  // 每层间距固定：子节点紧跟父节点，不受同层其他节点宽度影响
  double branchWidth(_MeasureNode root) =>
      root.size.width + _subtreeWidth(root);
  final double leftExtent = leftRoots.fold<double>(
    0,
    (max, root) => math.max(max, branchWidth(root)),
  );
  final double rightExtent = rightRoots.fold<double>(
    0,
    (max, root) => math.max(max, branchWidth(root)),
  );

  // 标题水平位置与画布宽度
  final double titleX =
      MindMapLayoutConfig.padding +
      (leftExtent > 0 ? MindMapLayoutConfig.horizontalGap + leftExtent : 0);
  final double canvasWidth =
      titleX +
      titleSize.width +
      (rightExtent > 0 ? MindMapLayoutConfig.horizontalGap + rightExtent : 0) +
      MindMapLayoutConfig.padding;

  final double contentHeight = math.max(
    math.max(leftHeight, rightHeight),
    titleSize.height,
  );
  final double canvasHeight = contentHeight + MindMapLayoutConfig.padding * 2;

  titleMeasure.left = titleX;
  titleMeasure.top = MindMapLayoutConfig.padding + (contentHeight - titleSize.height) / 2;

  double leftTop = MindMapLayoutConfig.padding + (contentHeight - leftHeight) / 2;
  for (final root in leftRoots) {
    _assignY(root, leftTop);
    leftTop += root.subtreeHeight + MindMapLayoutConfig.branchGap;
  }
  double rightTop = MindMapLayoutConfig.padding + (contentHeight - rightHeight) / 2;
  for (final root in rightRoots) {
    _assignY(root, rightTop);
    rightTop += root.subtreeHeight + MindMapLayoutConfig.branchGap;
  }

  for (final root in leftRoots) {
    _assignX(root, titleX - MindMapLayoutConfig.horizontalGap - root.size.width);
  }
  for (final root in rightRoots) {
    _assignX(root, titleX + titleSize.width + MindMapLayoutConfig.horizontalGap);
  }

  final List<MindMapNodeLayout> nodes = [];
  final Map<String, MindMapNodeLayout> byId = {};

  void collect(_MeasureNode measure, String parentId, int siblingIndex) {
    final int depth = measure.depth;
    final double contentWidth = math.max(
      1,
      MindMapLayoutConfig.contentWidth(measure.size.width, depth: depth),
    );
    // 文字照常左对齐；仅文字撑开卡片时才用 textInset 均分测量余量
    final double textLeft =
        MindMapLayoutConfig.nodeBorderReserve +
        MindMapLayoutConfig.horizontalPadding(depth) +
        measure.textInset;
    // 字形在行框内偏低，文本区整体上移补偿量，卡片高度保持不变
    final double opticalShift = MindMapLayoutConfig.textOpticalShift(
      measure.textSpan.style?.fontSize ?? 16,
    );
    final double textTop =
        MindMapLayoutConfig.nodeBorderReserve +
        MindMapLayoutConfig.verticalPadding(depth) -
        opticalShift;
    final double extraHeight = measure.extraHeight;
    final double textHeight = math.max(
      1,
      measure.size.height -
          MindMapLayoutConfig.verticalPadding(depth) * 2 -
          MindMapLayoutConfig.nodeBorderReserve * 2 -
          extraHeight,
    );
    final MindMapNodeLayout layout = MindMapNodeLayout(
      id: measure.id,
      node: measure.node,
      textSpan: measure.textSpan,
      depth: measure.depth,
      parentId: parentId,
      siblingIndex: siblingIndex,
      branchIndex: measure.branchIndex,
      rect: Rect.fromLTWH(
        measure.left,
        measure.top,
        measure.size.width,
        measure.size.height,
      ),
      lineCount: measure.lineCount,
      textRect: Rect.fromLTWH(textLeft, textTop, contentWidth, textHeight),
      textOpticalShift: opticalShift,
      hasChildren: measure.hasChildren,
      isExpanded: measure.node?.isExpanded ?? true,
      isTitle: measure.isTitle,
      isLeft: measure.isLeft,
    );
    nodes.add(layout);
    byId[measure.id] = layout;
    for (int i = 0; i < measure.children.length; i++) {
      collect(measure.children[i], measure.id, i);
    }
  }

  collect(titleMeasure, '', 0);

  final List<MindMapEdge> edges = [];
  void collectEdges(_MeasureNode measure) {
    final MindMapNodeLayout parent = byId[measure.id]!;
    for (final child in measure.children) {
      final MindMapNodeLayout? childLayout = byId[child.id];
      if (childLayout == null) continue;
      edges.add(MindMapEdge(parent: parent, child: childLayout));
      collectEdges(child);
    }
  }

  collectEdges(titleMeasure);

  return MindMapLayout(
    nodes: nodes,
    byId: byId,
    edges: edges,
    size: Size(canvasWidth, canvasHeight),
  );
}

/// 布局过程中的节点测量结果
class _MeasureNode {
  final String id;
  final OutlineNode? node;
  final TextSpan textSpan;
  final bool isTitle;
  final bool hasChildren;
  final Size size;
  final int lineCount;

  /// 文本块在卡片内额外的左偏移，仅文字撑开卡片时用于均分余量
  final double textInset;

  /// 附加内容占用的高度，无附加内容时为 0
  final double extraHeight;

  final List<_MeasureNode> children = [];

  /// 随重排变化，拖拽试算时按新位置重算
  int depth;
  int branchIndex;

  bool isLeft = false;
  double subtreeHeight = 0;
  double left = 0;
  double top = 0;

  _MeasureNode({
    required this.id,
    required this.node,
    required this.textSpan,
    required this.depth,
    required this.branchIndex,
    required this.isTitle,
    required this.hasChildren,
    required this.size,
    required this.lineCount,
    required this.textInset,
    this.extraHeight = 0,
  });
}

_MeasureNode _buildMeasureNode(
  OutlineNode node,
  int depth,
  int branchIndex,
  String Function(OutlineNode node) textOf,
  ColorScheme colorScheme,
  Map<String, double>? extraHeights,
  MindMapMeasureCache? cache,
) {
  final String rawText = textOf(node);
  final Color? cardTextColor = mindMapNodeTextColor(
    colorScheme: colorScheme,
    node: node,
    depth: depth,
    branchIndex: branchIndex,
  );
  final TextStyle baseStyle = mindMapNodeTextStyle(
    colorScheme: colorScheme,
    node: node,
    textColor: cardTextColor,
    depth: depth,
  );
  final TextSpan span = buildMindMapNodeTextSpan(
    node: node,
    text: rawText,
    baseStyle: baseStyle,
    linkColor: cardTextColor ?? colorScheme.primary,
  );
  // 附加内容高度优先取实测值，尚未测量时使用估算值
  final double extraHeight = extraHeights?[node.id] ?? mindMapAttachmentEstimate(node);
  final double maxWidth = node.table != null
      ? MindMapLayoutConfig.tableMaxNodeWidth
      : MindMapLayoutConfig.maxNodeWidth;
  final int signature = _nodeMeasureSignature(
    node: node,
    depth: depth,
    text: rawText,
    extraHeight: extraHeight,
    maxWidth: maxWidth,
  );
  final _CachedMeasure? cached = cache?._read(node.id, signature);
  final ({Size size, int lineCount, double textInset}) metrics;
  if (cached != null) {
    metrics = (
      size: cached.size,
      lineCount: cached.lineCount,
      textInset: cached.textInset,
    );
  } else {
    metrics = _measureSpan(
      span,
      extraHeight: extraHeight,
      minWidth: mindMapAttachmentMinWidth(node),
      extraDesiredWidth: mindMapExtraDesiredWidth(node),
      isEmptyText: rawText.trim().isEmpty,
      maxWidth: maxWidth,
      depth: depth,
    );
    cache?._write(
      node.id,
      _CachedMeasure(
        signature: signature,
        size: metrics.size,
        lineCount: metrics.lineCount,
        textInset: metrics.textInset,
      ),
    );
  }
  final _MeasureNode measure = _MeasureNode(
    id: node.id,
    node: node,
    textSpan: span,
    depth: depth,
    branchIndex: branchIndex,
    isTitle: false,
    hasChildren: node.children.isNotEmpty,
    size: metrics.size,
    lineCount: metrics.lineCount,
    textInset: metrics.textInset,
    extraHeight: extraHeight,
  );

  if (node.isExpanded) {
    for (int i = 0; i < node.children.length; i++) {
      measure.children.add(
        _buildMeasureNode(
          node.children[i],
          depth + 1,
          branchIndex,
          textOf,
          colorScheme,
          extraHeights,
          cache,
        ),
      );
    }
  }
  return measure;
}

/// 测量节点文本尺寸
///
/// 卡片宽度取「文本自然宽度」与「空节点占位宽度」中的较大值，
/// 到达各自上限后才换行或省略，避免内容未到上限就被截断。
/// [extraHeight] 为附加内容占用的高度，[minWidth] 为附加内容要求的卡片最小宽度，
/// [extraDesiredWidth] 为关键帧/图片/备注/表格所需的横向宽度，[maxWidth] 为节点上限。
({Size size, int lineCount, double textInset}) _measureSpan(
  TextSpan span, {
  double extraHeight = 0,
  double minWidth = 0,
  double extraDesiredWidth = 0,
  bool isEmptyText = false,
  double? maxWidth,
  int depth = 0,
}) {
  final double limit = maxWidth ?? MindMapLayoutConfig.maxNodeWidth;
  final StrutStyle strutStyle = StrutStyle.fromTextStyle(
    span.style ?? const TextStyle(),
    forceStrutHeight: true,
  );

  // 先测不换行时的自然宽度，作为卡片宽度的基准
  final TextPainter natural = TextPainter(
    text: span,
    textDirection: TextDirection.ltr,
    strutStyle: strutStyle,
  )..layout();
  final double naturalWidth = natural.width;
  natural.dispose();

  final double insets =
      MindMapLayoutConfig.horizontalPadding(depth) * 2 +
      MindMapLayoutConfig.nodeBorderReserve * 2;
  final double minCardWidth = math.max(MindMapLayoutConfig.minNodeWidth(depth), minWidth);
  final double desiredWidth =
      math.max(naturalWidth, extraDesiredWidth) +
      insets +
      MindMapLayoutConfig.textWidthSlack;
  final double width = desiredWidth.clamp(
    minCardWidth,
    math.max(minCardWidth, limit),
  ).toDouble();

  final TextPainter painter = TextPainter(
    text: span,
    textDirection: TextDirection.ltr,
    maxLines: MindMapLayoutConfig.maxTextLines,
    ellipsis: '…',
    strutStyle: strutStyle,
  );
  final double availableWidth = math.max(
    1,
    MindMapLayoutConfig.contentWidth(width, depth: depth),
  );
  painter.layout(maxWidth: availableWidth);
  final List<LineMetrics> lines = painter.computeLineMetrics();
  // 空文本也要保留一行高度，编辑时才能正常显示光标
  final int lineCount = math.max(1, lines.length);
  double widestLine = 0;
  for (final LineMetrics line in lines) {
    widestLine = math.max(widestLine, line.width);
  }
  final double height =
      math.max(painter.height, painter.preferredLineHeight) +
      MindMapLayoutConfig.verticalPadding(depth) * 2 +
      MindMapLayoutConfig.nodeBorderReserve * 2 +
      extraHeight;
  painter.dispose();

  // 最小宽度撑开的卡片保持文字左对齐；文字撑开时均分余量，左右留白一致
  final double textInset =
      isEmptyText || extraHeight > 0 || width > desiredWidth + 0.5
          ? 0
          : math.max(0, (availableWidth - widestLine) / 2);

  return (
    size: Size(width, height),
    lineCount: lineCount,
    textInset: textInset,
  );
}

/// 标题测量签名：标题文字或字号设置变化时重测
int _titleMeasureSignature(String displayTitle) {
  final SettingsService settings = SettingsService.instance;
  return Object.hash(
    displayTitle,
    settings.outlineFontFamily,
    settings.outlineFontSize,
    MindMapLayoutConfig.maxNodeWidth,
  );
}

/// 节点内容签名：文字样式、关键词、备注、图片与表格任一变化时改变
///
/// 测量缓存与视图重排都以此判断节点内容是否变化。
int outlineNodeContentHash(OutlineNode node) {
  int hash = Object.hash(
    node.headingLevel,
    node.styleRanges.length,
    node.keywords.length,
    node.note,
    node.imageFileName,
    node.table == null,
  );
  for (final range in node.styleRanges) {
    hash = Object.hash(hash, range.start, range.end, range.flags);
  }
  for (final keyword in node.keywords) {
    hash = Object.hash(hash, keyword.keyword, keyword.color);
  }
  final table = node.table;
  if (table != null) {
    hash = Object.hash(hash, table.columnCount, table.columnWidths.length);
    for (final width in table.columnWidths) {
      hash = Object.hash(hash, width);
    }
    for (final row in table.rows) {
      for (final cell in row) {
        hash = Object.hash(hash, cell.text, cell.headingLevel, cell.flags);
      }
    }
  }
  return hash;
}

/// 节点测量签名：文本、深度、样式、附加内容或设置变化时重测
int _nodeMeasureSignature({
  required OutlineNode node,
  required int depth,
  required String text,
  required double extraHeight,
  required double maxWidth,
}) {
  final SettingsService settings = SettingsService.instance;
  return Object.hash(
    text,
    depth,
    outlineNodeContentHash(node),
    settings.outlineFontFamily,
    settings.outlineFontSize,
    maxWidth,
    extraHeight,
  );
}

/// 递归标记节点位于标题左侧还是右侧
void _setSide(_MeasureNode node, bool isLeft) {
  node.isLeft = isLeft;
  for (final child in node.children) {
    _setSide(child, isLeft);
  }
}

/// 重算子树高度，结构变化后必须调用
double _recomputeSubtreeHeights(_MeasureNode node) {
  if (node.children.isEmpty) {
    node.subtreeHeight = node.size.height;
    return node.subtreeHeight;
  }

  double childrenHeight = 0;
  for (int i = 0; i < node.children.length; i++) {
    if (i > 0) childrenHeight += MindMapLayoutConfig.verticalGap;
    childrenHeight += _recomputeSubtreeHeights(node.children[i]);
  }
  node.subtreeHeight = math.max(node.size.height, childrenHeight);
  return node.subtreeHeight;
}

/// 子树挪动后同步深度与分支索引
void _rebase(_MeasureNode node, int depth, int branchIndex) {
  node.depth = depth;
  node.branchIndex = branchIndex;
  for (final child in node.children) {
    _rebase(child, depth + 1, branchIndex);
  }
}

/// 一组同级分支堆叠后的总高度
double _stackHeight(List<_MeasureNode> nodes) {
  double total = 0;
  for (int i = 0; i < nodes.length; i++) {
    if (i > 0) total += MindMapLayoutConfig.branchGap;
    total += nodes[i].subtreeHeight;
  }
  return total;
}

/// 子树向子节点方向延伸的最大宽度（不含节点自身）
double _subtreeWidth(_MeasureNode node) {
  double extent = 0;
  for (final child in node.children) {
    extent = math.max(
      extent,
      MindMapLayoutConfig.horizontalGap + child.size.width + _subtreeWidth(child),
    );
  }
  return extent;
}

/// 自顶向下分配节点纵坐标
///
/// 父节点对齐到中间子节点的中心，使父子连线落在同一条水平线上。
void _assignY(_MeasureNode node, double top) {
  if (node.children.isEmpty) {
    node.top = top;
    return;
  }

  double childrenHeight = 0;
  for (int i = 0; i < node.children.length; i++) {
    if (i > 0) childrenHeight += MindMapLayoutConfig.verticalGap;
    childrenHeight += node.children[i].subtreeHeight;
  }

  double childTop = childrenHeight >= node.size.height
      ? top
      : top + (node.size.height - childrenHeight) / 2;
  final List<double> centers = [];
  for (final child in node.children) {
    _assignY(child, childTop);
    centers.add(child.top + child.size.height / 2);
    childTop += child.subtreeHeight + MindMapLayoutConfig.verticalGap;
  }
  final int middle = centers.length ~/ 2;
  final double targetCenter = centers.length.isOdd
      ? centers[middle]
      : (centers[middle - 1] + centers[middle]) / 2;
  node.top = math.max(top, targetCenter - node.size.height / 2);
}

/// 按父节点边缘加固定间距分配横坐标，使每层连接线长度一致
void _assignX(_MeasureNode node, double left) {
  node.left = left;
  for (final child in node.children) {
    _assignX(
      child,
      node.isLeft
          ? left - MindMapLayoutConfig.horizontalGap - child.size.width
          : left + node.size.width + MindMapLayoutConfig.horizontalGap,
    );
  }
}
