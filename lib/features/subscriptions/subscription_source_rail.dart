import 'dart:async';
import 'dart:ui' show PointerDeviceKind;
import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../core/theme/v7_palette.dart';
import '../../core/widgets/v7_surface.dart';
import '../../models/subscription.dart';
import '../../services/bilibili_image_url_policy.dart';
import '../../services/cache_lifecycle.dart';
import '../../services/subscription_source_visits.dart';
import '../common/app_network_image.dart';

class SubscriptionSourceRail extends StatefulWidget {
  const SubscriptionSourceRail({
    super.key,
    required this.sources,
    required this.visibleFeed,
    required this.retainedFeed,
    required this.selected,
    required this.onSelect,
    required this.actionsReady,
    this.vertical = false,
    this.canConfirm,
  });
  final List<SubscriptionSource> sources;
  final List<SubscriptionFeedItem> visibleFeed, retainedFeed;
  final String? selected;
  final bool actionsReady;
  final bool vertical;
  final bool Function(SubscriptionSource, Set<String>)? canConfirm;
  final ValueChanged<String?> onSelect;
  @override
  State<SubscriptionSourceRail> createState() => _SubscriptionSourceRailState();
}

class _SubscriptionSourceRailState extends State<SubscriptionSourceRail> {
  Map<String, Set<String>>? _visits;
  int _loadToken = 0;

  @override
  void initState() {
    super.initState();
    CacheLifecycle.account.addListener(_scopeChanged);
    unawaited(_load());
  }

  void _scopeChanged() {
    setState(() => _visits = null);
    widget.onSelect(null);
    unawaited(_load());
  }

  Future<void> _load() async {
    final token = ++_loadToken;
    final scope = CacheLifecycle.accountScope;
    try {
      final visits = await SubscriptionSourceVisits.load(scope);
      if (mounted &&
          token == _loadToken &&
          scope == CacheLifecycle.accountScope) {
        setState(() => _visits = visits);
      }
    } catch (_) {
      // Filtering remains usable; never guess whether a source is new.
    }
  }

  @override
  void dispose() {
    CacheLifecycle.account.removeListener(_scopeChanged);
    super.dispose();
  }

