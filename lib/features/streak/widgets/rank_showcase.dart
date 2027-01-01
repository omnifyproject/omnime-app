import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import '../../../core/models/public_profile_models.dart';
import '../../../core/theme/omnime_colors.dart';
import '../../profile/public_profile_screen.dart';
import '../models/streak_models.dart';
import 'community.dart';

class RankShowcase extends StatelessWidget {
  const RankShowcase({super.key, required this.members, required this.byDays});
  final List<LeaderboardEntry> members;
  final bool byDays;

  @override
  Widget build(BuildContext context) {
    final large = MediaQuery.textScalerOf(context).scale(14) > 18;
    Widget place(int index) => _Finalist(
      member: members[index],
      rank: index + 1,
      byDays: byDays,
      large: large,
    );
    final count = members.length < 3 ? members.length : 3;
    final leaderBanner = members.isNotEmpty
        ? sanitizeBannerRef(members.first.bannerRef)
        : null;
    final leaderNetworkBanner =
        (leaderBanner != null && leaderBanner.startsWith('https://'))
        ? leaderBanner
        : null;
    final leaderAssetBanner =
        (leaderBanner != null && leaderBanner.startsWith('preset:'))
        ? (resolvePresetBannerAsset(leaderBanner) ?? 'assets/images/collage/c_3.jpg')
        : 'assets/images/collage/c_3.jpg';
    final order = count == 1
        ? const [0]
        : (count == 2 ? const [1, 0] : const [1, 0, 2]);
    return ClipRRect(
      borderRadius: BorderRadius.circular(22),
      child: Stack(
        children: [
          Positioned.fill(
            child: leaderNetworkBanner != null
                ? CachedNetworkImage(
                    imageUrl: leaderNetworkBanner,
                    memCacheWidth: 760,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -.34),
                    placeholder: (_, _) => Image.asset(
                      'assets/images/collage/c_3.jpg',
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.34),
                      cacheWidth: 760,
                      excludeFromSemantics: true,
                    ),
                    errorWidget: (_, _, _) => Image.asset(
                      'assets/images/collage/c_3.jpg',
                      fit: BoxFit.cover,
                      alignment: const Alignment(0, -.34),
                      cacheWidth: 760,
                      excludeFromSemantics: true,
                    ),
                  )
                : Image.asset(
                    leaderAssetBanner,
                    fit: BoxFit.cover,
                    alignment: const Alignment(0, -.34),
                    cacheWidth: 760,
                    excludeFromSemantics: true,
                  ),
          ),
          Positioned.fill(
            child: DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    const Color(0x55091425),
                    OmnimeColors.surfaceCard.withValues(alpha: .72),
                    OmnimeColors.surfaceCard,
                  ],
                  stops: const [0, .48, .9],
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(6, 36, 6, 0),
            child: large
                ? Column(children: [for (int i = 0; i < count; i++) place(i)])
                : IntrinsicHeight(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (final i in order)
                          Expanded(
                            flex: i == 0 ? 12 : 10,
                            child: Padding(
                              padding: EdgeInsets.only(
                                top: const [0.0, 48.0, 67.0][i],
                              ),
                              child: place(i),
                            ),
                          ),
                      ],
                    ),
                  ),
          ),
        ],
      ),
    );
  }
}

