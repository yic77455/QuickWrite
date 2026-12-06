import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import 'package:quick_write/core/constants/punctuation_symbols.dart';
import 'package:quick_write/core/providers/workspace_provider.dart';
import 'package:quick_write/core/services/settings_service.dart';
import 'package:quick_write/pages/workspace/editor/setting_graph/setting_graph_editor.dart';
import 'package:quick_write/pages/workspace/widgets/mobile_editor_toolbar_kit.dart';
import 'package:quick_write/pages/workspace/widgets/punctuation_key_button.dart';

/// 移动端设定图谱文本编辑快捷输入栏
///
/// 编辑卡片文本时取代卡片快捷栏，复用正文编辑器的自定义符号列表，
/// 右端提供结束编辑按钮。
class MobileSettingGraphQuickInputBar extends StatefulWidget {
  const MobileSettingGraphQuickInputBar({super.key});

  @override
  State<MobileSettingGraphQuickInputBar> createState() =>
      _MobileSettingGraphQuickInputBarState();
}

class _MobileSettingGraphQuickInputBarState
    extends State<MobileSettingGraphQuickInputBar> with WidgetsBindingObserver {
  double _keyboardHeight = 0;
  bool _keyboardRetracting = false;

  bool get _keyboardShown => _keyboardHeight > 0 && !_keyboardRetracting;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FocusManager.instance.addListener(_onChanged);
    SettingsService.instance.addListener(_onChanged);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _keyboardHeight = View.of(context).viewInsets.bottom;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    FocusManager.instance.removeListener(_onChanged);
    SettingsService.instance.removeListener(_onChanged);
    super.dispose();
  }

  @override
  void didChangeMetrics() {
    super.didChangeMetrics();
    WidgetsBinding.instance.addPostFrameCallback((_) => _syncKeyboardHeight());
  }

  void _onChanged() {
    if (mounted) setState(() {});
  }

  void _syncKeyboardHeight() {
    if (!mounted) return;
    final double height = View.of(context).viewInsets.bottom;
    final bool wasShown = _keyboardShown;
    if (height <= 0) {
      _keyboardRetracting = false;
    } else if (height < _keyboardHeight) {
      _keyboardRetracting = true;
    }
    _keyboardHeight = height;
    if (_keyboardShown != wasShown) setState(() {});
  }

  SettingGraphEditorState? _currentEditorState() {
    final EditorTab? tab = context.read<WorkspaceProvider>().currentTab;
    if (tab == null || tab.type != EditorTabType.settingGraph) return null;
    final State? state = tab.editorKey.currentState;
    return state is SettingGraphEditorState ? state : null;
  }

  bool get _shouldShow {
    if (!_keyboardShown) return false;
    if (!SettingsService.instance.quickInputBarEnabled) return false;
    return _currentEditorState()?.isEditingTextCard ?? false;
  }

  void _handleSymbolTap(PunctuationSymbol symbol) {
    final SettingGraphEditorState? state = _currentEditorState();
    if (state == null) return;
    final bool paired = symbol.isPairStart &&
        symbol.closing != null &&
        SettingsService.instance.punctuationAutoCompleteEnabled;
    state.insertTextIntoTextCard(
      paired ? symbol.symbol + symbol.closing! : symbol.symbol,
      caretOffset: paired ? symbol.symbol.length : 0,
    );
  }

  @override
  Widget build(BuildContext context) {
    context.watch<WorkspaceProvider>();
    if (!_shouldShow) return const SizedBox.shrink();

    final ColorScheme colorScheme = Theme.of(context).colorScheme;
    final List<PunctuationSymbol> symbols =
        SettingsService.instance.quickInputSymbols;

    return TapRegion(
      groupId: EditableText,
      behavior: HitTestBehavior.opaque,
      child: ExcludeFocus(
        child: MobileToolbarShell(
          child: Row(
            children: [
              Expanded(
                child: ListView.builder(
                  scrollDirection: Axis.horizontal,
                  padding: const EdgeInsets.only(
                    left: mobileToolbarListLeftPadding,
                    right: 4,
                  ),
                  itemCount: symbols.length,
                  itemBuilder: (context, index) {
                    final symbol = symbols[index];
                    return PunctuationKeyButton(
                      symbol: symbol,
                      onTap: () => _handleSymbolTap(symbol),
                    );
                  },
                ),
              ),
              MobileToolbarDivider(colorScheme: colorScheme),
              Padding(
                padding: const EdgeInsets.only(right: 6),
                child: TextButton.icon(
                  onPressed: () =>
                      _currentEditorState()?.finishTextCardEditing(),
                  icon: const Icon(Icons.check, size: 16),
                  label: const Text('完成', style: TextStyle(fontSize: 13)),
                  style: TextButton.styleFrom(
                    minimumSize: const Size(0, 32),
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
