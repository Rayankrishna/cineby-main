import 'package:app_web_ui/models/movie_detail_model.dart';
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
import 'package:app_web_ui/stores/movie_detail_store.dart';
import 'package:app_web_ui/stores/watchlist_store.dart';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

class MovieDetailPage extends StatefulWidget {
  final int movieId;

  const MovieDetailPage({super.key, required this.movieId});

  @override
  State<MovieDetailPage> createState() => _MovieDetailPageState();
}

class _MovieDetailPageState extends State<MovieDetailPage> {
  final MovieDetailStore _store = MovieDetailStore();
  HistoryItem? _lastWatched;
  bool _lastWatchedLoaded = false;

  @override
  void initState() {
    super.initState();
    _store.fetchMovieDetail(widget.movieId);
    watchlistStore.checkContains(widget.movieId, 'movie');
    _loadLastWatched();
  }

  Future<void> _loadLastWatched() async {
    final item = await historyStore.latestForMovie(widget.movieId);
    if (!mounted) return;
    setState(() {
      _lastWatched = item;
      _lastWatchedLoaded = true;
    });
  }

  void _startDownload(dynamic movie) {
    // Fire-and-forget. The DownloadStore races every provider and downloads
    // from whichever returns a stream first — backing out of the detail page
    // mid-flight no longer cancels anything. The Downloads tab shows the
    // placeholder "Extracting…" state until the stream URL is captured.
    downloadStore.startWithRace(
      tmdbId: widget.movieId,
      mediaType: 'movie',
      title: movie.title,
      posterPath: movie.posterPath,
      backdropPath: movie.backdropPath,
    );
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Extracting stream… download will continue in the background. Check the Downloads tab.',
        ),
      ),
    );
  }

  String _formatRuntime(int? minutes) {
    if (minutes == null) return '';
    final h = minutes ~/ 60;
    final m = minutes % 60;
    return '${h}h ${m}m';
  }

  String _formatYear(String? date) {
    if (date == null || date.isEmpty) return '';
    return date.split('-').first;
  }

  void _play(MovieDetail movie) {
    // No source picking — MyWidget races every provider and uses whichever
    // returns first.
    showPlayerHintToast();
    final resumeSeconds = _lastWatched?.progressSeconds ?? 0;
    historyStore.record(
      tmdbId: movie.id,
      mediaType: 'movie',
      progressSeconds: resumeSeconds,
      durationSeconds: movie.runtime != null ? movie.runtime! * 60 : null,
      title: movie.title,
      posterPath: movie.posterPath,
      backdropPath: movie.backdropPath,
    );
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) => MyWidget(
              tmdbId: movie.id,
              mediaType: 'movie',
              imdbId: movie.imdbId,
              durationSeconds:
                  movie.runtime != null ? movie.runtime! * 60 : null,
              initialProgressSeconds: resumeSeconds,
              title: movie.title,
              posterPath: movie.posterPath,
              backdropPath: movie.backdropPath,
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
            if (_store.isLoading) {
              return const Center(child: CircularProgressIndicator());
            }

            if (_store.errorMessage != null) {
              return DetailErrorView(
                onRetry: () => _store.fetchMovieDetail(widget.movieId),
              );
            }

            final movie = _store.movieDetail;
            if (movie == null) {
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
                    backdropPath: movie.backdropPath,
                    actions: [
                      // No downloads on the web build (no local file system).
                      if (!kIsWeb)
                        Observer(
                          builder: (_) {
                            final key = widget.movieId.toString();
                            final activeMatch =
                                downloadStore.active
                                    .where((a) => a.key == key)
                                    .toList();
                            final done = downloadStore.completed.any(
                              (c) => c.tmdbId == widget.movieId,
                            );
                            return DownloadGlassButton(
                              done: done,
                              progress:
                                  activeMatch.isEmpty
                                      ? null
                                      : activeMatch.first.progress.clamp(
                                        0.0,
                                        1.0,
                                      ),
                              onStart: () => _startDownload(movie),
                              onCancel:
                                  () => downloadStore.cancel(activeMatch.first),
                            );
                          },
                        ),
                      Observer(
                        builder: (_) {
                          final inList =
                              watchlistStore.cachedContains(
                                widget.movieId,
                                'movie',
                              ) ??
                              false;
                          return WatchlistGlassButton(
                            inList: inList,
                            onTap:
                                () => watchlistStore.toggle(
                                  tmdbId: widget.movieId,
                                  mediaType: 'movie',
                                  title: movie.title,
                                  posterPath: movie.posterPath,
                                ),
                          );
                        },
                      ),
                    ],
                    // Content — overlaps the faded bottom of the backdrop.
                    child: FadeInUp(
                      duration: const Duration(milliseconds: 380),
                      offset: 20,
                      child: CenteredMaxWidth(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              movie.title ?? 'Unknown',
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 30,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -0.9,
                                height: 1.1,
                                shadows: [
                                  Shadow(
                                    color: Color(0x99000000),
                                    blurRadius: 18,
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(height: 12),
                            DetailMetaRow(
                              items: [
                                _formatYear(movie.releaseDate),
                                if (movie.runtime != null && movie.runtime! > 0)
                                  _formatRuntime(movie.runtime),
                              ],
                              rating: movie.voteAverage,
                            ),
                            const SizedBox(height: 20),

                            // Play button (hidden until we know watch state)
                            !_lastWatchedLoaded
                                ? const PlayButtonPlaceholder()
                                : HaloButton(
                                  label:
                                      _lastWatched != null ? 'Resume' : 'Play',
                                  icon: Icons.play_arrow_rounded,
                                  onTap: () => _play(movie),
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

                            // Tagline
                            if (movie.tagline != null &&
                                movie.tagline!.isNotEmpty) ...[
                              Text(
                                movie.tagline!,
                                style: const TextStyle(
                                  color: Colors.white60,
                                  fontSize: 14,
                                  fontStyle: FontStyle.italic,
                                ),
                              ),
                              const SizedBox(height: 10),
                            ],

                            // Overview
                            if (movie.overview != null &&
                                movie.overview!.isNotEmpty) ...[
                              Text(
                                movie.overview!,
                                style: const TextStyle(
                                  color: Colors.white70,
                                  fontSize: 14.5,
                                  height: 1.55,
                                ),
                              ),
                              const SizedBox(height: 18),
                            ],

                            // Genres — tap to browse other movies in that genre.
                            if (movie.genres.isNotEmpty) ...[
                              Wrap(
                                spacing: 8,
                                runSpacing: 8,
                                children: [
                                  for (final g in movie.genres)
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
                                                    mediaType: 'movie',
                                                  ),
                                            ),
                                          ),
                                    ),
                                ],
                              ),
                              const SizedBox(height: 18),
                            ],

                            // Director
                            if (movie.directorName != null) ...[
                              Text.rich(
                                TextSpan(
                                  children: [
                                    const TextSpan(
                                      text: 'Director  ',
                                      style: TextStyle(
                                        color: Colors.white38,
                                        fontSize: 13,
                                      ),
                                    ),
                                    TextSpan(
                                      text: movie.directorName,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 13,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),
                            ],

                            if (movie.cast.isNotEmpty) ...[
                              const DetailSectionTitle('Cast'),
                              const SizedBox(height: 14),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Cast horizontal list
                if (movie.cast.isNotEmpty)
                  SliverToBoxAdapter(
                    child: SizedBox(
                      height: 150,
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
                        itemCount: movie.cast.length,
                        itemBuilder: (context, index) {
                          final member = movie.cast[index];
                          return SqueezeButton(
                            onTap:
                                () => Navigator.push(
                                  context,
                                  MaterialPageRoute(
                                    builder:
                                        (_) => PersonFilmographyPage(
                                          personId: member.id,
                                          personName: member.name ?? 'Actor',
                                        ),
                                  ),
                                ),
                            child: Container(
                              width: 86,
                              margin: const EdgeInsets.only(right: 12),
                              child: Column(
                                children: [
                                  PosterFrame(
                                    width: 72,
                                    height: 72,
                                    radius: 36,
                                    child:
                                        member.profilePath != null
                                            ? Image.network(
                                              'https://image.tmdb.org/t/p/w185${member.profilePath}',
                                              fit: BoxFit.cover,
                                              errorBuilder:
                                                  (
                                                    _,
                                                    __,
                                                    ___,
                                                  ) => const PosterPlaceholder(
                                                    icon: Icons.person_rounded,
                                                  ),
                                            )
                                            : const PosterPlaceholder(
                                              icon: Icons.person_rounded,
                                            ),
                                  ),
                                  const SizedBox(height: 8),
                                  Text(
                                    member.name ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                  Text(
                                    member.character ?? '',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                      color: Colors.white38,
                                      fontSize: 10.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),

                // Bottom spacing
                const SliverToBoxAdapter(child: SizedBox(height: 40)),
              ],
            );
          },
        ),
      ),
    );
  }
}
