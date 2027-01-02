import 'package:flutter/foundation.dart';

import '../data/supabase_client_helper.dart';

/// Preset banner option bundled directly inside the APK (instant & offline).
class BannerPreset {
  const BannerPreset({
    required this.key,
    required this.label,
    required this.assetPath,
  });

  final String key;
  final String label;
  final String assetPath;

  String get ref => 'preset:$key';
}

const List<BannerPreset> kBannerPresets = <BannerPreset>[
  BannerPreset(
    key: 'c_3',
    label: 'Portal Biru',
    assetPath: 'assets/images/collage/c_3.jpg',
  ),
  BannerPreset(
    key: 'hero_main',
    label: 'Utama',
    assetPath: 'assets/images/home/hero_main.jpg',
  ),
  BannerPreset(
    key: 'trending_0',
    label: 'Sorotan 1',
    assetPath: 'assets/images/home/trending_0.jpg',
  ),
  BannerPreset(
    key: 'trending_1',
    label: 'Sorotan 2',
    assetPath: 'assets/images/home/trending_1.jpg',
  ),
  BannerPreset(
    key: 'trending_2',
    label: 'Sorotan 3',
    assetPath: 'assets/images/home/trending_2.jpg',
  ),
  BannerPreset(
    key: 'trending_3',
    label: 'Sorotan 4',
    assetPath: 'assets/images/home/trending_3.jpg',
  ),
  BannerPreset(
    key: 'c_0',
    label: 'Koleksi A',
    assetPath: 'assets/images/collage/c_0.jpg',
  ),
  BannerPreset(
    key: 'c_2',
    label: 'Koleksi B',
    assetPath: 'assets/images/collage/c_2.jpg',
  ),
  BannerPreset(
    key: 'c_4',
    label: 'Koleksi C',
    assetPath: 'assets/images/collage/c_4.jpg',
  ),
  BannerPreset(
    key: 'c_5',
    label: 'Koleksi D',
    assetPath: 'assets/images/collage/c_5.jpg',
  ),
];

const String kDefaultBannerRef = 'preset:c_3';
const String kDefaultBannerAsset = 'assets/images/collage/c_3.jpg';

final RegExp _presetKeyRe = RegExp(r'^preset:([a-z0-9_]{1,40})$');

final RegExp _controlCharRe = RegExp(r'[\x00-\x1f\x7f]');

String? sanitizePublicHttpsUrl(
  String? raw, {
  int maxLen = 512,
  Set<String>? allowedHosts,
}) {
  final trimmed = raw?.trim();
  if (trimmed == null || trimmed.isEmpty) return null;
  if (trimmed.length > maxLen ||
      trimmed.contains(RegExp(r'\s')) ||
      trimmed.contains(r'\') ||
      _controlCharRe.hasMatch(trimmed)) {
    return null;
  }
  if (!trimmed.startsWith('https://')) return null;
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      !uri.hasAuthority ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty ||
      (uri.hasPort && uri.port != 443)) {
    return null;
  }
  if (allowedHosts != null &&
      allowedHosts.isNotEmpty &&
      !allowedHosts.contains(uri.host.toLowerCase())) {
    return null;
  }
  return trimmed;
}

String sanitizeBannerRef(String? raw) {
  final trimmed = raw?.trim() ?? '';
  final presetMatch = _presetKeyRe.firstMatch(trimmed);
  if (presetMatch != null) {
    final key = presetMatch.group(1)!;
    if (kBannerPresets.any((p) => p.key == key)) {
      return 'preset:$key';
    }
    return kDefaultBannerRef;
  }
  final url = sanitizePublicHttpsUrl(trimmed);
  if (url != null) return url;
  return kDefaultBannerRef;
}

String? resolvePresetBannerAsset(String bannerRef) {
  final match = _presetKeyRe.firstMatch(bannerRef.trim());
  if (match == null) return null;
  final key = match.group(1)!;
  for (final preset in kBannerPresets) {
    if (preset.key == key) return preset.assetPath;
  }
  return kDefaultBannerAsset;
}

/// Top 3 favorite anime item stored inside `public_profiles.favorite_picks`.
@immutable
class FavoriteAnimePick {
  const FavoriteAnimePick({
    required this.animeId,
    required this.title,
    this.posterUrl,
    this.note = '',
  });

  final String animeId;
  final String title;
  final String? posterUrl;
  final String note;

  FavoriteAnimePick copyWith({
    String? animeId,
    String? title,
    String? posterUrl,
    String? note,
  }) {
    return FavoriteAnimePick(
      animeId: animeId ?? this.animeId,
      title: title ?? this.title,
      posterUrl: posterUrl ?? this.posterUrl,
      note: note ?? this.note,
    );
  }

  Map<String, dynamic> toJson() {
    final cleanId = _clampText(animeId, 200);
    final cleanTitle = _clampText(title, 200);
    final cleanPoster = sanitizePublicHttpsUrl(posterUrl);
    final cleanNote = _clampText(note, 120);
    return <String, dynamic>{
      'anime_id': cleanId,
      'title': cleanTitle,
      'poster_url': ?cleanPoster,
      if (cleanNote.isNotEmpty) 'note': cleanNote,
    };
  }

