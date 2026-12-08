import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/squeeze_button.dart';
import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';

// ─────────────────────────────────────────────────────────────────────────────
// Liquid glass building blocks.
//
// The look comes from four layers, back to front:
//   1. A backdrop blur with a saturation boost, so whatever scrolls underneath
//      turns into soft, vivid colour instead of grey mush.
//   2. A faint diagonal fill plus a top sheen (light hitting the upper half).
//   3. A 1px rim whose brightness follows a diagonal gradient — bright at the
//      top-left and bottom-right corners, almost invisible in between. That
//      specular edge is what sells "glass" more than the blur does.
//   4. Shadows / the red halo, painted only OUTSIDE the shape so they never
//      show through and muddy the translucent interior.
//
// BackdropFilter is the expensive part. Pass `blur: 0` for glass that sits in
// long scrolling lists (cards, rows): on a dark ambient background the fill
// and rim alone read as glass, and the list stays at 60/120fps.
// ─────────────────────────────────────────────────────────────────────────────

final List<double> _saturation = _saturationMatrix(1.6);

List<double> _saturationMatrix(double s) {
  const lr = 0.2126, lg = 0.7152, lb = 0.0722;
  final sr = (1 - s) * lr, sg = (1 - s) * lg, sb = (1 - s) * lb;
  return <double>[
    sr + s, sg, sb, 0, 0, //
    sr, sg + s, sb, 0, 0, //
    sr, sg, sb + s, 0, 0, //
    0, 0, 0, 1, 0,
  ];
}

/// Blur, then boost saturation — the "vibrancy" of Apple-style materials.
ui.ImageFilter glassFilter(double sigma) => ui.ImageFilter.compose(
  outer: ui.ColorFilter.matrix(_saturation),
  inner: ui.ImageFilter.blur(sigmaX: sigma, sigmaY: sigma),
);

/// A translucent liquid-glass panel.
class Glass extends StatelessWidget {
  const Glass({
    super.key,
    this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(20)),
    this.blur = 22,
    this.padding,
    this.width,
    this.height,
    this.tint = Colors.white,
    this.fillOpacity = 1.0,
    this.backgroundColor,
    this.halo = false,
    this.haloStrength = 1.0,
    this.shadow = true,
    this.rimColor,
    this.rimOpacity = 1.0,
  });

  final Widget? child;
  final BorderRadius borderRadius;

  /// Backdrop blur sigma. 0 disables the BackdropFilter entirely.
  final double blur;
  final EdgeInsetsGeometry? padding;
  final double? width;
  final double? height;

  /// Colour of the glass fill. White for neutral glass, red for a tinted pane.
  final Color tint;
  final double fillOpacity;

  /// Optional solid-ish wash painted under the fill — use a translucent black
  /// when the glass floats over bright imagery so text stays legible.
  final Color? backgroundColor;

  /// Red glow around the panel (focused field, active state).
  final bool halo;
  final double haloStrength;
  final bool shadow;
  final Color? rimColor;
  final double rimOpacity;

  @override
  Widget build(BuildContext context) {
    final shadows = <BoxShadow>[
      if (shadow)
        BoxShadow(
          color: Colors.black.withValues(alpha: 0.45),
          blurRadius: 28,
          spreadRadius: -6,
          offset: const Offset(0, 12),
        ),
      if (halo) ...redHalo(strength: haloStrength),
    ];

    Widget panel = CustomPaint(
      painter: _GlassFillPainter(
        radius: borderRadius,
        tint: tint,
        opacity: fillOpacity,
        base: backgroundColor,
      ),
      foregroundPainter: GlassRimPainter(
        radius: borderRadius,
        color: rimColor ?? (halo ? AppColors.accentBright : Colors.white),
        intensity: rimOpacity * (halo ? 1.4 : 1.0),
      ),
      child: Padding(padding: padding ?? EdgeInsets.zero, child: child),
    );
    if (blur > 0) {
      panel = BackdropFilter(filter: glassFilter(blur), child: panel);
    }
    panel = ClipRRect(borderRadius: borderRadius, child: panel);
    // Always present, even with nothing to paint: adding or removing this
    // wrapper when the halo toggles would rebuild everything inside it from
    // scratch, and a focused text field inside would drop its keyboard.
    panel = CustomPaint(
      painter: shadows.isEmpty
          ? null
          : OutsideShadowPainter(radius: borderRadius, shadows: shadows),
      child: panel,
    );
    if (width != null || height != null) {
      panel = SizedBox(width: width, height: height, child: panel);
    }
    return panel;
  }
}

