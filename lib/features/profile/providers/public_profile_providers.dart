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

/// Reads cached profile so the saved banner renders before network completes.
final cachedMyPublicProfileProvider = FutureProvider<PublicProfile?>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return null;
  return ref.watch(publicProfileRepositoryProvider).readCachedProfile(user.uid);
});

final myPublicProfileProvider = FutureProvider<PublicProfile?>((ref) async {
  final user = ref.watch(profileUserProvider);
  if (user == null) return null;
  final repo = ref.watch(publicProfileRepositoryProvider);
  if (!repo.isSupabaseConfigured) return null;
  return repo.fetchProfile(user.uid);
});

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
    isPublic: false,
  );
}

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
