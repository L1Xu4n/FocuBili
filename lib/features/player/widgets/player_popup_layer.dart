import 'dart:async';
import 'dart:ui' show ImageFilter;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 播放器控制栏的非模态浮层（对齐官方 PC 播放器）。
///
/// - 鼠标移到触发器上 120ms 自动展开，移到面板上保持；
/// - 鼠标离开触发器与面板 200ms 后自动收起；
/// - 点击触发器切换，点击面板外部收起；
/// - 展开期间通过 [onOpenChanged] 通知宿主暂停控制层自动隐藏。
///
/// 面板高度必须由内容自身决定（不要放 `Expanded`），否则外层约束会让它撑满屏幕。
class PlayerPopupLayer extends StatefulWidget {
  const PlayerPopupLayer({
    super.key,
    required this.menuId,
    required this.trigger,
    required this.panel,
    this.width = 132,
    this.onOpenChanged,
    this.gap = 10,
  });

  /// 触发器的稳定标识：`Key(menuId)` 挂在触发器外层，测试与自动化可直接定位。
  final String menuId;

  final Widget trigger;

  /// 面板内容（固定尺寸）。
  final Widget panel;

  final double width;
  final ValueChanged<bool>? onOpenChanged;

  /// 面板底部与触发器顶部的间距。
  final double gap;

  @override
  State<PlayerPopupLayer> createState() => _PlayerPopupLayerState();
}

class _PlayerPopupLayerState extends State<PlayerPopupLayer> {
  final OverlayPortalController _portal = OverlayPortalController();
  final LayerLink _link = LayerLink();
  final Object _tapGroup = Object();
  Timer? _openTimer;
  Timer? _closeTimer;

  bool get _isOpen => _portal.isShowing;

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

  void _close() {
    if (!_portal.isShowing) return;
    _portal.hide();
    widget.onOpenChanged?.call(false);
  }

  void _scheduleOpen() {
    _openTimer?.cancel();
    _openTimer = Timer(const Duration(milliseconds: 120), () {
      if (mounted) _open();
    });
  }

  void _scheduleClose() {
    _openTimer?.cancel();
    _closeTimer?.cancel();
    _closeTimer = Timer(const Duration(milliseconds: 200), () {
      if (mounted) _close();
    });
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
            targetAnchor: Alignment.topCenter,
            followerAnchor: Alignment.bottomCenter,
            offset: Offset(0, -widget.gap),
            child: TapRegion(
              groupId: _tapGroup,
              onTapOutside: (_) => _close(),
              child: MouseRegion(
                onEnter: (_) => _openTimer?.cancel(),
                onExit: (_) => _scheduleClose(),
                child: _buildPanel(),
              ),
            ),
          );
        },
        child: TapRegion(
          groupId: _tapGroup,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            onEnter: (PointerEnterEvent event) {
              // 只对真实鼠标响应悬停：触屏与测试里的 pointer 不触发。
              if (event.kind != PointerDeviceKind.mouse) return;
              _scheduleOpen();
            },
            onExit: (_) => _scheduleClose(),
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => _isOpen ? _close() : _open(),
              child: SizedBox(key: Key(widget.menuId), child: widget.trigger),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildPanel() {
    return SizedBox(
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
                  color: Color(0x66000000),
                  blurRadius: 20,
                  offset: Offset(0, 6),
                ),
              ],
            ),
            child: widget.panel,
          ),
        ),
      ),
    );
  }
}

/// 浮层里的一行：32dp 高、12.5sp，选中项主题蓝 + 勾。
class PlayerPopupRow extends StatelessWidget {
  const PlayerPopupRow({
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

/// 浮层分割线。
class PlayerPopupDivider extends StatelessWidget {
  const PlayerPopupDivider({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.symmetric(vertical: 4),
      child: Divider(height: 1, color: Color(0x1FFFFFFF)),
    );
  }
}
