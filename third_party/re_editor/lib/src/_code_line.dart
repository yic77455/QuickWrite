part of re_editor;

const CodeLines _kInitialCodeLines = CodeLines([
  CodeLineSegment(codeLines: [
    CodeLine.empty
  ])
]);

const int _kUnitCodeWhitespace = 0x20;
const List<String> _kClosures = ['{}', '[]', '()'];
const List<String> _kClosureAndQuates = ['{}', '[]', '()', '\'\'', '""', '``'];

/// 直接键入的合并间隔
///
/// 间隔不超过该值的连续击键视为同一次输入动作，合并为一条撤销记录。
const Duration _kTypingRecordInterval = Duration(seconds: 1);

class _CodeLineEditingControllerImpl extends ValueNotifier<CodeLineEditingValue> implements CodeLineEditingController {

  @override
  final CodeLineOptions options;
  final CodeLineSpanBuilder? spanBuilder;
  late final _CodeLineEditingCache _cache;

  /// 上一次编辑是否处于输入法组合（尚未提交）状态
  ///
  /// 组合期间输入的内容属于同一次输入动作，提交后下一次输入才另起记录。
  bool _preEditComposing = false;

  /// 上一次直接键入的时间，为 null 表示当前不与直接键入合并
  DateTime? _preEditTypingTime;

  /// 上一次直接键入后的光标所在行
  int _preEditCaretIndex = -1;

  /// 上一次直接键入后的光标行内偏移
  int _preEditCaretOffset = -1;

  /// 上一次单字删除的时间，为 null 表示当前没有可与本次合并的删除动作
  DateTime? _preDeleteTime;

  /// 上一次单字删除后的光标所在行
  int _preDeleteCaretIndex = -1;

  /// 上一次单字删除后的光标行内偏移
  int _preDeleteCaretOffset = -1;

  CodeLineEditingValue? _preValue;
  GlobalKey? _editorKey;

  /// 纵向移动期间保持的横向像素坐标
  ///
  /// 一次连续的上下方向键移动期间沿用起始光标的横坐标，
  /// 使途经空行或较短的行时横坐标不被压到行首。
  double? _verticalDesiredDx;

  /// 当前是否正在执行纵向移动
  ///
  /// 纵向移动自身会改写选区，借此避免被误判为离开纵向移动序列。
  bool _movingVertically = false;

  _CodeLineEditingControllerImpl({
    required CodeLines codeLines,
    required this.options,
    this.spanBuilder,
  }) : super(CodeLineEditingValue(codeLines: codeLines)) {
    _cache = _CodeLineEditingCache(this);
  }

  factory _CodeLineEditingControllerImpl.fromText(String? text, [
    CodeLineOptions options = const CodeLineOptions()
  ]) {
    return _CodeLineEditingControllerImpl(
      codeLines: text?.codeLines ?? _kInitialCodeLines,
      options: options
    );
  }

  factory _CodeLineEditingControllerImpl.fromTextAsync(String? text, [
    CodeLineOptions options = const CodeLineOptions()
  ]) {
    final _CodeLineEditingControllerImpl controller = _CodeLineEditingControllerImpl(
      codeLines: _kInitialCodeLines,
      options: options
    );
    if (text != null && text.isNotEmpty) {
      text.codeLinesAsync.then((value) => controller.codeLines = value);
    }
    return controller;
  }

  @override
  set value(CodeLineEditingValue value) {
    _preValue = super.value;
    // 非纵向移动引起的文本或选区变化意味着本次纵向移动序列结束
    if (!_movingVertically &&
        (value.selection != super.value.selection || value.codeLines != super.value.codeLines)) {
      _verticalDesiredDx = null;
    }
    super.value = value;
  }

  @override
  set codeLines(CodeLines newCodeLines) {
    value = value.copyWith(
      codeLines: newCodeLines.isEmpty ? _kInitialCodeLines : newCodeLines
    );
  }

  @override
  set selection(CodeLineSelection newSelection) {
    value = value.copyWith(
      selection: newSelection
    );
  }

  @override
  set composing(TextRange newComposing) {
    value = value.copyWith(
      composing: newComposing
    );
  }

  TextLineBreak get lineBreak => options.lineBreak;

  String get indent => options.indent;

  @override
  CodeLineEditingValue? get preValue => _preValue;

  @override
  CodeLines get codeLines => value.codeLines;

  @override
  CodeLineSelection get selection => value.selection;

  @override
  TextRange get composing => value.composing;

  @override
  CodeLine get baseLine => codeLines[selection.baseIndex];

  @override
  CodeLine get extentLine => codeLines[selection.extentIndex];

  @override
  CodeLine get startLine => codeLines[selection.startIndex];

  @override
  CodeLine get endLine => codeLines[selection.endIndex];

  @override
  bool get isComposing => composing.end > composing.start;

  @override
  String get text => codeLines.asString(lineBreak);

  @override
  String get selectedText {
    final StringBuffer sb = StringBuffer();
    if (selection.isSameLine) {
      sb.write(startLine.substring(selection.startOffset, selection.endOffset));
    } else {
      for (int i = selection.startIndex; i <= selection.endIndex; i++) {
        final CodeLine codeLine = codeLines[i];
        if (i == selection.startIndex) {
          if (codeLine.chunkParent) {
            sb.write(codeLine.asString(selection.startOffset, lineBreak));
          } else {
            sb.write(codeLine.substring(selection.startOffset));
          }
        } else if (i == selection.endIndex) {
          sb.write(codeLine.substring(0, selection.endOffset));
        } else {
          sb.write(codeLine.asString(0, lineBreak));
        }
        if (i < selection.endIndex) {
          sb.write(lineBreak.value);
        }
      }
    }
    return sb.toString();
  }

  @override
  int get lineCount => codeLines.lineCount;

  @override
  CodeLineSelection get unfoldLineSelection {
    final int baseRawIndex;
    final int extentRawIndex;
    if (selection.isSameLine) {
      baseRawIndex = extentRawIndex = index2lineIndex(selection.baseIndex);
    } else {
      baseRawIndex = index2lineIndex(selection.baseIndex);
      extentRawIndex = index2lineIndex(selection.extentIndex);
    }
    return selection.copyWith(
      baseIndex: baseRawIndex,
      extentIndex: extentRawIndex
    );
  }

  @override
  bool get isEmpty => codeLines == _kInitialCodeLines;

  @override
  bool get isAllSelected => selection.start.index == 0 && selection.start.offset == 0 &&
    selection.end.index == codeLines.length - 1 && selection.end.offset == codeLines.last.length;

  @override
  bool get canUndo => _cache.canUndo;

  @override
  bool get canRedo => _cache.canRedo;

  @override
  set text(String value) {
    runRevocableOp(() {
      this.value = CodeLineEditingValue(
        codeLines: value.codeLines
      );
    });
  }

  @override
  set textAsync(String value) {
    value.codeLinesAsync.then((value) {
      runRevocableOp(() {
        this.value = CodeLineEditingValue(
          codeLines: value
        );
      });
    }).onError((error, stackTrace) {
      // Should not happen
    });
  }

  @override
  void bindEditor(GlobalKey key) {
    _editorKey = key;
  }

