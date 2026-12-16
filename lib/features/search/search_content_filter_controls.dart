import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/search_content_filter.dart';

/// Stable input state for the search sheet's local filtering options.
class SearchContentFilterControls extends StatefulWidget {
  /// Receives a draft; persistence happens only when the parent sheet is applied.
  const SearchContentFilterControls({
    super.key,
    required this.value,
    required this.onChanged,
  });
  final SearchContentFilter value;
  final ValueChanged<SearchContentFilter> onChanged;

  /// Creates the controller once so IME composing text survives rebuilds.
  @override
  State<SearchContentFilterControls> createState() =>
      _SearchContentFilterControlsState();
}

class _SearchContentFilterControlsState
    extends State<SearchContentFilterControls> {
  static const _stops = [
    0,
    1000,
    10000,
    50000,
    100000,
    500000,
    1000000,
    10000000,
  ];
  late final TextEditingController _count;
  late final TextEditingController _titles;
  late final TextEditingController _owners;

  /// Seeds the numeric input from persisted or previously edited settings.
  @override
  void initState() {
    super.initState();
    _count = TextEditingController(text: '${widget.value.minimumPlayCount}');
    _titles = TextEditingController(
      text: widget.value.titleKeywords.join('\n'),
    );
    _owners = TextEditingController(
      text: widget.value.ownerKeywords.join('\n'),
    );
  }

  /// Reflects an explicit reset without rewriting equivalent actively edited text.
  @override
  void didUpdateWidget(covariant SearchContentFilterControls oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Controller listeners update the ancestor Form. Defer external resets until
    // its current build has finished, while preserving IME text for equal drafts.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (int.tryParse(_count.text) != widget.value.minimumPlayCount &&
          oldWidget.value.minimumPlayCount != widget.value.minimumPlayCount) {
        _count.text = '${widget.value.minimumPlayCount}';
      }
      _syncKeywords(_titles, widget.value.titleKeywords);
      _syncKeywords(_owners, widget.value.ownerKeywords);
    });
  }

  void _syncKeywords(TextEditingController controller, List<String> keywords) {
    if (SearchContentFilter.parseKeywords(controller.text).join('\n') !=
        keywords.join('\n')) {
      controller.text = keywords.join('\n');
    }
  }

  /// Releases the input controller when the sheet closes.
  @override
  void dispose() {
    _count.dispose();
    _titles.dispose();
    _owners.dispose();
    super.dispose();
  }

  /// Uses the nearest preset for custom values without changing the exact input.
  int _sliderIndex() {
    var best = 0;
    for (var i = 1; i < _stops.length; i++) {
      if ((_stops[i] - widget.value.minimumPlayCount).abs() <
          (_stops[best] - widget.value.minimumPlayCount).abs()) {
        best = i;
      }
    }
    return best;
  }

  /// Validates custom limits instead of silently applying a stale previous number.
  String? _validate(String? text) {
    final value = int.tryParse(text ?? '');
    return value == null ||
            value < 0 ||
            value > SearchContentFilter.maximumPlayCount
        ? '请输入 0 到 2000000000 的整数'
        : null;
  }

  /// Combines a binary learning switch, a preset slider and an exact numeric field.
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      SwitchListTile.adaptive(
        key: const Key('search-learning-only'),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
        tileColor: V7ThemeTokens.of(context).surfaceSubtle,
        contentPadding: const EdgeInsets.symmetric(horizontal: 12),
        title: const Text('过滤明显娱乐内容'),
        subtitle: const Text('按标题和标签过滤娱乐向内容，可能存在误判。'),
        value: widget.value.learningOnly,
        onChanged: (value) =>
            widget.onChanged(widget.value.copyWith(learningOnly: value)),
      ),
      const SizedBox(height: 8),
      const V7SectionHeader(title: '最低播放量', icon: Icons.play_circle_outline),
      Slider(
        key: const Key('search-play-count-slider'),
        min: 0,
        max: (_stops.length - 1).toDouble(),
        divisions: _stops.length - 1,
        value: _sliderIndex().toDouble(),
        label: widget.value.minimumPlayCount == 0
            ? '不限'
            : '${widget.value.minimumPlayCount}',
        onChanged: (value) {
          final count = _stops[value.round()];
          _count.text = '$count';
          widget.onChanged(widget.value.copyWith(minimumPlayCount: count));
        },
      ),
      TextFormField(
        key: const Key('search-play-count-input'),
        controller: _count,
        keyboardType: TextInputType.number,
        inputFormatters: [
          FilteringTextInputFormatter.digitsOnly,
          LengthLimitingTextInputFormatter(10),
        ],
        decoration: const InputDecoration(
          prefixIcon: Icon(Icons.numbers_rounded),
          labelText: '自定义最低播放量',
          suffixText: '次',
          hintText: '0 表示不限',
        ),
        validator: _validate,
        autovalidateMode: AutovalidateMode.onUserInteraction,
        onChanged: (value) {
          if (_validate(value) == null) {
            widget.onChanged(
              widget.value.copyWith(minimumPlayCount: int.parse(value)),
            );
          }
        },
      ),
      const SizedBox(height: 24),
      const V7SectionHeader(title: '关键词排除', icon: Icons.filter_alt_outlined),
      const SizedBox(height: 8),
      const Text('每行一词或用逗号分隔，命中任一词即隐藏，留空不限。'),
      const SizedBox(height: 12),
      TextFormField(
        key: const Key('search-title-keywords'),
        controller: _titles,
        minLines: 1,
        maxLines: 4,
        decoration: const InputDecoration(
          labelText: '排除标题关键词',
          hintText: '例如：直播切片，剧透',
        ),
        onChanged: (text) => widget.onChanged(
          widget.value.copyWith(
            titleKeywords: SearchContentFilter.parseKeywords(text),
          ),
        ),
      ),
      const SizedBox(height: 12),
      TextFormField(
        key: const Key('search-owner-keywords'),
        controller: _owners,
        minLines: 1,
        maxLines: 4,
        decoration: const InputDecoration(
          labelText: '排除 UP 名关键词',
          hintText: '例如：某某工作室',
        ),
        onChanged: (text) => widget.onChanged(
          widget.value.copyWith(
            ownerKeywords: SearchContentFilter.parseKeywords(text),
          ),
        ),
      ),
    ],
  );
}