  factory FavoriteAnimePick.fromJson(Map<String, dynamic> json) {
    final rawNote = json['note'];
    return FavoriteAnimePick(
      animeId: _clampText((json['anime_id'] ?? '').toString(), 200),
      title: _clampText((json['title'] ?? '').toString(), 200),
      posterUrl: sanitizePublicHttpsUrl(json['poster_url']?.toString()),
      note: rawNote is String ? _clampText(rawNote, 120) : '',
    );
  }
}

/// Public-facing profile row stored in Supabase `public.public_profiles`.
/// Contains zero PII (no email) and zero raw image blobs/base64.
@immutable
class PublicProfile {
  const PublicProfile({
    required this.userId,
    required this.displayName,
    this.avatarUrl,
    this.bannerRef = kDefaultBannerRef,
    this.bannerBlocked = false,
    this.bio = '',
    this.isPublic = false,
    this.favoritePicks = const <FavoriteAnimePick>[],
    this.updatedAt,
  });

  final String userId;
  final String displayName;
  final String? avatarUrl;
  final String bannerRef;
  final bool bannerBlocked;
  final String bio;
  final bool isPublic;
  final List<FavoriteAnimePick> favoritePicks;
  final DateTime? updatedAt;

  String get effectiveBannerRef =>
      bannerBlocked ? kDefaultBannerRef : sanitizeBannerRef(bannerRef);

  String? get networkBannerUrl {
    final effective = effectiveBannerRef;
    if (effective.startsWith('https://')) return effective;
    return null;
  }

  String get fallbackAssetBanner =>
      resolvePresetBannerAsset(effectiveBannerRef) ?? kDefaultBannerAsset;

  PublicProfile copyWith({
    String? displayName,
    String? avatarUrl,
    bool clearAvatarUrl = false,
    String? bannerRef,
    bool? bannerBlocked,
    String? bio,
    bool? isPublic,
    List<FavoriteAnimePick>? favoritePicks,
    DateTime? updatedAt,
  }) {
    return PublicProfile(
      userId: userId,
      displayName: displayName ?? this.displayName,
      avatarUrl: clearAvatarUrl ? null : (avatarUrl ?? this.avatarUrl),
      bannerRef: bannerRef ?? this.bannerRef,
      bannerBlocked: bannerBlocked ?? this.bannerBlocked,
      bio: bio ?? this.bio,
      isPublic: isPublic ?? this.isPublic,
      favoritePicks: favoritePicks ?? this.favoritePicks,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }

  Map<String, dynamic> toUpsertPayload() {
    final cleanName = _clampText(
      displayName.trim().isEmpty ? 'Pengguna Omnime' : displayName,
      40,
    );
    final cleanPicks = favoritePicks
        .where((p) => p.animeId.trim().isNotEmpty && p.title.trim().isNotEmpty)
        .take(3)
        .map((p) => p.toJson())
        .toList(growable: false);
    return <String, dynamic>{
      'user_id': userId.trim(),
      'display_name': cleanName,
      'avatar_url': sanitizePublicHttpsUrl(avatarUrl),
      'banner_ref': sanitizeBannerRef(bannerRef),
      'bio': _clampText(bio, 160),
      'is_public': isPublic,
      'favorite_picks': cleanPicks,
    };
  }

  factory PublicProfile.fromSupabaseJson(Map<String, dynamic> row) {
    final rawPicks = row['favorite_picks'];
    final picks = <FavoriteAnimePick>[];
    if (rawPicks is List) {
      for (final item in rawPicks) {
        if (item is Map) {
          final parsed = FavoriteAnimePick.fromJson(asStringMap(item));
          if (parsed.animeId.isNotEmpty && parsed.title.isNotEmpty) {
            picks.add(parsed);
          }
        }
        if (picks.length >= 3) break;
      }
    }
    final rawUpdated = row['updated_at'];
    return PublicProfile(
      userId: (row['user_id'] ?? '').toString().trim(),
      displayName: _clampText(
        (row['display_name'] ?? 'Pengguna Omnime').toString(),
        40,
      ),
      avatarUrl: sanitizePublicHttpsUrl(row['avatar_url']?.toString()),
      bannerRef: sanitizeBannerRef(row['banner_ref']?.toString()),
      bannerBlocked: row['banner_blocked'] == true,
      bio: _clampText((row['bio'] ?? '').toString(), 160),
      isPublic: row['is_public'] == true,
      favoritePicks: picks,
      updatedAt: rawUpdated is String ? DateTime.tryParse(rawUpdated) : null,
    );
  }
}

String _clampText(String raw, int maxLen) {
  final trimmed = raw.trim();
  final runes = trimmed.runes;
  if (runes.length <= maxLen) return trimmed;
  return String.fromCharCodes(runes.take(maxLen));
}
