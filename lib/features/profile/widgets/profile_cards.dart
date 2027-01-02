part of '../profile_view.dart';

class _GoogleAvatarCircle extends StatelessWidget {
  const _GoogleAvatarCircle({required this.photoUrl, required this.initials});

  final String? photoUrl;
  final String initials;

  @override
  Widget build(BuildContext context) {
    final fallback = Container(
      decoration: const BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [OmnimeColors.primaryBlue, Color(0xFF0A2A66)],
        ),
      ),
      alignment: Alignment.center,
      child: Text(
        initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 30,
          fontWeight: FontWeight.w700,
        ),
      ),
    );

    return Container(
      width: 76,
      height: 76,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1.2,
        ),
      ),
      child: ClipOval(
        child: (photoUrl != null && photoUrl!.isNotEmpty)
            ? CachedNetworkImage(
                imageUrl: photoUrl!,
                fit: BoxFit.cover,
                memCacheWidth: 228,
                memCacheHeight: 228,
                fadeInDuration: const Duration(milliseconds: 180),
                fadeOutDuration: Duration.zero,
                placeholderFadeInDuration: Duration.zero,
                placeholder: (_, _) => fallback,
                errorWidget: (_, _, _) => fallback,
              )
            : fallback,
      ),
    );
  }
}

class _ProfileSegmentedControl extends StatelessWidget {
  const _ProfileSegmentedControl({
    required this.selected,
    required this.savedCount,
    required this.onChanged,
  });

  final _ProfileFilter selected;
  final int savedCount;
  final ValueChanged<_ProfileFilter> onChanged;

  @override
  Widget build(BuildContext context) {
    final index = switch (selected) {
      _ProfileFilter.all => 0,
      _ProfileFilter.saved => 1,
      _ProfileFilter.history => 2,
    };

    final labels = <String>['Semua', 'Tersimpan ($savedCount)', 'Riwayat'];

    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    Widget tab(int i) => Semantics(
      selected: index == i,
      button: true,
      child: InkWell(
        onTap: () => onChanged(_ProfileFilter.values[i]),
        child: Container(
          alignment: Alignment.center,
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 3),
          child: Text(
            labels[i],
            textAlign: TextAlign.center,
            style: ink(
              14,
              index == i ? Colors.white : muted,
              index == i ? FontWeight.w700 : FontWeight.w400,
            ),
          ),
        ),
      ),
    );
    if (large) {
      return Column(
        children: [
          for (int i = 0; i < 3; i++)
            DecoratedBox(
              decoration: BoxDecoration(
                color: i == index
                    ? OmnimeColors.surfaceElevated
                    : Colors.transparent,
              ),
              child: tab(i),
            ),
        ],
      );
    }
    return Stack(
      alignment: Alignment.bottomCenter,
      children: [
        const Divider(height: 1, color: OmnimeColors.borderMedium),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (int i = 0; i < 3; i++)
                Expanded(flex: i == 1 ? 4 : 3, child: tab(i)),
            ],
          ),
        ),
        AnimatedAlign(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 210),
          curve: Curves.easeOutCubic,
          alignment: Alignment(index - 1.0, 1),
          child: FractionallySizedBox(
            widthFactor: index == 1 ? .4 : .3,
            child: Container(height: 3, color: OmnimeColors.accentBlue),
          ),
        ),
      ],
    );
  }
}

class _ProfileSectionHeader extends StatelessWidget {
  const _ProfileSectionHeader({
    required this.title,
    required this.subtitle,
    this.actionLabel,
    this.actionIcon,
    this.onAction,
  });

  final String title;
  final String subtitle;
  final String? actionLabel;
  final IconData? actionIcon;
  final VoidCallback? onAction;

  @override
  Widget build(BuildContext context) {
    final heading = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: ink(18)),
        const SizedBox(height: 3),
        Text(subtitle, style: ink(12, muted, FontWeight.w400)),
      ],
    );
    final action = actionLabel == null || onAction == null
        ? null
        : TextButton(
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              padding: EdgeInsets.zero,
              backgroundColor: Colors.transparent,
            ),
            onPressed: onAction,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Flexible(child: Text(actionLabel!, style: ink(13, ice))),
                if (actionIcon != null) ...[
                  const SizedBox(width: 5),
                  Icon(actionIcon, size: 16, color: ice),
                ],
              ],
            ),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: MediaQuery.textScalerOf(context).scale(14) > 18
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [heading, ?action],
            )
          : Row(
              children: [
                Expanded(child: heading),
                const SizedBox(width: 8),
                ?action,
              ],
            ),
    );
  }
}

