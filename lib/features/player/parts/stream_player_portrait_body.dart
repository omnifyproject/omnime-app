part of '../stream_player_screen.dart';

extension _StreamPlayerPortraitBody on _StreamPlayerScreenState {
  Widget _buildPortraitScrollBody({
    required AnimeDetail detail,
    required AsyncValue<EpisodeStreamData> streamAsync,
    required bool isSaved,
    required List<AnimeEpisode> sortedEpisodes,
    required List<StreamQualityOption> qualities,
    required String activeQualityForDock,
    required double bottomInset,
  }) {
    return Listener(
      onPointerDown: (_) => _isPointerDown = true,
      onPointerUp: (_) => _handlePointerUpOrCancel(),
      onPointerCancel: (_) => _handlePointerUpOrCancel(),
      child: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: Stack(
          children: [
            CustomScrollView(
              physics: const BouncingScrollPhysics(
                parent: AlwaysScrollableScrollPhysics(),
              ),
              slivers: [
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'Episode $_currentEpisodeNumber · ${detail.title}',
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: OmnimeColors.textPrimary,
                                      fontSize: 16.5,
                                      fontWeight: FontWeight.w700,
                                      letterSpacing: -0.3,
                                      height: 1.25,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Row(
                                    children: [
                                      Flexible(
                                        child: Text(
                                          '${detail.typeSeasonLine} · Sub Indo',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: OmnimeColors.textMuted,
                                            fontSize: 12,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                      const Icon(
                                        Icons.star_rounded,
                                        size: 13,
                                        color: OmnimeColors.warningAmber,
                                      ),
                                      const SizedBox(width: 2),
                                      Text(
                                        detail.displayRating,
                                        style: const TextStyle(
                                          color: OmnimeColors.warningAmber,
                                          fontSize: 12,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            ),
                            const SizedBox(width: 10),
                            Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                GestureDetector(
                                  onTap: () => _handleToggleSave(detail),
                                  child: SizedBox(
                                    width: 38,
                                    height: 38,
                                    child: LiquidGlassSurface(
                                      borderRadius: BorderRadius.circular(9999),
                                      showShadow: false,
                                      blurSigma: 5.5,
                                      refraction: 0.85,
                                      dispersion: 0.55,
                                      tintAlpha: isSaved ? 0.36 : 0.26,
                                      tintColor: isSaved
                                          ? const Color(0x660057FF)
                                          : const Color(0x42121521),
                                      borderWidth: 1.25,
                                      child: Center(
                                        child: Icon(
                                          isSaved
                                              ? LucideIcons.bookmark_check
                                              : LucideIcons.bookmark,
                                          size: 16,
                                          color: isSaved
                                              ? OmnimeColors.accentBlue
                                              : OmnimeColors.textPrimary,
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                GestureDetector(
                                  onTap: () {
                                    HapticFeedback.lightImpact();
                                    final router = GoRouter.maybeOf(context);
                                    if (router != null) {
                                      router.push(
                                        '/anime/${Uri.encodeComponent(detail.id)}',
                                        extra: detail.toAnimeItem(),
                                      );
                                    } else {
                                      Navigator.of(context).push<void>(
                                        MaterialPageRoute<void>(
                                          builder: (_) => AnimeDetailScreen(
                                            animeId: detail.id,
                                            seedItem: detail.toAnimeItem(),
                                          ),
                                        ),
                                      );
                                    }
                                  },
                                  child: SizedBox(
                                    height: 38,
                                    child: LiquidGlassSurface(
                                      borderRadius: BorderRadius.circular(9999),
                                      showShadow: false,
                                      blurSigma: 5.5,
                                      refraction: 0.85,
                                      dispersion: 0.55,
                                      tintAlpha: 0.28,
                                      borderWidth: 1.25,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 13,
                                      ),
                                      child: const Center(
                                        child: Text(
                                          'Detail ›',
                                          style: TextStyle(
                                            color: OmnimeColors.accentBlue,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        if (streamAsync.isLoading && qualities.isEmpty)
                          SizedBox(
                            height: 44,
                            width: double.infinity,
                            child: LiquidGlassSurface(
                              borderRadius: BorderRadius.circular(9999),
                              showShadow: false,
                              blurSigma: 5.5,
                              refraction: 0.85,
                              dispersion: 0.55,
                              tintAlpha: 0.26,
                              borderWidth: 1.25,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                              child: const Row(
                                mainAxisAlignment: MainAxisAlignment.center,
                                children: [
                                  SizedBox(
                                    width: 14,
                                    height: 14,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: OmnimeColors.accentBlue,
                                    ),
                                  ),
                                  SizedBox(width: 9),
                                  Text(
                                    'Memuat resolusi tersedia dari server...',
                                    style: TextStyle(
                                      color: OmnimeColors.textMuted,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          )
                        else if (qualities.isNotEmpty)
                          LiquidGlassSurface(
                            borderRadius: BorderRadius.circular(9999),
                            showShadow: false,
                            blurSigma: 6.0,
                            refraction: 0.85,
                            dispersion: 0.55,
                            tintAlpha: 0.26,
                            borderWidth: 1.25,
                            padding: const EdgeInsets.all(4),
                            child: Row(
                              children: qualities.map((q) {
                                final active = q.label == activeQualityForDock;
                                return Expanded(
                                  child: GestureDetector(
                                    onTap: () => _switchQuality(q),
                                    child: AnimatedContainer(
                                      duration: const Duration(
                                        milliseconds: 200,
                                      ),
                                      curve: Curves.easeOutCubic,
                                      height: 36,
                                      decoration: BoxDecoration(
                                        color: active
                                            ? OmnimeColors.primaryBlue
                                            : Colors.transparent,
                                        borderRadius:
                                            BorderRadius.circular(9999),
                                        border: active
                                            ? Border.all(
                                                color: Colors.white.withValues(
                                                  alpha: 0.24,
                                                ),
                                                width: 1,
                                              )
                                            : null,
                                      ),
                                      child: Center(
                                        child: Text(
                                          q.label,
                                          style: TextStyle(
                                            color: active
                                                ? Colors.white
                                                : OmnimeColors.textSecondary,
                                            fontSize: 12.5,
                                            fontWeight: active
                                                ? FontWeight.w700
                                                : FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                );
                              }).toList(growable: false),
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: Padding(
                    padding: const EdgeInsets.only(top: 22),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Row(
                            children: [
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    const Text(
                                      'Daftar Episode',
                                      style: TextStyle(
                                        color: OmnimeColors.textPrimary,
                                        fontSize: 16.5,
                                        fontWeight: FontWeight.w700,
                                        letterSpacing: -0.25,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      detail.isFullDetailLoaded
                                          ? '${sortedEpisodes.length} episode · Sub Indo'
                                          : 'Memuat daftar episode · Sub Indo',
                                      style: const TextStyle(
                                        color: OmnimeColors.textMuted,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (sortedEpisodes.length > 6) ...[
                                MiniHeaderPill(
                                  label: 'Semua (${sortedEpisodes.length})',
                                  onTap: () async {
                                    HapticFeedback.lightImpact();
                                    final picked =
                                        await showPlayerEpisodesSheet(
                                      context,
                                      animeTitle: detail.title,
                                      episodes: sortedEpisodes,
                                      activeEpisodeNumber:
                                          _currentEpisodeNumber,
                                      fallbackBannerUrl: detail.bannerUrl ??
                                          detail.posterUrl,
                                      fallbackAssetBanner: detail.assetBanner ??
                                          detail.assetPoster,
                                      durationBadge:
                                          detail.episodeDurationBadge,
                                    );
                                    if (picked != null && mounted) {
                                      _switchEpisode(picked);
                                    }
                                  },
                                ),
                                const SizedBox(width: 6),
                              ],
                              if (sortedEpisodes.length > 1)
                                MiniHeaderPill(
                                  label: _sortNewestFirst
                                      ? 'Terbaru ↕'
                                      : 'Terlama ↕',
                                  onTap: () {
                                    HapticFeedback.selectionClick();
                                    _mutate(() {
                                      _sortNewestFirst = !_sortNewestFirst;
                                      _lastCenteredEpisodeNumber = null;
                                    });
                                  },
                                ),
                            ],
                          ),
                        ),
                        const SizedBox(height: 12),
                        if (sortedEpisodes.isNotEmpty &&
                            detail.relations.length > 1)
                          SizedBox(
                            height: 112,
                            child: ListView.separated(
                              controller: _episodeStripController,
                              scrollDirection: Axis.horizontal,
                              scrollCacheExtent:
                                  const ScrollCacheExtent.pixels(720),
                              clipBehavior: Clip.none,
                              physics: const BouncingScrollPhysics(
                                decelerationRate: ScrollDecelerationRate.normal,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 20,
                              ),
                              itemCount: sortedEpisodes.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(width: 12),
                              itemBuilder: (context, index) {
                                final ep = sortedEpisodes[index];
                                final isActive =
                                    ep.episodeNumber == _currentEpisodeNumber;
                                return PlayerVisualEpisodeCard(
                                  episode: ep,
                                  isActive: isActive,
                                  imageUrl: ep.thumbnailUrl ??
                                      detail.bannerUrl ??
                                      detail.posterUrl,
                                  assetPath:
                                      detail.assetBanner ?? detail.assetPoster,
                                  durationBadge: ep.durationLabel ??
                                      detail.episodeDurationBadge,
                                  onTap: () => _switchEpisode(ep),
                                );
                              },
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                if (sortedEpisodes.isNotEmpty && detail.relations.length <= 1)
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final ep = sortedEpisodes[index];
                          final isActive =
                              ep.episodeNumber == _currentEpisodeNumber;
                          return Padding(
                            padding: EdgeInsets.only(
                              bottom:
                                  index < sortedEpisodes.length - 1 ? 10 : 0,
                            ),
                            child: PlayerVerticalEpisodeRow(
                              episode: ep,
                              isActive: isActive,
                              imageUrl: ep.thumbnailUrl ??
                                  detail.bannerUrl ??
                                  detail.posterUrl,
                              assetPath:
                                  detail.assetBanner ?? detail.assetPoster,
                              durationBadge: ep.durationLabel ??
                                  detail.episodeDurationBadge,
                              onTap: () => _switchEpisode(ep),
                            ),
                          );
                        },
                        childCount: sortedEpisodes.length,
                      ),
                    ),
                  ),
                if (detail.relations.isNotEmpty)
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(20, 24, 20, 0),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'Urutan Cerita',
                            style: TextStyle(
                              color: OmnimeColors.textPrimary,
                              fontSize: 16.5,
                              fontWeight: FontWeight.w700,
                              letterSpacing: -0.25,
                            ),
                          ),
                          const SizedBox(height: 2),
                          const Text(
                            'Alur musim dari awal ke lanjutan',
                            style: TextStyle(
                              color: OmnimeColors.textMuted,
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 12),
                          ...detail.relations.take(4).map((rel) {
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: PlayerStoryRelationCard(
                                relation: rel,
                                onTap: () {
                                  final targetId = rel.id?.trim();
                                  if (targetId == null || targetId.isEmpty) {
                                    return;
                                  }
                                  HapticFeedback.lightImpact();
                                  final router = GoRouter.maybeOf(context);
                                  if (router != null) {
                                    router.push(
                                      '/anime/${Uri.encodeComponent(targetId)}',
                                    );
                                  } else {
                                    Navigator.of(context).push<void>(
                                      MaterialPageRoute<void>(
                                        builder: (_) => AnimeDetailScreen(
                                          animeId: targetId,
                                        ),
                                      ),
                                    );
                                  }
                                },
                              ),
                            );
                          }),
                        ],
                      ),
                    ),
                  ),
                SliverToBoxAdapter(
                  child: SizedBox(height: bottomInset + 28),
                ),
              ],
            ),
            OmnimeRefreshGlassPill(
              pullOffsetListenable: _pullOffset,
              triggerOffset: _StreamPlayerScreenState._refreshTriggerOffset,
              isRefreshing: _manualRefreshing,
              topOffsetExtra: 0,
            ),
          ],
        ),
      ),
    );
  }
}
