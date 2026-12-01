import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';

import '../theme/v7_palette.dart';

/// A ceramic surface with diffuse shadows and an optional ink response.
class V7CeramicCard extends StatelessWidget {
  /// Creates a surface with optional padding, edge highlight and activation.
  const V7CeramicCard({
    super.key,
    required this.child,
    this.padding = EdgeInsets.zero,
    this.radius = 16,
    this.highlight = true,
    this.onTap,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool highlight;
  final VoidCallback? onTap;

  /// Keeps shadows outside the clipped Material that hosts the content.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final borderRadius = BorderRadius.circular(radius);
    final content = Padding(padding: padding, child: child);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: borderRadius,
        boxShadow: tokens.cardShadows,
      ),
      child: Material(
        color: tokens.surface,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: borderRadius,
          side: highlight ? BorderSide(color: tokens.border) : BorderSide.none,
        ),
        child: onTap == null
            ? content
            : InkWell(borderRadius: borderRadius, onTap: onTap, child: content),
      ),
    );
  }
}

/// A gradient action that keeps Flutter's native button and focus semantics.
class V7PrimaryButton extends StatelessWidget {
  /// Creates a button with white content and a nullable activation callback.
  const V7PrimaryButton({
    super.key,
    required this.onPressed,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
  });

  final VoidCallback? onPressed;
  final Widget child;
  final EdgeInsetsGeometry padding;

  /// Paints the gradient under the native focus, hover and press feedback.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final disabledFill = Color.alphaBlend(tokens.surfaceSubtle, tokens.surface);
    return FilledButton(
      onPressed: onPressed,
      style:
          FilledButton.styleFrom(
            padding: padding,
            minimumSize: const Size(0, 40),
            tapTargetSize: MaterialTapTargetSize.padded,
            visualDensity: VisualDensity.standard,
            foregroundColor: tokens.onAccent,
            backgroundColor: tokens.buttonFill,
            disabledForegroundColor: tokens.textSecondary,
            disabledBackgroundColor: disabledFill,
            overlayColor: Colors.black,
            shape: const StadiumBorder(),
          ).copyWith(
            // A dark interaction overlay keeps white label contrast in every state.
            backgroundBuilder: (context, states, child) {
              if (states.contains(WidgetState.disabled)) return child!;
              return Ink(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [tokens.buttonFillTop, tokens.buttonFill],
                  ),
                ),
                child: child,
              );
            },
          ),
      child: child,
    );
  }
}

/// A compact label or action with optional selection and a leading icon.
class V7PillChip extends StatelessWidget {
  /// Creates the pill in its normal or compact layout.
  const V7PillChip({
    super.key,
    required this.label,
    this.icon,
    this.selected = false,
    this.compact = false,
    this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool selected;
  final bool compact;
  final VoidCallback? onTap;

  /// Uses a native chip to expose selection and keyboard interaction.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    final foreground = selected ? tokens.accentText : tokens.textSecondary;
    final onTap = this.onTap;
    return RawChip(
      label: Text(label),
      avatar: icon == null
          ? null
          : Icon(icon, size: compact ? 13 : 14, color: foreground),
      avatarBoxConstraints: const BoxConstraints.tightFor(width: 16),
      labelStyle: TextStyle(
        color: foreground,
        fontSize: compact ? 12 : 13,
        fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
      ),
      padding: EdgeInsets.symmetric(horizontal: compact ? 6 : 8),
      backgroundColor: tokens.surfaceSubtle,
      selectedColor: tokens.accentSoft,
      side: BorderSide(color: selected ? tokens.accentBorder : tokens.border),
      shape: const StadiumBorder(),
      showCheckmark: false,
      selected: selected,
      onSelected: onTap == null ? null : (_) => onTap(),
      materialTapTargetSize: onTap == null
          ? MaterialTapTargetSize.shrinkWrap
          : MaterialTapTargetSize.padded,
      visualDensity: VisualDensity.standard,
    );
  }
}

/// A section title with an optional leading icon and trailing action.
class V7SectionHeader extends StatelessWidget {
  /// Creates a readable section heading that can wrap at larger text sizes.
  const V7SectionHeader({
    super.key,
    required this.title,
    this.icon,
    this.trailing,
  });

  final String title;
  final IconData? icon;
  final Widget? trailing;

  /// Marks the title as a heading and leaves the action independently usable.
  @override
  Widget build(BuildContext context) {
    final tokens = V7ThemeTokens.of(context);
    return Row(
      children: [
        if (icon != null) ...[
          Icon(icon, color: tokens.accentText, size: 16),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Semantics(
            header: true,
            child: Text(
              title,
              style: Theme.of(context).textTheme.titleSmall?.copyWith(
                color: tokens.text,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        if (trailing != null) ...[const SizedBox(width: 8), trailing!],
      ],
    );
  }
}

/// A dark, translucent bar suitable for controls over video.
class V7GlassBar extends StatelessWidget {
  /// Creates a bar whose backdrop blur can be enabled per surface.
  const V7GlassBar({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
    this.radius = 16,
    this.blur = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool blur;

  /// Limits the optional filter to the bar's rounded bounds.
  @override
  Widget build(BuildContext context) {
    final borderRadius = BorderRadius.circular(radius);
    final content = DecoratedBox(
      decoration: BoxDecoration(
        color: const Color(0xCD0A0E16),
        borderRadius: borderRadius,
        border: Border.all(color: const Color(0x24FFFFFF)),
      ),
      child: Padding(
        padding: padding,
        child: DefaultTextStyle.merge(
          style: const TextStyle(color: Colors.white),
          child: IconTheme.merge(
            data: const IconThemeData(color: Colors.white),
            child: child,
          ),
        ),
      ),
    );
    if (!blur) return content;
    return ClipRRect(
      borderRadius: borderRadius,
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
        child: content,
      ),
    );
  }
}

/// Applies tabular digits without dropping unrelated OpenType features.
TextStyle v7TabularFiguresStyle(TextStyle? base, {bool enabled = true}) {
  final style = base ?? const TextStyle();
  return style.copyWith(
    fontFeatures: [
      for (final feature in style.fontFeatures ?? const <FontFeature>[])
        if (feature.feature != 'tnum' &&
            (!enabled || feature.feature != 'pnum'))
          feature,
      if (enabled)
        const FontFeature.tabularFigures()
      else
        const FontFeature('tnum', 0),
    ],
  );
}
