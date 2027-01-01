import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import '../../../core/models/public_profile_models.dart';
import '../../../core/theme/omnime_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../../core/widgets/omnime_shimmer.dart';
import '../../streak/widgets/community.dart';
import '../../streak/widgets/streak_flame.dart';

class ProfileBannerImage extends StatelessWidget {
  const ProfileBannerImage({
    super.key,
    required this.cover,
    this.imageUrl,
    this.isLoading = false,
    this.alignment = const Alignment(0, -.62),
  });

  final String cover;
  final String? imageUrl;
  final bool isLoading;
  final Alignment alignment;

  @override
  Widget build(BuildContext context) {
    final shimmer = OmnimeShimmerSurface(
      borderRadius: BorderRadius.zero,
      child: Container(color: OmnimeColors.surfaceElevated),
    );
    if (isLoading) return shimmer;
    final fallback = Image.asset(
      cover.isEmpty ? kDefaultBannerAsset : cover,
      fit: BoxFit.cover,
      alignment: alignment,
      cacheWidth: 1100,
      excludeFromSemantics: true,
    );
    final url = imageUrl?.trim();
    if (url != null && url.startsWith('https://')) {
      return CachedNetworkImage(
        imageUrl: url,
        fit: BoxFit.cover,
        alignment: alignment,
        memCacheWidth: 1100,
        fadeInDuration: const Duration(milliseconds: 140),
        fadeOutDuration: Duration.zero,
        useOldImageOnUrlChange: true,
        placeholder: (_, _) => shimmer,
        errorWidget: (_, _, _) => fallback,
      );
    }
    return fallback;
  }
}

class ProfileHeader extends StatelessWidget {
  const ProfileHeader({
    super.key,
    required this.title,
    required this.cover,
    this.coverUrl,
    required this.avatar,
    required this.actions,
    this.leading,
  });
  final String title, cover;
  final String? coverUrl;
  final Widget avatar;
  final Widget? leading;
  final List<Widget> actions;
  @override
  Widget build(BuildContext context) => SliverAppBar(
    pinned: true,
    stretch: true,
    automaticallyImplyLeading: false,
    elevation: 0,
    scrolledUnderElevation: 0,
    backgroundColor: OmnimeColors.obsidian,
    surfaceTintColor: Colors.transparent,
    leading: leading,
    centerTitle: true,
    title: Text(title, style: ink(17)),
    actions: actions,
    expandedHeight: (MediaQuery.sizeOf(context).width * .59).clamp(
      210.0,
      282.0,
    ),
    flexibleSpace: Stack(
      fit: StackFit.expand,
      children: [
        FlexibleSpaceBar(
          collapseMode: CollapseMode.pin,
          background: Stack(
            fit: StackFit.expand,
            children: [
              ProfileBannerImage(cover: cover, imageUrl: coverUrl),
              const DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [Colors.transparent, OmnimeColors.obsidian],
                    stops: [.45, 1],
                  ),
                ),
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: OmnimeColors.obsidian,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white70, width: 1.5),
                  ),
                  child: avatar,
                ),
              ),
            ],
          ),
        ),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          height: MediaQuery.paddingOf(context).top + 100,
          child: const IgnorePointer(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Color(0xda030712),
                    Color(0x86030712),
                    Colors.transparent,
                  ],
                  stops: [0, .45, 1],
                ),
              ),
            ),
          ),
        ),
      ],
    ),
  );
}

class ProfileRecord extends StatelessWidget {
  const ProfileRecord({
    super.key,
    required this.streakDays,
    required this.level,
    required this.totalXp,
    required this.rank,
    required this.levelRank,
    required this.lit,
    required this.large,
    this.subtitle,
    this.igniteSequence = 0,
  });
  final int streakDays, level, totalXp, rank, levelRank, igniteSequence;
  final String? subtitle;
  final bool lit, large;
  @override
  Widget build(BuildContext context) {
    Widget record(Widget symbol, String title, String detail, Color color) =>
        Row(
          children: [
            symbol,
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: ink(14, color)),
                  const SizedBox(height: 3),
                  Text(detail, style: ink(12, muted, FontWeight.w400)),
                ],
              ),
            ),
          ],
        );
    final streak = record(
      StreakFlame(isLit: lit, size: 37, igniteSequence: igniteSequence),
      '$streakDays hari beruntun',
      subtitle ?? 'Peringkat streak #$rank',
      lit ? ember : Colors.white,
    );
    final levelCard = record(
      const Icon(LucideIcons.layers, size: 24, color: ice),
      'Level $level',
      levelRank > 0 ? '$totalXp XP · #$levelRank' : '$totalXp XP',
      ice,
    );
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        gradient: const LinearGradient(
          colors: [Color(0xff30201c), Color(0xff11171f), Color(0xff102544)],
        ),
      ),
      child: LiquidGlassSurface(
        showShadow: false,
        borderRadius: BorderRadius.circular(20),
        borderWidth: .7,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 17),
        child: large || MediaQuery.sizeOf(context).width < 365
            ? Column(
                children: [
                  streak,
                  const Divider(height: 26, color: Colors.white12),
                  levelCard,
                ],
              )
            : Row(
                children: [
                  Expanded(flex: 6, child: streak),
                  Container(
                    width: 1,
                    height: 36,
                    color: Colors.white12,
                    margin: const EdgeInsets.symmetric(horizontal: 10),
                  ),
                  Expanded(flex: 5, child: levelCard),
                ],
              ),
      ),
    );
  }
}
