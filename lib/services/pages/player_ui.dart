import 'dart:async';

import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/squeeze_button.dart';
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart' show DurationRange;

// Building blocks for the players' controls, settings and subtitles (the
// app's native player and the web player). Surfaces over the video use
// translucent fills, not backdrop blur: on iOS the video is a native view,
// and on the web an iframe, and blurring over either is costly.

/// Dark translucent surface for chips, pills and banners over the video.
BoxDecoration playerHud({double radius = 100, double alpha = 0.6}) =>
    BoxDecoration(
      color: Colors.black.withValues(alpha: alpha),
      borderRadius: BorderRadius.circular(radius),
      border: Border.all(color: Colors.white.withValues(alpha: 0.12)),
    );

/// Round translucent icon button for the player's top bar and centre.
class PlayerRoundButton extends StatelessWidget {
  const PlayerRoundButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 44,
    this.iconSize = 22,
    this.tooltip,
  });

  final IconData icon;
  final VoidCallback onTap;
  final double size;
  final double iconSize;
  final String? tooltip;

  @override
  Widget build(BuildContext context) {
    Widget b = SqueezeButton(
      onTap: onTap,
      scaleValue: 0.88,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.black.withValues(alpha: 0.32),
          border: Border.all(color: Colors.white.withValues(alpha: 0.14)),
        ),
        child: Icon(icon, color: Colors.white, size: iconSize),
      ),
    );
    if (tooltip != null) b = Tooltip(message: tooltip!, child: b);
    return Semantics(button: true, label: tooltip, child: b);
  }
}

