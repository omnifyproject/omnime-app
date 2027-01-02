import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter_lucide/flutter_lucide.dart';
import 'package:flutter/services.dart';
import 'package:go_router/go_router.dart';
import '../../../core/data/seed_catalog.dart';
import 'package:flutter/material.dart';
import '../../../core/theme/omnime_colors.dart';
import '../../../core/widgets/liquid_glass.dart';
import '../../profile/widgets/profile_refresh.dart';
import '../models/streak_models.dart';

const ember = Color(0xffffaa67);
const muted = OmnimeColors.textSecondary;
const ice = Color(0xff91bbff);
TextStyle ink(
  double size, [
  Color color = Colors.white,
  FontWeight weight = FontWeight.w600,
]) => TextStyle(
  fontSize: size,
  color: color,
  fontWeight: weight,
  letterSpacing: size >= 20 ? -0.7 : 0,
  height: 1.24,
);
Duration pace(BuildContext c) => MediaQuery.disableAnimationsOf(c)
    ? Duration.zero
    : const Duration(milliseconds: 260);

class CommunityPage extends StatelessWidget {
  const CommunityPage({
    super.key,
    required this.title,
    required this.body,
    this.info,
    this.isDemo = true,
    this.onRefresh,
  });
  final String title;
  final Widget body;
  final VoidCallback? info;
  final bool isDemo;
  final Future<void> Function()? onRefresh;
  @override
  Widget build(BuildContext context) {
    final scroll = SingleChildScrollView(
      physics: const BouncingScrollPhysics(
        parent: AlwaysScrollableScrollPhysics(),
      ),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 620),
          child: Padding(
            padding: EdgeInsets.fromLTRB(
              20,
              12,
              20,
              MediaQuery.paddingOf(context).bottom + 32,
            ),
            child: body,
          ),
        ),
      ),
    );
    final page = SafeArea(
      bottom: false,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 2),
            child: Row(
              children: [
                _GlassControl('Kembali', LucideIcons.chevron_left, () {
                  HapticFeedback.lightImpact();
                  final router = GoRouter.maybeOf(context);
                  if (router != null && router.canPop()) {
                    router.pop();
                  } else {
                    Navigator.maybePop(context);
                  }
                }),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    title,
                    style: ink(
                      22,
                      OmnimeColors.textPrimary,
                      FontWeight.w700,
                    ).copyWith(letterSpacing: -.4),
                  ),
                ),
                if (isDemo)
                  Text('Demo', style: ink(12, OmnimeColors.textSubtle)),
                const SizedBox(width: 6),
                if (info != null)
                  _GlassControl('Aturan', LucideIcons.info, info!),
              ],
            ),
          ),
          Expanded(child: scroll),
        ],
      ),
    );
    return Scaffold(
      backgroundColor: OmnimeColors.obsidian,
      body: onRefresh == null
          ? page
          : ProfileRefresh(onRefresh: onRefresh!, child: page),
    );
  }
}

String portraitPath(LeaderboardEntry member) {
  final i = int.tryParse(member.id.replaceFirst('u', '')) ?? 0;
  final images = SeedCatalog.onboardingCollageRows
      .expand((row) => row)
      .toList();
  return images[i % images.length];
}

class CommunityPortrait extends StatelessWidget {
  const CommunityPortrait(
    this.member, {
    super.key,
    this.size = 42,
    this.round = false,
  });
  final bool round;
  final LeaderboardEntry member;
  final double size;
  @override
  Widget build(BuildContext context) {
    Widget avatar;
    if (member.isRemote) {
      final fallback = Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              Color(member.avatarColorValue),
              Color(member.avatarEndColorValue),
            ],
          ),
        ),
        alignment: Alignment.center,
        child: Text(
          member.initials.isEmpty ? 'O' : member.initials,
          style: ink(size * .36, Colors.white, FontWeight.w700),
        ),
      );
      avatar = member.avatarUrl != null
          ? CachedNetworkImage(
              imageUrl: member.avatarUrl!,
              width: size,
              height: size,
              memCacheWidth: (size * 2.5).round(),
              fit: BoxFit.cover,
              placeholder: (_, _) => fallback,
              errorWidget: (_, _, _) => fallback,
            )
          : fallback;
    } else {
      avatar = Image.asset(
        portraitPath(member),
        width: size,
        height: size,
        cacheWidth: 240,
        fit: BoxFit.cover,
        alignment: const Alignment(0, -.55),
        excludeFromSemantics: true,
      );
    }
    return round
        ? ClipOval(child: avatar)
        : ClipRRect(
            borderRadius: BorderRadius.circular(size * .2),
            child: avatar,
          );
  }
}

class GlassPanel extends StatelessWidget {
  const GlassPanel({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context) => LiquidGlassSurface(
    borderRadius: BorderRadius.circular(24),
    tintColor: const Color(0xaf181c27),
    blurSigma: 6.0,
    borderWidth: .8,
    showShadow: false,
    padding: const EdgeInsets.all(16),
    child: child,
  );
}

class XpProgress extends StatelessWidget {
  const XpProgress(this.state, {super.key});
  final StreakState state;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox.square(
        dimension: 66,
        child: Stack(
          alignment: Alignment.center,
          children: [
            Positioned.fill(
              child: TweenAnimationBuilder<double>(
                tween: Tween(begin: 0, end: state.xpProgress),
                duration: pace(context),
                builder: (c, v, _) => CircularProgressIndicator(
                  value: v,
                  strokeCap: StrokeCap.round,
                  strokeWidth: 5,
                  backgroundColor: OmnimeColors.surfaceElevated,
                  color: ice,
                  semanticsLabel: 'Progres level',
                ),
              ),
            ),
            FittedBox(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text('Lv.', style: ink(11, muted)),
                  Text('${state.level}', style: ink(23)),
                ],
              ),
            ),
          ],
        ),
      ),
      const SizedBox(width: 20),
      Expanded(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Level ${state.level}', style: ink(18)),
            const SizedBox(height: 5),
            Text(
              state.isMaxLevel
                  ? '${state.totalXp} XP total'
                  : '${state.currentXp} / ${state.nextLevelXp} XP',
              style: ink(14, ice),
            ),
            Text(
              state.isMaxLevel
                  ? 'Level maksimal tercapai'
                  : '${state.nextLevelXp - state.currentXp} XP lagi ke level ${state.level + 1}',
              style: ink(13, muted, FontWeight.w400),
            ),
          ],
        ),
      ),
    ],
  );
}

class _GlassControl extends StatelessWidget {
  const _GlassControl(this.label, this.icon, this.onTap);
  final String label;
  final IconData icon;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => IconButton(
    tooltip: label,
    onPressed: onTap,
    padding: const EdgeInsets.all(5),
    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
    icon: SizedBox.square(
      dimension: 38,
      child: LiquidGlassSurface(
        showShadow: false,
        blurSigma: 8,
        tintAlpha: .28,
        borderWidth: 1.1,
        child: Center(
          child: Icon(icon, size: 19, color: OmnimeColors.textPrimary),
        ),
      ),
    ),
  );
}
