import 'package:app_web_ui/models/search_model.dart';
import 'package:app_web_ui/services/page_transitions.dart';
import 'package:app_web_ui/services/pages/embed_frame.dart'
    show webHasKeyboardPointer;
import 'package:app_web_ui/services/pages/browse_results_page.dart';
import 'package:app_web_ui/services/pages/movie_detail_page.dart';
import 'package:app_web_ui/services/pages/tv_detail_page.dart';
import 'package:app_web_ui/services/responsive.dart';
import 'package:app_web_ui/stores/history_store.dart';
import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/glass.dart';
import 'package:app_web_ui/shared/helper.dart';
import 'package:app_web_ui/shared/squeeze_button.dart';

import 'package:app_web_ui/stores/search_store.dart';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

class MyHomePage extends StatefulWidget {
  const MyHomePage({super.key, required this.title});

  final String title;

  @override
  State<MyHomePage> createState() => _MyHomePageState();
}

class _MyHomePageState extends State<MyHomePage> {
  final TextEditingController _searchController = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final SearchStore _searchStore = SearchStore();

  @override
  void initState() {
    super.initState();
    _searchStore.fetchHomeFeed();
    // Load history first, then seed the "For You" rail from it.
    historyStore.fetch().then((_) => _loadForYou());
    _searchFocus.addListener(_onFocusChanged);
    if (kIsWeb) HardwareKeyboard.instance.addHandler(_onSearchShortcut);
  }

  /// In a browser with a keyboard, the search field's badge advertises
  /// ⌘K (Ctrl+K off the Mac); touch screens don't get the badge.
  static final bool _showShortcut = kIsWeb && webHasKeyboardPointer;
  static String get _shortcutLabel =>
      defaultTargetPlatform == TargetPlatform.macOS ? '⌘K' : 'Ctrl K';

  /// ⌘K / Ctrl+K focuses search — while Home is the visible tab and no
  /// page is open on top of it.
  bool _onSearchShortcut(KeyEvent event) {
    if (event is! KeyDownEvent || event.logicalKey != LogicalKeyboardKey.keyK) {
      return false;
    }
    final keys = HardwareKeyboard.instance;
    if (!keys.isMetaPressed && !keys.isControlPressed) return false;
    if (!mounted ||
        !(ModalRoute.of(context)?.isCurrent ?? false) ||
        !Visibility.of(context)) {
      return false;
    }
    _searchFocus.requestFocus();
    return true;
  }

  // Build "For You" recommendation seeds from the most recent history items
  // (newest first), then ask the store to fetch + rank recommendations.
  Future<void> _loadForYou() async {
    final seeds =
        historyStore.items
            .map((h) => (tmdbId: h.tmdbId, mediaType: h.mediaType))
            .toList();
    await _searchStore.fetchForYou(seeds);
  }

  void _onFocusChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    if (kIsWeb) HardwareKeyboard.instance.removeHandler(_onSearchShortcut);
    _searchFocus.removeListener(_onFocusChanged);
    _searchController.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  // Fixed height of the glass header (logo row + search row), below the
  // status bar. Content is padded by this so it starts below the header and
  // then scrolls up underneath the blur.
  static const double _logoRowHeight = 36;
  static const double _searchHeight = 46;
  static const double _headerHeight = 12 + _logoRowHeight + 10 + _searchHeight + 12;

