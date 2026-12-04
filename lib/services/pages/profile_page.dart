import 'package:app_web_ui/services/page_transitions.dart';
import 'package:app_web_ui/services/pages/avatar_picker.dart';
import 'package:app_web_ui/services/pages/movie_detail_page.dart';
import 'package:app_web_ui/services/pages/tv_detail_page.dart';
import 'package:app_web_ui/services/responsive.dart';
import 'package:app_web_ui/shared/app_theme.dart';
import 'package:app_web_ui/shared/glass.dart';
import 'package:app_web_ui/shared/squeeze_button.dart';
import 'package:app_web_ui/stores/auth_store.dart';
import 'package:app_web_ui/stores/history_store.dart';
import 'package:app_web_ui/stores/watchlist_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_mobx/flutter_mobx.dart';

class ProfilePage extends StatefulWidget {
  const ProfilePage({super.key});

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  @override
  void initState() {
    super.initState();
    historyStore.fetch();
    watchlistStore.fetch();
  }

  Future<void> _refresh() async {
    await Future.wait([historyStore.fetch(), watchlistStore.fetch()]);
  }

  void _openDetail(int tmdbId, String mediaType) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder:
            (_) =>
                mediaType == 'tv'
                    ? TvDetailPage(tvId: tmdbId)
                    : MovieDetailPage(movieId: tmdbId),
      ),
    );
  }

  String _initials(String? name) {
    if (name == null || name.trim().isEmpty) return '?';
    final parts = name.trim().split(RegExp(r'\s+'));
    if (parts.length == 1) return parts.first.characters.first.toUpperCase();
    return (parts.first.characters.first + parts.last.characters.first)
        .toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: AmbientBackground(
        primary: const Alignment(0, -1.05),
        secondary: const Alignment(1.0, 0.8),
        child: Observer(
          builder: (_) {
            // Anything the user has tapped Play on and not finished counts as
            // "in progress". Previously this gated on progressSeconds > 30,
            // which meant freshly-played movies (initial record at 0s) only
            // appeared after the native player's first 30s+ tick — and not at
            // all if extraction failed or the user backed out early.
            final inProgress =
                historyStore.items.where((h) => !h.completed).toList();

            return RefreshIndicator(
              color: AppColors.accent,
              backgroundColor: AppColors.surfaceHigh,
              onRefresh: _refresh,
              child: CustomScrollView(
                physics: const AlwaysScrollableScrollPhysics(),
                slivers: [
                  SliverToBoxAdapter(child: _buildHero()),
                  SliverToBoxAdapter(child: _buildStatLine(inProgress.length)),
                  SliverToBoxAdapter(
                    child: _SectionHeader(
                      title: 'My Watchlist',
                      subtitle:
                          watchlistStore.items.isEmpty
                              ? 'Nothing saved yet'
                              : '${watchlistStore.items.length} '
                                  '${watchlistStore.items.length == 1 ? 'title' : 'titles'} '
                                  'to watch',
                    ),
                  ),
                  _watchlistSliver(),
                  SliverToBoxAdapter(
                    child: _SectionHeader(
                      title: 'History',
                      subtitle:
                          historyStore.items.isEmpty
                              ? 'Nothing yet'
                              : '${historyStore.items.length} '
                                  'recently watched',
                    ),
                  ),
                  _historySliver(),
                  SliverToBoxAdapter(child: _buildAccountSection()),
                  const SliverToBoxAdapter(child: SizedBox(height: 120)),
                ],
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildHero() {
    return Observer(
      builder: (_) {
        final user = authStore.user;
        final avatarPath = authStore.avatarPath;
        return Stack(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 56, 20, 8),
              child: CenteredMaxWidth(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    GestureDetector(
                      onTap: () => AvatarPickerSheet.show(context),
                      child: Stack(
                        clipBehavior: Clip.none,
                        children: [
                          _AvatarCircle(
                            avatarPath: avatarPath,
                            initials: _initials(user?.name),
                            size: 96,
                          ),
                          const Positioned(
                            right: -2,
                            bottom: -2,
                            child: GlassIconButton(
                              icon: Icons.edit_rounded,
                              size: 30,
                              iconSize: 14,
                              blur: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Text(
                      user?.name ?? 'Guest',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 24,
                        fontWeight: FontWeight.w800,
                        letterSpacing: -0.8,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      user?.email ?? '',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white54,
                        fontSize: 13,
                        letterSpacing: -0.1,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildStatLine(int inProgressCount) {
    final watchlistCount = watchlistStore.items.length;
    final completedCount = historyStore.items.where((h) => h.completed).length;
    return CenteredMaxWidth(
      padding: const EdgeInsets.fromLTRB(20, 16, 20, 4),
      child: Center(
        child: Glass(
          blur: 0,
          shadow: false,
          borderRadius: BorderRadius.circular(100),
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              _StatInline(value: watchlistCount, label: 'saved'),
              _Dot(),
              _StatInline(value: inProgressCount, label: 'watching'),
              _Dot(),
              _StatInline(
                value: completedCount,
                label: 'finished',
                valueColor: completedCount > 0 ? AppColors.accentBright : null,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAccountSection() {
    return CenteredMaxWidth(
      padding: const EdgeInsets.fromLTRB(20, 32, 20, 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(2, 0, 0, 10),
            child: Text(
              'ACCOUNT',
              style: TextStyle(
                color: Colors.white38,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                letterSpacing: 1.4,
              ),
            ),
          ),
          Glass(
            blur: 0,
            shadow: false,
            borderRadius: BorderRadius.circular(18),
            padding: const EdgeInsets.symmetric(horizontal: 14),
            child: _AccountTile(
              icon: Icons.logout_rounded,
              label: 'Sign out',
              destructive: true,
              onTap: () async {
                await authStore.logout();
                if (mounted) {
                  Navigator.of(context).popUntil((r) => r.isFirst);
                }
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _watchlistSliver() {
    return Observer(
      builder: (_) {
        final items = watchlistStore.items;
        if (items.isEmpty) {
          return const SliverToBoxAdapter(
            child: _EmptyState(
              text: 'Tap the bookmark on any title to save it',
            ),
          );
        }
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 16),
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
              final item = items[index];
              return FadeInUp(
                delay: Duration(milliseconds: 30 * (index % 12)),
                child: SqueezeButton(
                  onTap: () => _openDetail(item.tmdbId, item.mediaType),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: PosterFrame(
                          width: double.infinity,
                          child:
                              item.posterPath != null
                                  ? Image.network(
                                    'https://image.tmdb.org/t/p/w300${item.posterPath}',
                                    fit: BoxFit.cover,
                                    width: double.infinity,
                                    height: double.infinity,
                                    errorBuilder:
                                        (_, __, ___) =>
                                            const PosterPlaceholder(),
                                  )
                                  : const PosterPlaceholder(),
                        ),
                      ),
                      const SizedBox(height: 8),
                      SizedBox(
                        height: 34,
                        child: Text(
                          item.title ?? 'Unknown',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                            height: 1.25,
                            letterSpacing: -0.1,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            }, childCount: items.length),
          ),
        );
      },
    );
  }

  Widget _historySliver() {
    return Observer(
      builder: (_) {
        final items = historyStore.items;
        if (items.isEmpty) {
          return const SliverToBoxAdapter(
            child: _EmptyState(
              text: 'Hit play on something to start your history',
            ),
          );
        }
        return SliverPadding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
          sliver: SliverList.separated(
            itemCount: items.length,
            separatorBuilder: (_, __) => const SizedBox(height: 10),
            itemBuilder: (context, index) {
              final item = items[index];
              return Dismissible(
                key: ValueKey(item.id),
                direction: DismissDirection.endToStart,
                background: Container(
                  alignment: Alignment.centerRight,
                  padding: const EdgeInsets.symmetric(horizontal: 22),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0x00EF0003), AppColors.accent],
                    ),
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(
                    Icons.delete_outline_rounded,
                    color: Colors.white,
                  ),
                ),
                onDismissed: (_) => historyStore.remove(item.id),
                child: SqueezeButton(
                  onTap: () => _openDetail(item.tmdbId, item.mediaType),
                  child: Glass(
                    blur: 0,
                    shadow: false,
                    fillOpacity: 0.8,
                    borderRadius: BorderRadius.circular(18),
                    padding: const EdgeInsets.all(8),
                    child: Row(
                      children: [
                        PosterFrame(
                          width: 54,
                          height: 80,
                          radius: 11,
                          shadow: false,
                          child:
                              item.posterPath != null
                                  ? Image.network(
                                    'https://image.tmdb.org/t/p/w185${item.posterPath}',
                                    fit: BoxFit.cover,
                                    errorBuilder:
                                        (_, __, ___) =>
                                            const PosterPlaceholder(),
                                  )
                                  : const PosterPlaceholder(),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                item.title ?? 'Unknown',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 14.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: -0.2,
                                ),
                              ),
                              const SizedBox(height: 3),
                              Text(
                                item.mediaType == 'tv'
                                    ? 'TV · S${item.seasonNumber} E${item.episodeNumber}'
                                    : 'Movie',
                                style: const TextStyle(
                                  color: Colors.white38,
                                  fontSize: 11.5,
                                  letterSpacing: 0.2,
                                ),
                              ),
                              if (!item.completed &&
                                  (item.durationSeconds ?? 0) > 0) ...[
                                const SizedBox(height: 10),
                                GlowProgressBar(
                                  value:
                                      item.progressSeconds /
                                      item.durationSeconds!,
                                ),
                              ],
                            ],
                          ),
                        ),
                        const SizedBox(width: 6),
                        const Icon(
                          Icons.chevron_right_rounded,
                          color: Colors.white24,
                          size: 20,
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        );
      },
    );
  }
}

class _SectionHeader extends StatelessWidget {
  const _SectionHeader({required this.title, required this.subtitle});
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return CenteredMaxWidth(
      padding: const EdgeInsets.fromLTRB(20, 28, 20, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 19,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -0.5,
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
        ],
      ),
    );
  }
}

class _AvatarCircle extends StatelessWidget {
  const _AvatarCircle({
    required this.avatarPath,
    required this.initials,
    required this.size,
  });

  final String? avatarPath;
  final String initials;
  final double size;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: avatarPath == null ? AppColors.accentGradient : null,
        boxShadow: redHalo(strength: 1.1),
      ),
      foregroundDecoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.22),
          width: 1.5,
        ),
      ),
      alignment: Alignment.center,
      child: ClipOval(
        child:
            avatarPath != null
                ? Image.network(
                  // avatarPath now holds a full image URL (what the
                  // backend stores in `User.avatarUrl`) — no need to
                  // prepend the TMDB image base.
                  avatarPath!,
                  width: size,
                  height: size,
                  fit: BoxFit.cover,
                  errorBuilder: (_, __, ___) => _initialsLabel(),
                )
                : _initialsLabel(),
      ),
    );
  }

  Widget _initialsLabel() => Container(
    width: size,
    height: size,
    alignment: Alignment.center,
    decoration: const BoxDecoration(gradient: AppColors.accentGradient),
    child: Text(
      initials,
      style: TextStyle(
        color: Colors.white,
        fontSize: size * 0.36,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.5,
      ),
    ),
  );
}

class _StatInline extends StatelessWidget {
  const _StatInline({
    required this.value,
    required this.label,
    this.valueColor,
  });
  final int value;
  final String label;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return RichText(
      text: TextSpan(
        style: const TextStyle(fontSize: 13, letterSpacing: -0.1),
        children: [
          TextSpan(
            text: '$value ',
            style: TextStyle(
              color: valueColor ?? Colors.white,
              fontWeight: FontWeight.w700,
            ),
          ),
          TextSpan(
            text: label,
            style: const TextStyle(
              color: Colors.white54,
              fontWeight: FontWeight.w500,
            ),
          ),
        ],
      ),
    );
  }
}

class _Dot extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Container(
        width: 3,
        height: 3,
        decoration: BoxDecoration(
          color: Colors.white.withValues(alpha: 0.25),
          shape: BoxShape.circle,
        ),
      ),
    );
  }
}

class _AccountTile extends StatelessWidget {
  const _AccountTile({
    required this.icon,
    required this.label,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final color = destructive ? AppColors.accentBright : Colors.white;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 4),
        child: Row(
          children: [
            Icon(icon, color: color.withValues(alpha: 0.85), size: 19),
            const SizedBox(width: 14),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: color,
                  fontSize: 14,
                  fontWeight: FontWeight.w500,
                  letterSpacing: -0.1,
                ),
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: Colors.white.withValues(alpha: 0.25),
              size: 20,
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.text});
  final String text;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 8),
      child: Glass(
        blur: 0,
        shadow: false,
        fillOpacity: 0.6,
        width: double.infinity,
        borderRadius: BorderRadius.circular(18),
        padding: const EdgeInsets.symmetric(vertical: 22, horizontal: 18),
        child: Text(
          text,
          style: const TextStyle(
            color: Colors.white38,
            fontSize: 13,
            letterSpacing: -0.1,
          ),
        ),
      ),
    );
  }
}