class _GlassFillPainter extends CustomPainter {
  _GlassFillPainter({
    required this.radius,
    required this.tint,
    required this.opacity,
    required this.base,
  });

  final BorderRadius radius;
  final Color tint;
  final double opacity;
  final Color? base;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect);
    if (base != null) canvas.drawRRect(rrect, Paint()..color = base!);
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            tint.withValues(alpha: (0.13 * opacity).clamp(0.0, 1.0)),
            tint.withValues(alpha: (0.035 * opacity).clamp(0.0, 1.0)),
          ],
        ).createShader(rect),
    );
    // Sheen: light catching the upper half of the pane.
    canvas.drawRRect(
      rrect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: (0.07 * opacity).clamp(0.0, 1.0)),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.55],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_GlassFillPainter old) =>
      old.radius != radius ||
      old.tint != tint ||
      old.opacity != opacity ||
      old.base != base;
}

/// The 1px specular edge of liquid glass.
class GlassRimPainter extends CustomPainter {
  GlassRimPainter({
    required this.radius,
    this.color = Colors.white,
    this.intensity = 1.0,
    this.strokeWidth = 1.0,
  });

  final BorderRadius radius;
  final Color color;
  final double intensity;
  final double strokeWidth;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect).deflate(strokeWidth / 2);
    double a(double v) => (v * intensity).clamp(0.0, 1.0);
    canvas.drawRRect(
      rrect,
      Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            color.withValues(alpha: a(0.45)),
            color.withValues(alpha: a(0.10)),
            color.withValues(alpha: a(0.04)),
            color.withValues(alpha: a(0.22)),
          ],
          stops: const [0.0, 0.35, 0.65, 1.0],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(GlassRimPainter old) =>
      old.radius != radius ||
      old.color != color ||
      old.intensity != intensity ||
      old.strokeWidth != strokeWidth;
}

/// Paints box shadows only outside a rounded rect, so a translucent panel
/// above them stays clean.
class OutsideShadowPainter extends CustomPainter {
  OutsideShadowPainter({required this.radius, required this.shadows});

  final BorderRadius radius;
  final List<BoxShadow> shadows;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final rrect = radius.toRRect(rect);
    var reach = 0.0;
    for (final s in shadows) {
      reach = math.max(
        reach,
        s.blurRadius * 2 + s.spreadRadius.abs() + s.offset.distance,
      );
    }
    canvas.save();
    canvas.clipPath(
      Path()
        ..fillType = PathFillType.evenOdd
        ..addRect(rect.inflate(reach + 8))
        ..addRRect(rrect),
    );
    for (final s in shadows) {
      canvas.drawRRect(
        rrect.shift(s.offset).inflate(s.spreadRadius),
        s.toPaint(),
      );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(OutsideShadowPainter old) =>
      old.radius != radius || !listEquals(old.shadows, shadows);
}

// ─────────────────────────────────────────────────────────────────────────────
// Backgrounds
// ─────────────────────────────────────────────────────────────────────────────

/// Near-black canvas lit by soft red/wine glows. Gives the glass something to
/// refract — glass on a flat colour is invisible.
class AmbientBackground extends StatelessWidget {
  const AmbientBackground({
    super.key,
    required this.child,
    this.primary = const Alignment(-0.85, -1.0),
    this.secondary = const Alignment(1.0, 0.75),
    this.intensity = 1.0,
  });