class _Finalist extends StatelessWidget {
  const _Finalist({
    required this.member,
    required this.rank,
    required this.byDays,
    required this.large,
  });
  final LeaderboardEntry member;
  final int rank;
  final bool byDays, large;
  @override
  Widget build(BuildContext context) {
    final metal = const [
      Color(0xffffd37c),
      Color(0xffd0e1fa),
      Color(0xffffad80),
    ][rank - 1];
    final name = member.isCurrentUser ? 'Kamu' : member.name;
    final score = byDays ? '${member.streakDays} hari' : 'Lv. ${member.level}';
    final portrait = Stack(
      clipBehavior: Clip.none,
      alignment: Alignment.bottomCenter,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 11),
          child: AspectRatio(
            aspectRatio: 1,
            child: CustomPaint(
              foregroundPainter: _Medal(metal, rank == 1 && !large),
              child: Padding(
                padding: const EdgeInsets.all(5),
                child: ClipOval(
                  key: ValueKey('round-$rank'),
                  child: member.isRemote
                      ? SizedBox.expand(
                          key: ValueKey('portrait-$rank'),
                          child: member.avatarUrl != null
                              ? CachedNetworkImage(
                                  imageUrl: member.avatarUrl!,
                                  memCacheWidth: 320,
                                  fit: BoxFit.cover,
                                  placeholder: (_, _) => ColoredBox(
                                    color: Color(member.avatarColorValue),
                                    child: Center(
                                      child: Text(
                                        member.initials.isEmpty
                                            ? 'O'
                                            : member.initials,
                                        style: ink(rank == 1 ? 26 : 20),
                                      ),
                                    ),
                                  ),
                                  errorWidget: (_, _, _) => ColoredBox(
                                    color: Color(member.avatarColorValue),
                                    child: Center(
                                      child: Text(
                                        member.initials.isEmpty
                                            ? 'O'
                                            : member.initials,
                                        style: ink(rank == 1 ? 26 : 20),
                                      ),
                                    ),
                                  ),
                                )
                              : ColoredBox(
                                  color: Color(member.avatarColorValue),
                                  child: Center(
                                    child: Text(
                                      member.initials.isEmpty
                                          ? 'O'
                                          : member.initials,
                                      style: ink(rank == 1 ? 26 : 20),
                                    ),
                                  ),
                                ),
                        )
                      : Image.asset(
                          portraitPath(member),
                          key: ValueKey('portrait-$rank'),
                          fit: BoxFit.cover,
                          alignment: const Alignment(0, -.55),
                          cacheWidth: 320,
                          excludeFromSemantics: true,
                        ),
                ),
              ),
            ),
          ),
        ),
        ExcludeSemantics(
          child: MediaQuery.withNoTextScaling(
            child: Container(
              width: 26,
              height: 26,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: metal,
                border: Border.all(color: OmnimeColors.obsidian, width: 2),
              ),
              child: Text(
                '$rank',
                style: ink(14, OmnimeColors.obsidian, FontWeight.w900),
              ),
            ),
          ),
        ),
      ],
    );
    return Semantics(
      key: ValueKey('rank-$rank'),
      sortKey: OrdinalSortKey(rank.toDouble()),
      button: true,
      label: 'Peringkat $rank',
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => Navigator.push(
            context,
            MaterialPageRoute<void>(
              builder: (_) => PublicProfileScreen(memberId: member.id),
            ),
          ),
          borderRadius: BorderRadius.circular(14),
          child: large
              ? Padding(
                  padding: const EdgeInsets.all(8),
                  child: Row(
                    children: [
                      SizedBox(width: 64, child: portrait),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(name, style: ink(15)),
                            Text(score, style: ink(14, metal)),
                          ],
                        ),
                      ),
                    ],
                  ),
                )
              : Stack(
                  fit: StackFit.passthrough,
                  children: [
                    Positioned.fill(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 1),
                        child: Column(
                          children: [
                            Center(
                              child: SizedBox(
                                width: rank == 1 ? 92 : 72,
                                child: const AspectRatio(aspectRatio: 1.58),
                              ),
                            ),
                            Expanded(
                              child: Container(
                                key: ValueKey('stand-$rank'),
                                decoration: BoxDecoration(
                                  borderRadius: const BorderRadius.vertical(
                                    top: Radius.circular(16),
                                  ),
                                  border: Border(
                                    top: BorderSide(color: metal, width: 1.6),
                                  ),
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    colors: [
                                      Color.alphaBlend(
                                        metal.withValues(alpha: .30),
                                        OmnimeColors.surfaceCard,
                                      ),
                                      Color.alphaBlend(
                                        metal.withValues(alpha: .065),
                                        OmnimeColors.surfaceCard,
                                      ),
                                      OmnimeColors.surfaceCard,
                                    ],
                                    stops: const [0, .52, 1],
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    Column(
                      children: [
                        Center(
                          child: SizedBox(
                            width: rank == 1 ? 92 : 72,
                            child: portrait,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 5),
                          child: Text(
                            name,
                            style: ink(rank == 1 ? 15 : 14),
                            textAlign: TextAlign.center,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          score,
                          style: ink(
                            rank == 1 ? 17 : 15,
                            metal,
                            FontWeight.w700,
                          ),
                        ),
                        const SizedBox(height: 18),
                      ],
                    ),
                  ],
                ),
        ),
      ),
    );
  }
}

class _Medal extends CustomPainter {
  const _Medal(this.metal, this.winner);
  final Color metal;
  final bool winner;
  @override
  void paint(Canvas c, Size size) {
    final r = size.width / 2;
    c.save();
    c.translate(r, r);
    final rim = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..color = OmnimeColors.obsidian;
    c.drawCircle(Offset.zero, r - 4, rim);
    rim
      ..strokeWidth = 2.4
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white,
          metal,
          Color.lerp(metal, Colors.black, .38)!,
          metal,
        ],
      ).createShader(Rect.fromCircle(center: Offset.zero, radius: r));
    c.drawCircle(Offset.zero, r - 1.4, rim);
    if (winner) {
      final gold = Paint()..color = metal;
      final crown = Path()
        ..moveTo(-14, -r - 3)
        ..lineTo(-20, -r - 20)
        ..lineTo(-7, -r - 13)
        ..lineTo(0, -r - 26)
        ..lineTo(7, -r - 13)
        ..lineTo(20, -r - 20)
        ..lineTo(14, -r - 3)
        ..quadraticBezierTo(0, -r - 7, -14, -r - 3)
        ..close();
      c.drawPath(
        crown,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 3
          ..strokeJoin = StrokeJoin.round
          ..color = const Color(0xff4b3219),
      );
      c.drawPath(crown, gold);
      c.drawCircle(
        Offset(0, -r - 13),
        2.7,
        Paint()..color = const Color(0xff926023),
      );
      for (final sign in [-1, 1]) {
        c.save();
        c.scale(sign.toDouble(), 1);
        for (int n = 0; n < 6; n++) {
          c.save();
          c.rotate(1.14 - n * .21);
          c.translate(r + 4, 0);
          c.drawPath(
            Path()
              ..moveTo(0, 6)
              ..quadraticBezierTo(-1, 0, 7, -7)
              ..quadraticBezierTo(8, 1, 0, 6),
            gold,
          );
          c.restore();
        }
        c.restore();
      }
    }
    c.restore();
  }

  @override
  bool shouldRepaint(_Medal old) => old.metal != metal || old.winner != winner;
}
