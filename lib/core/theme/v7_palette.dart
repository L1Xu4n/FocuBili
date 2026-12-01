import 'package:flutter/material.dart';

typedef _AccentPreset = ({
  Color light,
  Color lightTop,
  Color darkFill,
  Color darkFillTop,
  Color darkText,
});

const _presets = <int, _AccentPreset>{
  0xFF1677FF: (
    light: Color(0xFF2B5CE6),
    lightTop: Color(0xFF3C6DF0),
    darkFill: Color(0xFF3366EA),
    darkFillTop: Color(0xFF4476F2),
    darkText: Color(0xFF7EA9FF),
  ),
  0xFFCE2D35: (
    light: Color(0xFFC82D35),
    lightTop: Color(0xFFD93B43),
    darkFill: Color(0xFFCE3840),
    darkFillTop: Color(0xFFDF4951),
    darkText: Color(0xFFFF8087),
  ),
  0xFFFB7299: (
    light: Color(0xFFD94378),
    lightTop: Color(0xFFE85488),
    darkFill: Color(0xFFDA487C),
    darkFillTop: Color(0xFFE95B8E),
    darkText: Color(0xFFFF8AB3),
  ),
  0xFFC2188B: (
    light: Color(0xFFAE267A),
    lightTop: Color(0xFFC1348B),
    darkFill: Color(0xFFB63284),
    darkFillTop: Color(0xFFC74295),
    darkText: Color(0xFFF286C8),
  ),
  0xFFFF7043: (
    light: Color(0xFFD2522E),
    lightTop: Color(0xFFE2623E),
    darkFill: Color(0xFFD45836),
    darkFillTop: Color(0xFFE36947),
    darkText: Color(0xFFFF987A),
  ),
  0xFF00A870: (
    light: Color(0xFF0F855E),
    lightTop: Color(0xFF18986E),
    darkFill: Color(0xFF148B64),
    darkFillTop: Color(0xFF1E9E74),
    darkText: Color(0xFF49D9A6),
  ),
  0xFF00B8D4: (
    light: Color(0xFF0C7D99),
    lightTop: Color(0xFF158FAE),
    darkFill: Color(0xFF1285A2),
    darkFillTop: Color(0xFF1D97B5),
    darkText: Color(0xFF56D4F0),
  ),
  0xFF7C4DFF: (
    light: Color(0xFF614CE0),
    lightTop: Color(0xFF725EEE),
    darkFill: Color(0xFF6753E4),
    darkFillTop: Color(0xFF7865F0),
    darkText: Color(0xFFACA0FF),
  ),
};

/// V7 surface, typography and accent roles for the current theme.
@immutable
class V7ThemeTokens extends ThemeExtension<V7ThemeTokens> {
  /// Creates the complete set of roles used by V7 components.
  const V7ThemeTokens({
    required this.bg,
    required this.railBg,
    required this.surface,
    required this.surfaceSubtle,
    required this.surfaceHover,
    required this.border,
    required this.borderStrong,
    required this.text,
    required this.textSecondary,
    required this.textMuted,
    required this.accent,
    required this.accentFill,
    required this.accentFillTop,
    required this.onAccent,
    required this.accentSoft,
    required this.accentBorder,
    required this.accentText,
    required this.buttonFill,
    required this.buttonFillTop,
    required this.danger,
    required this.dangerSoft,
    required this.success,
    required this.coralNote,
    required this.cardShadows,
    required this.sheetShadows,
  });

  final Color bg;
  final Color railBg;
  final Color surface;
  final Color surfaceSubtle;
  final Color surfaceHover;
  final Color border;
  final Color borderStrong;
  final Color text;
  final Color textSecondary;
  final Color textMuted;

  /// The original V7 accent for the selected appearance.
  final Color accent;

  /// The original V7 fill, suitable for non-text accents.
  final Color accentFill;

  /// The original V7 gradient's top endpoint.
  final Color accentFillTop;
  final Color onAccent;
  final Color accentSoft;
  final Color accentBorder;

  /// Readable accent text on neutral and softly tinted V7 surfaces.
  final Color accentText;

  /// The contrast-adjusted lower endpoint for white button content.
  final Color buttonFill;

  /// The contrast-adjusted upper endpoint for white button content.
  final Color buttonFillTop;
  final Color danger;
  final Color dangerSoft;
  final Color success;
  final Color coralNote;
  final List<BoxShadow> cardShadows;
  final List<BoxShadow> sheetShadows;