  @override
  void edit(TextEditingValue newValue) {
    if (newValue.text.isMultiline) {
      final String replacement;
      final String beforeText = _codeTextBefore(selection.start);
      final String endText = _codeTextAfter(selection.end);
      if (beforeText.isNotEmpty && !newValue.text.startsWith(beforeText)) {
        replacement = newValue.text;
      } else if (endText.isNotEmpty && !newValue.text.endsWith(endText)) {
        replacement = newValue.text;
      } else {
        replacement = newValue.text.substring(beforeText.length, newValue.text.length - endText.length);
      }
      _replaceRange(replacement);
      return;
    }
    final CodeLines newCodeLines;
    final TextSelection newSelection;
    final TextRange newComposing;
    // FIXME: large list operation is very very slow
    if (selection.isSameLine) {
      if (startLine.text == newValue.text) {
        newCodeLines = codeLines;
      } else {
        newCodeLines = CodeLines.from(codeLines);
        newCodeLines[selection.startIndex] = startLine.copyWith(
          text: newValue.text
        );
      }
      newSelection = newValue.selection;
      newComposing = newValue.composing;
    } else if (selection.baseIndex < selection.extentIndex) {
      newCodeLines = codeLines.sublines(0, selection.startIndex);
      newCodeLines.add(endLine.copyWith(
        text: newValue.text + endLine.substring(selection.endOffset)
      ));
      if (selection.endIndex + 1 < codeLines.length) {
        newCodeLines.addFrom(codeLines, selection.endIndex + 1);
      }
      newSelection = newValue.selection;
      newComposing = newValue.composing;
    } else {
      newCodeLines = codeLines.sublines(0, selection.startIndex);
      newCodeLines.add(endLine.copyWith(
        text: startLine.substring(0, selection.startOffset) + newValue.text
      ));
      if (selection.endIndex + 1 < codeLines.length) {
        newCodeLines.addFrom(codeLines, selection.endIndex + 1);
      }
      newSelection = TextSelection.collapsed(
        offset: selection.startOffset + newValue.selection.baseOffset
      );
      if (newValue.composing.isValid) {
        newComposing = TextRange(
          start: selection.startOffset + newValue.composing.start,
          end: selection.startOffset + newValue.composing.end,
        );
      } else {
        newComposing = newValue.composing;
      }
    }
    // 一条撤销记录对应一次输入动作：输入法一次组合（含提交）算一次，
    // 光标连续且间隔很短的同类击键也算一次，其余情况都另起记录
    final bool composing = newValue.composing.isValid && !newValue.composing.isCollapsed;
    final bool textChanged = !selection.isSameLine || startLine.text != newValue.text;
    // 折叠光标下的删除：输入法退格表现为镜像文本变短
    final bool deleting = textChanged &&
        !composing &&
        selection.isCollapsed &&
        selection.isSameLine &&
        newValue.selection.isCollapsed &&
        newValue.text.length < startLine.text.length;
    final DateTime now = DateTime.now();
    if (textChanged && !_preEditComposing) {
      // 连续的直接击键或连续的折叠光标删除都并入上一条记录
      final bool continuous = deleting
          ? _isContinuousDelete(selection, now)
          : (!composing &&
              _preEditTypingTime != null &&
              now.difference(_preEditTypingTime!) <= _kTypingRecordInterval &&
              _preEditCaretIndex == selection.startIndex &&
              _preEditCaretOffset == selection.startOffset);
      if (!continuous) {
        _cache.markNewRecord(true, collapsedDeletion: deleting);
      }
    }
    // 记录本次动作状态，供下一次判断是否属于同一次输入
    if (deleting) {
      // 删除结束后的光标位置，供下一次删除判断是否与本次相连
      _recordDelete(selection.startIndex, newSelection.extentOffset, now);
      // 删除动作结束后的直接键入另起记录
      _preEditTypingTime = null;
    } else if (composing || _preEditComposing) {
      // 输入法组合（含提交）不与直接击键合并
      _preEditTypingTime = null;
    } else if (textChanged && selection.isSameLine) {
      _preEditTypingTime = now;
      _preEditCaretIndex = selection.startIndex;
      _preEditCaretOffset = newSelection.extentOffset;
    }
    _preEditComposing = composing;
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: CodeLineSelection.fromTextSelection(
        index: selection.startIndex,
        selection: newSelection,
      ),
      composing: newComposing
    );
    _cache.markNewRecord(false);
    makeCursorCenterIfInvisible();
  }

  @override
  void selectLine(int index) {
    selectLines(index, index);
  }

  @override
  void selectLines(int base, int extent) {
    final int start = min(base, extent);
    final int end = max(base, extent);
    if (start < 0 || end >= codeLines.length) {
      return;
    }
    selection = selection.copyWith(
      baseIndex: base,
      baseOffset: base > extent ? codeLines[end].length : 0,
      extentIndex: extent,
      extentOffset: base > extent ? 0 : codeLines[end].length,
    );
    makeCursorCenterIfInvisible();
  }

  @override
  void selectAll() {
    selection = CodeLineSelection(
      baseIndex: 0,
      baseOffset: 0,
      extentIndex: codeLines.length - 1,
      extentOffset: codeLines.last.length
    );
  }

  @override
  void cancelSelection() {
    if (!selection.isCollapsed) {
      selection = CodeLineSelection.fromPosition(
        position: selection.extent
      );
      makeCursorCenterIfInvisible();
    }
  }

  @override
  void moveSelectionLinesUp() {
    runRevocableOp(_moveSelectionLinesUp);
  }

  @override
  void moveSelectionLinesDown() {
    runRevocableOp(_moveSelectionLinesDown);
  }

  /// 纵向移动光标或选区端点
  ///
  /// 首次移动时记录当前横向像素坐标，并在整个连续纵向移动过程中保持：
  /// 目标行字符长度不足时落到行末，长度足够时落到对应位置。
  void _moveVertically(AxisDirection direction, {bool extend = false}) {
    final CodeLinePosition current = extend ? selection.extent : selection.start;
    final double? desiredDx = _verticalDesiredDx ?? _render?.caretDxOf(current);
    _verticalDesiredDx = desiredDx;
    _movingVertically = true;
    try {
      final CodeLinePosition? position = direction == AxisDirection.up
          ? _render?.getUpPosition(current, preferredDx: desiredDx)
          : _render?.getDownPosition(current, preferredDx: desiredDx);
      if (position != null) {
        selection = extend
            ? selection.copyWith(
                extentIndex: position.index,
                extentOffset: position.offset,
                extentAffinity: position.affinity
              )
            : CodeLineSelection.fromPosition(position: position);
        return;
      }
      // 排版尚未就绪时退化为逐行移动，行内偏移取目标行长度与当前偏移的较小者
      final CodeLinePosition anchor = extend || direction == AxisDirection.up ? current : selection.end;
      final int index;
      final int offset;
      if (direction == AxisDirection.up) {
        if (anchor.index == 0) {
          index = 0;
          offset = 0;
        } else {
          index = anchor.index - 1;
          offset = min(codeLines[index].length, anchor.offset);
        }
      } else {
        if (anchor.index == codeLines.length - 1) {
          index = codeLines.length - 1;
          offset = codeLines.last.length;
        } else {
          index = anchor.index + 1;
          offset = min(codeLines[index].length, anchor.offset);
        }
      }
      selection = extend
          ? selection.copyWith(
              extentIndex: index,
              extentOffset: offset
            )
          : CodeLineSelection.collapsed(
              index: index,
              offset: offset
            );
    } finally {
      _movingVertically = false;
    }
  }

  @override
  void moveCursor(AxisDirection direction) {
    switch (direction) {
      case AxisDirection.left:
        if (!selection.isCollapsed) {
          selection = CodeLineSelection.fromPosition(
            position: selection.start
          );
        } else if (selection.extentIndex != 0 || selection.extentOffset != 0) {
          if (selection.baseAffinity != selection.extentAffinity) {
            selection = selection.copyWith(
              baseAffinity: TextAffinity.upstream,
              extentAffinity: TextAffinity.upstream
            );
          } else {
            final int index;
            final int offset;
            if (selection.extentOffset == 0) {
              index = selection.extentIndex - 1;
              offset = codeLines[index].length;
            } else {
              index = selection.extentIndex;
              // Skip 1 character to left
              offset = codeLines[index].substring(0, selection.extentOffset).characters.skipLast(1).string.length;
            }
            selection = CodeLineSelection.collapsed(
              index: index,
              offset: offset,
              affinity: TextAffinity.downstream,
            );
          }
        }
        break;
      case AxisDirection.right:
        if (!selection.isCollapsed) {
          selection = CodeLineSelection.fromPosition(
            position: selection.end
          );
        } else if (selection.extentIndex != codeLines.length - 1 || selection.extentOffset != codeLines.last.length) {
          if (selection.baseAffinity != selection.extentAffinity) {
            selection = selection.copyWith(
              baseAffinity: TextAffinity.downstream,
              extentAffinity: TextAffinity.downstream
            );
          } else {
            final int index;
            final int offset;
            if (selection.extentOffset == extentLine.length){
              index = selection.extentIndex + 1;
              offset = 0;
            } else {
              index = selection.extentIndex;
              // Skip 1 character to right
              offset = selection.extentOffset + codeLines[index].substring(selection.extentOffset).characters.first.length;
            }
            selection = CodeLineSelection.collapsed(
              index: index,
              offset: offset,
              affinity: TextAffinity.upstream,
            );
          }
        }
        break;
      case AxisDirection.up:
      case AxisDirection.down:
        _moveVertically(direction);
        break;
    }
    makeCursorVisible();
  }

  @override
  void moveCursorToLineStart() {
    final String current = extentLine.text;
    final int prefixWhitespaceCount = _prefixWhitespaceCount(current);
    final int offset;
    if (selection.extentOffset == 0) {
      offset = prefixWhitespaceCount;
    } else {
      if (selection.extentOffset == prefixWhitespaceCount) {
        offset = 0;
      } else {
        offset = prefixWhitespaceCount;
      }
    }
    selection = CodeLineSelection.collapsed(
      index: selection.extentIndex,
      offset: offset
    );
    makeCursorVisible();
  }

  @override
  void moveCursorToLineEnd() {
    selection = CodeLineSelection.collapsed(
      index: selection.extentIndex,
      offset: extentLine.length
    );
    makeCursorVisible();
  }

  @override
  void moveCursorToPageStart() {
    selection = const CodeLineSelection.collapsed(
      index: 0,
      offset: 0
    );
    makeCursorVisible();
  }

  @override
  void moveCursorToPageEnd() {
    selection = CodeLineSelection.collapsed(
      index: codeLines.length - 1,
      offset: codeLines.last.length
    );
    makeCursorVisible();
  }

  @override
  void moveCursorToPageUp() {
    // TODO
  }

  @override
  void moveCursorToPageDown() {
    // TODO
  }

  @override
  void moveCursorToWordBoundaryBackward() {
    if (selection.extentOffset == 0) {
      final int newIndex = selection.extentIndex - 1;

      if (newIndex < 0) {
        return;
      }

      selection = CodeLineSelection.collapsed(
        index: newIndex,
        offset: codeLines[newIndex].length,
      );
      makeCursorVisible();
    }

    final String current = extentLine.text;

    if (current.isEmpty) {
      return;
    }

    int offset = selection.extentOffset - 1;

    while (offset > 0) {
      if (current.codeUnitAt(offset) == _kUnitCodeWhitespace) {
        offset--;
      } else {
        break;
      }
    }

    final int codeUnit = current.codeUnitAt(offset);
    bool isBeforeAlphanumeric = _isAlphanumeric(codeUnit);
    int i = offset - 1;

    while (i > 0) {
      bool isCurrentAlphanumeric = _isAlphanumeric(current.codeUnitAt(i));

      if (isBeforeAlphanumeric != isCurrentAlphanumeric) {
        break;
      }

      isBeforeAlphanumeric = isCurrentAlphanumeric;
      i--;
    }

    if (i <= 0) {
      i = 0;
    } else {
      i++;
    }

    selection = CodeLineSelection.collapsed(
      index: selection.extentIndex,
      offset: i,
    );
    makeCursorVisible();
  }

  @override
  void moveCursorToWordBoundaryForward() {
    if (selection.extentOffset == extentLine.text.length) {
      final int newIndex = selection.extentIndex + 1;

      if (newIndex >= codeLines.length) {
        return;
      }

      selection = CodeLineSelection.collapsed(
        index: newIndex,
        offset: 0,
      );
      makeCursorVisible();
    }

    final String current = extentLine.text;

    if (current.isEmpty) {
      return;
    }

    int offset = selection.extentOffset;

    while (offset < current.length) {
      if (current.codeUnitAt(offset) == _kUnitCodeWhitespace) {
        offset++;
      } else {
        break;
      }
    }

    final int codeUnit = current.codeUnitAt(offset);
    bool isBeforeAlphanumeric = _isAlphanumeric(codeUnit);
    int i = offset + 1;

    while (i < current.length) {
      bool isCurrentAlphanumeric = _isAlphanumeric(current.codeUnitAt(i));

      if (isBeforeAlphanumeric != isCurrentAlphanumeric) {
        break;
      }

      isBeforeAlphanumeric = isCurrentAlphanumeric;
      i++;
    }

    selection = CodeLineSelection.collapsed(
      index: selection.extentIndex,
      offset: i,
    );
    makeCursorVisible();
  }

  @override
  void extendSelection(AxisDirection direction) {
    switch (direction) {
      case AxisDirection.left:
        if (selection.extentIndex != 0 || selection.extentOffset != 0) {
          final int index;
          final int offset;
          if (selection.extentOffset == 0) {
            index = selection.extentIndex - 1;
            offset = codeLines[index].length;
          } else {
            index = selection.extentIndex;
            final Characters characters = extentLine.substring(0, selection.extentOffset).characters;
            offset = selection.extentOffset - characters.takeLast(1).first.length;
          }
          selection = selection.copyWith(
            extentIndex: index,
            extentOffset: offset,
            extentAffinity: TextAffinity.downstream
          );
        }
        break;
      case AxisDirection.right:
        if (selection.extentIndex != codeLines.length - 1 || selection.extentOffset != codeLines.last.length) {
          final int index;
          final int offset;
          if (selection.extentOffset == extentLine.length){
            index = selection.extentIndex + 1;
            offset = 0;
          } else {
            final Characters characters = extentLine.substring(selection.extentOffset).characters;
            index = selection.extentIndex;
            offset = selection.extentOffset + characters.elementAt(0).length;
          }
          selection = selection.copyWith(
            extentIndex: index,
            extentOffset: offset,
            extentAffinity: TextAffinity.upstream
          );
        }
        break;
      case AxisDirection.up:
      case AxisDirection.down:
        _moveVertically(direction, extend: true);
        break;
    }
    makeCursorVisible();
  }

  @override
  void extendSelectionToLineStart() {
    selection = selection.copyWith(
      extentOffset: 0
    );
    makeCursorVisible();
  }

  @override
  void extendSelectionToLineEnd() {
    selection = selection.copyWith(
      extentIndex: selection.extentIndex,
      extentOffset: extentLine.length
    );
    makeCursorVisible();
  }

  @override
  void extendSelectionToPageStart() {
    selection = selection.copyWith(
      extentIndex: 0,
      extentOffset: 0
    );
    makeCursorVisible();
  }

  @override
  void extendSelectionToPageEnd() {
    selection = selection.copyWith(
      extentIndex: codeLines.length - 1,
      extentOffset: codeLines.last.length
    );
    makeCursorVisible();
  }

  @override
  void extendSelectionToWordBoundaryForward() {
    if (selection.extentOffset == 0) {
      final int newIndex = selection.extentIndex - 1;

      if (newIndex < 0) {
        return;
      }

      selection = selection.copyWith(
        extentIndex: newIndex,
        extentOffset: codeLines[newIndex].length,
      );
      makeCursorVisible();
    }

    final String current = extentLine.text;

    if (current.isEmpty) {
      return;
    }

    int offset = selection.extentOffset - 1;

    while (offset > 0) {
      if (current.codeUnitAt(offset) == _kUnitCodeWhitespace) {
        offset--;
      } else {
        break;
      }
    }

    final int codeUnit = current.codeUnitAt(offset);
    bool isBeforeAlphanumeric = _isAlphanumeric(codeUnit);
    int i = offset - 1;

    while (i > 0) {
      bool isCurrentAlphanumeric = _isAlphanumeric(current.codeUnitAt(i));

      if (isBeforeAlphanumeric != isCurrentAlphanumeric) {
        break;
      }

      isBeforeAlphanumeric = isCurrentAlphanumeric;
      i--;
    }

    if (i <= 0) {
      i = 0;
    } else {
      i++;
    }

    selection = selection.copyWith(
      extentIndex: selection.extentIndex,
      extentOffset: i,
    );
    makeCursorVisible();
  }

  @override
  void extendSelectionToWordBoundaryBackward() {
    if (selection.extentOffset == extentLine.text.length) {
      final int newIndex = selection.extentIndex + 1;

      if (newIndex >= codeLines.length) {
        return;
      }

      selection = selection.copyWith(
        extentIndex: newIndex,
        extentOffset: 0,
      );
      makeCursorVisible();
    }

    final String current = extentLine.text;

    if (current.isEmpty) {
      return;
    }

    int offset = selection.extentOffset;

    while (offset < current.length) {
      if (current.codeUnitAt(offset) == _kUnitCodeWhitespace) {
        offset++;
      } else {
        break;
      }
    }

    final int codeUnit = current.codeUnitAt(offset);
    bool isBeforeAlphanumeric = _isAlphanumeric(codeUnit);
    int i = offset + 1;

    while (i < current.length) {
      bool isCurrentAlphanumeric = _isAlphanumeric(current.codeUnitAt(i));

      if (isBeforeAlphanumeric != isCurrentAlphanumeric) {
        break;
      }

      isBeforeAlphanumeric = isCurrentAlphanumeric;
      i++;
    }

    selection = selection.copyWith(
      extentIndex: selection.extentIndex,
      extentOffset: i,
    );
    makeCursorVisible();
  }

  @override
  void deleteLineForward() {
    runRevocableOp(_deleteLineForward);
  }

  @override
  void deleteLineBackward() {
    runRevocableOp(_deleteLineBackward);
  }

  @override
  void deleteSelectionLines([bool keepExtentOffset = true]) {
    runRevocableOp(() {
      _deleteSelectionLines(keepExtentOffset);
    });
  }

  @override
  void deleteSelection() {
    runRevocableOp(_deleteSelection);
  }

  @override
  void deleteBackward() {
    _runDeleteOp(_deleteBackward);
  }

  @override
  void deleteForward() {
    _runDeleteOp(_deleteForward);
  }

  @override
  void deleteWordBackward() {
    runRevocableOp(_deleteWordBackward);
  }

  @override
  void deleteWordForward() {
    runRevocableOp(_deleteWordForward);
  }

  @override
  void applyNewLine() {
    runRevocableOp(_applyNewLine);
  }

  @override
  void applyIndent() {
    runRevocableOp(_applyIndent);
  }

  @override
  void applyOutdent() {
    runRevocableOp(_applyOutdent);
  }

  @override
  void transposeCharacters() {
    runRevocableOp(_transposeCharacters);
  }

  @override
  void replaceSelection(String replacement, [CodeLineSelection? range]) {
    runRevocableOp(() {
      _replaceRange(replacement, range);
    });
  }

  @override
  void replaceAll(Pattern pattern, String replacement) {
    runRevocableOp(() {
      _replaceAll(pattern, replacement);
    });
  }

  @override
  void undo() => _cache.undo();

  @override
  void redo() => _cache.redo();

  @override
  Future<void> copy() {
    if (selection.isCollapsed) {
      return Clipboard.setData(ClipboardData(text: extentLine.text + lineBreak.value));
    } else {
      return Clipboard.setData(ClipboardData(text: selectedText));
    }
  }

  @override
  void cut() {
    copy();
    if (selection.isCollapsed) {
      deleteSelectionLines(true);
    } else {
      deleteSelection();
    }
  }

  @override
  void paste() {
    Clipboard.getData(Clipboard.kTextPlain).then((data) {
      final String? text = data?.text;
      if (text == null || text.isEmpty) {
        return;
      }
      replaceSelection(text);
    });
  }

  @override
  void collapseChunk(int start, int end) {
    if (start < 0 || start >= codeLines.length || end <= start + 1 || end > codeLines.length) {
      return;
    }
    if (codeLines[start].chunkParent) {
      return;
    }
    final CodeLines newCodeLines = codeLines.sublines(0, start);
    newCodeLines.add(codeLines[start].copyWith(
      chunks: codeLines.sublines(start + 1, end).toList()
    ));
    if (end < codeLines.length) {
      newCodeLines.addFrom(codeLines, end);
    }
    final int newStartIndex;
    final int newStartOffset;
    if (selection.startIndex <= start) {
      newStartIndex = selection.startIndex;
      newStartOffset = selection.startOffset;
    } else if (selection.startIndex < end) {
      newStartIndex = start;
      newStartOffset = codeLines[start].text.length;
    } else {
      newStartIndex = selection.startIndex - (end - start - 1);
      newStartOffset = selection.startOffset;
    }
    final int newEndIndex;
    final int newEndOffset;
    if (selection.endIndex <= start) {
      newEndIndex = selection.endIndex;
      newEndOffset = selection.endOffset;
    } else if (selection.endIndex < end) {
      newEndIndex = start;
      newEndOffset = codeLines[start].text.length;
    } else {
      newEndIndex = selection.endIndex - (end - start - 1);
      newEndOffset = selection.endOffset;
    }
    final CodeLineSelection newSelection;
    if (selection.baseIndex < selection.extentIndex) {
      newSelection = selection.copyWith(
        baseIndex: newStartIndex,
        baseOffset: newStartOffset,
        extentIndex: newEndIndex,
        extentOffset: newEndOffset
      );
    } else {
      newSelection = selection.copyWith(
        baseIndex: newEndIndex,
        baseOffset: newEndOffset,
        extentIndex: newStartIndex,
        extentOffset: newStartOffset
      );
    }
    final TextRange newComposing;
    if (selection.baseIndex > start && selection.baseIndex < end) {
      newComposing = TextRange.empty;
    } else {
      newComposing = composing;
    }
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: newSelection,
      composing: newComposing
    );
  }

  @override
  void expandChunk(int index) {
    if (!codeLines[index].chunkParent) {
      return;
    }
    final CodeLines newCodeLines = codeLines.sublines(0, index);
    newCodeLines.add(codeLines[index].copyWith(
      chunks: const []
    ));
    final List<CodeLine> collapsedChunks = codeLines[index].chunks;
    newCodeLines.addAll(collapsedChunks);
    if (index + 1 < codeLines.length) {
      newCodeLines.addFrom(codeLines, index + 1);
    }
    final CodeLineSelection newSelection;
    if (selection.endIndex <= index) {
      newSelection = selection;
    } else if (selection.startIndex <= index) {
      if (selection.baseIndex < selection.extentIndex) {
        newSelection = selection.copyWith(
          extentIndex: selection.extentIndex + collapsedChunks.length
        );
      } else {
        newSelection = selection.copyWith(
          baseIndex: selection.baseIndex + collapsedChunks.length
        );
      }
    } else {
      newSelection = selection.copyWith(
        baseIndex: selection.baseIndex + collapsedChunks.length,
        extentIndex: selection.extentIndex + collapsedChunks.length
      );
    }
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: newSelection,
    );
  }

  @override
  void clearComposing() {
    value = value.copyWith(
      composing: TextRange.empty
    );
  }

  @override
  void clearHistory() {
    _cache.clear();
  }

  @override
  int index2lineIndex(int index) => codeLines.index2lineIndex(index);

  @override
  CodeLineIndex lineIndex2Index(int lineIndex) => codeLines.lineIndex2Index(lineIndex);

  @override
  void makeCursorCenterIfInvisible() {
    _render?.makePositionCenterIfInvisible(selection.extent);
  }

  @override
  void makeCursorVisible() {
    _render?.makePositionVisible(selection.extent);
  }

  @override
  void makePositionCenterIfInvisible(CodeLinePosition position) {
    _render?.makePositionCenterIfInvisible(position);
  }

  @override
  void makePositionVisible(CodeLinePosition position) {
    _render?.makePositionVisible(position);
  }

  @override
  void forceRepaint() {
    _render?.forceRepaint();
  }

  @override
  void runRevocableOp(VoidCallback op) {
    _runRevocableOp(op);
  }

  /// 在撤销记录中执行一次操作
  ///
  /// [collapsedDeletion] 表示本次操作是折叠光标下的删除（即非选区删除），
  /// 撤销这一条记录时恢复的内容不带选区。
  void _runRevocableOp(VoidCallback op, {bool collapsedDeletion = false}) {
    _cache.markNewRecord(true, collapsedDeletion: collapsedDeletion);
    op();
    _cache.markNewRecord(false);
  }

  @override
  void dispose() {
    _editorKey = null;
    _cache.dispose();
    super.dispose();
  }

  _CodeFieldRender? get _render => _editorKey?.currentContext?.findRenderObject() as _CodeFieldRender?;

  bool _isAlphanumeric(int codeUnit) {
    return (codeUnit <= 57 && codeUnit >= 48) ||
        (codeUnit <= 90 && codeUnit >= 65) ||
        (codeUnit <= 122 && codeUnit >= 97);
  }

  void _moveSelectionLinesUp() {
    if (selection.startIndex == 0) {
      return;
    }
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    final CodeLine tmp = codeLines[selection.startIndex - 1];
    for (int i = selection.startIndex; i <= selection.endIndex; i++) {
      newCodeLines[i - 1] = newCodeLines[i];
    }
    newCodeLines[selection.endIndex] = tmp;
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: selection.copyWith(
        baseIndex: selection.baseIndex - 1,
        extentIndex: selection.extentIndex - 1,
      )
    );
    makeCursorCenterIfInvisible();
  }

  void _moveSelectionLinesDown() {
    if (selection.endIndex == codeLines.length - 1) {
      return;
    }
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    final CodeLine tmp = codeLines[selection.endIndex + 1];
    for (int i = selection.endIndex; i >= selection.startIndex; i--) {
      newCodeLines[i + 1] = newCodeLines[i];
    }
    newCodeLines[selection.startIndex] = tmp;
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: selection.copyWith(
        baseIndex: selection.baseIndex + 1,
        extentIndex: selection.extentIndex + 1,
      )
    );
    makeCursorCenterIfInvisible();
  }

  void _deleteLineForward() {
    if (!selection.isCollapsed) {
      _deleteForward();
      return;
    }
    if (selection.extentOffset >= extentLine.length) {
      _deleteForward();
      return;
    }
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    newCodeLines[selection.extentIndex] = extentLine.copyWith(
      text: _codeTextBefore(selection.extent)
    );
    value = value.copyWith(
      codeLines: newCodeLines,
    );
    makeCursorVisible();
  }

  void _deleteLineBackward() {
    if (!selection.isCollapsed) {
      _deleteBackward();
      return;
    }
    if (selection.extentOffset == 0) {
      _deleteBackward();
      return;
    }
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    newCodeLines[selection.extentIndex] = extentLine.copyWith(
      text: _codeTextAfter(selection.extent)
    );
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: selection.extentIndex,
        offset: 0,
      ),
    );
    makeCursorVisible();
  }

  void _deleteSelectionLines([bool keepExtentOffset = true]) {
    if (codeLines.equals(_kInitialCodeLines)) {
      return;
    }
    final CodeLines newCodeLines = codeLines.sublines(0, selection.startIndex);
    if (selection.endIndex + 1 < codeLines.length) {
      newCodeLines.addFrom(codeLines, selection.endIndex + 1);
    }
    if (newCodeLines.isEmpty) {
      newCodeLines.add(CodeLine.empty);
    }
    final int index = min(selection.startIndex, newCodeLines.length - 1);
    final int offset;
    if (keepExtentOffset) {
       offset = min(newCodeLines[index].length, selection.extentOffset);
    } else {
      offset = 0;
    }
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: index,
        offset: offset
      ),
    );
    makeCursorCenterIfInvisible();
  }

  void _deleteSelection() {
    if (selection.isCollapsed) {
      return;
    }
    final CodeLines newCodeLines = codeLines.sublines(0, selection.startIndex);
    final CodeLine after = _codeLineAfter(selection.end);
    newCodeLines.add(after.copyWith(
      text: _codeTextBefore(selection.start) + after.text,
    ));
    if (selection.endIndex + 1 < codeLines.length) {
      newCodeLines.addFrom(codeLines, selection.endIndex + 1);
    }
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: selection.startIndex,
        offset: selection.startOffset,
        affinity: selection.start.affinity
      )
    );
    makeCursorCenterIfInvisible();
  }

  void _deleteBackward() {
    if (selection.isCollapsed) {
      if (selection.baseIndex == 0 && selection.baseOffset == 0) {
        // At the start position of page, nothing to delete
        return;
      }
      if (selection.baseOffset == 0) {
        // Delete this line and merge into the previous line
        final CodeLines newCodeLines = codeLines.sublines(0, selection.baseIndex - 1);
        final CodeLine preLine = codeLines[selection.baseIndex - 1];
        if (preLine.chunkParent) {
          // Should expand this chunk
          newCodeLines.add(CodeLine(preLine.text));
          newCodeLines.addAll(preLine.chunks.sublist(0, preLine.chunks.length - 1));
          newCodeLines.add(baseLine.copyWith(
            text: preLine.chunks.last.text + baseLine.text
          ));
          if (selection.baseIndex + 1 < codeLines.length) {
            newCodeLines.addFrom(codeLines, selection.baseIndex + 1);
          }
          value = value.copyWith(
            codeLines: newCodeLines,
            selection: CodeLineSelection.collapsed(
              index: selection.baseIndex + preLine.chunks.length - 1,
              offset: preLine.chunks.last.length,
            )
          );
        } else {
          newCodeLines.add(baseLine.copyWith(
            text: preLine.text + baseLine.text
          ));
          if (selection.baseIndex + 1 < codeLines.length) {
            newCodeLines.addFrom(codeLines, selection.baseIndex + 1);
          }
          value = value.copyWith(
            codeLines: newCodeLines,
            selection: CodeLineSelection.collapsed(
              index: selection.baseIndex - 1,
              offset: preLine.length,
            )
          );
        }
      } else {
        final CodeLines newCodeLines = CodeLines.from(codeLines);
        if (_isWrapedByClosureSymbol(baseLine.text, selection.baseOffset)) {
          // Delete left and right closure symbols at same time, like this:
          // abc{|}123 -> abc123
          newCodeLines[selection.baseIndex] = baseLine.copyWith(
            text: baseLine.substring(0, selection.baseOffset - 1) + baseLine.substring(selection.baseOffset + 1)
          );
          value = value.copyWith(
            codeLines: newCodeLines,
            selection: CodeLineSelection.collapsed(
              index: selection.baseIndex,
              offset: selection.baseOffset - 1
            )
          );
        } else {
          String backward = _codeTextBefore(selection.base);
          if (_isMultipleIndent(backward)) {
            // Delete a indent
            backward = backward.substring(indent.length, backward.length);
          } else if (backward.isNotEmpty) {
            // Delete the previous character normally
            final Characters characters = backward.characters;
            backward = characters.skipLast(1).string;
          }
          newCodeLines[selection.baseIndex] = baseLine.copyWith(
            text: backward + baseLine.substring(selection.baseOffset)
          );
          value = value.copyWith(
            codeLines: newCodeLines,
            selection: CodeLineSelection.collapsed(
              index: selection.baseIndex,
              offset: backward.length
            )
          );
        }
      }
    } else {
      _deleteSelection();
    }
    makeCursorCenterIfInvisible();
  }

  void _deleteForward() {
    if (selection.isCollapsed) {
      if (selection.extentIndex == codeLines.length - 1 && selection.extentOffset == codeLines.last.length) {
        // At the end position of page, nothing to delete
        return;
      }
      if (selection.extentOffset == extentLine.length) {
        // Delete next line and merge into the current line
        final CodeLines newCodeLines = codeLines.sublines(0, selection.extentIndex);
        if (extentLine.chunkParent) {
          final CodeLine nextLine = extentLine.chunks.first;
          // Should expand this chunk
          newCodeLines.add(nextLine.copyWith(
            text: extentLine.text + nextLine.text
          ));
          newCodeLines.addAll(extentLine.chunks.sublist(1));
          if (selection.extentIndex + 1 < codeLines.length) {
            newCodeLines.addFrom(codeLines, selection.extentIndex + 1);
          }
        } else {
          newCodeLines.add(codeLines[selection.extentIndex + 1].copyWith(
            text: extentLine.text + codeLines[selection.extentIndex + 1].text
          ));
          if (selection.extentIndex + 2 < codeLines.length) {
            newCodeLines.addFrom(codeLines, selection.extentIndex + 2);
          }
        }
        value = value.copyWith(
          codeLines: newCodeLines,
          selection: CodeLineSelection.collapsed(
            index: selection.extentIndex,
            offset: extentLine.length,
          )
        );
      } else {
        final CodeLines newCodeLines = CodeLines.from(codeLines);
        String forward = _codeTextAfter(selection.extent);
        final int indentSizeInForward = _prefixWhitespaceCount(forward);
        if (indentSizeInForward > 0 && indentSizeInForward % indent.length == 0) {
          forward = forward.substring(indent.length);
        } else {
          // Delete the next character normally
          final Characters characters = forward.characters;
          forward = characters.skip(1).string;
        }
        newCodeLines[selection.extentIndex] = extentLine.copyWith(
          text: _codeTextBefore(selection.extent) + forward
        );
        value = value.copyWith(
          codeLines: newCodeLines,
          selection: CodeLineSelection.collapsed(
            index: selection.extentIndex,
            offset: selection.extentOffset
          )
        );
      }
    } else {
      _deleteSelection();
    }
    makeCursorCenterIfInvisible();
  }

  /// 执行一次单字删除动作
  ///
  /// [op] 为具体的删除逻辑。光标相连且间隔不超过 [_kTypingRecordInterval]
  /// 的连续单字删除属于同一次删除动作，合并为一条撤销记录；
  /// 删除选区或与上一次删除不相连时另起记录。
  void _runDeleteOp(VoidCallback op) {
    final CodeLineSelection before = selection;
    final DateTime now = DateTime.now();
    if (before.isCollapsed && _isContinuousDelete(before, now)) {
      op();
    } else {
      _runRevocableOp(op, collapsedDeletion: before.isCollapsed);
    }
    if (before.isCollapsed) {
      // 记录删除结束后的光标，供下一次删除判断是否与本次相连
      _recordDelete(selection.startIndex, selection.startOffset, now);
    }
    // 一次删除动作结束后，其后的直接键入另起记录
    _preEditTypingTime = null;
  }

  /// 判断本次折叠光标下的删除是否与上一次删除同属一次删除动作
  ///
  /// 上一条撤销记录也须由折叠光标下的删除产生，避免删除选区等
  /// 其它操作被并入单字删除的连续区间。
  bool _isContinuousDelete(CodeLineSelection before, DateTime now) {
    return _cache.currentRecordIsCollapsedDeletion &&
        _preDeleteTime != null &&
        now.difference(_preDeleteTime!) <= _kTypingRecordInterval &&
        _preDeleteCaretIndex == before.startIndex &&
        _preDeleteCaretOffset == before.startOffset;
  }

  /// 记录一次折叠光标下的删除结束后的光标位置
  void _recordDelete(int caretIndex, int caretOffset, DateTime time) {
    _preDeleteTime = time;
    _preDeleteCaretIndex = caretIndex;
    _preDeleteCaretOffset = caretOffset;
  }

  void _deleteWordBackward() {
    if (!selection.isCollapsed) {
      _deleteBackward();
      return;
    }
    if (selection.extentOffset == 0) {
      _deleteBackward();
      return;
    }
    final String current = extentLine.text;
    int offset = selection.extentOffset - 1;
    while (offset > 0) {
      if (current.codeUnitAt(offset) == _kUnitCodeWhitespace) {
        offset--;
      } else {
        break;
      }
    }
    final int codeUnit = current.codeUnitAt(offset);
    bool isBeforeAlphanumeric = _isAlphanumeric(codeUnit);
    int i = offset - 1;
    while (i > 0) {
      bool isCurrentAlphanumeric = _isAlphanumeric(current.codeUnitAt(i));
      if (isBeforeAlphanumeric != isCurrentAlphanumeric) {
        break;
      }
      isBeforeAlphanumeric = isCurrentAlphanumeric;
      i--;
    }
    if (i <= 0) {
      i = 0;
    } else {
      i++;
    }
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    newCodeLines[selection.extentIndex] = extentLine.copyWith(
      text: _codeTextBefore(selection.extent.copyWith(
        offset: i
      )) + _codeTextAfter(selection.extent)
    );
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: selection.extentIndex,
        offset: i,
      ),
    );
    makeCursorVisible();
  }

  void _deleteWordForward() {
    if (!selection.isCollapsed) {
      _deleteForward();
      return;
    }
    if (selection.extentOffset >= extentLine.length) {
      _deleteForward();
      return;
    }
    final String current = extentLine.text;
    if (current.isEmpty) {
      return;
    }
    int offset = selection.extentOffset;
    while (offset < current.length) {
      if (current.codeUnitAt(offset) == _kUnitCodeWhitespace) {
        offset++;
      } else {
        break;
      }
    }
    final int codeUnit = current.codeUnitAt(offset);
    bool isBeforeAlphanumeric = _isAlphanumeric(codeUnit);
    int i = offset + 1;
    while (i < current.length) {
      bool isCurrentAlphanumeric = _isAlphanumeric(current.codeUnitAt(i));
      if (isBeforeAlphanumeric != isCurrentAlphanumeric) {
        break;
      }
      isBeforeAlphanumeric = isCurrentAlphanumeric;
      i++;
    }
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    newCodeLines[selection.extentIndex] = extentLine.copyWith(
      text: _codeTextBefore(selection.extent) + _codeTextAfter(selection.extent.copyWith(
        offset: i
      ))
    );
    value = value.copyWith(
      codeLines: newCodeLines,
    );
    makeCursorVisible();
  }

  void _applyNewLine() {
    final CodeLines newCodeLines = codeLines.sublines(0, selection.startIndex);
    final CodeLine before = _codeLineBefore(selection.start);
    final CodeLine after = _codeLineAfter(selection.end);
    newCodeLines.add(before);
    final String alignIndent = before.substring(0, before.text.indentLength);
    final int offset;
    // If the enter tap in a closure, we should add a new code line inside the closure
    // with an addtional indent.
    // e.g.
    // {|} => {
    //           |
    //        }
    if (_selectionInClosure) {
      newCodeLines.add(CodeLine(alignIndent + indent));
      offset = newCodeLines.last.length;
    } else {
      offset = alignIndent.length;
    }
    // Align the next line's intent with pre code line
    newCodeLines.add(after.copyWith(
      text: alignIndent + after.text
    ));
    if (selection.endIndex + 1 < codeLines.length) {
      newCodeLines.addFrom(codeLines, selection.endIndex + 1);
    }
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: selection.startIndex + 1,
        offset: offset
      ),
    );
    makeCursorCenterIfInvisible();
  }

  void _applyIndent() {
    final CodeLines newCodeLines = CodeLines.from(codeLines);
    if (selection.isSameLine) {
      if (selection.isCollapsed || selection.startOffset != 0 || selection.endOffset != endLine.length) {
        final String textBefore = _codeTextBefore(selection.start);
        final int indentLength = indent.length - textBefore.length % indent.length;
        newCodeLines[selection.extentIndex] = extentLine.copyWith(
          text: textBefore + ' ' * indentLength + _codeTextAfter(selection.end)
        );
        value = value.copyWith(
          codeLines: newCodeLines,
          selection: CodeLineSelection.collapsed(
            index: selection.startIndex,
            offset: selection.startOffset + indentLength
          )
        );
      } else {
        // This whole line is selected, just add the indent
        newCodeLines[selection.extentIndex] = extentLine.copyWith(
          text: _applyTextIndent(extentLine.text)
        );
        value = value.copyWith(
          codeLines: newCodeLines,
          selection: selection.copyWith(
            baseOffset: selection.baseOffset == 0 ? 0 : newCodeLines[selection.baseIndex].length,
            extentOffset: selection.extentOffset == 0 ? 0 : newCodeLines[selection.extentIndex].length
          )
        );
      }
    } else {
      for (int i = selection.startIndex; i <= selection.endIndex; i++) {
        // Do not apply indent to the last line if the offset is 0
        if (i == selection.endIndex && selection.endOffset == 0) {
          continue;
        }
        List<CodeLine> chunks = codeLines[i].chunks;
        if (chunks.isNotEmpty && i != selection.endIndex) {
          // Apply indent to collapsed chunks
          chunks = _applyIndents(chunks);
        }
        newCodeLines[i] = codeLines[i].copyWith(
          text: _applyTextIndent(codeLines[i].text),
          chunks: chunks
        );
      }
      value = value.copyWith(
        codeLines: newCodeLines,
        selection: selection.copyWith(
          baseOffset: _whitespaceCountBefore(baseLine.text, selection.baseOffset) == selection.baseOffset ?
            selection.baseOffset : selection.baseOffset + (newCodeLines[selection.baseIndex].length - baseLine.text.length),
          extentOffset: _whitespaceCountBefore(extentLine.text, selection.extentOffset) == selection.extentOffset ?
            selection.extentOffset : selection.extentOffset + (newCodeLines[selection.extentIndex].length - extentLine.text.length),
        )
      );
    }
    makeCursorCenterIfInvisible();
  }

  void _applyOutdent() {
    final CodeLines newCodeLines;
    if (selection.isSameLine) {
      final CodeLine outdentCodeLine = extentLine.copyWith(
      text: _applyTextOutdent(extentLine.text)
      );
      if (outdentCodeLine == extentLine) {
        // Nothing changed
        return;
      }
      newCodeLines = CodeLines.from(codeLines);
      newCodeLines[selection.extentIndex] = outdentCodeLine;
    } else {
      final CodeLines outdentCodeLines = CodeLines.of([]);
      bool lastSkipped = false;
      for (int i = selection.startIndex; i <= selection.endIndex; i++) {
        // Do not apply outdent to the last line if the offset is 0
        if (i == selection.endIndex && selection.endOffset == 0) {
          lastSkipped = true;
          continue;
        }
        List<CodeLine> chunks = codeLines[i].chunks;
        if (chunks.isNotEmpty && i != selection.endIndex) {
          // Apply indent to collapsed chunks
          chunks = _applyOutdents(chunks);
        }
        outdentCodeLines.add(codeLines[i].copyWith(
          text: _applyTextOutdent(codeLines[i].text),
          chunks: chunks
        ));
      }
      if (outdentCodeLines.equals(codeLines.sublines(selection.startIndex, lastSkipped ? selection.endIndex : selection.endIndex + 1))) {
        // Nothing changed
        return;
      }
      newCodeLines = CodeLines.from(codeLines);
      for (int i = 0; i < outdentCodeLines.length; i++) {
        newCodeLines[i + selection.startIndex] = outdentCodeLines[i];
      }
    }
    // If there are enough whitespace after the selection, we should keep the selection offset.
    final int whitespaceCountAfterBaseLine = max(0, _prefixWhitespaceCount(baseLine.text) - selection.baseOffset);
    final int baseOffset = max(0, selection.baseOffset - max(0, baseLine.length - newCodeLines[selection.baseIndex].length - whitespaceCountAfterBaseLine));
    final int whitespaceCountAfterExtentLine = max(0, _prefixWhitespaceCount(extentLine.text) - selection.extentOffset);
    final int extentOffset = max(0, selection.extentOffset - max(0, extentLine.length - newCodeLines[selection.extentIndex].length - whitespaceCountAfterExtentLine));
    value = value.copyWith(
      codeLines: newCodeLines,
      selection: selection.copyWith(
        baseOffset: baseOffset,
        extentOffset: extentOffset,
      )
    );
    makeCursorCenterIfInvisible();
  }

  void _transposeCharacters() {
    if (!selection.isCollapsed) {
      return;
    }
    if (selection.baseIndex == 0 && selection.baseOffset == 0) {
      return;
    }
    if (selection.baseOffset == 0) {
      final CodeLines newCodeLines;
      final int newOffset;
      final CodeLine preLine = codeLines[selection.baseIndex - 1];
      if (baseLine.length == 0) {
        if (preLine.length == 0) {
          return;
        }
        newCodeLines = CodeLines.from(codeLines);
        final String take = preLine.takeLastCharacter(1);
        newCodeLines[selection.baseIndex - 1] = preLine.copyWith(
          text: preLine.skipLastCharacter(1)
        );
        newCodeLines[selection.baseIndex] = baseLine.copyWith(
          text: take
        );
        newOffset = take.length;
      } else {
        newCodeLines = CodeLines.from(codeLines);
        newCodeLines[selection.baseIndex - 1] = preLine.copyWith(
          text: preLine.text + baseLine.takeCharacter(1)
        );
        newCodeLines[selection.baseIndex] = baseLine.copyWith(
          text: baseLine.skipCharacter(1)
        );
        newOffset = 0;
      }
      value = value.copyWith(
        codeLines: newCodeLines,
        selection: selection.copyWith(
          baseOffset: newOffset,
          extentOffset: newOffset,
        )
      );
    } else if (selection.baseOffset == baseLine.length && baseLine.characterLength == 1) {
      if (selection.baseIndex == 0) {
        return;
      }
      final CodeLine preLine = codeLines[selection.baseIndex - 1];
      final CodeLines newCodeLines = CodeLines.from(codeLines);
      newCodeLines[selection.baseIndex - 1] = preLine.copyWith(
        text: preLine.text + baseLine.text
      );
      newCodeLines[selection.baseIndex] = baseLine.copyWith(
        text: ''
      );
      value = value.copyWith(
        codeLines: newCodeLines,
        selection: selection.copyWith(
          baseOffset: 0,
          extentOffset: 0,
        )
      );
    } else if (selection.baseOffset == baseLine.length) {
      final CodeLines newCodeLines = CodeLines.from(codeLines);
      newCodeLines[selection.baseIndex] = baseLine.copyWith(
        text: baseLine.skipLastCharacter(2) +
          baseLine.takeCharacterAtLastIndex(0) +
          baseLine.takeCharacterAtLastIndex(1)
      );
      value = value.copyWith(
        codeLines: newCodeLines,
      );
    } else {
      final CodeLines newCodeLines = CodeLines.from(codeLines);
      final Characters characters = baseLine.text.characters;
      final int index = baseLine.text.substring(0, selection.baseOffset).characters.length;
      final String start = characters.take(index - 1).string;
      final String right = characters.elementAt(index);
      final String left = characters.elementAt(index - 1);
      final String end = characters.takeLast(characters.length - index - 1).string;
      newCodeLines[selection.baseIndex] = baseLine.copyWith(
        text: start + right + left + end
      );
      value = value.copyWith(
        codeLines: newCodeLines,
        selection: selection.copyWith(
          baseOffset: selection.baseOffset + right.length,
          extentOffset: selection.extentOffset + right.length,
        )
      );
    }
  }

  void _replaceRange(String replacement, [CodeLineSelection? range]) {
    range ??= selection;
    if (replacement.isEmpty && range.isCollapsed) {
      return;
    }
    final List<String> replaceCodeLines = replacement.textLines;
    final CodeLines newCodeLines = codeLines.sublines(0, range.startIndex);
    int index = 0;
    int offset = 0;
    if (replaceCodeLines.length == 1) {
      newCodeLines.add(codeLines[range.endIndex].copyWith(
        text: _codeTextBefore(range.start) + replaceCodeLines.first + _codeTextAfter(range.end)
      ));
      index = range.startIndex;
      offset = range.startOffset + replaceCodeLines.first.length;
    } else {
      for (int i = 0; i < replaceCodeLines.length; i++) {
        final String replaceCodeLine = replaceCodeLines[i];
        if (i == 0) {
          newCodeLines.add(CodeLine(_codeTextBefore(range.start) + replaceCodeLine));
        } else if (i == replaceCodeLines.length - 1) {
          newCodeLines.add(codeLines[range.endIndex].copyWith(
            text: replaceCodeLine + _codeTextAfter(range.end)
          ));
          index = newCodeLines.length - 1;
          offset = replaceCodeLine.length;
        } else {
          newCodeLines.add(CodeLine(replaceCodeLine));
        }
      }
    }
    if (range.endIndex + 1 < codeLines.length) {
      newCodeLines.addFrom(codeLines, range.endIndex + 1);
    }
    value = CodeLineEditingValue(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: index,
        offset: offset,
        affinity: range.extentAffinity
      )
    );
    makeCursorCenterIfInvisible();
  }

  void _replaceAll(Pattern pattern, String replacement) {
    if (pattern is String && pattern.isEmpty) {
      return;
    }
    int extentOffset = selection.extentOffset;
    for (int i = 0; i < selection.extentIndex; i++) {
      extentOffset += codeLines[i].charCount + lineBreak.value.length;
    }
    final String preText = text;
    int delta = 0;
    final String newText = text.replaceAllMapped(pattern, (match) {
      if (match.end <= extentOffset) {
        delta += replacement.length - (match.end - match.start);
      }
      return replacement;
    });
    if (preText == newText) {
      return;
    }
    final CodeLines newCodeLines = newText.codeLines;
    int newExtentIndex = 0;
    int newExtentOffset = 0;
    int start = 0;
    extentOffset += delta;
    final int length = newCodeLines.length;
    for (int i = 0; i < length; i++) {
      final int end = start + newCodeLines[i].charCount + lineBreak.value.length;
      if (extentOffset >= start && extentOffset < end) {
        newExtentIndex = i;
        newExtentOffset = extentOffset - start;
        break;
      }
      start = end;
    }
    value = CodeLineEditingValue(
      codeLines: newCodeLines,
      selection: CodeLineSelection.collapsed(
        index: newExtentIndex,
        offset: newExtentOffset
      )
    );
    makeCursorCenterIfInvisible();
  }

  List<CodeLine> _applyIndents(List<CodeLine> children) {
    if (children.isEmpty) {
      return children;
    }
    final List<CodeLine> newChildren = [];
    for (final CodeLine codeLine in children) {
      newChildren.add(CodeLine(_applyTextIndent(codeLine.text), _applyIndents(codeLine.chunks)));
    }
    return newChildren;
  }

  List<CodeLine> _applyOutdents(List<CodeLine> children) {
    if (children.isEmpty) {
      return children;
    }
    final List<CodeLine> newChildren = [];
    for (final CodeLine codeLine in children) {
      newChildren.add(CodeLine(_applyTextOutdent(codeLine.text), _applyOutdents(codeLine.chunks)));
    }
    return newChildren;
  }

  String _applyTextIndent(String text) {
    // Indent the mod count of whitespace
    final int mod = _prefixWhitespaceCount(text) % indent.length;
    return ' ' * (mod == 0 ? indent.length : mod) + text;
  }

  String _applyTextOutdent(String text) {
    final int index = _prefixWhitespaceCount(text);
    if (index == 0) {
      return text;
    }
    // Outdent the mod count of whitespace
    final int mod = index % indent.length;
    return text.substring(mod == 0 ? indent.length : mod);
  }

  String _codeTextBefore(CodeLinePosition position) {
    return codeLines[position.index].substring(0, position.offset);
  }

  String _codeTextAfter(CodeLinePosition position) {
    return codeLines[position.index].substring(position.offset);
  }

  CodeLine _codeLineBefore(CodeLinePosition position) {
    return CodeLine(_codeTextBefore(position));
  }

  CodeLine _codeLineAfter(CodeLinePosition position) {
    return CodeLine(_codeTextAfter(position), codeLines[position.index].chunks);
  }

  int _prefixWhitespaceCount(String text) {
    int index = 0;
    for (; index < text.length; index++) {
      if (text.codeUnitAt(index) != _kUnitCodeWhitespace) {
        break;
      }
    }
    return index;
  }

  int _whitespaceCountBefore(String text, int offset) {
    int count = 0;
    for (int i = offset - 1; i >= 0; i--) {
      if (text.codeUnitAt(i) != _kUnitCodeWhitespace) {
        break;
      }
      count++;
    }
    return count;
  }

  bool _isWrapedByClosureSymbol(String text, int offset) {
    if (text.isEmpty) {
      return false;
    }
    if (offset - 1 < 0 || offset + 1 > text.length) {
      return false;
    }
    return _kClosureAndQuates.contains(text.substring(offset - 1, offset + 1));
  }

  bool _isMultipleIndent(String text) => text.isNotEmpty && text.length % indent.length == 0
    && _prefixWhitespaceCount(text) == text.length;

  bool get _selectionInClosure {
    int? forwardUnitCode;
    for (int i = selection.startOffset - 1; i >= 0; i--) {
      final int codeUnit = startLine.codeUnitAt(i);
      if (codeUnit == _kUnitCodeWhitespace) {
        continue;
      }
      forwardUnitCode = codeUnit;
      break;
    }
    if (forwardUnitCode == null) {
      return false;
    }
    int? backwardUnitCode;
    for (int i = selection.endOffset; i < endLine.length; i++) {
      final int codeUnit = endLine.codeUnitAt(i);
      if (codeUnit == _kUnitCodeWhitespace) {
        continue;
      }
      backwardUnitCode = codeUnit;
      break;
    }
    if (backwardUnitCode == null) {
      return false;
    }
    return _kClosures.contains(String.fromCharCodes([forwardUnitCode, backwardUnitCode]));
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required int index,
    required TextSpan textSpan,
    required TextStyle style,
  }) {
    return spanBuilder?.call(
      context: context,
      index: index,
      codeLine: codeLines[index],
      textSpan: textSpan,
      style: style
    ) ?? textSpan;
  }

}

