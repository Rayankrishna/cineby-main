import 'package:app_web_ui/models/tv_detail_model.dart';
import 'package:app_web_ui/services/page_transitions.dart';
import 'package:app_web_ui/services/pages/browse_results_page.dart';
import 'package:app_web_ui/services/pages/webview.dart';
import 'package:app_web_ui/services/responsive.dart';
import 'package:app_web_ui/services/toast.dart';
import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/detail_widgets.dart';
import 'package:app_web_ui/shared/glass.dart';
import 'package:app_web_ui/shared/squeeze_button.dart';
import 'package:app_web_ui/stores/download_store.dart';
import 'package:app_web_ui/stores/history_store.dart';
import 'package:app_web_ui/stores/tv_detail_store.dart';
import 'package:app_web_ui/stores/watchlist_store.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

class TvDetailPage extends StatefulWidget {
  final int tvId;

  const TvDetailPage({super.key, required this.tvId});

  @override
  State<TvDetailPage> createState() => _TvDetailPageState();
}

class _TvDetailPageState extends State<TvDetailPage> {
  final TvDetailStore _store = TvDetailStore();
  HistoryItem? _lastWatched;
  bool _lastWatchedLoaded = false;

  @override
  void initState() {
    super.initState();
    _store.fetchTvDetail(widget.tvId);
    watchlistStore.checkContains(widget.tvId, 'tv');
    _loadLastWatched();
  }

  Future<void> _loadLastWatched() async {
    final item = await historyStore.latestForShow(widget.tvId);
    if (!mounted) return;
    setState(() {
      _lastWatched = item;
      _lastWatchedLoaded = true;
    });
  }

  String _formatYear(String? date) {
    if (date == null || date.isEmpty) return '';
    return date.split('-').first;
  }