  Future<void> _choose(SubscriptionSource source, Set<String> events) async {
    final identity = SubscriptionSourceVisits.identity(source);
    final scope = CacheLifecycle.accountScope;
    final revision = CacheLifecycle.account.value;
    widget.onSelect(source.key);
    if (!widget.actionsReady || events.isEmpty) return;
    final retain = widget.retainedFeed
        .map(SubscriptionSourceVisits.event)
        .toSet();
    final live = widget.sources.map(SubscriptionSourceVisits.identity).toSet();
    try {
      await SubscriptionSourceVisits.acknowledge(
        scope: scope,
        revision: revision,
        source: identity,
        presented: events,
        retainedEvents: retain,
        liveSources: live,
        stillVisible: () =>
            mounted &&
            widget.actionsReady &&
            (widget.canConfirm?.call(source, events) ?? true) &&
            widget.sources.any(
              (s) => SubscriptionSourceVisits.identity(s) == identity,
            ) &&
            widget.visibleFeed
                .where((e) => e.sources.containsKey(source.key))
                .map(SubscriptionSourceVisits.event)
                .toSet()
                .containsAll(events),
      );
      if (mounted &&
          scope == CacheLifecycle.accountScope &&
          revision == CacheLifecycle.account.value) {
        await _load();
      }
    } catch (_) {
      if (mounted &&
          scope == CacheLifecycle.accountScope &&
          revision == CacheLifecycle.account.value) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('来源提示未保存，可点按来源重试。')));
      }
    }
  }

  /// Derives source order, new-update indicators and unread counts from the visible feed.
  @override
  Widget build(BuildContext context) {
    final events = <String, Set<String>>{};
    final latest = <String, DateTime>{};
    final unread = <String, int>{};
    var unreadTotal = 0;
    for (final item in widget.visibleFeed) {
      final isUnread = item.readAt == null;
      if (isUnread) unreadTotal++;
      for (final key in item.sources.keys) {
        (events[key] ??= {}).add(SubscriptionSourceVisits.event(item));
        if (isUnread) {
          unread.update(key, (count) => count + 1, ifAbsent: () => 1);
        }
        if (latest[key] == null || latest[key]!.isBefore(item.discoveredAt)) {
          latest[key] = item.discoveredAt;
        }
      }
    }
    final sources = widget.sources;
    // Only source visits determine the dot. Reading a video is a separate action.
    bool fresh(SubscriptionSource source) {
      if (_visits == null || !widget.actionsReady) return false;
      final seen = _visits![SubscriptionSourceVisits.identity(source)];
      return events[source.key]?.any((id) => seen?.contains(id) != true) ??
          false;
    }

    // Unopened updates first; preserve the selected source's place while its
    // filter is active. Tied timestamps keep the original subscription order.
    final priority = {
      for (final s in sources)
        s.key:
            fresh(s) || (widget.selected == s.key && latest.containsKey(s.key)),
    };
    final rank = {for (final (i, s) in sources.indexed) s.key: i};
    final sorted = sources.toList()
      ..sort((a, b) {
        if (priority[a.key] != priority[b.key]) {
          return priority[a.key]! ? -1 : 1;
        }
        final at = latest[a.key], bt = latest[b.key];
        final order = at == null
            ? (bt == null ? 0 : 1)
            : bt == null
            ? -1
            : bt.compareTo(at);
        return order != 0 ? order : rank[a.key]!.compareTo(rank[b.key]!);
      });
    final scroll = ScrollConfiguration.of(context);
    return ScrollConfiguration(
      behavior: scroll.copyWith(
        dragDevices: {...scroll.dragDevices, PointerDeviceKind.mouse},
      ),
      child: ListView(
        key: const Key('subscription-source-filters'),
        scrollDirection: widget.vertical ? Axis.vertical : Axis.horizontal,
        children: [
          _SourceChip(
            label: '全部来源',
            selected: widget.selected == null,
            fresh: false,
            unreadCount: widget.vertical ? unreadTotal : null,
            icon: const Icon(Icons.layers_outlined, size: 19),
            onTap: () => widget.onSelect(null),
          ),
          for (final source in sorted)
            _SourceChip(
              key: ValueKey('source-filter-${source.key}'),
              label: source.name,
              selected: source.key == widget.selected,
              fresh: fresh(source),
              unreadCount: widget.vertical ? unread[source.key] ?? 0 : null,
              icon: _Avatar(source: source),
              onTap: () => unawaited(_choose(source, events[source.key] ?? {})),
            ),
        ],
      ),
    );
  }
}

class _Avatar extends StatelessWidget {
  /// Displays the source image in a circular slot when available.
  const _Avatar({required this.source});
  final SubscriptionSource source;

  /// Falls back to the source's first character while loading or on error.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final fallback = ColoredBox(
      color: tokens.surfaceHover,
      child: Center(
        child: source.name.trim().isEmpty
            ? Icon(Icons.person_outline, size: 14, color: tokens.textSecondary)
            : Padding(
                padding: const EdgeInsets.all(3),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    source.name.trim().characters.first,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: tokens.textSecondary,
                    ),
                  ),
                ),
              ),
      ),
    );
    return ExcludeSemantics(
      child: ClipOval(
        child: SizedBox.square(
          dimension: 20,
          child: source.imageUrl.isEmpty
              ? fallback
              : AppNetworkImage(
                  imageUrl: source.imageUrl,
                  imageVariant: source.kind == SubscriptionKind.creator
                      ? BilibiliImageVariant.avatar
                      : BilibiliImageVariant.cover16x9,
                  httpHeaders: const {'Referer': 'https://www.bilibili.com/'},
                  memCacheWidth: 60,
                  fit: BoxFit.cover,
                  errorWidget: (_, _, _) => fallback,
                ),
        ),
      ),
    );
  }
}

