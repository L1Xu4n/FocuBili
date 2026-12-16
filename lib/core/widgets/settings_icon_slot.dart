import 'package:flutter/material.dart';

import '../theme/v7_palette.dart';

/// A decorative icon well for ListTile.leading or SwitchListTile.secondary.
class SettingsIconSlot extends StatelessWidget {
  /// Creates a standard 28 dp or compact 26 dp icon well.
  const SettingsIconSlot({
    super.key,
    required this.icon,
    this.compact = false,
    this.foregroundColor,
    this.backgroundColor,
  });

  final IconData icon;
  final bool compact;
  final Color? foregroundColor;
  final Color? backgroundColor;

  /// Draws the icon while the surrounding tile provides its accessible label.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final double size = compact ? 26 : 28;
    return SizedBox.square(
      dimension: size,
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: backgroundColor ?? tokens.accentSoft,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Center(
          child: Icon(
            icon,
            size: 15,
            color: foregroundColor ?? tokens.accentText,
          ),
        ),
      ),
    );
  }
}