  final Widget child;
  final Alignment primary;
  final Alignment secondary;
  final double intensity;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        RepaintBoundary(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _AmbientPainter(
                primary: primary,
                secondary: secondary,
                intensity: intensity,
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _AmbientPainter extends CustomPainter {
  _AmbientPainter({
    required this.primary,
    required this.secondary,
    required this.intensity,
  });

  final Alignment primary;
  final Alignment secondary;
  final double intensity;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRect(rect, Paint()..color = AppColors.bg);
    final longest = size.longestSide;
    double a(double v) => (v * intensity).clamp(0.0, 1.0);

    void glow(
      Alignment at,
      double radius,
      List<Color> colors,
      List<double> stops,
    ) {
      final c = at.alongSize(size);
      canvas.drawRect(
        rect,
        Paint()
          ..shader = RadialGradient(
            colors: colors,
            stops: stops,
          ).createShader(Rect.fromCircle(center: c, radius: radius)),
      );
    }

    // Main red halo.
    glow(
      primary,
      longest * 0.7,
      [
        AppColors.accent.withValues(alpha: a(0.22)),
        AppColors.accentDeep.withValues(alpha: a(0.08)),
        AppColors.accentDeep.withValues(alpha: 0),
      ],
      const [0.0, 0.45, 1.0],
    );
    // Wine-coloured counter-glow for depth.
    glow(
      secondary,
      longest * 0.6,
      [
        const Color(0xFF6B0A2E).withValues(alpha: a(0.20)),
        const Color(0xFF6B0A2E).withValues(alpha: 0),
      ],
      const [0.0, 1.0],
    );
  }

  @override
  bool shouldRepaint(_AmbientPainter old) =>
      old.primary != primary ||
      old.secondary != secondary ||
      old.intensity != intensity;
}

// ─────────────────────────────────────────────────────────────────────────────
// Controls
// ─────────────────────────────────────────────────────────────────────────────

/// Round glass icon button — for controls floating over imagery.
class GlassIconButton extends StatelessWidget {
  const GlassIconButton({
    super.key,
    this.icon,
    this.child,
    this.onTap,
    this.size = 42,
    this.iconSize = 20,
    this.iconColor = Colors.white,
    this.tooltip,
    this.halo = false,
    this.blur = 18,
  });

  final IconData? icon;
  final Widget? child;
  final VoidCallback? onTap;
  final double size;
  final double iconSize;
  final Color iconColor;
  final String? tooltip;
  final bool halo;
  final double blur;

  @override
  Widget build(BuildContext context) {
    Widget button = Glass(
      width: size,
      height: size,
      blur: blur,
      borderRadius: BorderRadius.circular(size / 2),
      backgroundColor: Colors.black.withValues(alpha: 0.28),
      halo: halo,
      haloStrength: 0.8,
      shadow: !halo,
      child: Center(
        child: child ?? Icon(icon, size: iconSize, color: iconColor),
      ),
    );
    if (onTap != null) {
      button = SqueezeButton(onTap: onTap, scaleValue: 0.9, child: button);
    }
    if (tooltip != null) button = Tooltip(message: tooltip!, child: button);
    return Semantics(button: true, label: tooltip, child: button);
  }
}

/// The primary call to action: glossy red gradient with a red halo.
class HaloButton extends StatelessWidget {
  const HaloButton({
    super.key,
    required this.label,
    this.icon,
    this.onTap,
    this.height = 54,
    this.radius = 16,
    this.loading = false,
    this.fontSize = 16,
  });

  final String label;
  final IconData? icon;
  final VoidCallback? onTap;
  final double height;
  final double radius;
  final bool loading;
  final double fontSize;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !loading;
    final br = BorderRadius.circular(radius);
    return Opacity(
      opacity: enabled || loading ? 1 : 0.5,
      child: SqueezeButton(
        onTap: enabled ? onTap : null,
        child: Container(
          height: height,
          decoration: BoxDecoration(
            gradient: AppColors.accentGradient,
            borderRadius: br,
            boxShadow: enabled ? redHalo() : redHalo(strength: 0.4),
          ),
          child: CustomPaint(
            painter: _SheenPainter(radius: br),
            foregroundPainter: GlassRimPainter(radius: br, intensity: 1.3),
            child: Center(
              child:
                  loading
                      ? const SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: Colors.white,
                        ),
                      )
                      : Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (icon != null) ...[
                            Icon(
                              icon,
                              size: fontSize + 10,
                              color: Colors.white,
                            ),
                            const SizedBox(width: 8),
                          ],
                          Flexible(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: fontSize,
                                fontWeight: FontWeight.w700,
                                letterSpacing: -0.2,
                                color: Colors.white,
                              ),
                            ),
                          ),
                        ],
                      ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SheenPainter extends CustomPainter {
  _SheenPainter({required this.radius});
  final BorderRadius radius;

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    canvas.drawRRect(
      radius.toRRect(rect),
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            Colors.white.withValues(alpha: 0.22),
            Colors.white.withValues(alpha: 0),
          ],
          stops: const [0.0, 0.55],
        ).createShader(rect),
    );
  }