/// Labelled shortcut under the seek bar (Speed, Subtitles, …). Icon-only
/// when [compact].
class PlayerQuickAction extends StatelessWidget {
  const PlayerQuickAction({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.onLongPress,
    this.active = false,
    this.compact = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final bool active;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.accentBright : Colors.white;
    return Semantics(
      button: true,
      label: label,
      child: SqueezeButton(
        onTap: onTap,
        onLongPress: onLongPress,
        scaleValue: 0.92,
        child: Container(
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 10 : 12,
            vertical: 9,
          ),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(100),
            color:
                active
                    ? AppColors.accent.withValues(alpha: 0.16)
                    : Colors.transparent,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: color, size: 20),
              if (!compact) ...[
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// Seek bar with buffered ranges. Scrubbing previews the time in a bubble
/// and seeks once, on release; a tap seeks straight to that point.
class PlayerSeekBar extends StatefulWidget {
  const PlayerSeekBar({
    super.key,
    required this.position,
    required this.duration,
    required this.onSeek,
    required this.formatTime,
    this.buffered = const [],
    this.onScrubStart,
    this.onScrubEnd,
  });

  final Duration position;
  final Duration duration;
  final List<DurationRange> buffered;
  final ValueChanged<Duration> onSeek;
  final String Function(Duration) formatTime;
  final VoidCallback? onScrubStart;
  final VoidCallback? onScrubEnd;

  @override
  State<PlayerSeekBar> createState() => _PlayerSeekBarState();
}

class _PlayerSeekBarState extends State<PlayerSeekBar> {
  double? _drag; // 0..1 while scrubbing
  // Where a seek just went. Shown until playback reports a nearby position,
  // so the thumb doesn't jump back to the old time while the seek runs.
  double? _settling;
  Timer? _settleTimer;

  double get _ms => widget.duration.inMilliseconds.toDouble();

  double _fraction(Duration d) =>
      _ms <= 0 ? 0 : (d.inMilliseconds / _ms).clamp(0.0, 1.0);

  @override
  void didUpdateWidget(PlayerSeekBar old) {
    super.didUpdateWidget(old);
    final s = _settling;
    if (s != null && (_fraction(widget.position) - s).abs() * _ms < 1500) {
      _settling = null;
      _settleTimer?.cancel();
    }
  }

  @override
  void dispose() {
    _settleTimer?.cancel();
    super.dispose();
  }

  void _scrubTo(double x, double width) {
    if (_drag == null) widget.onScrubStart?.call();
    setState(() => _drag = (x / width).clamp(0.0, 1.0));
  }

  void _release() {
    final f = _drag;
    if (f == null) return;
    widget.onSeek(Duration(milliseconds: (f * _ms).round()));
    setState(() {
      _drag = null;
      _settling = f;
    });
    _settleTimer?.cancel();
    _settleTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _settling = null);
    });
    widget.onScrubEnd?.call();
  }

  void _cancel() {
    if (_drag == null) return;
    setState(() => _drag = null);
    widget.onScrubEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final scrubbing = _drag != null;
    final f = _drag ?? _settling ?? _fraction(widget.position);
    final buffered = [
      for (final r in widget.buffered) (_fraction(r.start), _fraction(r.end)),
    ];
    return LayoutBuilder(
      builder: (context, box) {
        final w = box.maxWidth;
        return GestureDetector(
          behavior: HitTestBehavior.opaque,
          onHorizontalDragStart: (d) => _scrubTo(d.localPosition.dx, w),
          onHorizontalDragUpdate: (d) => _scrubTo(d.localPosition.dx, w),
          onHorizontalDragEnd: (_) => _release(),
          onHorizontalDragCancel: _cancel,
          onTapUp: (d) {
            _scrubTo(d.localPosition.dx, w);
            _release();
          },
          child: SizedBox(
            height: 36,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned.fill(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween(end: scrubbing ? 1 : 0),
                    duration: const Duration(milliseconds: 160),
                    curve: Curves.easeOutCubic,
                    builder:
                        (_, grow, __) => CustomPaint(
                          painter: _SeekPainter(
                            fraction: f,
                            buffered: buffered,
                            grow: grow,
                          ),
                        ),
                  ),
                ),
                if (scrubbing)
                  Positioned(
                    left: (f * w - 36).clamp(-8.0, w - 64),
                    bottom: 34,
                    child: Container(
                      width: 72,
                      padding: const EdgeInsets.symmetric(vertical: 5),
                      decoration: playerHud(radius: 10, alpha: 0.8),
                      child: Text(
                        widget.formatTime(
                          Duration(milliseconds: (f * _ms).round()),
                        ),
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _SeekPainter extends CustomPainter {
  _SeekPainter({
    required this.fraction,
    required this.buffered,
    required this.grow,
  });

  final double fraction;
  final List<(double, double)> buffered;
  final double grow; // 0 at rest, 1 while scrubbing

  @override
  void paint(Canvas canvas, Size size) {
    final h = 4 + 2 * grow;
    final cy = size.height / 2;
    final r = Radius.circular(h / 2);
    RRect bar(double from, double to) => RRect.fromLTRBR(
      from * size.width,
      cy - h / 2,
      to * size.width,
      cy + h / 2,
      r,
    );

    canvas.drawRRect(
      bar(0, 1),
      Paint()..color = Colors.white.withValues(alpha: 0.2),
    );
    final bufferedPaint = Paint()..color = Colors.white.withValues(alpha: 0.36);
    for (final (a, b) in buffered) {
      if (b > a) canvas.drawRRect(bar(a, b), bufferedPaint);
    }
    final played = bar(0, fraction);
    canvas.drawRRect(
      played,
      Paint()..shader = AppColors.accentGradient.createShader(played.outerRect),
    );

    final c = Offset(fraction * size.width, cy);
    final thumb = 6.5 + 3.5 * grow;
    canvas.drawCircle(
      c,
      thumb + 6 * grow,
      Paint()..color = AppColors.accent.withValues(alpha: 0.3 * grow),
    );
    canvas.drawCircle(c, thumb, Paint()..color = Colors.white);
  }

  @override
  bool shouldRepaint(_SeekPainter old) =>
      old.fraction != fraction || old.grow != grow || old.buffered != buffered;
}

// ─── Settings sheet ─────────────────────────────────────────────────────────

/// Rounded group of rows, iOS-settings style.
class PlayerSheetGroup extends StatelessWidget {
  const PlayerSheetGroup({super.key, required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(18),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0)
                Divider(
                  height: 1,
                  thickness: 1,
                  indent: 60,
                  color: Colors.white.withValues(alpha: 0.06),
                ),
              children[i],
            ],
          ],
        ),
      ),
    );
  }
}

/// Small caps heading above a [PlayerSheetGroup].
class PlayerSheetLabel extends StatelessWidget {
  const PlayerSheetLabel(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(30, 14, 30, 4),
      child: Text(
        text.toUpperCase(),
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.42),
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
          letterSpacing: 1.1,
        ),
      ),
    );
  }
}

/// One row in a [PlayerSheetGroup]: a choice (radio when [selected] is set),
/// a drill-down ([nav]) or an action.
class PlayerSheetRow extends StatelessWidget {
  const PlayerSheetRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.description,
    this.value,
    this.selected,
    this.nav = false,
  });

