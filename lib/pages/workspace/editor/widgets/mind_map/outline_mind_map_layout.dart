import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:quick_write/core/models/outline_models.dart';
import 'outline_mind_map_text.dart';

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

  /// 所属一级分支索引，用于连接线配色
  final int branchIndex;

  /// 节点在画布中的矩形
  final Rect rect;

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
    required this.branchIndex,
    required this.rect,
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

/// 思维导图布局参数
class MindMapLayoutConfig {
  MindMapLayoutConfig._();

  /// 文档标题节点的固定 ID
  static const String titleNodeId = '__title__';

  /// 相邻层级之间的水平间距
  static const double horizontalGap = 48;

  /// 同级节点之间的垂直间距
  static const double verticalGap = 12;

  /// 标题两侧一级分支之间的额外间距
  static const double branchGap = 20;

  /// 画布四周留白
  static const double padding = 56;

  /// 节点文本最大宽度
  static const double maxNodeWidth = 320;

  /// 节点最小宽度
  static const double minNodeWidth = 72;

  /// 节点水平内边距
  static const double nodePaddingH = 12;

  /// 节点垂直内边距
  static const double nodePaddingV = 8;

  /// 节点边框宽度
  static const double nodeBorderWidth = 1;

  /// 测量时为边框预留的宽度（选中态为 2）
  static const double nodeBorderReserve = 2;

  /// 折叠按钮占用的宽度
  static const double collapseButtonSpace = 24;

  /// 节点文本最大行数
  static const int maxTextLines = 12;
}