class _CodeLineEditingCache {

  final CodeLineEditingController controller;
  late _CodeLineEditingCacheNode _node;
  late bool _markNewRecord;

  /// 当前待记录的操作是否是折叠光标下的删除（即非选区删除）
  bool _markCollapsedDeletion = false;

  /// 下一次编辑操作开始前的选区
  ///
  /// 仅移动光标或调整选区不产生撤销记录，但会决定下一次操作撤销后要还原的位置，
  /// 因此每次选区变化都记录在这里，另起记录时写入新节点。
  CodeLineSelection _pendingSelectionBefore;

  _CodeLineEditingCache(this.controller)
      : _pendingSelectionBefore = controller.value.selection {
    controller.addListener(_onValueChanged);
    _node = _CodeLineEditingCacheNode(
      controller.value,
      selectionBefore: controller.value.selection,
    );
    _markNewRecord = false;
  }

  bool get canUndo => _node.pre != null;

  bool get canRedo => _node.next != null;

  /// 当前撤销记录是否由折叠光标下的删除（即非选区删除）产生
  bool get currentRecordIsCollapsedDeletion => _node.collapsedDeletion;

  /// 回到上一条记录
  ///
  /// 正文取上一条记录的快照；选区取被撤销这条记录开始前的选区，因此操作前的选中范围能够原样恢复。
  /// 折叠光标下的删除例外：此时光标应停在恢复出来的文字末尾。
  void undo() {
    final _CodeLineEditingCacheNode node = _node;
    if (node.pre == null) {
      return;
    }
    final CodeLineEditingValue restored = node.pre!.value;
    final CodeLineSelection selection = node.collapsedDeletion
        ? _collapsedCaretAfterRestore(controller.value.codeLines, restored.codeLines)
        : node.selectionBefore;
    _node = node.pre!;
    controller.value = restored.copyWith(
      selection: selection,
      composing: TextRange.empty,
    );
  }

