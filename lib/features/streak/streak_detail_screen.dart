import 'package:flutter_lucide/flutter_lucide.dart';
import 'widgets/rank_showcase.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/liquid_glass.dart';
import '../profile/public_profile_screen.dart';
import 'models/streak_models.dart';
import 'widgets/community.dart';
import 'widgets/streak_flame.dart';
import 'widgets/streak_ignition_overlay.dart';

class StreakDetailScreen extends ConsumerStatefulWidget {
  const StreakDetailScreen({super.key});
  @override
  ConsumerState<StreakDetailScreen> createState() => _StreakDetailScreenState();
}

class _StreakDetailScreenState extends ConsumerState<StreakDetailScreen> {
  LeaderboardMetric metric = LeaderboardMetric.streak;
  bool _today(StreakDayRecord d) =>
      d.status == StreakDayStatus.todayActive ||
      d.status == StreakDayStatus.todayPending;
  void ignite(StreakState s) {
    HapticFeedback.lightImpact();
    ref.read(mockStreakProvider.notifier).igniteToday();
    final next = ref.read(mockStreakProvider);
    if (!MediaQuery.disableAnimationsOf(context)) {
      showStreakIgnitionOverlay(
        context,
        previousStreak: s.currentStreak,
        newStreak: next.currentStreak,
        xpEarned: next.currentXp - s.currentXp,
        isReplay: s.isLitToday,
      );
    }
  }