class _ProfileEmptyCard extends StatelessWidget {
  const _ProfileEmptyCard({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  final IconData icon;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
      decoration: BoxDecoration(
        color: OmnimeColors.surfaceCard,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: Colors.white.withValues(alpha: 0.07)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: OmnimeColors.surfaceElevated,
              borderRadius: BorderRadius.circular(12),
            ),
            child: Icon(icon, size: 18, color: OmnimeColors.textMuted),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: OmnimeColors.textPrimary,
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    color: OmnimeColors.textMuted,
                    fontSize: 11.5,
                    height: 1.35,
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

class _ProfileGroup extends StatelessWidget {
  const _ProfileGroup({required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => Material(
    color: OmnimeColors.surfaceCard,
    clipBehavior: Clip.antiAlias,
    shape: RoundedRectangleBorder(
      borderRadius: BorderRadius.circular(18),
      side: const BorderSide(color: OmnimeColors.borderSubtle),
    ),
    child: child,
  );
}

class _LibraryRow extends StatelessWidget {
  const _LibraryRow({
    required this.title,
    required this.posterUrl,
    required this.onTap,
    required this.details,
    required this.trailing,
    this.onLongPress,
  });
  final String title;
  final String? posterUrl;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final Widget details, trailing;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    return InkWell(
      onTap: onTap,
      onLongPress: onLongPress,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 88),
        child: Row(
          children: [
            SizedBox(
              width: 76,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  if (posterUrl?.isNotEmpty == true) ...[
                    SizedBox(
                      height: 88,
                      width: 76,
                      child: OmnimeArtwork(
                        imageUrl: posterUrl,
                        memCacheWidth: OmnimeArtwork.thumbCacheWidth,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const Positioned.fill(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              Colors.transparent,
                              OmnimeColors.surfaceCard,
                            ],
                            stops: [.5, 1],
                          ),
                        ),
                      ),
                    ),
                  ] else
                    ExcludeSemantics(
                      child: Text(
                        title.characters.firstOrNull ?? '',
                        style: ink(26, muted),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: large ? null : 2,
                      overflow: large ? null : TextOverflow.ellipsis,
                      style: ink(14),
                    ),
                    const SizedBox(height: 5),
                    details,
                    if (large) trailing,
                  ],
                ),
              ),
            ),
            if (!large) ...[const SizedBox(width: 10), trailing],
            const SizedBox(width: 14),
          ],
        ),
      ),
    );
  }
}

const _detailChevron = Icon(LucideIcons.chevron_right, size: 17, color: muted);

class _SavedAnimeRow extends StatelessWidget {
  const _SavedAnimeRow({
    required this.entry,
    required this.showPrimaryWatchButton,
    required this.onTap,
    required this.onTapWatch,
    this.onLongPress,
  });

  final SavedAnimeEntry entry;
  final bool showPrimaryWatchButton;
  final VoidCallback onTap;
  final VoidCallback onTapWatch;
  final VoidCallback? onLongPress;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    return _LibraryRow(
      title: entry.title,
      posterUrl: entry.posterUrl,
      onTap: onTap,
      onLongPress: onLongPress,
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            entry.metaLine,
            style: ink(12, muted, FontWeight.w400),
            maxLines: large ? null : 1,
            overflow: large ? null : TextOverflow.ellipsis,
          ),
          const SizedBox(height: 3),
          Wrap(
            spacing: 6,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(
                    Icons.star_rounded,
                    size: 15,
                    color: OmnimeColors.warningAmber,
                  ),
                  const SizedBox(width: 2),
                  Text(
                    entry.displayRating,
                    semanticsLabel: 'Rating ${entry.displayRating}',
                    style: ink(12, OmnimeColors.warningAmber),
                  ),
                ],
              ),
              Text(entry.viewsLine, style: ink(12, muted, FontWeight.w400)),
            ],
          ),
        ],
      ),
      trailing: showPrimaryWatchButton
          ? TextButton(
              style: TextButton.styleFrom(
                minimumSize: const Size(64, 48),
                padding: EdgeInsets.zero,
                backgroundColor: Colors.transparent,
              ),
              onPressed: onTapWatch,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: OmnimeColors.primaryBlue,
                  borderRadius: BorderRadius.circular(20),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 7,
                  ),
                  child: Text('Tonton', style: ink(12)),
                ),
              ),
            )
          : _detailChevron,
    );
  }
}