  /// 前进到下一条记录
  ///
  /// 正文和选区都取下一条记录的快照，即该操作完成时的状态。
  void redo() {
    final _CodeLineEditingCacheNode? node = _node.next;
    if (node == null) {
      return;
    }
    _node = node;
    controller.value = node.value.copyWith(composing: TextRange.empty);
  }

  /// 计算撤销折叠光标下的删除后光标应停留的折叠位置
  ///
  /// 恢复出来的那段文字末尾即删除前的光标所在处，因此把光标放在恢复区域的末端。
  static CodeLineSelection _collapsedCaretAfterRestore(
    CodeLines before,
    CodeLines after,
  ) {
    final String beforeText = _flatText(before);
    final String afterText = _flatText(after);
    final int limit = min(beforeText.length, afterText.length);
    // 恢复区域 = [公共前缀, 去掉公共后缀后的结尾)
    int prefix = 0;
    while (prefix < limit &&
        beforeText.codeUnitAt(prefix) == afterText.codeUnitAt(prefix)) {
      prefix++;
    }
    int suffix = 0;
    while (suffix < limit - prefix &&
        beforeText.codeUnitAt(beforeText.length - suffix - 1) ==
            afterText.codeUnitAt(afterText.length - suffix - 1)) {
      suffix++;
    }
    final int endOffset = afterText.length - suffix;
    if (endOffset <= prefix) {
      return _selectionAtOffset(after, prefix);
    }
    return _selectionAtOffset(after, endOffset);
  }