/// 构建思维导图布局
///
/// 以文档标题为唯一根节点，一级分支按子树高度均衡分配到标题左右两侧。
MindMapLayout buildMindMapLayout({
  required List<OutlineNode> roots,
  required String title,
  required String Function(OutlineNode node) textOf,
  required ColorScheme colorScheme,
}) {
  final String trimmedTitle = title.trim();
  if (roots.isEmpty && trimmedTitle.isEmpty) {
    return const MindMapLayout(nodes: [], byId: {}, edges: [], size: Size.zero);
  }

  final String displayTitle = trimmedTitle.isEmpty ? '未命名文档' : trimmedTitle;
  final TextStyle titleStyle = mindMapNodeTextStyle(colorScheme: colorScheme, isTitle: true);
  final TextSpan titleSpan = TextSpan(text: displayTitle, style: titleStyle);
  final Size titleSize = _measureSpan(titleSpan, hasChildren: roots.isNotEmpty, isTitle: true);

  final _MeasureNode titleMeasure = _MeasureNode(
    id: MindMapLayoutConfig.titleNodeId,
    node: null,
    textSpan: titleSpan,
    depth: 0,
    branchIndex: 0,
    isTitle: true,
    hasChildren: roots.isNotEmpty,
    size: titleSize,
  );

  final List<_MeasureNode> rootMeasures = [];
  for (int i = 0; i < roots.length; i++) {
    rootMeasures.add(_buildMeasureNode(roots[i], 1, i, textOf, colorScheme));
  }

  // 按子树高度把一级分支分到较矮的一侧
  final List<_MeasureNode> leftRoots = [];
  final List<_MeasureNode> rightRoots = [];
  double leftHeight = 0;
  double rightHeight = 0;
  for (final root in rootMeasures) {
    if (rightHeight <= leftHeight) {
      if (rightRoots.isNotEmpty) rightHeight += MindMapLayoutConfig.branchGap;
      rightRoots.add(root);
      rightHeight += root.subtreeHeight;
    } else {
      if (leftRoots.isNotEmpty) leftHeight += MindMapLayoutConfig.branchGap;
      leftRoots.add(root);
      leftHeight += root.subtreeHeight;
    }
  }
  titleMeasure.children.addAll(leftRoots);
  titleMeasure.children.addAll(rightRoots);

  for (final root in leftRoots) {
    _setSide(root, true);
  }
  for (final root in rightRoots) {
    _setSide(root, false);
  }

  // 左右两侧各自的列宽
  final List<double> leftWidths = [];
  final List<double> rightWidths = [];
  for (final root in leftRoots) {
    _collectColumns(root, leftWidths);
  }
  for (final root in rightRoots) {
    _collectColumns(root, rightWidths);
  }

  final double leftTotalWidth = _totalColumnWidth(leftWidths);
  final double rightTotalWidth = _totalColumnWidth(rightWidths);

  // 标题水平位置与画布宽度
  final double titleX =
      MindMapLayoutConfig.padding +
      leftTotalWidth +
      (leftTotalWidth > 0 ? MindMapLayoutConfig.horizontalGap : 0);
  final double canvasWidth =
      titleX +
      titleSize.width +
      (rightTotalWidth > 0 ? MindMapLayoutConfig.horizontalGap : 0) +
      rightTotalWidth +
      MindMapLayoutConfig.padding;

  final double contentHeight = math.max(
    math.max(leftHeight, rightHeight),
    titleSize.height,
  );
  final double canvasHeight = contentHeight + MindMapLayoutConfig.padding * 2;

  titleMeasure.left = titleX;
  titleMeasure.top =
      MindMapLayoutConfig.padding + (contentHeight - titleSize.height) / 2;

  // 左侧列由标题向左展开
  final List<double> leftColumnLefts = [];
  double cursorX = titleX - MindMapLayoutConfig.horizontalGap;
  for (int i = 0; i < leftWidths.length; i++) {
    cursorX -= leftWidths[i];
    leftColumnLefts.add(cursorX);
    cursorX -= MindMapLayoutConfig.horizontalGap;
  }

  // 右侧列由标题向右展开
  final List<double> rightColumnLefts = [];
  cursorX = titleX + titleSize.width + MindMapLayoutConfig.horizontalGap;
  for (int i = 0; i < rightWidths.length; i++) {
    rightColumnLefts.add(cursorX);
    cursorX += rightWidths[i] + MindMapLayoutConfig.horizontalGap;
  }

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
    _assignX(root, leftColumnLefts, leftWidths, true);
  }
  for (final root in rightRoots) {
    _assignX(root, rightColumnLefts, rightWidths, false);
  }

  final List<MindMapNodeLayout> nodes = [];
  final Map<String, MindMapNodeLayout> byId = {};
  void collect(_MeasureNode measure) {
    final MindMapNodeLayout layout = MindMapNodeLayout(
      id: measure.id,
      node: measure.node,
      textSpan: measure.textSpan,
      depth: measure.depth,
      branchIndex: measure.branchIndex,
      rect: Rect.fromLTWH(
        measure.left,
        measure.top,
        measure.size.width,
        measure.size.height,
      ),
      hasChildren: measure.hasChildren,
      isExpanded: measure.node?.isExpanded ?? true,
      isTitle: measure.isTitle,
      isLeft: measure.isLeft,
    );
    nodes.add(layout);
    byId[measure.id] = layout;
    for (final child in measure.children) {
      collect(child);
    }
  }

  collect(titleMeasure);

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
  final int depth;
  final int branchIndex;
  final bool isTitle;
  final bool hasChildren;
  final Size size;
  final List<_MeasureNode> children = [];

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
  });
}

_MeasureNode _buildMeasureNode(
  OutlineNode node,
  int depth,
  int branchIndex,
  String Function(OutlineNode node) textOf,
  ColorScheme colorScheme,
) {
  final String text = textOf(node).trim();
  final TextStyle baseStyle = mindMapNodeTextStyle(colorScheme: colorScheme, node: node);
  final TextSpan span = buildMindMapNodeTextSpan(
    node: node,
    text: text.isEmpty ? '未命名主题' : text,
    baseStyle: baseStyle,
    linkColor: colorScheme.primary,
  );
  final _MeasureNode measure = _MeasureNode(
    id: node.id,
    node: node,
    textSpan: span,
    depth: depth,
    branchIndex: branchIndex,
    isTitle: false,
    hasChildren: node.children.isNotEmpty,
    size: _measureSpan(span, hasChildren: node.children.isNotEmpty, isTitle: false),
  );

  if (node.isExpanded) {
    for (final child in node.children) {
      measure.children.add(
        _buildMeasureNode(child, depth + 1, branchIndex, textOf, colorScheme),
      );
    }
  }

  double childrenHeight = 0;
  for (int i = 0; i < measure.children.length; i++) {
    if (i > 0) childrenHeight += MindMapLayoutConfig.verticalGap;
    childrenHeight += measure.children[i].subtreeHeight;
  }
  measure.subtreeHeight = math.max(measure.size.height, childrenHeight);
  return measure;
}