class _SourceChip extends StatefulWidget {
  /// Supports the horizontal filter chip and the full-width desktop row.
  const _SourceChip({
    super.key,
    required this.label,
    required this.selected,
    required this.fresh,
    required this.icon,
    required this.onTap,
    this.unreadCount,
  });
  final String label;
  final bool selected, fresh;
  final Widget icon;
  final int? unreadCount;
  final VoidCallback onTap;
  @override
  State<_SourceChip> createState() => _SourceChipState();
}

class _SourceChipState extends State<_SourceChip>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glow = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 1800),
  );
  Timer? _pause;
  bool _running = false;
  @override
  void initState() {
    super.initState();
    _glow.addStatusListener(_status);
  }

  void _status(AnimationStatus status) {
    if (status == AnimationStatus.completed && _running) {
      _pause = Timer(const Duration(milliseconds: 850), () {
        if (_running) _glow.forward(from: 0);
      });
    }
  }

  void _sync() {
    final should =
        widget.fresh &&
        !MediaQuery.disableAnimationsOf(context) &&
        !MediaQuery.accessibleNavigationOf(context) &&
        TickerMode.valuesOf(context).enabled;
    if (_running == should) return;
    _running = should;
    _pause?.cancel();
    if (should) {
      _glow.forward(from: 0);
    } else {
      _glow.stop();
      _glow.value = 0;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(covariant _SourceChip oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  @override
  void dispose() {
    _pause?.cancel();
    _glow.dispose();
    super.dispose();
  }

  /// Styles source selection and keeps the full name available to screen readers.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final count = widget.unreadCount;
    final vertical = count != null;
    final radius = BorderRadius.circular(11);
    final foreground = widget.selected
        ? tokens.accentText
        : tokens.textSecondary;
    final content = Row(
      mainAxisSize: vertical ? MainAxisSize.max : MainAxisSize.min,
      children: [
        widget.icon,
        const SizedBox(width: 7),
        Flexible(
          fit: vertical ? FlexFit.tight : FlexFit.loose,
          child: Text(
            widget.label,
            style: Theme.of(context).textTheme.labelLarge?.copyWith(
              color: foreground,
              fontWeight: widget.selected ? FontWeight.w600 : FontWeight.w500,
            ),
            overflow: TextOverflow.ellipsis,
            maxLines: 1,
          ),
        ),
        if (widget.fresh) ...[
          const SizedBox(width: 6),
          Icon(
            Icons.circle,
            size: 7,
            color: tokens.coralNote,
            key: const Key('source-new-dot'),
          ),
        ],
        if (vertical) ...[
          const SizedBox(width: 8),
          Text(
            '$count',
            style: v7TabularFiguresStyle(
              Theme.of(context).textTheme.labelSmall,
            ).copyWith(color: foreground),
          ),
        ],
      ],
    );
    return Semantics(
      container: true,
      button: true,
      selected: widget.selected,
      onTap: widget.onTap,
      label: '${widget.label}${widget.fresh ? '，有新更新' : ''}',
      value: vertical ? '$count 条未读' : null,
      child: ExcludeSemantics(
        child: Padding(
          padding: vertical
              ? const EdgeInsets.only(bottom: 4)
              : const EdgeInsets.only(right: 8),
          child: InkWell(
            onTap: widget.onTap,
            borderRadius: radius,
            child: Center(
              child: AnimatedBuilder(
                animation: _glow,
                child: content,
                builder: (context, child) {
                  final k = math
                      .pow(math.sin(math.pi * _glow.value), 2)
                      .toDouble();
                  return Container(
                    constraints: BoxConstraints(
                      minHeight: vertical ? 44 : 0,
                      maxWidth: vertical
                          ? double.infinity
                          : MediaQuery.sizeOf(context).width * .72,
                    ),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 11,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      color: widget.selected
                          ? tokens.accentSoft
                          : vertical
                          ? Colors.transparent
                          : tokens.surface,
                      boxShadow: widget.fresh && _running
                          ? [
                              BoxShadow(
                                color: tokens.accent.withValues(
                                  alpha: .08 + k * .17,
                                ),
                                blurRadius: 2 + 4 * k,
                              ),
                            ]
                          : null,
                    ),
                    child: child,
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }
}
