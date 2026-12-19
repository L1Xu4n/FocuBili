import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/app_theme.dart';
import '../../core/theme/focus_design.dart';
import '../../services/bilibili_service.dart';
import '../../services/search_history_service.dart';
import 'desktop_search_controller.dart';

/// 标题栏使用的快捷搜索入口。
///
/// 和官方客户端一致：平时停在窗口按钮左侧的窄胶囊里，点击后由
/// [DesktopTitleBar] 把它移到标题栏正中并展宽（几何位置由标题栏控制），
/// 展开状态通过 [onExpandedChanged] 回传，让两处动画保持同步。
class DesktopTitleBarSearch extends StatelessWidget {
  const DesktopTitleBarSearch({
    super.key,
    required this.onSubmit,
    this.onExpandedChanged,
  });

  final VoidCallback onSubmit;

  /// 搜索展开/收起时通知标题栏，用于同步居中动画。
  final ValueChanged<bool>? onExpandedChanged;

  @override
  Widget build(BuildContext context) {
    return DesktopQuickSearchField(
      fieldKey: const Key('desktop-title-bar-search'),
      onSubmit: onSubmit,
      onExpandedChanged: onExpandedChanged,
      height: 34,
      // 官方顶栏是圆角 8 的圆角矩形，不是全胶囊。
      borderRadius: 8,
      hintText: '搜索你感兴趣的视频',
      panelWidth: 480,
      fontSize: 12.5,
    );
  }
}

/// 标题栏与首页共用的原地快捷搜索。
///
/// 输入框本身留在原位，点击后才展开浮层；搜索历史、候选词和提交都在同一处，
/// 不会一点击就跳到搜索页。宽度由外层决定（标题栏用 [AnimatedPositioned] 做
/// 「靠右 → 居中」的位移动画），因此这里不自己控制宽度，避免两套动画互相打架。
class DesktopQuickSearchField extends StatefulWidget {
  const DesktopQuickSearchField({
    super.key,
    required this.onSubmit,
    this.fieldKey,
    this.inputKey,
    this.height = 34,
    this.borderRadius = FocusRadius.sm,
    this.hintText = '搜索你感兴趣的视频',
    this.showShortcut = false,
    this.fontSize = 12.5,
    this.panelWidth = 440,
    this.onExpandedChanged,
  });

  final Key? fieldKey;
  final Key? inputKey;
  final VoidCallback onSubmit;
  final double height;
  final double borderRadius;
  final String hintText;
  final bool showShortcut;
  final double fontSize;

  /// 展开后的浮层宽度。
  final double panelWidth;

  /// 展开状态变化回调，标题栏据此同步位移。
  final ValueChanged<bool>? onExpandedChanged;

  @override
  State<DesktopQuickSearchField> createState() =>
      _DesktopQuickSearchFieldState();
}

class _DesktopQuickSearchFieldState extends State<DesktopQuickSearchField> {
  final TextEditingController _controller = TextEditingController();
  final FocusNode _focusNode = FocusNode();
  final OverlayPortalController _overlayController = OverlayPortalController();
  final LayerLink _layerLink = LayerLink();
  final SearchHistoryService _historyService = SearchHistoryService();
  final BilibiliVideoInfoService _searchService = BilibiliVideoInfoService();
  final Object _tapRegionGroup = Object();

  List<String> _history = const <String>[];
  List<String> _suggestions = const <String>[];
  Timer? _debounce;
  bool _opened = false;

  @override
  void initState() {
    super.initState();
    _focusNode.addListener(_handleFocusChanged);
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focusNode
      ..removeListener(_handleFocusChanged)
      ..dispose();
    _controller.dispose();
    super.dispose();
  }

  void _handleFocusChanged() {
    if (!mounted) return;
    setState(() {});
    if (_focusNode.hasFocus && !_opened) {
      _open();
    }
  }

  Future<void> _open() async {
    if (_opened) return;
    _opened = true;
    widget.onExpandedChanged?.call(true);
    _overlayController.show();
    _focusNode.requestFocus();
    if (mounted) setState(() {});
    await _loadHistory();
  }

  void _close() {
    _debounce?.cancel();
    _focusNode.unfocus();
    if (!_opened) return;
    _opened = false;
    widget.onExpandedChanged?.call(false);
    _overlayController.hide();
    if (mounted) setState(() {});
  }