  void _downloadEpisode(int season, int episode) {
    // Fire-and-forget. Races every provider and downloads from whichever
    // returns a stream first. Backing out mid-extraction doesn't cancel it.
    final tv = _store.tvDetail;
    downloadStore.startWithRace(
      tmdbId: widget.tvId,
      mediaType: 'tv',
      seasonNumber: season,
      episodeNumber: episode,
      title: tv?.name,
      posterPath: tv?.posterPath,
      backdropPath: tv?.backdropPath,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          'Extracting S$season · E$episode… continues in the background.',
        ),
      ),
    );
  }

  void _playEpisode(
    int season,
    int episode, {
    int progressSeconds = 0,
    int? runtimeMinutes,
  }) {
    final tv = _store.tvDetail;
    // Look up episode runtime from the loaded season if not provided.
    final ep = _store.selectedSeason?.episodes.firstWhere(
      (e) => e.seasonNumber == season && e.episodeNumber == episode,
      orElse: () => _store.selectedSeason!.episodes.first,
    );
    final runtime = runtimeMinutes ?? ep?.runtime;
    final durationSeconds =
        (runtime != null && runtime > 0) ? runtime * 60 : null;

    // No source picking — MyWidget races every provider and uses whichever
    // returns first.
    showPlayerHintToast();
    historyStore.record(
      tmdbId: widget.tvId,
      mediaType: 'tv',
      seasonNumber: season,
      episodeNumber: episode,
      progressSeconds: progressSeconds,
      durationSeconds: durationSeconds,
      title: tv?.name,
      posterPath: tv?.posterPath,
      backdropPath: tv?.backdropPath,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => MyWidget(
              tmdbId: widget.tvId,
              mediaType: 'tv',
              imdbId: tv?.imdbId,
              seasonNumber: season,
              episodeNumber: episode,
              durationSeconds: durationSeconds,
              initialProgressSeconds: progressSeconds,
              title: tv?.name,
              posterPath: tv?.posterPath,
              backdropPath: tv?.backdropPath,
            ),
      ),
    ).then((_) {
      _loadLastWatched();
      historyStore.fetch();
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: AmbientBackground(
        primary: const Alignment(-0.7, -0.25),
        secondary: const Alignment(1.0, 0.9),
        child: Observer(
          builder: (_) {
            if (_store.isLoading && _store.tvDetail == null) {
              return const Center(child: CircularProgressIndicator());
            }

            if (_store.errorMessage != null && _store.tvDetail == null) {
              return DetailErrorView(
                onRetry: () => _store.fetchTvDetail(widget.tvId),
              );
            }

            final tv = _store.tvDetail;
            if (tv == null) {
              return const Center(
                child: Text(
                  'No details available',
                  style: TextStyle(color: Colors.white70),
                ),
              );
            }

            return CustomScrollView(
              slivers: [
                SliverToBoxAdapter(
                  child: DetailHero(
                    backdropPath: tv.backdropPath,
                    actions: [
                      Observer(
                        builder: (_) {
                          final inList =
                              watchlistStore.cachedContains(
                                widget.tvId,
                                'tv',
                              ) ??
                              false;
                          return WatchlistGlassButton(
                            inList: inList,
                            onTap:
                                () => watchlistStore.toggle(
                                  tmdbId: widget.tvId,
                                  mediaType: 'tv',
                                  title: tv.name,
                                  posterPath: tv.posterPath,
                                ),
                          );
                        },
                      ),
                    ],
                    child: _buildBody(tv),
                  ),
                ),
                if (tv.seasons.isNotEmpty)
                  SliverToBoxAdapter(child: _buildSeasonPicker(tv)),
                _buildEpisodeList(),
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _buildBody(TvDetail tv) {
    final firstSeason =
        tv.seasons.isNotEmpty ? tv.seasons.first.seasonNumber : 1;
    return FadeInUp(
      duration: const Duration(milliseconds: 380),
      offset: 20,
      child: CenteredMaxWidth(
        padding: const EdgeInsets.symmetric(horizontal: 20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tv.name ?? 'Unknown',
              style: const TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.9,
                height: 1.1,
                shadows: [Shadow(color: Color(0x99000000), blurRadius: 18)],
              ),
            ),
            const SizedBox(height: 12),
            DetailMetaRow(
              items: [
                _formatYear(tv.firstAirDate),
                if (tv.numberOfSeasons != null && tv.numberOfSeasons! > 0)
                  '${tv.numberOfSeasons} Season${tv.numberOfSeasons == 1 ? '' : 's'}',
              ],
              rating: tv.voteAverage,
            ),
            const SizedBox(height: 20),
            !_lastWatchedLoaded
                ? const PlayButtonPlaceholder()
                : HaloButton(
                  icon: Icons.play_arrow_rounded,
                  label:
                      _lastWatched != null
                          ? 'Resume S${_lastWatched!.seasonNumber} · E${_lastWatched!.episodeNumber}'
                          : 'Play S$firstSeason · E1',
                  onTap: () {
                    if (_lastWatched != null) {
                      _playEpisode(
                        _lastWatched!.seasonNumber ?? 1,
                        _lastWatched!.episodeNumber ?? 1,
                        progressSeconds: _lastWatched!.progressSeconds,
                      );
                    } else {
                      _playEpisode(firstSeason, 1);
                    }
                  },
                ),
            if (_lastWatched != null &&
                _lastWatched!.durationSeconds != null &&
                _lastWatched!.durationSeconds! > 0) ...[
              const SizedBox(height: 12),
              GlowProgressBar(
                height: 4,
                value:
                    _lastWatched!.progressSeconds /
                    _lastWatched!.durationSeconds!,
              ),
            ],
            const SizedBox(height: 22),
            if (tv.tagline != null && tv.tagline!.isNotEmpty) ...[
              Text(
                tv.tagline!,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 14,
                  fontStyle: FontStyle.italic,
                ),
              ),
              const SizedBox(height: 10),
            ],
            if (tv.overview != null && tv.overview!.isNotEmpty) ...[
              Text(
                tv.overview!,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 14.5,
                  height: 1.55,
                ),
              ),
              const SizedBox(height: 18),
            ],
            if (tv.genres.isNotEmpty) ...[
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in tv.genres)
                    GlassChip(
                      label: g.name,
                      onTap:
                          () => Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder:
                                  (_) => GenreResultsPage(
                                    genreId: g.id,
                                    genreName: g.name,
                                    mediaType: 'tv',
                                  ),
                            ),
                          ),
                    ),
                ],
              ),
              const SizedBox(height: 18),
            ],
            if (tv.creatorName != null) ...[
              Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(
                      text: 'Created by  ',
                      style: TextStyle(color: Colors.white38, fontSize: 13),
                    ),
                    TextSpan(
                      text: tv.creatorName,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 20),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildSeasonPicker(TvDetail tv) {
    // Single-season shows: render a static chip instead of a dropdown — no
    // point making it tappable when there's nothing to pick.
    final singleSeason = tv.seasons.length <= 1;
    final currentSeason = tv.seasons.firstWhere(
      (s) => s.seasonNumber == _store.selectedSeasonNumber,
      orElse: () => tv.seasons.first, // safe: only called when non-empty
    );
    const seasonStyle = TextStyle(
      color: Colors.white,
      fontSize: 14,
      fontWeight: FontWeight.w600,
    );

    return CenteredMaxWidth(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 14),
      child: Row(
        children: [
          const DetailSectionTitle('Episodes'),
          const Spacer(),
          // Constrained so a long season name (e.g. "Season 1: The Original
          // Sin") truncates with ellipsis instead of pushing the row off
          // screen.
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Glass(
              blur: 0,
              shadow: false,
              borderRadius: BorderRadius.circular(14),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child:
                  singleSeason
                      ? Padding(
                        padding: const EdgeInsets.symmetric(vertical: 12),
                        child: Text(
                          currentSeason.name ??
                              'Season ${currentSeason.seasonNumber}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: seasonStyle,
                        ),
                      )
                      : DropdownButtonHideUnderline(
                        child: DropdownButton<int>(
                          value: _store.selectedSeasonNumber,
                          dropdownColor: AppColors.surfaceHigh,
                          borderRadius: BorderRadius.circular(16),
                          isExpanded: true,
                          style: seasonStyle,
                          icon: const Icon(
                            Icons.keyboard_arrow_down_rounded,
                            color: Colors.white70,
                          ),
                          selectedItemBuilder:
                              (_) =>
                                  tv.seasons
                                      .map(
                                        (s) => Align(
                                          alignment: Alignment.centerLeft,
                                          child: Text(
                                            s.name ??
                                                'Season ${s.seasonNumber}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: seasonStyle,
                                          ),
                                        ),
                                      )
                                      .toList(),
                          items:
                              tv.seasons
                                  .map(
                                    (s) => DropdownMenuItem<int>(
                                      value: s.seasonNumber,
                                      child: Text(
                                        s.name ?? 'Season ${s.seasonNumber}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                  )
                                  .toList(),
                          onChanged: (value) {
                            if (value != null) {
                              _store.fetchSeason(widget.tvId, value);
                            }
                          },
                        ),
                      ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildEpisodeList() {
    if (_store.isSeasonLoading) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Center(child: CircularProgressIndicator()),
        ),
      );
    }

    final season = _store.selectedSeason;
    if (season == null || season.episodes.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 24, horizontal: 20),
          child: Text(
            'No episodes available',
            style: TextStyle(color: Colors.white54),
          ),
        ),
      );
    }

    // Drop episodes that haven't aired yet — TMDB lists future episodes in
    // the season payload but they obviously can't be played.
    final now = DateTime.now();
    final aired =
        season.episodes.where((ep) {
          final d = ep.airDate;
          if (d == null || d.isEmpty) return false;
          final parsed = DateTime.tryParse(d);
          if (parsed == null) return false;
          return !parsed.isAfter(now);
        }).toList();

    if (aired.isEmpty) {
      return const SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.symmetric(vertical: 24, horizontal: 20),
          child: Text(
            'No episodes have aired yet',
            style: TextStyle(color: Colors.white54),
          ),
        ),
      );
    }

    return SliverList.separated(
      itemCount: aired.length,
      separatorBuilder: (_, __) => const SizedBox(height: 12),
      itemBuilder: (context, index) {
        final ep = aired[index];
        return CenteredMaxWidth(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: _EpisodeTile(
            tvId: widget.tvId,
            episode: ep,
            onTap: () => _playEpisode(ep.seasonNumber, ep.episodeNumber),
            onDownload:
                () => _downloadEpisode(ep.seasonNumber, ep.episodeNumber),
          ),
        );
      },
    );
  }
}

class _EpisodeTile extends StatelessWidget {
  const _EpisodeTile({
    required this.tvId,
    required this.episode,
    required this.onTap,
    required this.onDownload,
  });

  final int tvId;
  final Episode episode;
  final VoidCallback onTap;
  final VoidCallback onDownload;

  String get _dlKey =>
      '${tvId}_s${episode.seasonNumber}e${episode.episodeNumber}';

  @override
  Widget build(BuildContext context) {
    return SqueezeButton(
      onTap: onTap,
      child: Glass(
        blur: 0,
        shadow: false,
        borderRadius: BorderRadius.circular(18),
        fillOpacity: 0.8,
        padding: const EdgeInsets.all(10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Stack(
              alignment: Alignment.center,
              children: [
                PosterFrame(
                  width: 130,
                  height: 76,
                  radius: 12,
                  shadow: false,
                  child:
                      episode.stillPath != null
                          ? Image.network(
                            'https://image.tmdb.org/t/p/w300${episode.stillPath}',
                            fit: BoxFit.cover,
                            errorBuilder:
                                (_, __, ___) => const PosterPlaceholder(
                                  icon: Icons.tv_rounded,
                                ),
                          )
                          : const PosterPlaceholder(icon: Icons.tv_rounded),
                ),
                // Frosted play bubble. Fill + rim only (no blur) so a long
                // episode list doesn't stack dozens of backdrop filters.
                Glass(
                  width: 34,
                  height: 34,
                  blur: 0,
                  shadow: false,
                  borderRadius: BorderRadius.circular(17),
                  backgroundColor: Colors.black.withValues(alpha: 0.45),
                  child: const Icon(
                    Icons.play_arrow_rounded,
                    color: Colors.white,
                    size: 22,
                  ),
                ),
              ],
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    '${episode.episodeNumber}. ${episode.name ?? 'Episode ${episode.episodeNumber}'}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.2,
                    ),
                  ),
                  const SizedBox(height: 4),
                  if (episode.overview != null && episode.overview!.isNotEmpty)
                    Text(
                      episode.overview!,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white60,
                        fontSize: 12,
                        height: 1.35,
                      ),
                    ),
                  if (episode.runtime != null && episode.runtime! > 0) ...[
                    const SizedBox(height: 4),
                    Text(
                      '${episode.runtime}m',
                      style: const TextStyle(
                        color: Colors.white38,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            // Per-episode download icon — observes the DownloadStore so it
            // renders idle / progress / done / cancel correctly. Hit-tested
            // before the outer SqueezeButton (taps here don't start playback).
            // Hidden on the web build (no local file system).
            if (!kIsWeb)
              Observer(
                builder: (_) {
                  final active =
                      downloadStore.active
                          .where((a) => a.key == _dlKey)
                          .toList();
                  final isDone = downloadStore.completed.any(
                    (c) =>
                        c.tmdbId == tvId &&
                        c.seasonNumber == episode.seasonNumber &&
                        c.episodeNumber == episode.episodeNumber,
                  );
                  if (isDone) {
                    return Padding(
                      padding: const EdgeInsets.only(left: 8, top: 4),
                      child: Icon(
                        Icons.download_done_rounded,
                        color: AppColors.accentBright,
                        size: 28,
                        shadows: [
                          Shadow(
                            color: AppColors.accent.withValues(alpha: 0.9),
                            blurRadius: 14,
                          ),
                        ],
                      ),
                    );
                  }
                  if (active.isNotEmpty) {
                    final a = active.first;
                    final p = a.progress.clamp(0.0, 1.0);
                    // Stack a progress ring with a ✕ cancel icon in the middle.
                    // Tap the whole thing to abort + wipe partials.
                    return Padding(
                      padding: const EdgeInsets.only(left: 4),
                      child: IconButton(
                        iconSize: 44,
                        tooltip: 'Cancel download',
                        onPressed: () => downloadStore.cancel(a),
                        icon: Stack(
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
                            const Icon(
                              Icons.close_rounded,
                              color: Colors.white,
                              size: 15,
                            ),
                          ],
                        ),
                      ),
                    );
                  }
                  return IconButton(
                    iconSize: 28,
                    icon: const Icon(
                      Icons.download_rounded,
                      color: Colors.white70,
                    ),
                    tooltip: 'Download',
                    onPressed: onDownload,
                  );
                },
              ),
          ],
        ),
      ),
    );
  }
}