  final IconData icon;
  final String label;
  final String? description;
  final String? value;
  final bool? selected; // null: not a choice
  final bool nav;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final on = selected == true;
    return Material(
      type: MaterialType.transparency,
      child: InkWell(
        onTap: onTap,
        splashColor: Colors.white.withValues(alpha: 0.06),
        highlightColor: Colors.white.withValues(alpha: 0.04),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color:
                      on
                          ? AppColors.accent.withValues(alpha: 0.2)
                          : Colors.white.withValues(alpha: 0.07),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: on ? AppColors.accentBright : Colors.white70,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    if (description != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        description!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.5),
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (value != null) ...[
                const SizedBox(width: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 160),
                  child: Text(
                    value!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 13.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
              ],
              if (nav)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.chevron_right_rounded,
                    color: Colors.white.withValues(alpha: 0.35),
                    size: 22,
                  ),
                ),
              if (selected != null) ...[
                const SizedBox(width: 10),
                _RadioDot(on: on),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _RadioDot extends StatelessWidget {
  const _RadioDot({required this.on});
  final bool on;

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 200),
      curve: Curves.easeOutCubic,
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: on ? AppColors.accentGradient : null,
        border:
            on
                ? null
                : Border.all(
                  color: Colors.white.withValues(alpha: 0.28),
                  width: 2,
                ),
        boxShadow: on ? redHalo(strength: 0.5) : null,
      ),
      child: AnimatedScale(
        scale: on ? 1 : 0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOutBack,
        child: const Icon(Icons.check_rounded, size: 15, color: Colors.white),
      ),
    );
  }
}

/// Large tile for the main settings view (Speed, Subtitles, Video size).
class PlayerSheetTile extends StatelessWidget {
  const PlayerSheetTile({
    super.key,
    required this.icon,
    required this.label,
    required this.value,
    required this.onTap,
    this.active = false,
  });

  final IconData icon;
  final String label;
  final String value;
  final VoidCallback onTap;
  final bool active;

  @override
  Widget build(BuildContext context) {
    return SqueezeButton(
      onTap: onTap,
      scaleValue: 0.95,
      child: Container(
        padding: const EdgeInsets.fromLTRB(12, 12, 10, 12),
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.055),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color:
                active
                    ? AppColors.accent.withValues(alpha: 0.45)
                    : Colors.white.withValues(alpha: 0.06),
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: AppColors.accent.withValues(alpha: active ? 0.24 : 0.14),
                borderRadius: BorderRadius.circular(11),
              ),
              child: Icon(icon, size: 19, color: AppColors.accentBright),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    value,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Segmented picker with a sliding highlight.
class PlayerSegmented<T> extends StatelessWidget {
  const PlayerSegmented({
    super.key,
    required this.values,
    required this.selected,
    required this.label,
    required this.onChanged,
  });

  final List<T> values;
  final T selected;
  final String Function(T) label;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = values.indexOf(selected);
    return Container(
      height: 44,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 5),
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.055),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.white.withValues(alpha: 0.06)),
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final w = box.maxWidth / values.length;
          return Stack(
            children: [
              if (index >= 0)
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 240),
                  curve: Curves.easeOutCubic,
                  left: index * w,
                  top: 0,
                  bottom: 0,
                  width: w,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: AppColors.accentGradient,
                      borderRadius: BorderRadius.circular(10),
                      boxShadow: redHalo(strength: 0.45),
                    ),
                  ),
                ),
              Row(
                children: [
                  for (final v in values)
                    Expanded(
                      child: Semantics(
                        button: true,
                        selected: v == selected,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => onChanged(v),
                          child: Center(
                            child: AnimatedDefaultTextStyle(
                              duration: const Duration(milliseconds: 200),
                              style: TextStyle(
                                color:
                                    v == selected
                                        ? Colors.white
                                        : Colors.white.withValues(alpha: 0.6),
                                fontSize: 13.5,
                                fontWeight:
                                    v == selected
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                              ),
                              child: Text(label(v)),
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          );
        },
      ),
    );
  }
}