  Future<void> _loadHistory() async {
    final List<String> history = await _historyService.loadHistory();
    if (mounted && _opened) setState(() => _history = history);
  }

  void _handleChanged(String value) {
    _debounce?.cancel();
    final String input = value.trim();
    if (input.isEmpty) {
      setState(() => _suggestions = const <String>[]);
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () async {
      try {
        final List<String> suggestions = await _searchService.suggestKeywords(
          input,
        );
        if (mounted && _controller.text.trim() == input) {
          setState(() => _suggestions = suggestions);
        }
      } catch (_) {
        if (mounted && _controller.text.trim() == input) {
          setState(() => _suggestions = const <String>[]);
        }
      }
    });
  }

  void _submit([String? value]) {
    final String query = (value ?? _controller.text).trim();
    if (query.isEmpty) {
      if (!_opened) _open();
      return;
    }
    _controller.text = query;
    _controller.selection = TextSelection.collapsed(offset: query.length);
    submitDesktopSearch(query);
    widget.onSubmit();
    _close();
  }

  Future<void> _clearHistory() async {
    final List<String> history = await _historyService.clearHistory();
    if (mounted) setState(() => _history = history);
  }

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    final bool focused = _focusNode.hasFocus;
    return Material(
      type: MaterialType.transparency,
      child: CompositedTransformTarget(
        link: _layerLink,
        child: TapRegion(
          groupId: _tapRegionGroup,
          onTapOutside: (_) {
            if (_opened) _close();
          },
          child: OverlayPortal(
            controller: _overlayController,
            overlayChildBuilder: (BuildContext context) {
              return CompositedTransformFollower(
                link: _layerLink,
                targetAnchor: Alignment.bottomLeft,
                followerAnchor: Alignment.topLeft,
                offset: const Offset(0, 8),
                showWhenUnlinked: false,
                child: Align(
                  alignment: Alignment.topLeft,
                  widthFactor: 1,
                  heightFactor: 1,
                  child: SizedBox(
                    width: widget.panelWidth,
                    child: TapRegion(
                      groupId: _tapRegionGroup,
                      child: _SearchFloatingPanel(
                        history: _history,
                        suggestions: _suggestions,
                        hasInput: _controller.text.trim().isNotEmpty,
                        onSelect: _submit,
                        onClearHistory: _clearHistory,
                      ),
                    ),
                  ),
                ),
              );
            },
            child: SizedBox(
              key: widget.fieldKey,
              height: widget.height,
              child: CallbackShortcuts(
                bindings: <ShortcutActivator, VoidCallback>{
                  const SingleActivator(LogicalKeyboardKey.escape): _close,
                },
                child: AnimatedContainer(
                  duration: FocusMotion.fast,
                  curve: FocusMotion.curve,
                  decoration: BoxDecoration(
                    // 搜索框填充比画布略亮/略深一档（#F1F2F3 / #26282C）。
                    color: palette.input,
                    borderRadius: BorderRadius.circular(widget.borderRadius),
                    border: Border.all(
                      color: focused ? palette.accent : palette.border,
                      width: focused ? 1.4 : 1,
                    ),
                  ),
                  padding: EdgeInsets.only(
                    left: widget.height >= 40 ? 14 : 12,
                    right: 4,
                  ),
                  child: Row(
                    children: <Widget>[
                      Expanded(
                        child: TextField(
                          key: widget.inputKey,
                          controller: _controller,
                          focusNode: _focusNode,
                          onTap: _open,
                          onChanged: _handleChanged,
                          onSubmitted: _submit,
                          textInputAction: TextInputAction.search,
                          cursorColor: palette.accent,
                          // 主题给输入框配了填充底和描边主题；快捷搜索框自带
                          // 圆角描边，这里必须显式关掉，否则框里会多出一层内框线。
                          decoration: InputDecoration(
                            isCollapsed: true,
                            filled: false,
                            border: InputBorder.none,
                            enabledBorder: InputBorder.none,
                            focusedBorder: InputBorder.none,
                            hintText: widget.hintText,
                            hintStyle: TextStyle(
                              fontSize: widget.fontSize,
                              color: palette.ink3,
                            ),
                          ),
                          style: TextStyle(
                            fontSize: widget.fontSize,
                            color: palette.ink1,
                          ),
                        ),
                      ),
                      if (widget.showShortcut && !focused)
                        Container(
                          margin: const EdgeInsets.only(left: 8),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: palette.surface,
                            borderRadius: FocusRadius.allSm,
                            border: Border.all(color: palette.border),
                          ),
                          child: Text(
                            'Ctrl K',
                            style: FocusText.meta.copyWith(color: palette.ink3),
                          ),
                        ),
                      IconButton(
                        key: const Key('desktop-search-submit'),
                        onPressed: _submit,
                        tooltip: '搜索',
                        iconSize: widget.height >= 40 ? 19 : 17,
                        padding: EdgeInsets.zero,
                        visualDensity: VisualDensity.compact,
                        icon: Icon(Icons.search_rounded, color: palette.ink2),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 浮层内容：搜索建议优先，无输入时给历史与提示。
class _SearchFloatingPanel extends StatelessWidget {
  const _SearchFloatingPanel({
    required this.history,
    required this.suggestions,
    required this.hasInput,
    required this.onSelect,
    required this.onClearHistory,
  });

  final List<String> history;
  final List<String> suggestions;
  final bool hasInput;
  final ValueChanged<String> onSelect;
  final VoidCallback onClearHistory;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(begin: 0, end: 1),
      duration: FocusMotion.fast,
      curve: FocusMotion.curve,
      builder: (BuildContext context, double value, Widget? child) {
        return Opacity(
          opacity: value,
          child: Transform.translate(
            offset: Offset(0, -6 * (1 - value)),
            child: child,
          ),
        );
      },
      child: Material(
        key: const Key('desktop-search-floating-panel'),
        elevation: 16,
        color: palette.surface,
        shadowColor: Colors.black.withValues(alpha: 0.28),
        surfaceTintColor: Colors.transparent,
        borderRadius: FocusRadius.allMd,
        clipBehavior: Clip.antiAlias,
        child: Container(
          constraints: const BoxConstraints(maxHeight: 420),
          decoration: BoxDecoration(
            borderRadius: FocusRadius.allMd,
            border: Border.all(color: palette.border),
          ),
          child: ListView(
            shrinkWrap: true,
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
            children: <Widget>[
              if (hasInput && suggestions.isNotEmpty) ...<Widget>[
                _PanelHeading(palette: palette, title: '搜索建议'),
                for (final String value in suggestions.take(8))
                  _SuggestionRow(value: value, onTap: () => onSelect(value)),
              ] else if (history.isNotEmpty) ...<Widget>[
                Row(
                  children: <Widget>[
                    Expanded(
                      child: _PanelHeading(palette: palette, title: '搜索历史'),
                    ),
                    TextButton(
                      key: const Key('desktop-search-clear-history'),
                      onPressed: onClearHistory,
                      style: TextButton.styleFrom(
                        foregroundColor: palette.ink3,
                        minimumSize: const Size(44, 30),
                      ),
                      child: const Text('清空', style: TextStyle(fontSize: 12)),
                    ),
                  ],
                ),
                Wrap(
                  spacing: 8,
                  runSpacing: 6,
                  children: <Widget>[
                    for (final String value in history)
                      ActionChip(
                        label: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 170),
                          child: Text(value, overflow: TextOverflow.ellipsis),
                        ),
                        backgroundColor: palette.surface3,
                        side: BorderSide.none,
                        shape: const RoundedRectangleBorder(
                          borderRadius: FocusRadius.allSm,
                        ),
                        onPressed: () => onSelect(value),
                      ),
                  ],
                ),
              ] else
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  child: Text(
                    '输入关键词、BV 号或视频链接开始搜索',
                    style: TextStyle(fontSize: 12.5, color: palette.ink3),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PanelHeading extends StatelessWidget {
  const _PanelHeading({required this.palette, required this.title});

  final FocusPalette palette;
  final String title;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 6),
      child: Text(
        title,
        style: TextStyle(
          fontSize: 14,
          fontWeight: FontWeight.w600,
          color: palette.ink1,
        ),
      ),
    );
  }
}

class _SuggestionRow extends StatelessWidget {
  const _SuggestionRow({required this.value, required this.onTap});

  final String value;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final FocusPalette palette = FocusPalette.of(context);
    return ListTile(
      dense: true,
      minLeadingWidth: 20,
      contentPadding: const EdgeInsets.symmetric(horizontal: 4),
      leading: Icon(Icons.search_rounded, size: 17, color: palette.ink3),
      title: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
      onTap: onTap,
      shape: const RoundedRectangleBorder(borderRadius: FocusRadius.allSm),
    );
  }
}