  /// 把整段正文中的偏移换算为折叠选区（行号与行内偏移）
  static CodeLineSelection _selectionAtOffset(CodeLines codeLines, int offset) {
    int remain = offset;
    for (int i = 0; i < codeLines.length; i++) {
      final int length = codeLines[i].length;
      if (remain <= length) {
        return CodeLineSelection.collapsed(index: i, offset: remain);
      }
      remain -= length + 1;
    }
    final int last = codeLines.length - 1;
    return CodeLineSelection.collapsed(index: last, offset: codeLines[last].length);
  }

  /// 把整段正文拼接为文本，用于比较撤销前后的正文差异
  static String _flatText(CodeLines codeLines) {
    final StringBuffer buffer = StringBuffer();
    for (int i = 0; i < codeLines.length; i++) {
      if (i > 0) {
        buffer.write('\n');
      }
      buffer.write(codeLines[i].text);
    }
    return buffer.toString();
  }

  void clear() {
    _node = _CodeLineEditingCacheNode(
      controller.value,
      selectionBefore: controller.value.selection,
    );
    _pendingSelectionBefore = controller.value.selection;
    _markNewRecord = false;
    _markCollapsedDeletion = false;
  }

  void dispose() {
    controller.removeListener(_onValueChanged);
  }

  /// 标记接下来的正文变化是否另起一条撤销记录
  ///
  /// [collapsedDeletion] 仅在 [flag] 为真时有意义，表示本次变化由
  /// 折叠光标下的删除（即非选区删除）产生，用于判断后续删除能否并入这条记录。
  void markNewRecord(bool flag, {bool collapsedDeletion = false}) {
    _markNewRecord = flag;
    _markCollapsedDeletion = flag && collapsedDeletion;
  }