  void rules() {
    showOmnimeGlassSheet<void>(
      context: context,
      builder: (c) => SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 12, 22, 32),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const OmnimeGlassSheetGrabber(),
            const SizedBox(height: 20),
            OmnimeGlassSheetHeader(
              title: 'Aturan Streak & XP',
              subtitle: 'Hari baru dimulai pukul 00.00 WIB',
              onClose: () => Navigator.pop(c),
            ),
            const SizedBox(height: 16),
            DecoratedBox(
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceCard,
                borderRadius: BorderRadius.circular(18),
                border: Border.all(color: OmnimeColors.borderSubtle),
              ),
              child: Column(
                children: [
                  for (final (icon, title, value, body) in [
                    (
                      LucideIcons.clock,
                      'Target harian',
                      '5 menit',
                      'Tonton 5 menit atau selesaikan satu episode untuk menjaga streak.',
                    ),
                    (
                      LucideIcons.shield,
                      'Jeda aman',
                      '1× per minggu',
                      'Kalau terlewat sehari, jatah jeda otomatis terpakai. Jatah kembali setiap Senin.',
                    ),
                    (
                      LucideIcons.award,
                      'Perolehan XP',
                      '50 XP per episode',
                      'Kamu juga mendapat 2 XP per menit dan bonus 100 sampai 1.200 XP saat mencapai target streak.',
                    ),
                  ]) ...[
                    if (icon != LucideIcons.clock)
                      const Divider(
                        height: 1,
                        indent: 48,
                        color: OmnimeColors.borderSubtle,
                      ),
                    Padding(
                      padding: const EdgeInsets.all(14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(icon, size: 19, color: OmnimeColors.textPrimary),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Wrap(
                                  alignment: WrapAlignment.spaceBetween,
                                  spacing: 8,
                                  children: [
                                    Text(title, style: ink(15)),
                                    Text(value, style: ink(13, ice)),
                                  ],
                                ),
                                const SizedBox(height: 5),
                                Text(
                                  body,
                                  style: ink(
                                    13,
                                    muted,
                                    FontWeight.w400,
                                  ).copyWith(height: 1.45),
                                ),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              'Simulasi memberi 100 XP sekali dan tidak mengubah progres akunmu.',
              style: ink(13, muted, FontWeight.w400),
            ),
            const SizedBox(height: 10),
            if (ref.read(mockStreakProvider).isLitToday)
              TextButton(
                onPressed: () {
                  ref.read(mockStreakProvider.notifier).resetDemo();
                  Navigator.pop(c);
                },
                child: Text('Ulangi simulasi', style: ink(15, ice)),
              ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(mockStreakProvider);
    final list = ref.watch(mockLeaderboardProvider(metric));
    final motion = !MediaQuery.disableAnimationsOf(context);
    final lit = s.isLitToday;
    return CommunityPage(
      title: 'Streak',
      info: rules,
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Column(
            children: [
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        FittedBox(
                          child: Text(
                            '${s.currentStreak} hari',
                            key: ValueKey(s.currentStreak),
                            style: ink(
                              56,
                              Colors.white,
                              FontWeight.w800,
                            ).copyWith(letterSpacing: -2.8),
                          ),
                        ),
                        Text('berturut-turut', style: ink(19, muted)),
                        const SizedBox(height: 12),
                        Text(
                          'Rekor ${s.longestStreak} hari',
                          style: ink(14, ember),
                        ),
                      ],
                    ),
                  ),
                  Semantics(
                    button: !lit,
                    label: lit ? 'Api menyala' : 'Nyalakan api demo',
                    child: GestureDetector(
                      onTap: lit ? null : () => ignite(s),
                      child: StreakFlame(
                        isLit: lit,
                        size: (MediaQuery.sizeOf(context).width * .41).clamp(
                          108,
                          174,
                        ),
                        igniteSequence: s.igniteSequence,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              GlassPanel(
                child: Column(
                  children: [
                    Row(
                      children: [
                        for (final (i, d) in s.currentWeekDays.indexed)
                          Expanded(
                            child: Column(
                              children: [
                                FittedBox(
                                  child: Text(
                                    const [
                                      'Sen',
                                      'Sel',
                                      'Rab',
                                      'Kam',
                                      'Jum',
                                      'Sab',
                                      'Min',
                                    ][i],
                                    style: ink(
                                      13,
                                      _today(d) ? Colors.white : muted,
                                    ),
                                  ),
                                ),
                                const SizedBox(height: 10),
                                Semantics(
                                  label: d.isLit
                                      ? 'Tercapai'
                                      : _today(d)
                                      ? 'Hari ini'
                                      : 'Belum tiba',
                                  child: AnimatedContainer(
                                    duration: pace(context),
                                    width: 30,
                                    height: 30,
                                    alignment: Alignment.center,
                                    decoration: BoxDecoration(
                                      shape: BoxShape.circle,
                                      color: d.isLit ? ember : Colors.white10,
                                      border: _today(d)
                                          ? Border.all(
                                              color: lit ? Colors.white : ember,
                                              width: 2,
                                            )
                                          : null,
                                    ),
                                    child: d.isLit
                                        ? const Icon(
                                            Icons.check_rounded,
                                            size: 19,
                                            color: OmnimeColors.obsidian,
                                          )
                                        : FittedBox(
                                            child: Text(
                                              '${d.date.day}',
                                              style: ink(
                                                12,
                                                _today(d) ? ember : muted,
                                              ),
                                            ),
                                          ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Semantics(
                      liveRegion: true,
                      child: Text(
                        lit
                            ? 'Target hari ini tercapai · +100 XP'
                            : 'Tonton ${s.minutesRemaining} menit lagi hari ini',
                        style: ink(16),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      '${s.minutesToday} menit ditonton · ${s.freezesLeft} jeda tersisa',
                      style: ink(13, muted, FontWeight.w400),
                      textAlign: TextAlign.center,
                    ),
                    if (!lit || motion) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: lit
                                ? OmnimeColors.surfaceElevated
                                : OmnimeColors.primaryBlue,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: () => ignite(s),
                          child: Text(
                            lit ? 'Putar ulang animasi' : 'Nyalakan api demo',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 20),
          _Targets(s),
          const SizedBox(height: 30),
          Text('Leaderboard', style: ink(22)),
          const SizedBox(height: 12),
          Material(
            color: OmnimeColors.surfaceCard,
            shape: const StadiumBorder(
              side: BorderSide(color: OmnimeColors.borderMedium),
            ),
            child: Padding(
              padding: const EdgeInsets.all(4),
              child: Stack(
                children: [
                  Positioned.fill(
                    child: AnimatedAlign(
                      duration: pace(context),
                      curve: Curves.easeOutCubic,
                      alignment: metric == LeaderboardMetric.streak
                          ? Alignment.centerLeft
                          : Alignment.centerRight,
                      child: const FractionallySizedBox(
                        widthFactor: .5,
                        heightFactor: 1,
                        child: DecoratedBox(
                          decoration: ShapeDecoration(
                            color: OmnimeColors.primaryBlue,
                            shape: StadiumBorder(),
                          ),
                        ),
                      ),
                    ),
                  ),
                  Row(
                    children: [
                      for (final option in LeaderboardMetric.values)
                        Expanded(
                          child: Semantics(
                            selected: option == metric,
                            child: TextButton(
                              onPressed: () => setState(() => metric = option),
                              child: Text(
                                option == LeaderboardMetric.streak
                                    ? 'Streak'
                                    : 'Level',
                                style: ink(
                                  14,
                                  option == metric ? Colors.white : muted,
                                ),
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
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: pace(context),
            child: _Ranking(
              key: ValueKey(metric),
              members: list,
              byDays: metric == LeaderboardMetric.streak,
            ),
          ),
        ],
      ),
    );
  }
}

class _Targets extends StatefulWidget {
  const _Targets(this.s);
  final StreakState s;
  @override
  State<_Targets> createState() => _TargetsState();
}

class _TargetsState extends State<_Targets> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final next = s.milestones.where((m) => !m.unlocked).firstOrNull;
    return Material(
      color: OmnimeColors.surfaceCard,
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(20),
        side: const BorderSide(color: OmnimeColors.borderSubtle),
      ),
      child: Column(
        children: [
          Padding(padding: const EdgeInsets.all(20), child: XpProgress(s)),
          const Divider(height: 1, color: OmnimeColors.borderMedium),
          ExpansionTile(
            onExpansionChanged: (v) => setState(() => open = v),
            tilePadding: const EdgeInsets.symmetric(
              horizontal: 16,
              vertical: 4,
            ),
            shape: const Border(),
            collapsedShape: const Border(),
            iconColor: ice,
            collapsedIconColor: muted,
            title: Text(
              next == null
                  ? 'Semua target tercapai'
                  : '${next.days - s.currentStreak} hari lagi untuk +${next.xpReward} XP',
              style: ink(15),
            ),
            subtitle: Text(
              open ? 'Sembunyikan target' : 'Lihat semua target',
              style: ink(13, ice, FontWeight.w500),
            ),
            childrenPadding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
            children: [
              for (final m in s.milestones)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Row(
                    children: [
                      SizedBox.square(
                        dimension: 36,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: m == next
                                ? OmnimeColors.primaryBlue
                                : OmnimeColors.surfaceElevated,
                          ),
                          child: Center(
                            child: m.unlocked
                                ? const Icon(Icons.check_rounded, color: ice)
                                : m == next
                                ? const Icon(
                                    LucideIcons.flag,
                                    size: 17,
                                    color: Colors.white,
                                  )
                                : const Icon(
                                    LucideIcons.lock,
                                    size: 15,
                                    color: muted,
                                  ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Text(m.title, style: ink(14)),
                            Wrap(
                              alignment: WrapAlignment.spaceBetween,
                              spacing: 6,
                              children: [
                                Text(
                                  m.unlocked
                                      ? '${m.days} hari tercapai'
                                      : '${s.currentStreak} / ${m.days} hari',
                                  style: ink(13, muted, FontWeight.w400),
                                ),
                                Text(
                                  '+${m.xpReward} XP',
                                  style: ink(
                                    13,
                                    m == next || m.unlocked ? ice : muted,
                                  ),
                                ),
                              ],
                            ),
                            if (m == next) ...[
                              const SizedBox(height: 7),
                              LinearProgressIndicator(
                                value: s.currentStreak / m.days,
                                minHeight: 4,
                                color: OmnimeColors.accentBlue,
                                backgroundColor: Colors.white12,
                                borderRadius: BorderRadius.circular(4),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _Ranking extends StatelessWidget {
  const _Ranking({super.key, required this.members, required this.byDays});
  final List<LeaderboardEntry> members;
  final bool byDays;
  @override
  Widget build(BuildContext context) {
    final stacked =
        MediaQuery.textScalerOf(context).scale(14) > 18 ||
        MediaQuery.sizeOf(context).width < 360;
    final pos = members.indexWhere((m) => m.isCurrentUser);
    final gap = pos > 0
        ? (byDays
              ? members[pos - 1].streakDays - members[pos].streakDays
              : members[pos - 1].level - members[pos].level)
        : 0;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (members.length >= 3) RankShowcase(members: members, byDays: byDays),
        if (pos >= 0)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Material(
              color: OmnimeColors.surfaceElevated,
              borderRadius: BorderRadius.circular(18),
              clipBehavior: Clip.antiAlias,
              child: InkWell(
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute<void>(
                    builder: (_) =>
                        PublicProfileScreen(memberId: members[pos].id),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 12,
                    horizontal: 14,
                  ),
                  child: Row(
                    children: [
                      CommunityPortrait(members[pos], round: true, size: 38),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Peringkatmu', style: ink(15)),
                            if (gap > 0)
                              Text(
                                'Selisih $gap ${byDays ? 'hari' : 'level'} dari #$pos',
                                style: ink(13, muted, FontWeight.w400),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('#${pos + 1}', style: ink(22, ice, FontWeight.w800)),
                      const Icon(
                        Icons.chevron_right_rounded,
                        size: 18,
                        color: muted,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        Material(
          color: OmnimeColors.surfaceCard,
          borderRadius: BorderRadius.circular(20),
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              for (final (i, m) in members.indexed.skip(
                members.length >= 3 ? 3 : 0,
              )) ...[
                if (i > 3)
                  const Divider(
                    height: 1,
                    indent: 94,
                    color: OmnimeColors.borderSubtle,
                  ),
                Material(
                  color: m.isCurrentUser
                      ? OmnimeColors.surfaceElevated
                      : Colors.transparent,

                  child: InkWell(
                    onTap: () => Navigator.push(
                      context,
                      MaterialPageRoute<void>(
                        builder: (_) => PublicProfileScreen(memberId: m.id),
                      ),
                    ),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 11,
                      ),
                      child: Row(
                        children: [
                          SizedBox(
                            width: 30,
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              alignment: Alignment.centerLeft,
                              child: Text(
                                '${i + 1}',
                                style: ink(15, i < 3 ? ember : muted),
                              ),
                            ),
                          ),
                          CommunityPortrait(m, round: true),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  m.isCurrentUser ? 'Kamu' : m.name,
                                  style: ink(15),
                                ),
                                if (stacked)
                                  Text(
                                    byDays
                                        ? '${m.streakDays} hari'
                                        : 'Lv. ${m.level}',
                                    style: ink(14, ice),
                                  )
                                else
                                  Text(
                                    m.rankTitle,
                                    style: ink(12, muted, FontWeight.w400),
                                  ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          if (!stacked)
                            Text(
                              byDays
                                  ? '${m.streakDays} hari'
                                  : 'Lv. ${m.level}',
                              style: ink(
                                14,
                                m.isCurrentUser ? ice : Colors.white,
                              ),
                            ),
                          const Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: muted,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
