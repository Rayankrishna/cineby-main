import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/glass.dart';
import 'package:app_web_ui/shared/squeeze_button.dart';
import 'package:flutter/material.dart';

/// How far the title block is pulled up over the faded bottom of the
/// backdrop on detail pages.
const double detailTitleOverlap = 64;

/// Backdrop with the page's title block overlapping its faded bottom edge.
/// Built as one Stack (not a translated sliver) so the content paints above
/// the image and hit-testing lines up with what's on screen.
class DetailHero extends StatelessWidget {
  const DetailHero({
    super.key,
    required this.backdropPath,
    required this.child,
    this.actions = const [],
  });

  final String? backdropPath;
  final List<Widget> actions;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final h = DetailBackdrop.heightFor(context);
    return Stack(
      children: [
        DetailBackdrop(backdropPath: backdropPath, actions: actions),
        Padding(
          padding: EdgeInsets.only(top: h - detailTitleOverlap),
          child: child,
        ),
      ],
    );
  }
}

/// Hero backdrop for movie / TV detail pages. The image fades to transparent
/// (not to a flat colour) so the ambient red glow behind the page shows
/// through, and the top controls sit on it as glass buttons.
class DetailBackdrop extends StatelessWidget {
  const DetailBackdrop({
    super.key,
    required this.backdropPath,
    this.actions = const [],
  });

  final String? backdropPath;
  final List<Widget> actions;

  static double heightFor(BuildContext context) =>
      (MediaQuery.sizeOf(context).width * 0.62).clamp(300.0, 500.0);

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.sizeOf(context).width;
    final height = heightFor(context);
    final imageSize = width > 900 ? 'w1280' : 'w780';
    final top = MediaQuery.paddingOf(context).top;

    return SizedBox(
      height: height,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (backdropPath != null)
            ShaderMask(
              blendMode: BlendMode.dstIn,
              shaderCallback:
                  (r) => const LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.white, Colors.white, Colors.transparent],
                    stops: [0.0, 0.45, 1.0],
                  ).createShader(r),
              child: Image.network(
                'https://image.tmdb.org/t/p/$imageSize$backdropPath',
                fit: BoxFit.cover,
                errorBuilder: (_, __, ___) => const SizedBox.shrink(),
              ),
            ),
          // Scrim behind the status bar and the glass controls.
          const Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: 150,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Color(0x99000000), Color(0x00000000)],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            top: top + 10,
            left: 14,
            child: GlassIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: 'Back',
              onTap: () => Navigator.of(context).maybePop(),
            ),
          ),
          if (actions.isNotEmpty)
            Positioned(
              top: top + 10,
              right: 14,
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < actions.length; i++) ...[
                    if (i > 0) const SizedBox(width: 10),
                    actions[i],
                  ],
                ],
              ),
            ),
        ],
      ),
    );
  }
}

/// Glass download button for the detail page header: idle → progress ring
/// with cancel → done (red halo).
class DownloadGlassButton extends StatelessWidget {
  const DownloadGlassButton({
    super.key,
    required this.done,
    required this.progress,
    required this.onStart,
    required this.onCancel,
  });

  final bool done;

  /// null when not downloading; 0..1 (0 = indeterminate) while active.
  final double? progress;
  final VoidCallback onStart;
  final VoidCallback onCancel;

  @override
  Widget build(BuildContext context) {
    if (done) {
      return const GlassIconButton(
        icon: Icons.download_done_rounded,
        iconColor: AppColors.accentBright,
        tooltip: 'Downloaded',
        halo: true,
      );
    }
    if (progress != null) {
      final p = progress!;
      return GlassIconButton(
        tooltip: 'Cancel download',
        onTap: onCancel,
        child: Stack(
          alignment: Alignment.center,
          children: [
            SizedBox(
              width: 30,
              height: 30,
              child: CircularProgressIndicator(
                value: p > 0 ? p : null,
                strokeWidth: 2.4,
                color: AppColors.accentBright,
                backgroundColor: Colors.white12,
              ),
            ),
            const Icon(Icons.close_rounded, color: Colors.white, size: 15),
          ],
        ),
      );
    }
    return GlassIconButton(
      icon: Icons.download_rounded,
      tooltip: 'Download',
      onTap: onStart,
    );
  }
}

/// Glass bookmark toggle; glows red when the title is in the watchlist.
class WatchlistGlassButton extends StatelessWidget {
  const WatchlistGlassButton({
    super.key,
    required this.inList,
    required this.onTap,
  });

  final bool inList;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GlassIconButton(
      icon: inList ? Icons.bookmark_rounded : Icons.bookmark_outline_rounded,
      iconColor: inList ? AppColors.accentBright : Colors.white,
      tooltip: inList ? 'Remove from watchlist' : 'Add to watchlist',
      halo: inList,
      onTap: onTap,
    );
  }
}

/// Year / runtime / rating pills under the title.
class DetailMetaRow extends StatelessWidget {
  const DetailMetaRow({super.key, required this.items, this.rating});

  final List<String> items;
  final double? rating;

  @override
  Widget build(BuildContext context) {
    const pad = EdgeInsets.symmetric(horizontal: 11, vertical: 6);
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: [
        for (final t in items.where((t) => t.isNotEmpty))
          GlassChip(
            label: t,
            padding: pad,
            fontSize: 12.5,
            textColor: Colors.white70,
          ),
        if (rating != null)
          GlassChip(
            label: rating!.toStringAsFixed(1),
            icon: Icons.star_rounded,
            iconColor: AppColors.gold,
            padding: pad,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
      ],
    );
  }
}

/// Placeholder that holds the Play button's space until watch state loads.
class PlayButtonPlaceholder extends StatelessWidget {
  const PlayButtonPlaceholder({super.key});

  @override
  Widget build(BuildContext context) {
    return Glass(
      height: 54,
      blur: 0,
      shadow: false,
      borderRadius: BorderRadius.circular(16),
    );
  }
}

/// Shared "couldn't load" state for detail pages.
class DetailErrorView extends StatelessWidget {
  const DetailErrorView({super.key, required this.onRetry});

  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Container(
                width: 64,
                height: 64,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: AppColors.accent.withValues(alpha: 0.14),
                  border: Border.all(
                    color: AppColors.accent.withValues(alpha: 0.45),
                  ),
                  boxShadow: redHalo(strength: 0.6),
                ),
                child: const Icon(
                  Icons.wifi_off_rounded,
                  color: AppColors.accentBright,
                  size: 28,
                ),
              ),
              const SizedBox(height: 18),
              const Text(
                'Couldn\'t reach the catalog. Check your connection and try again.',
                style: TextStyle(color: Colors.white70, height: 1.4),
                textAlign: TextAlign.center,
              ),
              const SizedBox(height: 22),
              HaloButton(
                label: 'Try again',
                icon: Icons.refresh_rounded,
                height: 48,
                fontSize: 14.5,
                onTap: onRetry,
              ),
              const SizedBox(height: 10),
              SqueezeButton(
                onTap: () => Navigator.of(context).maybePop(),
                child: Glass(
                  height: 48,
                  blur: 0,
                  shadow: false,
                  borderRadius: BorderRadius.circular(16),
                  child: const Center(
                    child: Text(
                      'Go back',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Bold section heading used on detail pages.
class DetailSectionTitle extends StatelessWidget {
  const DetailSectionTitle(this.text, {super.key});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Text(
      text,
      style: const TextStyle(
        color: Colors.white,
        fontSize: 20,
        fontWeight: FontWeight.w800,
        letterSpacing: -0.6,
      ),
    );
  }
}
