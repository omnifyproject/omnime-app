import 'dart:typed_data';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/data/public_profile_repository.dart';
import '../../../core/models/public_profile_models.dart';
import '../../../core/models/user_profile_models.dart';
import 'profile_providers.dart';

final publicProfileRepositoryProvider = Provider<PublicProfileRepository>((
  ref,
) {
  return PublicProfileRepository();
});

final mediaUploadEnabledProvider = Provider<bool>((ref) {
  return ref.watch(publicProfileRepositoryProvider).isMediaUploadConfigured;
});

/// Reads the last saved local profile snapshot so the real banner renders without a default flash.
final cachedMyPublicProfileProvider = FutureProvider<PublicProfile?>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return null;
  return ref.watch(publicProfileRepositoryProvider).readCachedProfile(user.uid);
});

/// Fetches the signed-in user's `public_profiles` row from Supabase.
final myPublicProfileProvider = FutureProvider<PublicProfile?>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return null;
  final repo = ref.watch(publicProfileRepositoryProvider);
  if (!repo.isSupabaseConfigured) return null;
  return repo.fetchProfile(user.uid);
});

/// Fetches any user's public profile by Firebase UID (auto-disposed per session).
final publicProfileByIdProvider = FutureProvider.autoDispose
    .family<PublicProfile?, String>((ref, userId) async {
      final viewerUid = ref.watch(profileUserProvider.select((u) => u?.uid));
      if (viewerUid == null || viewerUid.isEmpty) return null;
      final cleanId = userId.trim();
      if (cleanId.isEmpty) return null;
      final repo = ref.watch(publicProfileRepositoryProvider);
      if (!repo.isSupabaseConfigured) return null;
      return repo.fetchProfile(cleanId);
    });

/// Resolves a non-empty display name from public profile, auth user, or stats.
String resolveProfileDisplayName({
  String? publicName,
  String? authName,
  String? statsName,
}) {
  for (final candidate in [publicName, authName, statsName]) {
    final trimmed = candidate?.trim() ?? '';
    if (trimmed.isNotEmpty) return trimmed;
  }
  return 'Pengguna Omnime';
}

/// Helper builder for creating a default [PublicProfile] draft for the signed-in user.
PublicProfile buildDraftPublicProfile({
  required String uid,
  required String fallbackDisplayName,
  String? fallbackAvatarUrl,
  PublicProfile? existing,
}) {
  final normalizedFallbackName = fallbackDisplayName.trim().isEmpty
      ? 'Pengguna Omnime'
      : fallbackDisplayName.trim();
  if (existing != null && existing.userId == uid) {
    return existing;
  }
  return PublicProfile(
    userId: uid,
    displayName: normalizedFallbackName.length > 40
        ? normalizedFallbackName.substring(0, 40)
        : normalizedFallbackName,
    avatarUrl: sanitizePublicHttpsUrl(
      normalizeGooglePhotoUrl(fallbackAvatarUrl),
    ),
    bannerRef: kDefaultBannerRef,
    isPublic: true,
  );
}

/// Persists changes to the signed-in user's public profile and refreshes caches.
Future<PublicProfile> saveMyPublicProfile(
  WidgetRef ref,
  PublicProfile profile,
) async {
  final saved = await ref
      .read(publicProfileRepositoryProvider)
      .saveProfile(profile);
  ref.invalidate(cachedMyPublicProfileProvider);
  ref.invalidate(myPublicProfileProvider);
  ref.invalidate(publicProfileByIdProvider(saved.userId));
  return saved;
}

/// Uploads a compressed WebP banner to R2 and returns the versioned HTTPS URL.
Future<String> uploadMyBannerWebp(WidgetRef ref, Uint8List webpBytes) {
  return ref
      .read(publicProfileRepositoryProvider)
      .uploadBannerWebp(webpBytes);
}

/// Uploads a compressed WebP avatar to R2 and returns the versioned HTTPS URL.
Future<String> uploadMyAvatarWebp(WidgetRef ref, Uint8List webpBytes) {
  return ref
      .read(publicProfileRepositoryProvider)
      .uploadAvatarWebp(webpBytes);
}