/// 测量节点文本尺寸
Size _measureSpan(
  TextSpan span, {
  required bool hasChildren,
  required bool isTitle,
}) {
  final bool reserveBadge = hasChildren && !isTitle;
  final double textMaxWidth =
      MindMapLayoutConfig.maxNodeWidth -
      MindMapLayoutConfig.nodePaddingH * 2 -
      MindMapLayoutConfig.nodeBorderReserve * 2 -
      (reserveBadge ? MindMapLayoutConfig.collapseButtonSpace : 0);

  final TextPainter painter = TextPainter(
    text: span,
    textDirection: TextDirection.ltr,
    maxLines: MindMapLayoutConfig.maxTextLines,
    ellipsis: '…',
  )..layout(maxWidth: textMaxWidth);

  final double width = (painter.width +
          MindMapLayoutConfig.nodePaddingH * 2 +
          MindMapLayoutConfig.nodeBorderReserve * 2 +
          (reserveBadge ? MindMapLayoutConfig.collapseButtonSpace : 0))
      .clamp(MindMapLayoutConfig.minNodeWidth, MindMapLayoutConfig.maxNodeWidth)
      .toDouble();
  final double height =
      painter.height +
      MindMapLayoutConfig.nodePaddingV * 2 +
      MindMapLayoutConfig.nodeBorderReserve * 2;
  painter.dispose();

  return Size(width, height);
}

/// 递归标记节点位于标题左侧还是右侧
void _setSide(_MeasureNode node, bool isLeft) {
  node.isLeft = isLeft;
  for (final child in node.children) {
    _setSide(child, isLeft);
  }
}

/// 收集每一层最宽的节点宽度
void _collectColumns(_MeasureNode node, List<double> widths) {
  final int index = node.depth - 1;
  if (widths.length <= index) {
    widths.add(0);
  }
  widths[index] = math.max(widths[index], node.size.width);
  for (final child in node.children) {
    _collectColumns(child, widths);
  }
}

/// 计算一列宽度总和（含列间距）
double _totalColumnWidth(List<double> widths) {
  double total = 0;
  for (int i = 0; i < widths.length; i++) {
    total += widths[i];
    if (i < widths.length - 1) {
      total += MindMapLayoutConfig.horizontalGap;
    }
  }
  return total;
}

/// 自顶向下分配节点纵坐标
///
/// 父节点在子节点组合高度内居中，叶子节点占据自身高度。
void _assignY(_MeasureNode node, double top) {
  node.top = top;

  if (node.children.isEmpty) {
    return;
  }

  double childrenHeight = 0;
  for (int i = 0; i < node.children.length; i++) {
    if (i > 0) childrenHeight += MindMapLayoutConfig.verticalGap;
    childrenHeight += node.children[i].subtreeHeight;
  }

  final double parentOffset = childrenHeight >= node.size.height
      ? (childrenHeight - node.size.height) / 2
      : 0;
  node.top = top + parentOffset;

  double childTop = childrenHeight >= node.size.height
      ? top
      : top + (node.size.height - childrenHeight) / 2;
  for (final child in node.children) {
    _assignY(child, childTop);
    childTop += child.subtreeHeight + MindMapLayoutConfig.verticalGap;
  }
}

/// 按列分配节点横坐标
///
/// 右侧节点左对齐，左侧节点右对齐，使同一侧节点靠向标题的一边齐平。
void _assignX(
  _MeasureNode node,
  List<double> columnLefts,
  List<double> columnWidths,
  bool isLeft,
) {
  final int index = node.depth - 1;
  node.left = isLeft
      ? columnLefts[index] + (columnWidths[index] - node.size.width)
      : columnLefts[index];
  for (final child in node.children) {
    _assignX(child, columnLefts, columnWidths, isLeft);
  }
}
