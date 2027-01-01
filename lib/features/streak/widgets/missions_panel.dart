import 'package:flutter/material.dart';
import 'package:flutter_lucide/flutter_lucide.dart';

import '../../../core/theme/omnime_colors.dart';
import '../models/mission_models.dart';
import 'community.dart' show ice, ink, muted;

class MissionsPanel extends StatelessWidget {
  const MissionsPanel({
    super.key,
    required this.snapshot,
  });

  final MissionsSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    final sections = <(MissionGroup, String, String)>[
      (MissionGroup.daily, 'Harian', 'Reset 00.00 WIB'),
      (MissionGroup.weekly, 'Mingguan', 'Reset Senin 00.00 WIB'),
      (MissionGroup.once, 'Pencapaian', 'Sekali seumur hidup'),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (group, label, resetHint) in sections)
          if (snapshot.byGroup(group).isNotEmpty) ...[
            _MissionGroupCard(
              title: label,
              resetHint: resetHint,
              items: snapshot.byGroup(group),
            ),
            const SizedBox(height: 14),
          ],
      ],
    );
  }
}

class _MissionGroupCard extends StatelessWidget {
  const _MissionGroupCard({
    required this.title,
    required this.resetHint,
    required this.items,
  });

  final String title;
  final String resetHint;
  final List<MissionItem> items;

  @override
  Widget build(BuildContext context) {
    final done = items.where((m) => m.completed).length;
    return DecoratedBox(
      decoration: BoxDecoration(
        color: OmnimeColors.surfaceCard,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: OmnimeColors.borderSubtle),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: ink(16, Colors.white, FontWeight.w700)),
                      const SizedBox(height: 2),
                      Text(resetHint, style: ink(11.5, muted, FontWeight.w400)),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 10,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: done == items.length && items.isNotEmpty
                        ? OmnimeColors.successEmerald.withValues(alpha: 0.18)
                        : OmnimeColors.surfaceElevated,
                    borderRadius: BorderRadius.circular(999),
                  ),
                  child: Text(
                    '$done/${items.length}',
                    style: ink(
                      12,
                      done == items.length && items.isNotEmpty
                          ? OmnimeColors.successEmerald
                          : ice,
                      FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            for (final (i, item) in items.indexed) ...[
              if (i > 0)
                const Divider(height: 18, color: OmnimeColors.borderSubtle),
              _MissionRow(item: item),
            ],
          ],
        ),
      ),
    );
  }
}

class _MissionRow extends StatelessWidget {
  const _MissionRow({required this.item});

  final MissionItem item;

  IconData _iconFor(MissionItem m) {
    if (m.completed) return LucideIcons.check;
    if (m.id.contains('nobar')) return LucideIcons.users;
    if (m.id.contains('profile') || m.id.contains('media')) {
      return LucideIcons.user_round;
    }
    if (m.id.contains('saved')) return LucideIcons.bookmark;
    if (m.id.contains('streak')) return LucideIcons.flame;
    if (m.id.contains('core')) return LucideIcons.trophy;
    if (m.id.contains('ep') || m.id.contains('title')) {
      return LucideIcons.circle_play;
    }
    return LucideIcons.clock;
  }

  @override
  Widget build(BuildContext context) {
    final completed = item.completed;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Container(
          width: 34,
          height: 34,
          margin: const EdgeInsets.only(top: 1),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: completed
                ? OmnimeColors.successEmerald
                : OmnimeColors.surfaceElevated,
          ),
          alignment: Alignment.center,
          child: Icon(
            _iconFor(item),
            size: 16,
            color: completed ? Colors.white : ice,
          ),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      item.title,
                      style: ink(
                        14,
                        completed ? OmnimeColors.textSecondary : Colors.white,
                        FontWeight.w600,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '+${item.xpReward} XP',
                    style: ink(
                      12.5,
                      completed ? OmnimeColors.successEmerald : ice,
                      FontWeight.w700,
                    ).copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                item.description,
                style: ink(12, muted, FontWeight.w400),
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: LinearProgressIndicator(
                      value: completed ? 1.0 : item.ratio,
                      minHeight: 4,
                      borderRadius: BorderRadius.circular(4),
                      backgroundColor: Colors.white12,
                      color: completed
                          ? OmnimeColors.successEmerald
                          : OmnimeColors.primaryBlue,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    completed ? 'Selesai' : '${item.progress}/${item.target}',
                    style: ink(
                      11.5,
                      completed ? OmnimeColors.successEmerald : muted,
                      FontWeight.w600,
                    ).copyWith(
                      fontFeatures: const [FontFeature.tabularFigures()],
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}