  void _onValueChanged() {
    final CodeLineEditingValue value = controller.value;
    // 正文不变时通常只是光标/选区变化，不算一次编辑：
    // 撤销后移动光标（如右键定位）若追加新节点会截断重做链，
    // 因此这里只记录当前选区，作为下一次操作撤销时要还原的位置。
    // 例外是输入法提交：提交时正文可能不再变化，只清除组合区并更新光标，
    // 这仍属于同一次输入，需要把光标写回该记录的快照。
    if (identical(_node.value.codeLines, value.codeLines) ||
        _node.value.codeLines.equals(value.codeLines)) {
      if (_node.value.composing.isValid) {
        _node.value = value;
        // 组合提交后正文可能不再变化，但光标随提交移动，同样影响下次撤销的还原位置
        if (!value.composing.isValid) {
          _pendingSelectionBefore = value.selection;
        }
      } else {
        _pendingSelectionBefore = value.selection;
      }
      return;
    }
    if (_node.isInitial) {
      _appendNewNode();
      return;
    }
    if (!_node.isTail) {
      _appendNewNode();
      return;
    }
    if (_markNewRecord) {
      _markNewRecord = false;
      _appendNewNode();
      return;
    }
    // 与上一条记录同属一次编辑（如连续键入），直接更新该记录的快照；
    // 同步选区，否则下一次操作记录的操作前选区会停留在旧光标处
    _node.value = value;
    _pendingSelectionBefore = value.selection;
  }

