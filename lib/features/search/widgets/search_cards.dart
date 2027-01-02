part of '../search_anime_screen.dart';

class _GenreTileSpec {
  const _GenreTileSpec({
    required this.label,
    required this.subtitle,
    required this.artwork,
  });

  final String label;
  final String subtitle;
  final String artwork;
}

class _SearchGroup extends StatelessWidget {
  const _SearchGroup({required this.children});
  final List<Widget> children;
  @override
  Widget build(BuildContext context) => Material(
    key: const ValueKey('search-suggestions'),
    color: OmnimeColors.surfaceCard,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: OmnimeColors.borderSubtle),
    ),
    child: Column(
      children: [
        for (final (i, row) in children.indexed) ...[
          if (i > 0)
            Divider(
              height: 1,
              indent: i == children.length - 1 ? 0 : 72,
              color: OmnimeColors.borderSubtle,
            ),
          row,
        ],
      ],
    ),
  );
}

class _Score extends StatelessWidget {
  const _Score(this.item);
  final AnimeItem item;
  @override
  Widget build(BuildContext context) {
    final rating = item.rating?.trim();
    if (rating == null || (double.tryParse(rating) ?? 0) <= 0) {
      return const SizedBox.shrink();
    }
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Icon(
          Icons.star_rounded,
          color: OmnimeColors.warningAmber,
          size: 16,
        ),
        const SizedBox(width: 2),
        Text(
          rating,
          semanticsLabel: 'Rating $rating',
          style: const TextStyle(
            color: OmnimeColors.textPrimary,
            fontWeight: FontWeight.w600,
            fontSize: 12,
          ),
        ),
      ],
    );
  }
}

class _SearchPoster extends StatelessWidget {
  const _SearchPoster(this.anime, {required this.width, required this.height});
  final AnimeItem anime;
  final double width, height;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: width,
    height: height,
    child: OmnimeArtwork(
      imageUrl: anime.posterUrl ?? anime.bannerUrl,
      memCacheWidth: width <= 80
          ? OmnimeArtwork.thumbCacheWidth
          : OmnimeArtwork.cardCacheWidth,
      assetPath: anime.assetPoster,
      fit: BoxFit.cover,
    ),
  );
}

// Overlap the bounding boxes so the diagonal cuts keep a constant gutter.
class _PanelCut extends CustomClipper<Path> {
  const _PanelCut(this.first, this.last, this.slant);
  final bool first, last;
  final double slant;
  @override
  Path getClip(Size size) => Path()
    ..moveTo(first ? 0 : slant, 0)
    ..lineTo(size.width, 0)
    ..lineTo(size.width - (last ? 0 : slant), size.height)
    ..lineTo(0, size.height)
    ..close();
  @override
  bool shouldReclip(_PanelCut old) =>
      first != old.first || last != old.last || slant != old.slant;
}

class _Picks extends StatefulWidget {
  const _Picks({
    super.key,
    required this.items,
    required this.onOpen,
    required this.onWatch,
  });
  final List<AnimeItem> items;
  final ValueChanged<AnimeItem> onOpen, onWatch;
  @override
  State<_Picks> createState() => _PicksState();
}

class _PicksState extends State<_Picks> {
  int selected = 0;
  double dragDistance = 0;
  void _activatePick(int index) {
    if (index == selected) {
      widget.onOpen(widget.items[index]);
    } else {
      select(index);
    }
  }

