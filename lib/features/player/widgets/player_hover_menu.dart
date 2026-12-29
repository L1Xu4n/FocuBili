import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

/// 播放器控制栏的悬停浮层菜单。
///
/// 官方 PC 播放器是「鼠标移到按钮上，菜单就在按钮正上方浮出来」，而不是
/// 点一下再弹出一个纯白 Material 菜单。这里用 `OverlayPortal` + `LayerLink`
/// 把菜单锚定在触发器上方，并用 `BackdropFilter` 做暗色毛玻璃。
class PlayerHoverMenu extends StatefulWidget {
  const PlayerHoverMenu({
    super.key,
    required this.trigger,
    required this.entries,
    this.width = 132,
    this.onOpenChanged,
  });

  /// 触发器（控制栏上的文字/图标按钮）。
  final Widget trigger;

  /// 每次展开时构建菜单项，保证读到的都是最新状态。
  final List<Widget> Function() entries;

  /// 菜单宽度。
  final double width;

  final ValueChanged<bool>? onOpenChanged;

  @override
  State<PlayerHoverMenu> createState() => _PlayerHoverMenuState();
}

class _PlayerHoverMenuState extends State<PlayerHoverMenu> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  Timer? _openTimer;
  Timer? _closeTimer;

  @override
  void dispose() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    super.dispose();
  }

  void _open() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    if (_portal.isShowing) return;
    _portal.show();
    widget.onOpenChanged?.call(true);
  }

  /// 悬停 120ms 后展开：快速划过控制栏时不会一路弹菜单。
  void _scheduleOpen() {
    _openTimer?.cancel();
    _openTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) _open();
    });
  }

  /// 移出触发器与面板 220ms 后收起：两者之间有间隙，立刻收起会闪。
  void _scheduleClose() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 220), () {
      if (!mounted || !_portal.isShowing) return;
      _portal.hide();
      widget.onOpenChanged?.call(false);
    });
  }

  /// 立即收起（点选菜单项后调用）。
  void _closeNow() {
    if (!_portal.isShowing) return;
    _portal.hide();
    widget.onOpenChanged?.call(false);
  }

  void _toggle() {
    if (_portal.isShowing) {
      _portal.hide();
      widget.onOpenChanged?.call(false);
    } else {
      _open();
    }
  }

  @override
  Widget build(BuildContext context) {
    return CompositedTransformTarget(
      link: _link,
      child: OverlayPortal(
        controller: _portal,
        overlayChildBuilder: (BuildContext context) {
          return CompositedTransformFollower(
            link: _link,
            // 锚在触发器正上方，底部对齐。
            targetAnchor: Alignment.topCenter,
            followerAnchor: Alignment.bottomCenter,
            offset: const Offset(0, -10),
            child: MouseRegion(
              onEnter: (_) {
                _closeTimer?.cancel();
                _openTimer?.cancel();
              },
              onExit: (_) => _scheduleClose(),
              child: _buildPanel(),
            ),
          );
        },
        child: MouseRegion(
          cursor: SystemMouseCursors.click,
          onEnter: (_) => _scheduleOpen(),
          onExit: (_) => _scheduleClose(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _toggle,
            child: widget.trigger,
          ),
        ),
      ),
    );
  }

  Widget _buildPanel() {
    // 非模态浮层不会因为点击而自动消失：选中任一项后主动收起。
    return Listener(
      onPointerUp: (PointerUpEvent event) {
        Future<void>.delayed(const Duration(milliseconds: 140), () {
          if (mounted) _closeNow();
        });
      },
      child: SizedBox(
        width: widget.width,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(8),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              padding: const EdgeInsets.all(4),
              decoration: BoxDecoration(
                color: const Color(0xEB14161A),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: const Color(0x1FFFFFFF)),
                boxShadow: const <BoxShadow>[
                  BoxShadow(
                    color: Color(0x8C000000),
                    blurRadius: 24,
                    offset: Offset(0, 8),
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: widget.entries(),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// 悬停菜单里的一行：32dp 高、12.5sp，选中用主题蓝 + 勾。
class PlayerMenuOption extends StatelessWidget {
  const PlayerMenuOption({
    super.key,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.enabled = true,
    this.trailing,
  });

  final String label;
  final VoidCallback? onTap;
  final bool selected;
  final bool enabled;

  /// 右侧附加内容（例如「›」箭头）。
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    const Color accent = Color(0xFF00AEEC);
    final Color foreground = !enabled
        ? const Color(0x66FFFFFF)
        : selected
        ? accent
        : const Color(0xFFF1F2F3);
    return SizedBox(
      height: 32,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: enabled ? onTap : null,
          borderRadius: BorderRadius.circular(5),
          hoverColor: const Color(0x1AFFFFFF),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Row(
              children: <Widget>[
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      height: 1.2,
                      color: foreground,
                      fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    ),
                  ),
                ),
                if (trailing != null)
                  trailing!
                else if (selected)
                  const Icon(Icons.check_rounded, size: 14, color: accent),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// 菜单分隔线。
class PlayerMenuDivider extends StatelessWidget {
  const PlayerMenuDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Divider(height: 1, color: Color(0x1FFFFFFF)),
    );
  }
}
