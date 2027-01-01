import 'dart:async';

import 'package:flutter_lucide/flutter_lucide.dart';
import 'widgets/rank_showcase.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../../core/theme/omnime_colors.dart';
import '../../core/widgets/liquid_glass.dart';
import '../../core/widgets/omnime_shimmer.dart';
import '../../core/widgets/omnime_toast.dart';
import '../profile/public_profile_screen.dart';
import 'models/mission_models.dart';
import 'models/streak_models.dart';
import 'providers/streak_providers.dart';
import 'widgets/community.dart';
import 'widgets/missions_panel.dart';
import 'widgets/streak_flame.dart';
import 'widgets/streak_ignition_overlay.dart';

enum _StreakSection { leaderboard, missions }

class StreakDetailScreen extends ConsumerStatefulWidget {
  const StreakDetailScreen({super.key});
  @override
  ConsumerState<StreakDetailScreen> createState() => _StreakDetailScreenState();
}

class _StreakDetailScreenState extends ConsumerState<StreakDetailScreen> {
  _StreakSection section = _StreakSection.leaderboard;
  LeaderboardMetric metric = LeaderboardMetric.streak;
  final GlobalKey _sectionAnchorKey = GlobalKey();
  String? _checkedLitDayKey;
  bool _restoring = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _notifyCompletedMissionsIfFresh(ref.read(activeMissionsProvider));
    });
  }

  void _notifyCompletedMissionsIfFresh(MissionsSnapshot snap) {
    if (snap.isMockData || snap.completedNow.isEmpty || !mounted) return;
    final fresh = ref
        .read(myMissionsProvider.notifier)
        .claimNotices(snap.completedNow);
    notifyCompletedMissions(context, fresh);
  }

  void _openMissionsSection() {
    HapticFeedback.selectionClick();
    setState(() => section = _StreakSection.missions);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final ctx = _sectionAnchorKey.currentContext;
      if (ctx != null && mounted) {
        Scrollable.ensureVisible(
          ctx,
          duration: pace(context),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  Future<void> _restore(StreakState s) async {
    if (_restoring || !s.canRestore) return;
    HapticFeedback.lightImpact();
    setState(() => _restoring = true);
    try {
      final updated = await ref.read(myStreakProvider.notifier).restoreStreak();
      if (!mounted) return;
      if (updated != null && updated.restored) {
        final xpNote = updated.xpGained > 0 ? ' · +${updated.xpGained} XP' : '';
        showOmnimeToast(
          context,
          message: 'Streak ${updated.currentStreak} hari dipulihkan$xpNote',
          subtitle: 'Sisa ${updated.restoresLeft} pemulihan bulan ini.',
          icon: LucideIcons.rotate_ccw,
        );
      } else {
        showOmnimeToast(
          context,
          message: 'Streak tidak bisa dipulihkan',
          subtitle: 'Jatah bulan ini habis atau terlewat lebih dari 1 hari.',
          tone: OmnimeToastTone.warning,
          icon: LucideIcons.circle_alert,
        );
      }
    } catch (_) {
      if (!mounted) return;
      showOmnimeToast(
        context,
        message: 'Gagal memulihkan streak',
        subtitle: 'Periksa koneksi internet lalu coba lagi.',
        tone: OmnimeToastTone.error,
        icon: LucideIcons.circle_alert,
      );
    } finally {
      if (mounted) setState(() => _restoring = false);
    }
  }

  void _maybeAutoPlayLitOverlay(StreakState s) {
    final uid = s.userId;
    final day = s.todayWib;
    if (s.isMockData || !s.isLitToday || uid == null || day == null) return;
    final key = '$uid:$day';
    if (_checkedLitDayKey == key) return;
    _checkedLitDayKey = key;
    final repo = ref.read(streakRepositoryProvider);
    unawaited(
      repo.hasSeenLitOverlay(uid, day).then((seen) async {
        if (seen || !mounted) return;
        await repo.markSeenLitOverlay(uid, day);
        if (!mounted || MediaQuery.disableAnimationsOf(context)) return;
        await showStreakIgnitionOverlay(
          context,
          previousStreak: (s.currentStreak - 1).clamp(0, s.currentStreak),
          newStreak: s.currentStreak,
          xpEarned: s.xpGained,
          isReplay: false,
        );
      }),
    );
  }
  bool _today(StreakDayRecord d) =>
      d.status == StreakDayStatus.todayActive ||
      d.status == StreakDayStatus.todayPending;
  void ignite(StreakState s) {
    HapticFeedback.lightImpact();
    if (!s.isMockData) {
      if (!s.isLitToday) return;
      ref.read(myStreakProvider.notifier).replayFlame();
      if (!MediaQuery.disableAnimationsOf(context)) {
        showStreakIgnitionOverlay(
          context,
          previousStreak: s.currentStreak,
          newStreak: s.currentStreak,
          xpEarned: 0,
          isReplay: true,
        );
      }
      return;
    }
    ref.read(mockStreakProvider.notifier).igniteToday();
    final next = ref.read(mockStreakProvider);
    if (!MediaQuery.disableAnimationsOf(context)) {
      showStreakIgnitionOverlay(
        context,
        previousStreak: s.currentStreak,
        newStreak: next.currentStreak,
        xpEarned: next.totalXp - s.totalXp,
        isReplay: s.isLitToday,
      );
    }
  }

  void rules(StreakState s) {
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
                      '10 menit',
                      'Tonton 10 menit aktif atau selesaikan satu episode untuk menyalakan api. Mode cadangan WebView tidak menambah menit.',
                    ),
                    (
                      LucideIcons.rotate_ccw,
                      'Pulihkan streak',
                      '5× per bulan',
                      'Terlewat 1 hari? Pulihkan sebelum 00.00 WIB. Jatah kembali tiap awal bulan; lewat 2 hari streak mulai dari 0.',
                    ),
                    (
                      LucideIcons.award,
                      'Perolehan XP',
                      '50 XP per episode',
                      'Dapat 2 XP per menit (maks 240 mnt/hari), +20 XP nyalakan api harian, dan bonus 100 sampai 10.000 XP di target streak.',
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
            if (s.isMockData) ...[
              const SizedBox(height: 14),
              Text(
                'Mode demo tidak mengubah progres akunmu.',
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
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final s = ref.watch(activeStreakProvider);
    if (!s.isMockData && s.isLitToday) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _maybeAutoPlayLitOverlay(s);
      });
    }
    final boardAsync = ref.watch(leaderboardProvider(metric)).unwrapPrevious();
    final rawSnap = boardAsync.valueOrNull;
    final snapshot =
        rawSnap != null &&
            (s.isMockData
                ? rawSnap.isMockData
                : (!rawSnap.isMockData && rawSnap.viewerUid == s.userId))
        ? rawSnap
        : null;
    ref.listen<MissionsSnapshot>(
      activeMissionsProvider,
      (_, next) => _notifyCompletedMissionsIfFresh(next),
    );
    final missions = ref.watch(activeMissionsProvider);
    final motion = !MediaQuery.disableAnimationsOf(context);
    final lit = s.isLitToday;
    return CommunityPage(
      title: 'Streak',
      isDemo: s.isMockData,
      info: () => rules(s),
      onRefresh: s.isMockData
          ? null
          : () async {
              ref
                  .read(streakRepositoryProvider)
                  .invalidateLeaderboardCache(s.userId);
              final otherMetric = metric == LeaderboardMetric.streak
                  ? LeaderboardMetric.level
                  : LeaderboardMetric.streak;
              ref.invalidate(leaderboardProvider(otherMetric));
              await Future.wait<void>([
                ref.read(myStreakProvider.notifier).refresh(),
                ref.read(myMissionsProvider.notifier).refresh(),
                ref
                    .refresh(leaderboardProvider(metric).future)
                    .then<void>((_) {}, onError: (Object _) {}),
              ]);
            },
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
                    button: s.isMockData && !lit,
                    label: lit
                        ? 'Api menyala'
                        : (s.isMockData
                              ? 'Nyalakan api demo'
                              : 'Api belum menyala'),
                    child: GestureDetector(
                      onTap: (s.isMockData && !lit) ? () => ignite(s) : null,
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
                                      : d.status == StreakDayStatus.freeze
                                      ? 'Dipulihkan'
                                      : d.status == StreakDayStatus.missed
                                      ? 'Terlewat'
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
                                      color: d.isLit
                                          ? ember
                                          : d.status == StreakDayStatus.freeze
                                          ? OmnimeColors.surfaceElevated
                                          : Colors.white10,
                                      border: _today(d)
                                          ? Border.all(
                                              color: lit ? Colors.white : ember,
                                              width: 2,
                                            )
                                          : d.status == StreakDayStatus.freeze
                                          ? Border.all(color: ice, width: 1.5)
                                          : null,
                                    ),
                                    child: d.isLit
                                        ? const Icon(
                                            Icons.check_rounded,
                                            size: 19,
                                            color: OmnimeColors.obsidian,
                                          )
                                        : d.status == StreakDayStatus.freeze
                                        ? const Icon(
                                            LucideIcons.rotate_ccw,
                                            size: 14,
                                            color: ice,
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
                        s.canRestore
                            ? 'Pulihkan streak ${s.recoverableStreak} hari'
                            : lit
                            ? 'Target hari ini tercapai'
                            : 'Tonton ${s.minutesRemaining} menit lagi hari ini',
                        style: ink(16),
                        textAlign: TextAlign.center,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      s.canRestore
                          ? '${s.restoresLeft} / ${s.restoresMax} pemulihan tersisa bulan ini'
                          : '${s.minutesToday} menit ditonton · ${s.restoresLeft} pemulihan tersisa',
                      style: ink(13, muted, FontWeight.w400),
                      textAlign: TextAlign.center,
                    ),
                    if (!s.isMockData && s.canRestore) ...[
                      const SizedBox(height: 14),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          style: FilledButton.styleFrom(
                            backgroundColor: OmnimeColors.primaryBlue,
                            foregroundColor: Colors.white,
                            minimumSize: const Size(0, 48),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: _restoring ? null : () => _restore(s),
                          icon: _restoring
                              ? const SizedBox.square(
                                  dimension: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                    color: Colors.white,
                                  ),
                                )
                              : const Icon(LucideIcons.rotate_ccw, size: 17),
                          label: Text(
                            _restoring
                                ? 'Memulihkan...'
                                : 'Pulihkan ${s.recoverableStreak} hari',
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ),
                    ],
                    if (!s.isMockData && !lit) ...[
                      const SizedBox(height: 12),
                      LinearProgressIndicator(
                        value: (s.minutesToday / s.dailyTargetMinutes).clamp(
                          0.0,
                          1.0,
                        ),
                        minHeight: 5,
                        color: ember,
                        backgroundColor: Colors.white12,
                        borderRadius: BorderRadius.circular(4),
                      ),
                    ],
                    if ((s.isMockData && !lit) || (lit && motion)) ...[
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
          _Targets(
            s,
            dailyMissionsDone: missions.dailyDone,
            dailyMissionsTotal: missions.dailyTotal,
            onOpenMissions: _openMissionsSection,
          ),
          const SizedBox(height: 30),
          KeyedSubtree(
            key: _sectionAnchorKey,
            child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            runSpacing: 8,
            children: [
              Wrap(
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                children: [
                  AnimatedSwitcher(
                    duration: pace(context),
                    transitionBuilder: (child, anim) => FadeTransition(
                      opacity: anim,
                      child: child,
                    ),
                    child: Text(
                      section == _StreakSection.leaderboard
                          ? 'Leaderboard'
                          : 'Misi',
                      key: ValueKey(section),
                      style: ink(22),
                    ),
                  ),
                  if ((section == _StreakSection.leaderboard &&
                          snapshot?.isMockData == true) ||
                      (section == _StreakSection.missions &&
                          missions.isMockData))
                    Text('Demo', style: ink(12, OmnimeColors.textSubtle)),
                ],
              ),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Material(
                  color: OmnimeColors.surfaceCard,
                  shape: const StadiumBorder(
                    side: BorderSide(color: OmnimeColors.borderMedium),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(3),
                    child: IntrinsicWidth(
                      child: Stack(
                        children: [
                          Positioned.fill(
                            child: AnimatedAlign(
                              duration: pace(context),
                              curve: Curves.easeOutCubic,
                              alignment: section == _StreakSection.leaderboard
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
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              for (final option in _StreakSection.values)
                                Expanded(
                                  child: Semantics(
                                    selected: section == option,
                                    child: TextButton(
                                      style: TextButton.styleFrom(
                                        foregroundColor: section == option
                                            ? Colors.white
                                            : muted,
                                        minimumSize: const Size(0, 34),
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                        ),
                                        tapTargetSize:
                                            MaterialTapTargetSize.shrinkWrap,
                                        shape: const StadiumBorder(),
                                      ),
                                      onPressed: () {
                                        if (section == option) return;
                                        HapticFeedback.selectionClick();
                                        setState(() => section = option);
                                      },
                                      child: AnimatedDefaultTextStyle(
                                        duration: pace(context),
                                        style: ink(
                                          12.5,
                                          section == option
                                              ? Colors.white
                                              : muted,
                                          FontWeight.w700,
                                        ),
                                        child: Text(
                                          option == _StreakSection.leaderboard
                                              ? 'Peringkat'
                                              : 'Misi',
                                          maxLines: 1,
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
                ),
              ),
            ],
            ),
          ),
          const SizedBox(height: 12),
          AnimatedSwitcher(
            duration: pace(context),
            switchInCurve: Curves.easeOutCubic,
            switchOutCurve: Curves.easeInCubic,
            layoutBuilder: (currentChild, previousChildren) => Stack(
              alignment: Alignment.topCenter,
              children: [...previousChildren, ?currentChild],
            ),
            transitionBuilder: (child, anim) {
              final isMissions =
                  child.key == const ValueKey(_StreakSection.missions);
              final offsetBegin = Offset(isMissions ? 0.05 : -0.05, 0);
              return FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: offsetBegin,
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              );
            },
            child: section == _StreakSection.missions
                  ? MissionsPanel(
                      key: const ValueKey(_StreakSection.missions),
                      snapshot: missions,
                    )
                  : Column(
                      key: const ValueKey(_StreakSection.leaderboard),
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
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
                                    alignment:
                                        metric == LeaderboardMetric.streak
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
                                    for (final option
                                        in LeaderboardMetric.values)
                                      Expanded(
                                        child: Semantics(
                                          selected: option == metric,
                                          child: TextButton(
                                            onPressed: () =>
                                                setState(() => metric = option),
                                            child: Text(
                                              option == LeaderboardMetric.streak
                                                  ? 'Streak'
                                                  : 'Level',
                                              style: ink(
                                                14,
                                                option == metric
                                                    ? Colors.white
                                                    : muted,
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
                          child: snapshot == null
                              ? (boardAsync.hasError
                                    ? Padding(
                                        key: ValueKey('err-$metric'),
                                        padding: const EdgeInsets.symmetric(
                                          vertical: 20,
                                        ),
                                        child: Text(
                                          'Gagal memuat leaderboard. Tarik ke bawah untuk coba lagi.',
                                          style: ink(
                                            13,
                                            muted,
                                            FontWeight.w400,
                                          ),
                                          textAlign: TextAlign.center,
                                        ),
                                      )
                                    : OmnimeShimmerScope(
                                        key: ValueKey('loading-$metric'),
                                        child: const Column(
                                          children: [
                                            OmnimeShimmerSurface(
                                              borderRadius: BorderRadius.all(
                                                Radius.circular(22),
                                              ),
                                              child: SizedBox(
                                                width: double.infinity,
                                                height: 180,
                                              ),
                                            ),
                                            SizedBox(height: 12),
                                            OmnimeShimmerSurface(
                                              borderRadius: BorderRadius.all(
                                                Radius.circular(18),
                                              ),
                                              child: SizedBox(
                                                width: double.infinity,
                                                height: 64,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ))
                              : _Ranking(
                                  key: ValueKey(metric),
                                  snapshot: snapshot,
                                  byDays: metric == LeaderboardMetric.streak,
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

class _Targets extends StatefulWidget {
  const _Targets(
    this.s, {
    required this.dailyMissionsDone,
    required this.dailyMissionsTotal,
    required this.onOpenMissions,
  });
  final StreakState s;
  final int dailyMissionsDone;
  final int dailyMissionsTotal;
  final VoidCallback onOpenMissions;
  @override
  State<_Targets> createState() => _TargetsState();
}

class _TargetsState extends State<_Targets> {
  bool open = false;
  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final next = s.milestones.where((m) => !m.unlocked).firstOrNull;
    final missionTitle = widget.dailyMissionsTotal > 0
        ? 'Misi hari ini · ${widget.dailyMissionsDone}/${widget.dailyMissionsTotal} selesai'
        : 'Misi harian & mingguan';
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
          InkWell(
            onTap: widget.onOpenMissions,
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  const Icon(LucideIcons.trophy, size: 18, color: ice),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(missionTitle, style: ink(14.5)),
                        const SizedBox(height: 2),
                        Text(
                          'Lihat semua misi',
                          style: ink(12.5, ice, FontWeight.w500),
                        ),
                      ],
                    ),
                  ),
                  const Icon(LucideIcons.chevron_right, size: 18, color: muted),
                ],
              ),
            ),
          ),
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
                  : '${(next.days - s.currentStreak).clamp(0, next.days)} hari lagi untuk +${next.xpReward} XP',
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
  const _Ranking({super.key, required this.snapshot, required this.byDays});
  final LeaderboardSnapshot snapshot;
  final bool byDays;
  @override
  Widget build(BuildContext context) {
    final members = snapshot.entries;
    final stacked =
        MediaQuery.textScalerOf(context).scale(14) > 18 ||
        MediaQuery.sizeOf(context).width < 360;
    final pos = members.indexWhere((m) => m.isCurrentUser);
    final myRank = snapshot.myRank ?? (pos >= 0 ? pos + 1 : null);
    final myEntry = pos >= 0 ? members[pos] : snapshot.myEntry;
    final gap = pos > 0
        ? (byDays
              ? members[pos - 1].streakDays - members[pos].streakDays
              : members[pos - 1].level - members[pos].level)
        : 0;
    if (members.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Text(
          'Belum ada profil publik di leaderboard.',
          style: ink(14, muted, FontWeight.w400),
          textAlign: TextAlign.center,
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        RankShowcase(members: members, byDays: byDays),
        if (myEntry != null && myRank != null)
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
                    builder: (_) => PublicProfileScreen(memberId: myEntry.id),
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    vertical: 12,
                    horizontal: 14,
                  ),
                  child: Row(
                    children: [
                      CommunityPortrait(myEntry, round: true, size: 38),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('Peringkatmu', style: ink(15)),
                            if (pos > 0 && gap > 0)
                              Text(
                                'Selisih $gap ${byDays ? 'hari' : 'level'} dari #$pos',
                                style: ink(13, muted, FontWeight.w400),
                              )
                            else if (pos < 0 && snapshot.totalPublic > 0)
                              Text(
                                'Peringkat #$myRank dari ${snapshot.totalPublic} profil publik',
                                style: ink(13, muted, FontWeight.w400),
                              )
                            else if (snapshot.totalPublic == 1)
                              Text(
                                'Peringkat #1 dari 1 profil publik',
                                style: ink(13, muted, FontWeight.w400),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text('#$myRank', style: ink(22, ice, FontWeight.w800)),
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
          )
        else if (!snapshot.isMockData && !snapshot.myIsPublic)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Container(
              padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
              decoration: BoxDecoration(
                color: OmnimeColors.surfaceElevated,
                borderRadius: BorderRadius.circular(18),
              ),
              child: Text(
                'Profilmu sedang privat. Aktifkan profil publik di Edit Profil agar muncul di leaderboard.',
                style: ink(13, muted, FontWeight.w400),
              ),
            ),
          ),
        if (members.length > 3)
          Material(
            color: OmnimeColors.surfaceCard,
            borderRadius: BorderRadius.circular(20),
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (i, m) in members.indexed.skip(3)) ...[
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
                                  '${m.rank > 0 ? m.rank : i + 1}',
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
                                      byDays
                                          ? 'Lv. ${m.level}'
                                          : '${m.streakDays} hari',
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
