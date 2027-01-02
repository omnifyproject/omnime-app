import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/data/public_profile_repository.dart';
import 'package:omnime/core/models/public_profile_models.dart';
import 'package:omnime/features/profile/widgets/profile_image_crop_editor.dart';

Uint8List _fakeWebp({
  String chunk = 'VP8 ',
  int vp8xFlags = 0,
  bool includeImageChunk = true,
  bool appendAnim = false,
}) {
  final chunks = <Uint8List>[];
  Uint8List makeChunk(String tag, Uint8List data) {
    final pad = data.length & 1;
    final out = Uint8List(8 + data.length + pad);
    out.setRange(0, 4, tag.codeUnits);
    ByteData.sublistView(out).setUint32(4, data.length, Endian.little);
    out.setRange(8, 8 + data.length, data);
    return out;
  }

  if (chunk == 'VP8X') {
    final d = Uint8List(10)..[0] = vp8xFlags;
    chunks.add(makeChunk('VP8X', d));
    if (includeImageChunk) {
      final img = Uint8List(5)..[0] = 0x2f;
      chunks.add(makeChunk('VP8L', img));
    }
  } else if (chunk == 'VP8L') {
    final img = Uint8List(5)..[0] = 0x2f;
    chunks.add(makeChunk('VP8L', img));
  } else {
    final img = Uint8List(10);
    chunks.add(makeChunk(chunk, img));
  }
  if (appendAnim) {
    chunks.add(makeChunk('ANIM', Uint8List(6)));
  }

  final bodyLen = 4 + chunks.fold<int>(0, (s, c) => s + c.length);
  final bytes = Uint8List(8 + bodyLen);
  bytes.setRange(0, 4, 'RIFF'.codeUnits);
  ByteData.sublistView(bytes).setUint32(4, bodyLen, Endian.little);
  bytes.setRange(8, 12, 'WEBP'.codeUnits);
  var pos = 12;
  for (final c in chunks) {
    bytes.setRange(pos, pos + c.length, c);
    pos += c.length;
  }
  return bytes;
}