  void _appendNewNode() {
    final _CodeLineEditingCacheNode newNode = _CodeLineEditingCacheNode(
      controller.value,
      collapsedDeletion: _markCollapsedDeletion,
      selectionBefore: _pendingSelectionBefore,
    );
    if (_node.next != null) {
      _node.next!.pre = null;
    }
    _node.next = newNode;
    newNode.pre = _node;
    _node = newNode;
    _markCollapsedDeletion = false;
    // 操作完成后选区通常停在结果末尾，作为下一次操作的默认起始位置
    _pendingSelectionBefore = controller.value.selection;
  }

}

class _CodeLineEditingCacheNode {

  _CodeLineEditingCacheNode? pre;
  _CodeLineEditingCacheNode? next;
  CodeLineEditingValue value;

  /// 该节点由折叠光标下的删除（即非选区删除）产生，用于判断后续删除能否并入同一条撤销记录
  final bool collapsedDeletion;

  /// 该节点对应操作开始前的选区，撤销这条记录时还原到该选区
  final CodeLineSelection selectionBefore;

  _CodeLineEditingCacheNode(
    this.value, {
    this.collapsedDeletion = false,
    CodeLineSelection? selectionBefore,
  }) : selectionBefore = selectionBefore ?? value.selection;

  bool get isRoot => pre == null;