  @override
  bool shouldRepaint(_SheenPainter old) => old.radius != radius;
}

/// Small glass pill — genre tags, meta info, category picks.
class GlassChip extends StatelessWidget {
  const GlassChip({
    super.key,
    required this.label,
    this.icon,
    this.iconColor,
    this.onTap,
    this.padding = const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
    this.fontSize = 12.5,
    this.fontWeight = FontWeight.w600,
    this.textColor = Colors.white,
  });

  final String label;
  final IconData? icon;
  final Color? iconColor;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final double fontSize;
  final FontWeight fontWeight;
  final Color textColor;

  @override
  Widget build(BuildContext context) {
    Widget chip = Glass(
      blur: 0,
      shadow: false,
      borderRadius: BorderRadius.circular(100),
      fillOpacity: 0.9,
      padding: padding,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: fontSize + 2, color: iconColor ?? textColor),
            const SizedBox(width: 5),
          ],
          Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: fontSize,
              fontWeight: fontWeight,
              letterSpacing: -0.1,
            ),
          ),
        ],
      ),
    );
    if (onTap != null) chip = SqueezeButton(onTap: onTap, child: chip);
    return chip;
  }
}

/// Frosted app bar for pushed pages. Pair it with
/// `extendBodyBehindAppBar: true` and pad the body by [GlassAppBar.inset] so
/// content scrolls underneath the blur.
class GlassAppBar extends StatelessWidget implements PreferredSizeWidget {
  const GlassAppBar({super.key, required this.title, this.actions});

  final String title;
  final List<Widget>? actions;

  /// Height of the bar including the status bar.
  static double inset(BuildContext context) =>
      MediaQuery.paddingOf(context).top + kToolbarHeight;

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return ClipRect(
      child: BackdropFilter(
        filter: glassFilter(24),
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                AppColors.bg.withValues(alpha: 0.78),
                AppColors.bg.withValues(alpha: 0.5),
              ],
            ),
            border: Border(
              bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
            ),
          ),
          child: AppBar(
            backgroundColor: Colors.transparent,
            automaticallyImplyLeading: false,
            titleSpacing: canPop ? 4 : 20,
            leading:
                canPop
                    ? Center(
                      child: GlassIconButton(
                        icon: Icons.arrow_back_rounded,
                        size: 38,
                        blur: 0,
                        tooltip: 'Back',
                        onTap: () => Navigator.of(context).maybePop(),
                      ),
                    )
                    : null,
            title: Text(title, maxLines: 1, overflow: TextOverflow.ellipsis),
            actions: actions,
          ),
        ),
      ),
    );
  }
}

/// Top-rounded glass surface for modal bottom sheets. Use with
/// `showModalBottomSheet(backgroundColor: Colors.transparent, ...)`.
class GlassSheet extends StatelessWidget {
  const GlassSheet({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // Material 3 hands bottom sheets loose width constraints, so without
    // this a sheet would shrink to its content instead of spanning the
    // screen (up to M3's 640px sheet max).
    return SizedBox(
      width: double.infinity,
      child: Glass(
        blur: 32,
        shadow: false,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        backgroundColor: AppColors.bg.withValues(alpha: 0.62),
        child: child,
      ),
    );
  }
}

class SheetHandle extends StatelessWidget {
  const SheetHandle({super.key});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 38,
      height: 4,
      margin: const EdgeInsets.only(top: 10),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.22),
        borderRadius: BorderRadius.circular(2),
      ),
    );
  }
}