  void select(int i) {
    if (i == selected) return;
    HapticFeedback.selectionClick();
    setState(() => selected = i);
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.items.length;
    final item = widget.items[selected];
    final duration = MediaQuery.disableAnimationsOf(context)
        ? Duration.zero
        : const Duration(milliseconds: 320);
    return Column(
      children: [
        LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth;
            final height = (width * .63).clamp(188.0, 320.0);
            final narrow = (width * .168).clamp(48.0, 110.0);
            final extra = width - count * narrow;
            final slant = height * .12;
            return GestureDetector(
              onHorizontalDragStart: (_) => dragDistance = 0,
              onHorizontalDragUpdate: (d) =>
                  dragDistance += d.primaryDelta ?? 0,
              onHorizontalDragEnd: (d) {
                final velocity = d.primaryVelocity ?? 0;
                if (dragDistance.abs() < 32 && velocity.abs() < 180) {
                  return;
                }
                final direction = velocity.abs() >= 180
                    ? velocity
                    : dragDistance;
                select(
                  (selected + (direction < 0 ? 1 : -1)).clamp(0, count - 1),
                );
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: SizedBox(
                  height: height,
                  child: Stack(
                    children: [
                      for (final (i, pick) in widget.items.indexed)
                        AnimatedPositioned(
                          duration: duration,
                          curve: Curves.easeOutCubic,
                          top: 0,
                          bottom: 0,
                          left:
                              i * narrow +
                              (i > selected ? extra : 0) -
                              (i == 0 ? 0 : slant / 2 - 2),
                          right:
                              (count - i - 1) * narrow +
                              (i < selected ? extra : 0) -
                              (i == count - 1 ? 0 : slant / 2 - 2),
                          child: ClipPath(
                            clipper: _PanelCut(i == 0, i == count - 1, slant),
                            child: Semantics(
                              button: true,
                              selected: i == selected,
                              label: pick.title,
                              onTap: () => _activatePick(i),
                              excludeSemantics: true,
                              child: GestureDetector(
                                key: ValueKey('pick-$i'),
                                onTap: () => _activatePick(i),
                                child: Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    OmnimeArtwork(
                                      imageUrl:
                                          pick.posterUrl ?? pick.bannerUrl,
                                      memCacheWidth: OmnimeArtwork.cardCacheWidth,
                                      assetPath:
                                          pick.assetPoster ?? pick.assetBanner,
                                      alignment: const Alignment(0, -.45),
                                      fit: BoxFit.cover,
                                    ),
                                    AnimatedContainer(
                                      duration: duration,
                                      color: Colors.black.withValues(
                                        alpha: i == selected ? 0 : .4,
                                      ),
                                    ),
                                    const DecoratedBox(
                                      decoration: BoxDecoration(
                                        gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                            Colors.transparent,
                                            Color(0xc0060a12),
                                          ],
                                          stops: [.68, 1],
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      left: 10,
                                      bottom: 7,
                                      child: Text(
                                        '0${i + 1}',
                                        textScaler: TextScaler.noScaling,
                                        style: TextStyle(
                                          fontSize: 22,
                                          letterSpacing: -1.3,
                                          fontStyle: FontStyle.italic,
                                          fontWeight: FontWeight.w900,
                                          color: i == selected
                                              ? Colors.white
                                              : Colors.white70,
                                        ),
                                      ),
                                    ),
                                  ],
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
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: () => widget.onOpen(item),
                child: AnimatedSwitcher(
                  duration: duration,
                  layoutBuilder: (current, previous) => Stack(
                    alignment: Alignment.centerLeft,
                    children: [...previous, ?current],
                  ),
                  child: Column(
                    key: ValueKey(item.id),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 19,
                          letterSpacing: -.45,
                          height: 1.15,
                          color: Colors.white,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Row(
                        children: [
                          _Score(item),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              [
                                item.type,
                                if ((item.currentEpisode ?? 0) > 0)
                                  'Ep ${item.currentEpisode}',
                                ...item.genres.take(2),
                              ].join(' · '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: OmnimeColors.textSecondary,
                                fontSize: 12,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(width: 12),
            IconButton.filled(
              tooltip: 'Putar ${item.title}',
              style: IconButton.styleFrom(
                backgroundColor: OmnimeColors.primaryBlue,
                foregroundColor: Colors.white,
                minimumSize: const Size.square(46),
              ),
              onPressed: () => widget.onWatch(item),
              icon: const Icon(Icons.play_arrow_rounded, size: 28),
            ),
          ],
        ),
      ],
    );
  }
}

class _GridPoster extends StatelessWidget {
  const _GridPoster({
    required this.item,
    required this.onOpen,
    required this.onWatch,
  });
  final AnimeItem item;
  final VoidCallback onOpen, onWatch;
  @override
  Widget build(BuildContext context) => Material(
    color: OmnimeColors.surfaceCard,
    borderRadius: BorderRadius.circular(14),
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onOpen,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AspectRatio(
            aspectRatio: 1 / 1.45,
            child: Stack(
              fit: StackFit.expand,
              children: [
                _SearchPoster(
                  item,
                  width: double.infinity,
                  height: double.infinity,
                ),
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, OmnimeColors.surfaceCard],
                      stops: [.54, 1],
                    ),
                  ),
                ),
                Positioned(
                  left: 9,
                  right: 0,
                  bottom: 0,
                  child: Row(
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: _Score(item),
                          ),
                        ),
                      ),
                      IconButton(
                        tooltip: 'Tonton ${item.title}',
                        onPressed: onWatch,
                        icon: const Icon(
                          Icons.play_circle_fill_rounded,
                          size: 26,
                          color: Colors.white,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 9),
            child: Text(
              item.title,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 13,
                height: 1.21,
                fontWeight: FontWeight.w700,
                color: Colors.white,
              ),
            ),
          ),
          const Spacer(),
          Padding(
            padding: const EdgeInsets.fromLTRB(9, 2, 9, 8),
            child: Text(
              [
                item.type,
                if ((item.currentEpisode ?? 0) > 0) 'Ep ${item.currentEpisode}',
              ].join(' · '),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontSize: 11,
                height: 1.2,
                color: OmnimeColors.textSecondary,
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _SearchMatch extends StatelessWidget {
  const _SearchMatch({
    required this.anime,
    required this.onTap,
    required this.onWatch,
    this.query = '',
  });
  final AnimeItem anime;
  final VoidCallback onTap;
  final VoidCallback onWatch;
  final String query;
  @override
  Widget build(BuildContext context) {
    final match = query.isEmpty
        ? null
        : RegExp(RegExp.escape(query), caseSensitive: false)
              .firstMatch(anime.title);
    final meta = [
      anime.type,
      if (anime.currentEpisode != null && anime.currentEpisode! > 0)
        'Ep ${anime.currentEpisode}'
      else
        anime.status,
    ].where((v) => v.trim().isNotEmpty).join(' · ');
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    final title = anime.title;
    const style = TextStyle(
      color: OmnimeColors.textPrimary,
      fontSize: 14,
      fontWeight: FontWeight.w600,
      height: 1.25,
    );
    return Semantics(
      button: true,
      child: InkWell(
        onTap: onTap,
        child: Row(
          children: [
            ClipPath(
              clipper: const _PanelCut(true, false, 9),
              child: _SearchPoster(anime, width: 62, height: 80),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (match == null)
                      Text(
                        title,
                        style: style,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      )
                    else
                      Text.rich(
                        TextSpan(
                          children: [
                            TextSpan(text: title.substring(0, match.start)),
                            TextSpan(
                              text: title.substring(match.start, match.end),
                              style: const TextStyle(
                                color: Color(0xff9ac3ff),
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            TextSpan(text: title.substring(match.end)),
                          ],
                        ),
                        style: style,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                      ),
                    const SizedBox(height: 4),
                    Wrap(
                      spacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          meta,
                          maxLines: large ? 2 : 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: OmnimeColors.textSecondary,
                          ),
                        ),
                        _Score(anime),
                      ],
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(width: 4),
            IconButton(
              tooltip: 'Putar $title',
              onPressed: onWatch,
              icon: const Icon(
                Icons.play_circle_fill_rounded,
                color: OmnimeColors.accentBlue,
                size: 26,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GenreExploreCard extends StatelessWidget {
  const _GenreExploreCard({required this.spec, required this.onTap});
  final _GenreTileSpec spec;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final compact =
            box.maxWidth < 160 ||
            MediaQuery.textScalerOf(context).scale(14) > 17;
        return Material(
          color: OmnimeColors.surfaceCard,
          child: Stack(
            children: [
              Positioned.fill(
                child: Align(
                  alignment: Alignment.centerRight,
                  child: FractionallySizedBox(
                    widthFactor: .6,
                    heightFactor: 1,
                    child: ClipPath(
                      clipper: const _PanelCut(false, true, 20),
                      child: Image.asset(
                        spec.artwork,
                        key: ValueKey('genre-${spec.label}'),
                        fit: BoxFit.cover,
                        alignment: const Alignment(0, -.48),
                        cacheWidth: 360,
                        excludeFromSemantics: true,
                      ),
                    ),
                  ),
                ),
              ),
              const Positioned.fill(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        OmnimeColors.surfaceCard,
                        Color(0xe9121821),
                        Colors.transparent,
                      ],
                      stops: [0, .46, .86],
                    ),
                  ),
                ),
              ),
              Material(
                color: Colors.transparent,
                child: InkWell(
                  onTap: onTap,
                  child: Container(
                    alignment: Alignment.centerLeft,
                    padding: EdgeInsets.fromLTRB(compact ? 10 : 14, 20, 4, 20),
                    constraints: const BoxConstraints(minHeight: 80),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          spec.label,
                          style: TextStyle(
                            fontSize: compact ? 15 : 17,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.4,
                            color: Colors.white,
                          ),
                        ),
                        const SizedBox(height: 3),
                        Text(
                          spec.subtitle,
                          style: TextStyle(
                            fontSize: compact ? 11 : 12,
                            fontWeight: FontWeight.w500,
                            color: OmnimeColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

/// Search result row that hydrates cached synopses from `/anime/detail`.
class _SearchResultCard extends ConsumerWidget {
  const _SearchResultCard({
    required this.anime,
    required this.onTap,
    required this.onWatch,
    this.featured = false,
    required this.first,
    required this.last,
  });
  final bool featured, first, last;
  final AnimeItem anime;
  final VoidCallback onTap;
  final VoidCallback onWatch;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final isMovie = anime.type.toLowerCase().contains('movie');
    final metaParts = <String>[
      if (!isMovie) anime.status,
      anime.type,
      if (anime.genres.isNotEmpty) anime.genres.take(3).join(', '),
    ];

    final immediateSynopsis =
        AnimeItem.cleanSynopsisText(anime.synopsis) ??
        OmnifyRepository.cachedSynopsis(anime.id);
    final synopsisAsync =
        (immediateSynopsis == null && anime.id.trim().isNotEmpty)
        ? ref.watch(animeSynopsisProvider(anime.id))
        : null;
    final realSynopsis =
        immediateSynopsis ??
        AnimeItem.cleanSynopsisText(synopsisAsync?.valueOrNull);
    final isSynopsisLoading =
        realSynopsis == null &&
        synopsisAsync != null &&
        synopsisAsync.isLoading;

    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    final episode = anime.currentEpisode;
    if (featured) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: LayoutBuilder(
          builder: (context, box) {
            final narrow = box.maxWidth < 330 || large;
            return Material(
              color: OmnimeColors.surfaceCard,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: Stack(
                children: [
                  Positioned.fill(
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: FractionallySizedBox(
                        widthFactor: narrow ? .38 : .43,
                        heightFactor: 1,
                        child: ClipPath(
                          clipper: const _PanelCut(false, true, 38),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              _SearchPoster(
                                anime,
                                width: double.infinity,
                                height: double.infinity,
                              ),
                              const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.centerLeft,
                                    end: Alignment.centerRight,
                                    colors: [
                                      Color(0xcc121821),
                                      Colors.transparent,
                                    ],
                                    stops: [0, .48],
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      onTap: onTap,
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          16,
                          16,
                          box.maxWidth * (narrow ? .40 : .45),
                          12,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Wrap(
                              spacing: 6,
                              crossAxisAlignment: WrapCrossAlignment.center,
                              children: [
                                _Score(anime),
                                Text(
                                  [
                                    anime.type,
                                    if (!isMovie && (episode ?? 0) > 0)
                                      'Ep $episode',
                                  ].join(' · '),
                                  style: const TextStyle(
                                    color: OmnimeColors.textSecondary,
                                    fontSize: 12,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              anime.title,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: narrow ? 18 : 21,
                                fontWeight: FontWeight.w800,
                                letterSpacing: -.5,
                                height: 1.12,
                                color: Colors.white,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              [
                                anime.status,
                                ...anime.genres.take(2),
                              ].where((v) => v.isNotEmpty).join(' · '),
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: OmnimeColors.textSecondary,
                                fontSize: 12,
                                height: 1.3,
                              ),
                            ),
                            if (realSynopsis != null) ...[
                              const SizedBox(height: 8),
                              Text(
                                realSynopsis,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: OmnimeColors.textSecondary,
                                  fontSize: 12,
                                  height: 1.35,
                                ),
                              ),
                            ],
                            const SizedBox(height: 8),
                            FilledButton(
                              onPressed: onWatch,
                              style: FilledButton.styleFrom(
                                backgroundColor: OmnimeColors.primaryBlue,
                                foregroundColor: Colors.white,
                                minimumSize: const Size(102, 36),
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                ),
                              ),
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(Icons.play_arrow_rounded, size: 20),
                                  SizedBox(width: 4),
                                  Flexible(
                                    child: Text(
                                      'Tonton',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            );
          },
        ),
      );
    }
    const end = Radius.circular(16);
    return Material(
      color: OmnimeColors.surfaceCard,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: first ? end : Radius.zero,
          bottom: last ? end : Radius.zero,
        ),
      ),
      child: InkWell(
        onTap: onTap,
        child: DecoratedBox(
          decoration: BoxDecoration(
            border: last
                ? null
                : const Border(
                    bottom: BorderSide(color: OmnimeColors.borderSubtle),
                  ),
          ),
          child: Row(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 0, 10),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: _SearchPoster(anime, width: 72, height: 106),
                ),
              ),
              const SizedBox(width: 13),
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(0, 12, 10, 5),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        anime.title,
                        maxLines: large ? 3 : 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OmnimeColors.textPrimary,
                          fontSize: 15,
                          fontWeight: FontWeight.w700,
                          height: 1.23,
                        ),
                      ),
                      const SizedBox(height: 5),
                      Text(
                        metaParts.where((s) => s.trim().isNotEmpty).join(' · '),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: OmnimeColors.textSubtle,
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                      if (isSynopsisLoading) ...[
                        const SizedBox(height: 8),
                        const SizedBox(
                          height: 12,
                          width: 140,
                          child: ColoredBox(color: Colors.white10),
                        ),
                      ] else if (realSynopsis != null) ...[
                        const SizedBox(height: 6),
                        Text(
                          realSynopsis,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            color: OmnimeColors.textSecondary,
                            height: 1.35,
                          ),
                        ),
                      ],
                      const SizedBox(height: 3),
                      Wrap(
                        alignment: WrapAlignment.spaceBetween,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        spacing: 6,
                        children: [
                          Wrap(
                            crossAxisAlignment: WrapCrossAlignment.center,
                            spacing: 6,
                            children: [
                              if (!isMovie && episode != null && episode > 0)
                                Text(
                                  'EP $episode',
                                  style: const TextStyle(
                                    fontWeight: FontWeight.w600,
                                    color: OmnimeColors.textPrimary,
                                    fontSize: 12,
                                  ),
                                ),
                              _Score(anime),
                            ],
                          ),
                          FilledButton(
                            onPressed: onWatch,
                            style: FilledButton.styleFrom(
                              backgroundColor: Colors.transparent,
                              foregroundColor: OmnimeColors.accentBlue,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                              ),
                              minimumSize: const Size(72, 44),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.play_arrow_rounded, size: 18),
                                Text(
                                  'Tonton',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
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
    );
  }
}

class _SimilarCardsSkeleton extends StatelessWidget {
  const _SimilarCardsSkeleton();

  @override
  Widget build(BuildContext context) {
    return OmnimeShimmerScope(
      child: Column(
        children: [
          for (int i = 0; i < 2; i++) ...[
            OmnimeShimmerSurface(
              borderRadius: BorderRadius.circular(16),
              peakAlpha: 0.11,
              child: Container(
                height: 112,
                decoration: BoxDecoration(
                  color: OmnimeColors.surfaceCard,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
                clipBehavior: Clip.antiAlias,
                child: Row(
                  children: [
                    Container(
                      width: 78,
                      height: 112,
                      color: const Color(0xFF1A1F2E),
                    ),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Container(
                              height: 14,
                              width: 158,
                              decoration: BoxDecoration(
                                color: const Color(0xFF212738),
                                borderRadius: BorderRadius.circular(6),
                              ),
                            ),
                            const SizedBox(height: 6),
                            Container(
                              height: 11,
                              width: 120,
                              decoration: BoxDecoration(
                                color: const Color(0xFF1A1F2E),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                            const SizedBox(height: 7),
                            Container(
                              height: 11,
                              width: 210,
                              decoration: BoxDecoration(
                                color: const Color(0xFF1D2333),
                                borderRadius: BorderRadius.circular(5),
                              ),
                            ),
                            const Spacer(),
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Container(
                                  height: 18,
                                  width: 82,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1C2131),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                ),
                                Container(
                                  height: 26,
                                  width: 68,
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF1E263B),
                                    borderRadius: BorderRadius.circular(14),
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
            if (i == 0) const SizedBox(height: 10),
          ],
        ],
      ),
    );
  }
}

class _SeeAllSearchResultsButton extends StatelessWidget {
  const _SeeAllSearchResultsButton({
    required this.query,
    required this.onTap,
    this.embedded = false,
  });
  final bool embedded;

  final String query;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        height: 48,
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: embedded ? const Color(0xff192a42) : OmnimeColors.primaryBlue,
          borderRadius: embedded
              ? BorderRadius.zero
              : BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(LucideIcons.search, size: 15, color: Colors.white),
            const SizedBox(width: 8),
            Flexible(
              child: Text(
                'Lihat semua hasil untuk "$query"',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            const SizedBox(width: 6),
            Icon(
              LucideIcons.chevron_right,
              size: 16,
              color: Colors.white.withValues(alpha: 0.85),
            ),
          ],
        ),
      ),
    );
  }
}

class _SearchEmptyStateCard extends StatelessWidget {
  const _SearchEmptyStateCard({
    required this.query,
    required this.hasTypeFilter,
    required this.onReset,
  });

  final String query;
  final bool hasTypeFilter;
  final VoidCallback onReset;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Container(
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 34),
        decoration: BoxDecoration(
          color: OmnimeColors.surfaceCard,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 50,
              height: 50,
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceElevated,
                shape: BoxShape.circle,
                border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
              ),
              child: const Icon(
                LucideIcons.search_x,
                size: 22,
                color: OmnimeColors.accentBlue,
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Tidak ada hasil untuk "$query"',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: OmnimeColors.textPrimary,
                fontSize: 15.5,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasTypeFilter
                  ? 'Coba pilih filter Semua untuk melihat seluruh hasil yang cocok.'
                  : 'Periksa ejaan judul atau coba kata kunci genre yang lebih umum.',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: OmnimeColors.textMuted,
                fontSize: 12.5,
                height: 1.45,
              ),
            ),
            const SizedBox(height: 18),
            FilledButton(
              onPressed: onReset,
              style: FilledButton.styleFrom(
                backgroundColor: OmnimeColors.primaryBlue,
                foregroundColor: Colors.white,
                shape: const StadiumBorder(),
                padding: const EdgeInsets.symmetric(
                  horizontal: 22,
                  vertical: 11,
                ),
              ),
              child: Text(
                hasTypeFilter ? 'Tampilkan Semua' : 'Cari Kata Kunci Lain',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
