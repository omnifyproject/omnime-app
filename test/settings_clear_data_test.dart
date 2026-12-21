import 'package:firebase_auth/firebase_auth.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:omnime/core/auth/auth_service.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:omnime/features/settings/app_settings_screen.dart';

class _User extends Fake implements User {
  @override
  String get uid => 'fixture-owner';
}

class _WatchedCloud extends UserProfileRepository {
  int erases = 0;

  @override
  Future<void> clearWatchHistory(String uid) async => erases++;

  @override
  Future<void> clearSavedAnime(String uid) async => erases++;
}

void main() {
  testWidgets(
    'local reset leaves cloud collections intact for signed-in accounts',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final account = _User();
      final cloud = _WatchedCloud();
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            authStateProvider.overrideWith((ref) => Stream.value(account)),
            userProfileRepositoryProvider.overrideWithValue(cloud),
          ],
          child: Consumer(
            builder: (context, ref, child) {
              ref.watch(authStateProvider);
              return const MaterialApp(home: AppSettingsScreen());
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final reset = find.text('Hapus Semua Data Lokal');
      await tester.scrollUntilVisible(reset, 240);
      await tester.ensureVisible(reset);
      await tester.pumpAndSettle();
      await tester.tap(reset);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ya, Hapus Data'));
      await tester.pumpAndSettle();
      expect(cloud.erases, 0);
    },
  );
}