class _UnifiedHistoryItem {
  const _UnifiedHistoryItem({
    required this.animeId,
    required this.displayTitle,
    required this.subtitle,
    required this.timestamp,
    this.posterUrl,
    this.progressFraction,
    this.isCompleted = false,
    this.progressEntry,
    this.historyEntry,
  });

  factory _UnifiedHistoryItem.fromProgress(WatchProgressEntry entry) {
    final dur = entry.durationSeconds > 0 ? entry.durationSeconds : 1440;
    final frac = (entry.positionSeconds / dur).clamp(0.0, 1.0);
    final mins = entry.positionSeconds ~/ 60;
    final secs = (entry.positionSeconds % 60).toString().padLeft(2, '0');
    final epNum = entry.episodeNumber > 0 ? entry.episodeNumber : 1;
    final diff = DateTime.now().difference(entry.updatedAt);
    final ago = diff.inMinutes < 1
        ? 'Baru saja'
        : diff.inHours < 1
        ? '${diff.inMinutes} menit lalu'
        : diff.inDays < 1
        ? '${diff.inHours} jam lalu'
        : '${diff.inDays} hari lalu';
    return _UnifiedHistoryItem(
      animeId: entry.animeId,
      displayTitle: '${entry.title} · Episode $epNum',
      subtitle: 'Lanjut di $mins:$secs · $ago',
      timestamp: entry.updatedAt,
      posterUrl: entry.posterUrl ?? entry.bannerUrl,
      progressFraction: frac,
      isCompleted: frac >= 0.85,
      progressEntry: entry,
    );
  }

  factory _UnifiedHistoryItem.fromHistory(WatchHistoryEntry entry) {
    return _UnifiedHistoryItem(
      animeId: entry.animeId,
      displayTitle: entry.displayTitle,
      subtitle: entry.relativeCompletedLabel,
      timestamp: entry.watchedAt,
      posterUrl: entry.posterUrl,
      isCompleted: true,
      historyEntry: entry,
    );
  }

  final String animeId;
  final String displayTitle;
  final String subtitle;
  final DateTime timestamp;
  final String? posterUrl;
  final double? progressFraction;
  final bool isCompleted;
  final WatchProgressEntry? progressEntry;
  final WatchHistoryEntry? historyEntry;
}

class _UnifiedHistoryRow extends StatelessWidget {
  const _UnifiedHistoryRow({required this.item, required this.onTap});

  final _UnifiedHistoryItem item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final frac = item.progressFraction;
    return _LibraryRow(
      title: item.displayTitle,
      posterUrl: item.posterUrl,
      onTap: onTap,
      details: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            item.subtitle,
            style: ink(12, frac == null ? muted : ice, FontWeight.w400),
          ),
          if (frac != null) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: LinearProgressIndicator(
                value: frac,
                minHeight: 3,
                color: OmnimeColors.accentBlue,
                backgroundColor: Colors.white12,
              ),
            ),
          ],
        ],
      ),
      trailing: frac == null
          ? _detailChevron
          : const Icon(Icons.play_arrow_rounded, size: 26, color: Colors.white),
    );
  }
}

