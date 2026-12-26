part of re_editor;

abstract class IParagraph {

  double get width;
  double get height;
  double get preferredLineHeight;
  bool get trucated;
  int get length;
  int get lineCount;

  void draw(Canvas canvas, Offset offset);

  TextPosition getPosition(Offset offset);

  TextRange getWord(Offset offset);
  
  InlineSpan? getSpanForPosition(TextPosition position);

  TextRange getRangeForSpan(InlineSpan span);

  TextRange getLineBoundary(TextPosition position);

  Offset? getOffset(TextPosition position);

  /// 纵向坐标所在视觉行的索引
  int lineIndexAt(double dy);

  /// 指定视觉行顶部的纵向坐标
  double lineTopY(int lineIndex);

  /// 指定视觉行中线的纵向坐标
  double lineCenterY(int lineIndex);

  List<Rect> getRangeRects(TextRange range);

}