  @override
  Widget build(BuildContext context) {
    final topInset = MediaQuery.paddingOf(context).top + _headerHeight;
    return Scaffold(
      body: AmbientBackground(
        child: Stack(
          children: [
            Positioned.fill(
              child: Observer(
                builder: (_) {
                  if (_searchStore.isLoading &&
                      _searchStore.searchResults.isEmpty &&
                      _searchStore.trendingResults.isEmpty) {
                    return const Center(
                      child: CircularProgressIndicator(strokeWidth: 2.5),
                    );
                  }

                  if (_searchStore.errorMessage != null) {
                    return Center(
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(24, topInset, 24, 0),
                        child: Text(
                          _searchStore.errorMessage!,
                          textAlign: TextAlign.center,
                          style: const TextStyle(color: Colors.white70),
                        ),
                      ),
                    );
                  }

                  final isSearching = _searchStore.searchQuery.isNotEmpty;
                  if (isSearching) {
                    return _buildSearchResults(
                      _searchStore.searchResults,
                      topInset,
                    );
                  }
                  return _buildFeed(topInset);
                },
              ),
            ),
            Positioned(
              top: 0,
              left: 0,
              right: 0,
              child: _buildGlassHeader(),
            ),
          ],
        ),
      ),
    );
  }

  void _clearSearch() {
    _searchController.clear();
    _searchStore.setSearchQuery('');
    _searchFocus.unfocus();
    setState(() {});
  }

  // Frosted bar pinned to the top. Only the blur layer is clipped — the
  // search field's red focus halo is allowed to spill over the content below.
  Widget _buildGlassHeader() {
    return Stack(
      children: [
        Positioned.fill(
          child: ClipRect(
            child: BackdropFilter(
              filter: glassFilter(24),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      AppColors.bg.withValues(alpha: 0.82),
                      AppColors.bg.withValues(alpha: 0.55),
                    ],
                  ),
                  border: Border(
                    bottom: BorderSide(
                      color: Colors.white.withValues(alpha: 0.07),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        SafeArea(
          bottom: false,
          // Keep the header a fixed height even with large system text, so
          // the content inset above stays correct.
          child: MediaQuery.withClampedTextScaling(
            maxScaleFactor: 1.15,
            child: SizedBox(
              height: _headerHeight,
              child: CenteredMaxWidth(
                child: Column(
                  children: [
                    const SizedBox(height: 12),
                    SizedBox(height: _logoRowHeight, child: _buildHeader()),
                    const SizedBox(height: 10),
                    _buildSearchBar(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildHeader() {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      // Tapping the logo goes "home": clears any search. Aligned so only the
      // logo itself is tappable, not the whole row.
      child: Align(
        alignment: Alignment.centerLeft,
        child: GestureDetector(
          onTap: _clearSearch,
          behavior: HitTestBehavior.opaque,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: redHalo(strength: 0.7),
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: Image.asset(
                      'assets/favicon.jpg',
                      width: 32,
                      height: 32,
                      fit: BoxFit.cover,
                    ),
                  ),
                ),
                const SizedBox(width: 11),
                const Text(
                  "Reelix",
                  style: TextStyle(
                    fontSize: 23,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.8,
                    color: Colors.white,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildSearchBar() {
    final hasText = _searchController.text.isNotEmpty;
    final focused = _searchFocus.hasFocus;
    final active = hasText || focused;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Row(
        children: [
          Expanded(
            child: AnimatedScale(
              scale: focused ? 1.0 : 0.995,
              duration: const Duration(milliseconds: 220),
              child: Glass(
                height: _searchHeight,
                blur: 0,
                shadow: false,
                borderRadius: BorderRadius.circular(16),
                fillOpacity: active ? 1.2 : 0.8,
                halo: focused,
                haloStrength: 0.7,
                child: Row(
                  children: [
                    const SizedBox(width: 14),
                    Icon(
                      Icons.search_rounded,
                      size: 19,
                      color:
                          focused
                              ? AppColors.accentBright
                              : active
                              ? Colors.white70
                              : Colors.white38,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TextField(
                        controller: _searchController,
                        focusNode: _searchFocus,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          letterSpacing: -0.1,
                        ),
                        cursorColor: AppColors.accent,
                        cursorWidth: 1.5,
                        cursorHeight: 16,
                        decoration: const InputDecoration(
                          hintText: 'Search titles, people, genres',
                          hintStyle: TextStyle(
                            color: Colors.white30,
                            fontWeight: FontWeight.w400,
                            fontSize: 14.5,
                            letterSpacing: -0.1,
                          ),
                          isCollapsed: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.symmetric(vertical: 12),
                        ),
                        onChanged: (value) {
                          _searchStore.setSearchQuery(value);
                          setState(() {});
                        },
                      ),
                    ),
                    if (hasText) ...[
                      GestureDetector(
                        onTap: _clearSearch,
                        behavior: HitTestBehavior.opaque,
                        child: Container(
                          width: 22,
                          height: 22,
                          margin: const EdgeInsets.only(right: 12),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.14),
                            shape: BoxShape.circle,
                          ),
                          child: const Icon(
                            Icons.close_rounded,
                            color: Colors.white70,
                            size: 14,
                          ),
                        ),
                      ),
                    ] else if (_showShortcut) ...[
                      Padding(
                        padding: const EdgeInsets.only(right: 14),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.06),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.1),
                            ),
                          ),
                          child: Text(
                            _shortcutLabel,
                            style: const TextStyle(
                              color: Colors.white54,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                              letterSpacing: 0,
                            ),
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          _categoriesButton(),
        ],
      ),
    );
  }

  // Categories button sitting to the right of the search field. Tapping it
  // opens a sheet of TMDB movie genres; picking one opens GenreResultsPage.
  Widget _categoriesButton() {
    return SqueezeButton(
      onTap: _showCategoriesSheet,
      child: Glass(
        height: _searchHeight,
        blur: 0,
        shadow: false,
        borderRadius: BorderRadius.circular(16),
        padding: const EdgeInsets.symmetric(horizontal: 14),
        child: const Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(Icons.grid_view_rounded, size: 16, color: Colors.white70),
            SizedBox(width: 7),
            Text(
              'Categories',
              style: TextStyle(
                color: Colors.white,
                fontSize: 13,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.1,
              ),
            ),
          ],
        ),
      ),
    );
  }

  static const List<(int, String)> _movieGenres = [
    (28, 'Action'),
    (12, 'Adventure'),
    (16, 'Animation'),
    (35, 'Comedy'),
    (80, 'Crime'),
    (99, 'Documentary'),
    (18, 'Drama'),
    (10751, 'Family'),
    (14, 'Fantasy'),
    (36, 'History'),
    (27, 'Horror'),
    (10402, 'Music'),
    (9648, 'Mystery'),
    (10749, 'Romance'),
    (878, 'Science Fiction'),
    (53, 'Thriller'),
    (10752, 'War'),
    (37, 'Western'),
  ];

  // One pill in the Categories sheet. Closes the sheet, then runs [onTap].
  Widget _categoryChip(
    BuildContext sheetCtx, {
    required String label,
    required VoidCallback onTap,
    bool featured = false,
  }) {
    return GlassChip(
      label: label,
      icon: featured ? Icons.auto_awesome_rounded : null,
      iconColor: AppColors.accentBright,
      fontSize: 13.5,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
      onTap: () {
        Navigator.of(sheetCtx).pop();
        onTap();
      },
    );
  }

  void _showCategoriesSheet() {
    _searchFocus.unfocus();
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder:
          (ctx) => GlassSheet(
            child: SafeArea(
              top: false,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.of(ctx).size.height * 0.7,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SheetHandle(),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Container(
                                  width: 34,
                                  height: 34,
                                  decoration: BoxDecoration(
                                    gradient: AppColors.accentGradient,
                                    shape: BoxShape.circle,
                                    boxShadow: redHalo(strength: 0.8),
                                  ),
                                  child: const Icon(
                                    Icons.grid_view_rounded,
                                    color: Colors.white,
                                    size: 17,
                                  ),
                                ),
                                const SizedBox(width: 12),
                                const Text(
                                  'Categories',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 20,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: -0.6,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),
                            Wrap(
                              spacing: 10,
                              runSpacing: 10,
                              children: [
                                // Anime first — it's a TV discover (genre 16 +
                                // JP/CN origin) rather than a plain movie genre.
                                _categoryChip(
                                  ctx,
                                  label: 'Anime',
                                  featured: true,
                                  onTap:
                                      () => Navigator.of(context).push(
                                        MaterialPageRoute(
                                          builder:
                                              (_) => const GenreResultsPage(
                                                genreId: 16,
                                                genreName: 'Anime',
                                                mediaType: 'tv',
                                                extraQuery:
                                                    '&with_origin_country=JP|CN',
                                              ),
                                        ),
                                      ),
                                ),
                                for (final g in _movieGenres)
                                  _categoryChip(
                                    ctx,
                                    label: g.$2,
                                    onTap:
                                        () => Navigator.of(context).push(
                                          MaterialPageRoute(
                                            builder:
                                                (_) => GenreResultsPage(
                                                  genreId: g.$1,
                                                  genreName: g.$2,
                                                  mediaType: 'movie',
                                                ),
                                          ),
                                        ),
                                  ),
                              ],
                            ),
                          ],
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
    );
  }

  void _openDetail(SearchResult r) {
    final isTv =
        r.mediaType == 'tv' ||
        (r.mediaType == null && r.title == null && r.name != null);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) =>
                isTv
                    ? TvDetailPage(tvId: r.id)
                    : MovieDetailPage(movieId: r.id),
      ),
    );
  }

  Widget _buildSearchResults(List<SearchResult> results, double topInset) {
    if (results.isEmpty) {
      return Padding(
        padding: EdgeInsets.only(top: topInset),
        child: const Center(
          child: Text(
            'No results found',
            style: TextStyle(color: Colors.white54, fontSize: 15),
          ),
        ),
      );
    }
    return CenteredMaxWidth(
      child: CustomScrollView(
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        slivers: [
          SliverToBoxAdapter(
            child: Padding(
              padding: EdgeInsets.fromLTRB(20, topInset + 18, 20, 14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Results',
                    style: TextStyle(
                      fontSize: 24,
                      fontWeight: FontWeight.w800,
                      letterSpacing: -0.7,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    '${results.length} '
                    '${results.length == 1 ? 'match' : 'matches'} '
                    'for "${_searchStore.searchQuery}"',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white38,
                      fontSize: 12.5,
                      letterSpacing: -0.1,
                    ),
                  ),
                ],
              ),
            ),
          ),
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 110),
            sliver: SliverGrid(
              gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: posterGridColumns(
                  MediaQuery.of(context).size.width,
                ),
                childAspectRatio: 0.58,
                crossAxisSpacing: 12,
                mainAxisSpacing: 18,
              ),
              delegate: SliverChildBuilderDelegate((context, index) {
                final result = results[index];
                return FadeInUp(
                  delay: Duration(milliseconds: 30 * (index % 12)),
                  child: _PosterCard(
                    posterPath: result.posterPath,
                    title: result.title ?? result.name ?? 'Unknown',
                    onTap: () => _openDetail(result),
                  ),
                );
              }, childCount: results.length),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshFeed() async {
    await Future.wait([_searchStore.fetchHomeFeed(), historyStore.fetch()]);
    await _loadForYou();
  }

  Widget _buildFeed(double topInset) {
    return CenteredMaxWidth(
      child: _buildFeedList(topInset),
    );
  }

  Widget _buildFeedList(double topInset) {
    return RefreshIndicator(
      color: AppColors.accent,
      backgroundColor: AppColors.surfaceHigh,
      edgeOffset: topInset,
      onRefresh: _refreshFeed,
      child: ListView(
        padding: EdgeInsets.only(top: topInset + 4, bottom: 120),
        physics: const AlwaysScrollableScrollPhysics(),
        children: [
          Observer(
            builder: (_) {
              if (historyStore.items.isEmpty) return const SizedBox.shrink();
              final items = historyStore.items.take(12).toList();
              return _RailSection(
                title: 'Continue Watching',
                subtitle: 'Pick up where you left off',
                children: [
                  for (final h in items)
                    _RailPoster(
                      posterPath: h.posterPath,
                      title: h.title ?? 'Unknown',
                      progress:
                          (h.durationSeconds ?? 0) > 0 && h.progressSeconds > 0
                              ? h.progressSeconds / h.durationSeconds!
                              : null,
                      onTap: () {
                        Navigator.push(
                          context,
                          MaterialPageRoute(
                            builder:
                                (_) =>
                                    h.mediaType == 'tv'
                                        ? TvDetailPage(tvId: h.tmdbId)
                                        : MovieDetailPage(movieId: h.tmdbId),
                          ),
                        );
                      },
                    ),
                ],
              );
            },
          ),
          // For You — recommendations seeded from the user's history,
          // popularity-ranked. Hidden until there's something to show.
          Observer(
            builder: (_) {
              final items = _searchStore.forYou;
              if (items.isEmpty) return const SizedBox.shrink();
              return _RailSection(
                title: 'For You',
                subtitle: 'Based on what you\'ve watched',
                children: [
                  for (final r in items.take(20))
                    _RailPoster(
                      posterPath: r.posterPath,
                      title: r.title ?? r.name ?? 'Unknown',
                      onTap: () => _openDetail(r),
                    ),
                ],
              );
            },
          ),
          _RailSection(
            title: 'Trending Today',
            subtitle: 'What everyone\'s watching right now',
            children: [
              for (final r in _searchStore.trendingResults.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Top Movies',
            subtitle: 'Most popular this week',
            children: [
              for (final r in _searchStore.topMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Top Series',
            subtitle: 'Binge-worthy shows',
            children: [
              for (final r in _searchStore.topSeries.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Top Anime',
            subtitle: 'From Japan & China',
            children: [
              for (final r in _searchStore.topAnime.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Best in Action',
            subtitle: 'Explosions, chases, fights',
            children: [
              for (final r in _searchStore.actionMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Best in Comedy',
            subtitle: 'Laugh-out-loud picks',
            children: [
              for (final r in _searchStore.comedyMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Best in Drama',
            subtitle: 'Stories that hit hard',
            children: [
              for (final r in _searchStore.dramaMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Best in Horror',
            subtitle: 'Don\'t watch alone',
            children: [
              for (final r in _searchStore.horrorMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Best in Sci-Fi',
            subtitle: 'Worlds beyond ours',
            children: [
              for (final r in _searchStore.sciFiMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
          _RailSection(
            title: 'Best in Romance',
            subtitle: 'Love stories worth your time',
            children: [
              for (final r in _searchStore.romanceMovies.take(20))
                _RailPoster(
                  posterPath: r.posterPath,
                  title: r.title ?? r.name ?? 'Unknown',
                  onTap: () => _openDetail(r),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _RailSection extends StatelessWidget {
  const _RailSection({
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    if (children.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 14, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.6,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: Colors.white38,
                    fontSize: 12.5,
                    letterSpacing: -0.1,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 240,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              // Top room so the poster shadows aren't clipped.
              padding: const EdgeInsets.fromLTRB(20, 6, 20, 0),
              itemCount: children.length,
              separatorBuilder: (_, __) => const SizedBox(width: 12),
              itemBuilder: (_, i) => children[i],
            ),
          ),
        ],
      ),
    );
  }
}

class _RailPoster extends StatelessWidget {
  const _RailPoster({
    required this.posterPath,
    required this.title,
    required this.onTap,
    this.progress,
  });

  final String? posterPath;
  final String title;
  final VoidCallback onTap;

  /// Watch progress 0..1 — draws a glowing bar along the poster's bottom.
  final double? progress;

  @override
  Widget build(BuildContext context) {
    return SqueezeButton(
      onTap: onTap,
      child: SizedBox(
        width: 118,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            PosterFrame(
              width: 118,
              height: 176,
              child: Stack(
                fit: StackFit.expand,
                children: [
                  posterPath != null
                      ? Image.network(
                        'https://image.tmdb.org/t/p/w300$posterPath',
                        fit: BoxFit.cover,
                        errorBuilder: (_, __, ___) => const PosterPlaceholder(),
                      )
                      : const PosterPlaceholder(),
                  if (progress != null) ...[
                    const Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      height: 44,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [Colors.transparent, Color(0xCC000000)],
                          ),
                        ),
                      ),
                    ),
                    Positioned(
                      left: 8,
                      right: 8,
                      bottom: 8,
                      child: GlowProgressBar(value: progress),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 7),
            SizedBox(
              height: 32,
              child: Text(
                title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: -0.1,
                  height: 1.25,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _PosterCard extends StatelessWidget {
  const _PosterCard({
    required this.posterPath,
    required this.title,
    required this.onTap,
  });

  final String? posterPath;
  final String title;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return SqueezeButton(
      onTap: () {
        removeFocus(context);
        onTap();
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: PosterFrame(
              width: double.infinity,
              child:
                  posterPath != null
                      ? Image.network(
                        "https://image.tmdb.org/t/p/w300$posterPath",
                        fit: BoxFit.cover,
                        width: double.infinity,
                        height: double.infinity,
                        loadingBuilder: (context, child, progress) {
                          if (progress == null) return child;
                          return const Center(
                            child: SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: Colors.white30,
                              ),
                            ),
                          );
                        },
                        errorBuilder:
                            (context, error, stackTrace) =>
                                const PosterPlaceholder(),
                      )
                      : const PosterPlaceholder(),
            ),
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 34,
            child: Text(
              title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: Colors.white,
                height: 1.25,
                letterSpacing: -0.1,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