class _ProgressPass extends StatelessWidget {
  const _ProgressPass({
    required this.streak,
    required this.rank,
    required this.levelRank,
    this.dailyMissionsDone = 0,
    this.dailyMissionsTotal = 0,
    required this.onTap,
  });
  final StreakState streak;
  final int rank, levelRank, dailyMissionsDone, dailyMissionsTotal;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.textScalerOf(context).scale(14) > 18;
    final missionNote = dailyMissionsTotal > 0
        ? ' · Misi $dailyMissionsDone/$dailyMissionsTotal'
        : '';
    final days = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('${streak.currentStreak} hari beruntun', style: ink(15)),
        Text(
          streak.isMockData
              ? (streak.isLitToday
                    ? 'Demo · Peringkat #$rank$missionNote'
                    : 'Demo · ${streak.minutesRemaining} mnt lagi$missionNote')
              : (streak.isLitToday
                    ? (rank > 0
                          ? 'Peringkat #$rank$missionNote'
                          : 'Api menyala$missionNote')
                    : '${streak.minutesRemaining} mnt lagi$missionNote'),
          style: ink(12, muted, FontWeight.w400),
        ),
      ],
    );
    final level = Column(
      crossAxisAlignment: compact
          ? CrossAxisAlignment.start
          : CrossAxisAlignment.end,
      children: [
        Text(
          levelRank > 0
              ? 'Level ${streak.level} · #$levelRank'
              : 'Level ${streak.level}',
          style: ink(15),
        ),
        const SizedBox(height: 2),
        Text(
          streak.isMaxLevel
              ? '${streak.totalXp} XP total'
              : '${streak.currentXp} / ${streak.nextLevelXp} XP',
          style: ink(12, ice, FontWeight.w400),
        ),
      ],
    );
    return Semantics(
      button: true,
      hint: 'Buka streak, level ${streak.level}',
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              StreakFlame(
                isLit: streak.isLitToday,
                size: 44,
                igniteSequence: streak.igniteSequence,
              ),
              const SizedBox(width: 10),
              if (compact)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [days, const SizedBox(height: 6), level],
                  ),
                )
              else ...[
                Expanded(child: days),
                const SizedBox(width: 8),
                Flexible(child: level),
              ],
              const SizedBox(width: 10),
              const Icon(LucideIcons.chevron_right, size: 18, color: muted),
            ],
          ),
        ),
      ),
    );
  }
}

class _WatchSummary extends StatelessWidget {
  const _WatchSummary({
    required this.saved,
    required this.watched,
    required this.duration,
    required this.episodes,
    required this.genre,
  });
  final int saved, watched, episodes;
  final String duration, genre;
  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    final time = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          duration,
          style: ink(32, OmnimeColors.textPrimary, FontWeight.w700),
        ),
        const SizedBox(height: 2),
        Text('Total Nonton', style: ink(12, muted, FontWeight.w400)),
      ],
    );
    Widget pair(String left, String right, TextStyle style) => Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(child: Text(left, style: style)),
        const SizedBox(width: 8),
        Expanded(child: Text(right, style: style)),
      ],
    );
    final valueStyle = ink(17, OmnimeColors.textPrimary, FontWeight.w700);
    final captionStyle = ink(12, muted, FontWeight.w400);
    final details = Column(
      children: [
        pair('$episodes', genre, valueStyle),
        const SizedBox(height: 2),
        pair('Ep Selesai', 'Genre Favorit', captionStyle),
        const SizedBox(height: 12),
        pair('$saved', '$watched', valueStyle),
        const SizedBox(height: 2),
        pair('Tersimpan', 'Ditonton', captionStyle),
      ],
    );
    if (large || MediaQuery.sizeOf(context).width < 350) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [time, const SizedBox(height: 12), details],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        Expanded(flex: 34, child: time),
        Container(
          height: 72,
          width: 1,
          color: OmnimeColors.borderMedium,
          margin: const EdgeInsets.only(right: 14, left: 5),
        ),
        Expanded(flex: 66, child: details),
      ],
    );
  }
}

class _RowHairline extends StatelessWidget {
  const _RowHairline();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 1,
      margin: const EdgeInsets.only(left: 50),
      color: Colors.white.withValues(alpha: 0.06),
    );
  }
}

class _ProfileActionRow extends StatelessWidget {
  const _ProfileActionRow({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.actionText,
    required this.actionColor,
    this.titleColor = OmnimeColors.textPrimary,
  });

  final String title;
  final Color titleColor;
  final IconData icon;
  final String subtitle;
  final String actionText;
  final Color actionColor;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
      child: Row(
        children: [
          Icon(
            icon,
            size: 20,
            color: titleColor == OmnimeColors.dangerText ? titleColor : muted,
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    color: titleColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                    height: 1.25,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: OmnimeColors.textMuted,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          if (actionText.isNotEmpty)
            ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.sizeOf(context).width * .24,
              ),
              child: Text(actionText, style: ink(12, actionColor)),
            ),
          const SizedBox(width: 4),
          Icon(
            LucideIcons.chevron_right,
            size: 16,
            color: titleColor == OmnimeColors.dangerText ? titleColor : muted,
          ),
        ],
      ),
    );
  }
}