// ─── Subtitles ──────────────────────────────────────────────────────────────

enum SubtitleSize {
  small('S', 16),
  medium('M', 20),
  large('L', 24),
  extraLarge('XL', 29);

  const SubtitleSize(this.short, this.fontSize);
  final String short;
  final double fontSize;
}

enum SubtitleBackground {
  box('Black box', 0.85),
  soft('See-through', 0.5),
  outline('Outline', 0);

  const SubtitleBackground(this.label, this.alpha);
  final String label;
  final double alpha;
}

/// The saved subtitle look, shared by the app's player and the web player.
abstract final class SubtitleStylePrefs {
  static const _sizeKey = 'player_sub_size';
  static const _bgKey = 'player_sub_bg';

  /// The saved size and background; null for any never chosen.
  static Future<(SubtitleSize?, SubtitleBackground?)> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      return (
        SubtitleSize.values.asNameMap()[prefs.getString(_sizeKey)],
        SubtitleBackground.values.asNameMap()[prefs.getString(_bgKey)],
      );
    } catch (_) {
      return (null, null);
    }
  }

  static void save({SubtitleSize? size, SubtitleBackground? bg}) {
    SharedPreferences.getInstance()
        .then((p) {
          if (size != null) p.setString(_sizeKey, size.name);
          if (bg != null) p.setString(_bgKey, bg.name);
        })
        .catchError((_) {});
  }
}

/// Live preview of the subtitle style, over the title's backdrop (or a dark
/// gradient when there's none).
class SubtitleStylePreview extends StatelessWidget {
  const SubtitleStylePreview({
    super.key,
    required this.size,
    required this.background,
    this.backdropPath,
    this.height = 128,
  });

  final SubtitleSize size;
  final SubtitleBackground background;
  final String? backdropPath;
  final double height;

  @override
  Widget build(BuildContext context) {
    final backdrop = backdropPath;
    return Container(
      height: height,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 6),
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        gradient: const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF3A3F52), Color(0xFF8A6A4F), Color(0xFF26324A)],
        ),
      ),
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (backdrop != null)
            Image.network(
              'https://image.tmdb.org/t/p/w780$backdrop',
              fit: BoxFit.cover,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          Align(
            alignment: const Alignment(0, 0.8),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: SubtitleText(
                'This is how your subtitles\nwill look.',
                // The preview box is small; keep sizes distinguishable
                // without overflowing it.
                fontSize: size.fontSize * 0.75,
                background: background,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Caption text in the chosen style: each line in its own rounded black
/// box, or white text with a black outline.
class SubtitleText extends StatelessWidget {
  const SubtitleText(
    this.text, {
    super.key,
    required this.fontSize,
    required this.background,
  });

  final String text;
  final double fontSize;
  final SubtitleBackground background;

  @override
  Widget build(BuildContext context) {
    final style = TextStyle(
      color: Colors.white,
      fontSize: fontSize,
      fontWeight: FontWeight.w600,
      height: 1.25,
      letterSpacing: 0.1,
    );
    if (background == SubtitleBackground.outline) {
      return Stack(
        children: [
          Text(
            text,
            textAlign: TextAlign.center,
            style: style.copyWith(
              foreground:
                  Paint()
                    ..style = PaintingStyle.stroke
                    ..strokeWidth = fontSize * 0.16
                    ..strokeJoin = StrokeJoin.round
                    ..color = Colors.black,
            ),
          ),
          Text(
            text,
            textAlign: TextAlign.center,
            style: style.copyWith(
              shadows: const [
                Shadow(
                  color: Colors.black87,
                  blurRadius: 6,
                  offset: Offset(0, 1),
                ),
              ],
            ),
          ),
        ],
      );
    }
    final lines = [
      for (final l in text.split('\n'))
        if (l.trim().isNotEmpty) l.trim(),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final line in lines)
          Container(
            margin: const EdgeInsets.symmetric(vertical: 1.5),
            padding: EdgeInsets.symmetric(
              horizontal: fontSize * 0.45,
              vertical: fontSize * 0.12,
            ),
            decoration: BoxDecoration(
              color: Colors.black.withValues(alpha: background.alpha),
              borderRadius: BorderRadius.circular(fontSize * 0.28),
            ),
            child: Text(line, textAlign: TextAlign.center, style: style),
          ),
      ],
    );
  }
}