void main() {
  group('PublicProfile models & sanitization', () {
    test('sanitizeBannerRef allows valid presets and short HTTPS URLs only', () {
      expect(sanitizeBannerRef('preset:hero_main'), 'preset:hero_main');
      expect(sanitizeBannerRef('preset:unknown_key'), kDefaultBannerRef);
      expect(
        sanitizeBannerRef('https://media.omnifylabs.id/banners/u1.webp?v=123'),
        'https://media.omnifylabs.id/banners/u1.webp?v=123',
      );
      expect(sanitizeBannerRef('http://insecure.example/a.webp'), kDefaultBannerRef);
      expect(sanitizeBannerRef('data:image/png;base64,AAAA'), kDefaultBannerRef);
      expect(sanitizeBannerRef('https://a.com/has space.webp'), kDefaultBannerRef);
    });

    test('blocked custom banner falls back to default preset', () {
      const profile = PublicProfile(
        userId: 'uid_1',
        displayName: 'Test',
        bannerRef: 'https://media.omnifylabs.id/banners/uid_1.webp?v=1',
        bannerBlocked: true,
      );
      expect(profile.effectiveBannerRef, kDefaultBannerRef);
      expect(profile.networkBannerUrl, isNull);
      expect(profile.fallbackAssetBanner, kDefaultBannerAsset);
    });

    test('toUpsertPayload omits banner_blocked and clamps favorite_picks to 3', () {
      final profile = PublicProfile(
        userId: 'uid_1',
        displayName: 'A' * 60,
        bio: 'B' * 200,
        bannerBlocked: true,
        favoritePicks: [
          for (int i = 0; i < 5; i++)
            FavoriteAnimePick(
              animeId: 'a$i',
              title: 'Anime $i',
              posterUrl: i == 0 ? 'data:image/png;base64,xxx' : 'https://cdn.x/$i.jpg',
              note: 'N' * 150,
            ),
        ],
      );
      final payload = profile.toUpsertPayload();
      expect(payload.containsKey('banner_blocked'), isFalse);
      expect(payload.containsKey('email'), isFalse);
      expect((payload['display_name'] as String).length, 40);
      expect((payload['bio'] as String).length, 160);
      final picks = payload['favorite_picks'] as List;
      expect(picks.length, 3);
      expect((picks.first as Map).containsKey('poster_url'), isFalse);
      expect(((picks.first as Map)['note'] as String).length, 120);
    });
  });

  group('PublicProfileRepository WebP & config guards', () {
    test('accepts static WebP and rejects animated or non-WebP payloads', () {
      expect(PublicProfileRepository.isValidWebp(_fakeWebp(chunk: 'VP8 ')), isTrue);
      expect(PublicProfileRepository.isValidWebp(_fakeWebp(chunk: 'VP8L')), isTrue);
      expect(
        PublicProfileRepository.isValidWebp(_fakeWebp(chunk: 'VP8X', vp8xFlags: 0x00)),
        isTrue,
      );
      expect(
        PublicProfileRepository.isValidWebp(_fakeWebp(chunk: 'VP8X', vp8xFlags: 0x02)),
        isFalse,
      );
      expect(
        PublicProfileRepository.isValidWebp(
          _fakeWebp(chunk: 'VP8X', includeImageChunk: false),
        ),
        isFalse,
      );
      expect(
        PublicProfileRepository.isValidWebp(
          _fakeWebp(chunk: 'VP8X', appendAnim: true),
        ),
        isFalse,
      );
      expect(
        PublicProfileRepository.isValidWebp(Uint8List.fromList('<svg></svg>'.codeUnits)),
        isFalse,
      );
    });

    test('media upload stays optional when MEDIA_UPLOAD_URL is empty', () {
      final repo = PublicProfileRepository(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon',
        mediaUploadUrl: '',
        tokenProvider: ({forceRefresh = false}) async => 'tok',
      );
      expect(repo.isSupabaseConfigured, isTrue);
      expect(repo.isMediaUploadConfigured, isFalse);
      expect(PublicProfileRepository.maxAvatarBytes, 153600);
      expect(PublicProfileRepository.maxBannerBytes, 512000);
    });

    test('uploadAvatarWebp rejects payloads over 150 KB before network call', () async {
      final repo = PublicProfileRepository(
        supabaseUrl: 'https://example.supabase.co',
        supabaseAnonKey: 'anon',
        mediaUploadUrl: 'https://upload.example.com',
        tokenProvider: ({forceRefresh = false}) async => 'tok',
      );
      final oversized = Uint8List(PublicProfileRepository.maxAvatarBytes + 1);
      await expectLater(
        repo.uploadAvatarWebp(oversized),
        throwsA(isA<PublicProfileException>()),
      );
    });

    test('sanitizePublicHttpsUrl enforces allowedHosts when provided', () {
      const allowed = {'media.omnifylabs.id'};
      expect(
        sanitizePublicHttpsUrl(
          'https://media.omnifylabs.id/banners/u1.webp?v=1',
          allowedHosts: allowed,
        ),
        'https://media.omnifylabs.id/banners/u1.webp?v=1',
      );
      expect(
        sanitizePublicHttpsUrl(
          'https://attacker.example/banners/u1.webp',
          allowedHosts: allowed,
        ),
        isNull,
      );
      expect(
        sanitizePublicHttpsUrl(r'https://media.omnifylabs.id\evil.webp'),
        isNull,
      );
      expect(
        sanitizePublicHttpsUrl('https://user:pass@media.omnifylabs.id/a.webp'),
        isNull,
      );
      expect(
        sanitizePublicHttpsUrl('https://media.omnifylabs.id:8443/a.webp'),
        isNull,
      );
      expect(
        sanitizePublicHttpsUrl('https://media.omnifylabs.id/a\n.webp'),
        isNull,
      );
    });

    test('PublicProfile defaults to private opt-in', () {
      const profile = PublicProfile(userId: 'uid_1', displayName: 'Test');
      expect(profile.isPublic, isFalse);
      expect(profile.toUpsertPayload()['is_public'], isFalse);
    });

    test('isManagedAvatarUrl ignores Google photos and validates /media/avatars/ host', () {
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://media.omnifylabs.id/avatars/u1.webp?v=1',
        ),
        isTrue,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://media.omnifylabs.id/avatars/u1.webp?v=1',
          mediaUploadUrl: 'https://upload.omnifylabs.id',
        ),
        isTrue,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://attacker.example/avatars/u1.webp',
          mediaPublicBaseUrl: 'https://media.omnifylabs.id',
        ),
        isFalse,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://worker-a.dev.workers.dev/media/avatars/u1.webp?v=1',
          mediaUploadUrl: 'https://worker-a.dev.workers.dev',
        ),
        isTrue,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://attacker.example/media/avatars/u1.webp',
          mediaUploadUrl: 'https://worker-a.dev.workers.dev',
        ),
        isFalse,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://worker-a.dev.workers.dev/media/avatars/u1.webp',
          mediaUploadUrl: '',
        ),
        isFalse,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://lh3.googleusercontent.com/avatars/photo.jpg',
        ),
        isFalse,
      );
      expect(
        PublicProfileRepository.isManagedAvatarUrl(
          'https://example.com/other/avatars/x.webp',
        ),
        isFalse,
      );
    });
  });

  group('ProfileImageCropEditor math', () {
    test('clamps offset inside image bounds and computes exact crop rect', () {
      const src = Size(2000, 1000);
      const vp = Size(400, 400);

      // At 1x cover, image scales to 800x400 so horizontal overflow is 200px each side.
      expect(coverBaseScale(src, vp), closeTo(0.4, 0.0001));
      final clamped = clampCoverOffset(
        src: src,
        viewport: vp,
        scale: 1.0,
        offset: const Offset(999, -999),
      );
      expect(clamped.dx, closeTo(200, 0.001));
      expect(clamped.dy, closeTo(0, 0.001));

      final centerCrop = computeCoverCropRect(
        src: src,
        viewport: vp,
        scale: 1.0,
        offset: Offset.zero,
      );
      expect(centerCrop, const Rect.fromLTWH(500, 0, 1000, 1000));

      final rightEdgeCrop = computeCoverCropRect(
        src: src,
        viewport: vp,
        scale: 1.0,
        offset: const Offset(-999, 0),
      );
      expect(rightEdgeCrop, const Rect.fromLTWH(1000, 0, 1000, 1000));

      final zoomedCrop = computeCoverCropRect(
        src: src,
        viewport: vp,
        scale: 2.0,
        offset: Offset.zero,
      );
      expect(zoomedCrop, const Rect.fromLTWH(750, 250, 500, 500));
    });
  });
}