/// Rounded image frame with a glass rim and soft drop shadow — for posters
/// and stills, which are opaque so a normal shadow is fine.
class PosterFrame extends StatelessWidget {
  const PosterFrame({
    super.key,
    required this.child,
    this.radius = 14,
    this.width,
    this.height,
    this.shadow = true,
  });

  final Widget child;
  final double radius;
  final double? width;
  final double? height;
  final bool shadow;

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(radius);
    return Container(
      width: width,
      height: height,
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: br,
        boxShadow:
            shadow
                ? [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.55),
                    blurRadius: 16,
                    spreadRadius: -4,
                    offset: const Offset(0, 8),
                  ),
                ]
                : null,
      ),
      child: ClipRRect(
        borderRadius: br,
        child: CustomPaint(
          foregroundPainter: GlassRimPainter(radius: br, intensity: 0.7),
          child: child,
        ),
      ),
    );
  }
}

/// Placeholder shown inside a [PosterFrame] when there's no image.
class PosterPlaceholder extends StatelessWidget {
  const PosterPlaceholder({super.key, this.icon = Icons.movie_rounded});
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    return Container(
      color: AppColors.surface,
      alignment: Alignment.center,
      child: Icon(icon, color: Colors.white24),
    );
  }
}

/// Thin red progress bar with a glow on the filled part.
class GlowProgressBar extends StatelessWidget {
  const GlowProgressBar({super.key, required this.value, this.height = 3});

  /// 0..1, or null for indeterminate.
  final double? value;
  final double height;

  @override
  Widget build(BuildContext context) {
    final br = BorderRadius.circular(height);
    if (value == null) {
      return ClipRRect(
        borderRadius: br,
        child: LinearProgressIndicator(
          minHeight: height,
          backgroundColor: Colors.white.withValues(alpha: 0.12),
          valueColor: const AlwaysStoppedAnimation(AppColors.accent),
        ),
      );
    }
    final v = value!.clamp(0.0, 1.0);
    return Container(
      height: height,
      width: double.infinity,
      alignment: Alignment.centerLeft,
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.12),
        borderRadius: br,
      ),
      child: FractionallySizedBox(
        widthFactor: v,
        heightFactor: 1,
        child: DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: br,
            gradient: const LinearGradient(
              colors: [AppColors.accentDeep, AppColors.accentBright],
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.accent.withValues(alpha: 0.75),
                blurRadius: 8,
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Small glowing red dot — marks live / in-progress state.
class HaloDot extends StatelessWidget {
  const HaloDot({super.key, this.size = 7});
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.accentBright,
        shape: BoxShape.circle,
        boxShadow: [
          BoxShadow(
            color: AppColors.accent.withValues(alpha: 0.9),
            blurRadius: 8,
            spreadRadius: 1,
          ),
        ],
      ),
    );
  }
}

/// Glass confirm dialog.
Future<bool?> showGlassConfirm(
  BuildContext context, {
  required String title,
  required String message,
  required String confirmLabel,
  String cancelLabel = 'Cancel',
}) {
  return showDialog<bool>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder:
        (ctx) => Dialog(
          backgroundColor: Colors.transparent,
          insetPadding: const EdgeInsets.symmetric(horizontal: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 380),
            child: Glass(
              blur: 30,
              borderRadius: BorderRadius.circular(26),
              backgroundColor: AppColors.bg.withValues(alpha: 0.55),
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    message,
                    style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 14,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 22),
                  Row(
                    children: [
                      Expanded(
                        child: SqueezeButton(
                          onTap: () => Navigator.of(ctx).pop(false),
                          child: Glass(
                            blur: 0,
                            shadow: false,
                            height: 46,
                            borderRadius: BorderRadius.circular(14),
                            child: Center(
                              child: Text(
                                cancelLabel,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: HaloButton(
                          label: confirmLabel,
                          height: 46,
                          radius: 14,
                          fontSize: 14.5,
                          onTap: () => Navigator.of(ctx).pop(true),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
  );
}