  bool get isInitial => pre == null && next == null;

  bool get isTail => next == null;

}

extension _StringExtension on String {

  int get indentLength {
    int index = 0;
    for (; index < length; index++) {
      if (codeUnitAt(index) != _kUnitCodeWhitespace) {
        break;
      }
    }
    return index;
  }

  int getOffsetWithoutIndent(String indent) {
    int index = 0;
    while (startsWith(indent, index)) {
      index += indent.length;
    }
    return index;
  }

  String insert(String value, int index) {
    return substring(0, index) + value + substring(index);
  }

}

class _CodeLineEditingControllerDelegate implements CodeLineEditingController {

  late CodeLineEditingController _delegate;
  final List<ui.VoidCallback> _listeners = [];

  CodeLineEditingController get delegate => _delegate;

  set delegate(CodeLineEditingController value) {
    for (final listener in _listeners) {
      value.addListener(listener);
    }
    _delegate = value;
    notifyListeners();
  }

  @override
  CodeLines get codeLines => _delegate.codeLines;

  @override
  set codeLines(CodeLines value) {
    _delegate.codeLines = value;
  }

  @override
  ui.TextRange get composing => _delegate.composing;

  @override
  set composing(ui.TextRange value) {
    _delegate.composing = value;
  }

  @override
  CodeLineSelection get selection => _delegate.selection;

  @override
  set selection(CodeLineSelection value) {
    _delegate.selection = value;
  }

  @override
  String get text => _delegate.text;

  @override
  set text(String value) {
    _delegate.text = value;
  }

  @override
  CodeLineEditingValue get value => _delegate.value;

  @override
  set value(CodeLineEditingValue value) {
    _delegate.value = value;
  }

  @override
  void addListener(ui.VoidCallback listener) {
    _listeners.add(listener);
    _delegate.addListener(listener);
  }

  @override
  void applyIndent() {
    _delegate.applyIndent();
  }

  @override
  void applyNewLine() {
    _delegate.applyNewLine();
  }

  @override
  void applyOutdent() {
    _delegate.applyOutdent();
  }

  @override
  CodeLine get baseLine => _delegate.baseLine;

  @override
  void bindEditor(GlobalKey<State<StatefulWidget>> key) {
    _delegate.bindEditor(key);
  }

  @override
  TextSpan buildTextSpan({
    required BuildContext context,
    required int index,
    required TextSpan textSpan,
    required TextStyle style,
  }) {
    return _delegate.buildTextSpan(
      context: context,
      index: index,
      textSpan: textSpan,
      style: style
    );
  }

  @override
  bool get canRedo => _delegate.canRedo;

  @override
  bool get canUndo => _delegate.canUndo;

  @override
  void cancelSelection() {
    _delegate.cancelSelection();
  }

  @override
  void clearComposing() {
    _delegate.clearComposing();
  }

  @override
  void clearHistory() {
    _delegate.clearHistory();
  }

  @override
  void collapseChunk(int index, int end) {
    _delegate.collapseChunk(index, end);
  }

  @override
  Future<void> copy() => _delegate.copy();

  @override
  void cut() {
    _delegate.cut();
  }

  @override
  void deleteBackward() {
    _delegate.deleteBackward();
  }

  @override
  void deleteForward() {
    _delegate.deleteForward();
  }

  @override
  void deleteWordBackward() {
    _delegate.deleteWordBackward();
  }

  @override
  void deleteWordForward() {
    _delegate.deleteWordForward();
  }

  @override
  void deleteLineForward() {
    _delegate.deleteLineForward();
  }

  @override
  void deleteLineBackward() {
    _delegate.deleteLineBackward();
  }

  @override
  void deleteSelection() {
    _delegate.deleteSelection();
  }

  @override
  void deleteSelectionLines([bool keepExtentOffset = true]) {
    _delegate.deleteSelectionLines(keepExtentOffset);
  }

  @override
  void dispose() {
    _listeners.clear();
    _delegate.dispose();
  }

  @override
  void edit(TextEditingValue newValue) {
    _delegate.edit(newValue);
  }

  @override
  CodeLine get endLine => _delegate.endLine;

  @override
  void expandChunk(int index) {
    _delegate.expandChunk(index);
  }

  @override
  void extendSelection(AxisDirection direction) {
    _delegate.extendSelection(direction);
  }

  @override
  void extendSelectionToLineEnd() {
    _delegate.extendSelectionToLineEnd();
  }

  @override
  void extendSelectionToLineStart() {
    _delegate.extendSelectionToLineStart();
  }

  @override
  void extendSelectionToPageEnd() {
    _delegate.extendSelectionToPageEnd();
  }

  @override
  void extendSelectionToPageStart() {
    _delegate.extendSelectionToPageStart();
  }

  @override
  void extendSelectionToWordBoundaryBackward() {
    _delegate.extendSelectionToWordBoundaryBackward();
  }

  @override
  void extendSelectionToWordBoundaryForward() {
    _delegate.extendSelectionToWordBoundaryForward();
  }

  @override
  CodeLine get extentLine => _delegate.extentLine;

  @override
  bool get hasListeners => _delegate.hasListeners;

  @override
  int index2lineIndex(int index) {
    return _delegate.index2lineIndex(index);
  }

  @override
  bool get isAllSelected => _delegate.isAllSelected;

  @override
  bool get isComposing => _delegate.isComposing;

  @override
  bool get isEmpty => _delegate.isEmpty;

  @override
  int get lineCount => _delegate.lineCount;

  @override
  CodeLineIndex lineIndex2Index(int lineIndex) {
    return _delegate.lineIndex2Index(lineIndex);
  }

  @override
  void makeCursorCenterIfInvisible() {
    _delegate.makeCursorCenterIfInvisible();
  }

  @override
  void makeCursorVisible() {
    _delegate.makeCursorVisible();
  }

  @override
  void makePositionCenterIfInvisible(CodeLinePosition position) {
    _delegate.makePositionCenterIfInvisible(position);
  }

  @override
  void makePositionVisible(CodeLinePosition position) {
    _delegate.makePositionVisible(position);
  }

  @override
  void moveCursor(AxisDirection direction) {
    _delegate.moveCursor(direction);
  }

  @override
  void moveCursorToLineEnd() {
    _delegate.moveCursorToLineEnd();
  }

  @override
  void moveCursorToLineStart() {
    _delegate.moveCursorToLineStart();
  }

  @override
  void moveCursorToPageDown() {
    _delegate.moveCursorToPageDown();
  }

  @override
  void moveCursorToPageEnd() {
    _delegate.moveCursorToPageEnd();
  }

  @override
  void moveCursorToPageStart() {
    _delegate.moveCursorToPageStart();
  }

  @override
  void moveCursorToPageUp() {
    _delegate.moveCursorToPageUp();
  }

  @override
  void moveCursorToWordBoundaryBackward() {
    _delegate.moveCursorToWordBoundaryBackward();
  }

  @override
  void moveCursorToWordBoundaryForward() {
    _delegate.moveCursorToWordBoundaryForward();
  }

  @override
  void moveSelectionLinesDown() {
    _delegate.moveSelectionLinesDown();
  }

  @override
  void moveSelectionLinesUp() {
    _delegate.moveSelectionLinesUp();
  }

  @override
  void forceRepaint() {
    _delegate.forceRepaint();
  }

  @override
  void notifyListeners() {
    _delegate.notifyListeners();
  }

  @override
  CodeLineOptions get options => _delegate.options;

  @override
  void paste() {
    _delegate.paste();
  }

  @override
  CodeLineEditingValue? get preValue => _delegate.preValue;

  @override
  CodeLineSelection get unfoldLineSelection => _delegate.unfoldLineSelection;

  @override
  void redo() {
    _delegate.redo();
  }

  @override
  void removeListener(ui.VoidCallback listener) {
    _listeners.remove(listener);
    _delegate.removeListener(listener);
  }

  @override
  void replaceAll(Pattern pattern, String replacement) {
    _delegate.replaceAll(pattern, replacement);
  }

  @override
  void replaceSelection(String replacement, [CodeLineSelection? selection]) {
    _delegate.replaceSelection(replacement, selection);
  }

  @override
  void runRevocableOp(ui.VoidCallback op) {
    _delegate.runRevocableOp(op);
  }

  @override
  void selectAll() {
    _delegate.selectAll();
  }

  @override
  void selectLine(int index) {
    _delegate.selectLine(index);
  }

  @override
  void selectLines(int base, int extent) {
    _delegate.selectLines(base, extent);
  }

  @override
  String get selectedText => _delegate.selectedText;

  @override
  CodeLine get startLine => _delegate.startLine;

  @override
  set textAsync(String value) {
    _delegate.textAsync = value;
  }

  @override
  void transposeCharacters() {
    _delegate.transposeCharacters();
  }

  @override
  void undo() {
    _delegate.undo();
  }

}