  /// Resolves the original seed ID to the light or dark V7 palette.
  factory V7ThemeTokens.resolve({
    required Brightness brightness,
    Color seedColor = const Color(0xFF1677FF),
  }) {
    final dark = brightness == Brightness.dark;
    final surface = dark ? const Color(0xFF181E2A) : Colors.white;
    final hover = dark ? const Color(0x16FFFFFF) : const Color(0xFFE8ECF4);
    final preset = _presets[seedColor.toARGB32()];
    // Custom seeds keep the old hue-based contrast adjustment. An opaque
    // presentation makes legacy seeds with an alpha channel readable too.
    final seed = Color(seedColor.toARGB32() | 0xFF000000);
    final fill = dark ? preset?.darkFill : preset?.light;
    final accentFill =
        fill ?? _readableAccent(seed, Colors.white, Colors.black);
    final accentFillTop =
        (dark ? preset?.darkFillTop : preset?.lightTop) ??
        Color.lerp(accentFill, Colors.white, 0.09)!;
    final accent =
        (dark ? preset?.darkText : preset?.light) ??
        _readableAccent(seed, surface, dark ? Colors.white : Colors.black);
    final accentSoft = accent.withAlpha(dark ? 0x1C : 0x14);
    final textBackdrop = Color.alphaBlend(
      accentSoft,
      Color.alphaBlend(hover, surface),
    );
    // Apply one dark layer to both stops so the gradient keeps its hue
    // and depth. A small margin accounts for 8-bit rendering.
    final brightestStop =
        accentFill.computeLuminance() > accentFillTop.computeLuminance()
        ? accentFill
        : accentFillTop;
    final dim = _contrastBlendAmount(brightestStop, Colors.white, Colors.black);

    return V7ThemeTokens(
      bg: dark ? const Color(0xFF11151D) : const Color(0xFFF9FAFC),
      railBg: dark ? const Color(0xFF0D1017) : const Color(0xFFF3F5F9),
      surface: surface,
      surfaceSubtle: dark ? const Color(0x0BFFFFFF) : const Color(0xFFF1F4F9),
      surfaceHover: hover,
      border: dark ? const Color(0x13FFFFFF) : const Color(0x110F172A),
      borderStrong: dark ? const Color(0x26FFFFFF) : const Color(0x210F172A),
      text: dark ? const Color(0xFFF3F6FB) : const Color(0xFF111827),
      textSecondary: dark ? const Color(0xFFB3BECE) : const Color(0xFF4B5565),
      textMuted: dark ? const Color(0xFF8391A6) : const Color(0xFF6A768A),
      accent: accent,
      accentFill: accentFill,
      accentFillTop: accentFillTop,
      onAccent: Colors.white,
      accentSoft: accentSoft,
      accentBorder: accent.withAlpha(dark ? 0x44 : 0x38),
      accentText: _readableAccent(
        accent,
        textBackdrop,
        dark ? Colors.white : Colors.black,
      ),
      buttonFill: Color.lerp(accentFill, Colors.black, dim)!,
      buttonFillTop: Color.lerp(accentFillTop, Colors.black, dim)!,
      danger: dark ? const Color(0xFFFF7077) : const Color(0xFFC82D35),
      dangerSoft: dark ? const Color(0x29FF7077) : const Color(0xFFFDECEC),
      success: dark ? const Color(0xFF49D9A6) : const Color(0xFF0F855E),
      coralNote: dark ? const Color(0xFFFF8673) : const Color(0xFFFA6B56),
      cardShadows: dark
          ? const [
              BoxShadow(
                color: Color(0x47000000),
                offset: Offset(0, 2),
                blurRadius: 6,
              ),
              BoxShadow(
                color: Color(0x73000000),
                offset: Offset(0, 14),
                blurRadius: 32,
                spreadRadius: -12,
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x090F172A),
                offset: Offset(0, 1),
                blurRadius: 2,
              ),
              BoxShadow(
                color: Color(0x140F172A),
                offset: Offset(0, 10),
                blurRadius: 26,
                spreadRadius: -10,
              ),
            ],
      sheetShadows: dark
          ? const [
              BoxShadow(
                color: Color(0x7A000000),
                offset: Offset(0, -14),
                blurRadius: 36,
                spreadRadius: -6,
              ),
            ]
          : const [
              BoxShadow(
                color: Color(0x170F172A),
                offset: Offset(0, -10),
                blurRadius: 30,
                spreadRadius: -8,
              ),
            ],
    );
  }

  /// Reads the active V7 extension or derives one for a standalone widget.
  static V7ThemeTokens of(BuildContext context) {
    final theme = Theme.of(context);
    return theme.extension<V7ThemeTokens>() ??
        V7ThemeTokens.resolve(
          brightness: theme.brightness,
          seedColor: theme.colorScheme.primary,
        );
  }

  /// Moves the accent toward black or white until it clears 4.6:1.
  static Color _readableAccent(Color color, Color background, Color target) {
    final amount = _contrastBlendAmount(color, background, target);
    return Color.lerp(color, target, amount)!;
  }

  /// Finds the smallest blend step that satisfies the contrast target.
  static double _contrastBlendAmount(
    Color color,
    Color background,
    Color target,
  ) {
    final backdrop = background.computeLuminance();
    for (var step = 0; step <= 100; step++) {
      final candidate = Color.lerp(color, target, step / 100)!;
      final luminance = candidate.computeLuminance();
      final contrast = luminance > backdrop
          ? (luminance + 0.05) / (backdrop + 0.05)
          : (backdrop + 0.05) / (luminance + 0.05);
      if (contrast >= 4.6) return step / 100;
    }
    return 1;
  }

  /// Copies the palette with optional overrides for any role.
  @override
  V7ThemeTokens copyWith({
    Color? bg,
    Color? railBg,
    Color? surface,
    Color? surfaceSubtle,
    Color? surfaceHover,
    Color? border,
    Color? borderStrong,
    Color? text,
    Color? textSecondary,
    Color? textMuted,
    Color? accent,
    Color? accentFill,
    Color? accentFillTop,
    Color? onAccent,
    Color? accentSoft,
    Color? accentBorder,
    Color? accentText,
    Color? buttonFill,
    Color? buttonFillTop,
    Color? danger,
    Color? dangerSoft,
    Color? success,
    Color? coralNote,
    List<BoxShadow>? cardShadows,
    List<BoxShadow>? sheetShadows,
  }) {
    return V7ThemeTokens(
      bg: bg ?? this.bg,
      railBg: railBg ?? this.railBg,
      surface: surface ?? this.surface,
      surfaceSubtle: surfaceSubtle ?? this.surfaceSubtle,
      surfaceHover: surfaceHover ?? this.surfaceHover,
      border: border ?? this.border,
      borderStrong: borderStrong ?? this.borderStrong,
      text: text ?? this.text,
      textSecondary: textSecondary ?? this.textSecondary,
      textMuted: textMuted ?? this.textMuted,
      accent: accent ?? this.accent,
      accentFill: accentFill ?? this.accentFill,
      accentFillTop: accentFillTop ?? this.accentFillTop,
      onAccent: onAccent ?? this.onAccent,
      accentSoft: accentSoft ?? this.accentSoft,
      accentBorder: accentBorder ?? this.accentBorder,
      accentText: accentText ?? this.accentText,
      buttonFill: buttonFill ?? this.buttonFill,
      buttonFillTop: buttonFillTop ?? this.buttonFillTop,
      danger: danger ?? this.danger,
      dangerSoft: dangerSoft ?? this.dangerSoft,
      success: success ?? this.success,
      coralNote: coralNote ?? this.coralNote,
      cardShadows: cardShadows ?? this.cardShadows,
      sheetShadows: sheetShadows ?? this.sheetShadows,
    );
  }

  /// Blends all palette roles and shadow lists during a theme transition.
  @override
  V7ThemeTokens lerp(covariant V7ThemeTokens? other, double t) {
    if (other == null) return this;
    return V7ThemeTokens(
      bg: Color.lerp(bg, other.bg, t)!,
      railBg: Color.lerp(railBg, other.railBg, t)!,
      surface: Color.lerp(surface, other.surface, t)!,
      surfaceSubtle: Color.lerp(surfaceSubtle, other.surfaceSubtle, t)!,
      surfaceHover: Color.lerp(surfaceHover, other.surfaceHover, t)!,
      border: Color.lerp(border, other.border, t)!,
      borderStrong: Color.lerp(borderStrong, other.borderStrong, t)!,
      text: Color.lerp(text, other.text, t)!,
      textSecondary: Color.lerp(textSecondary, other.textSecondary, t)!,
      textMuted: Color.lerp(textMuted, other.textMuted, t)!,
      accent: Color.lerp(accent, other.accent, t)!,
      accentFill: Color.lerp(accentFill, other.accentFill, t)!,
      accentFillTop: Color.lerp(accentFillTop, other.accentFillTop, t)!,
      onAccent: Color.lerp(onAccent, other.onAccent, t)!,
      accentSoft: Color.lerp(accentSoft, other.accentSoft, t)!,
      accentBorder: Color.lerp(accentBorder, other.accentBorder, t)!,
      accentText: Color.lerp(accentText, other.accentText, t)!,
      buttonFill: Color.lerp(buttonFill, other.buttonFill, t)!,
      buttonFillTop: Color.lerp(buttonFillTop, other.buttonFillTop, t)!,
      danger: Color.lerp(danger, other.danger, t)!,
      dangerSoft: Color.lerp(dangerSoft, other.dangerSoft, t)!,
      success: Color.lerp(success, other.success, t)!,
      coralNote: Color.lerp(coralNote, other.coralNote, t)!,
      cardShadows: BoxShadow.lerpList(cardShadows, other.cardShadows, t)!,
      sheetShadows: BoxShadow.lerpList(sheetShadows, other.sheetShadows, t)!,
    );
  }
}
