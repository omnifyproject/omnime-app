import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/models/anime_models.dart';
import 'package:omnime/core/services/fcm_notification_service.dart';
import 'package:omnime/features/home/providers/home_providers.dart';
import 'package:omnime/features/notifications/providers/notifications_providers.dart';
import 'package:omnime/features/profile/providers/profile_providers.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeHomeFeedNotifier extends HomeFeedNotifier {
  _FakeHomeFeedNotifier(this._feed);
  final HomeFeedData _feed;

  @override
  Future<HomeFeedData> build() async => _feed;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues(<String, Object>{});
  });

  test('isWithinQuietHours handles overnight, daytime, disabled, and equal bounds', () {
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 23, 30), enabled: true, startHour: 23, endHour: 7),
      isTrue,
    );
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 3, 0), enabled: true, startHour: 23, endHour: 7),
      isTrue,
    );
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 7, 0), enabled: true, startHour: 23, endHour: 7),
      isFalse,
    );
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 14, 0), enabled: true, startHour: 13, endHour: 15),
      isTrue,
    );
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 15, 0), enabled: true, startHour: 13, endHour: 15),
      isFalse,
    );
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 23, 30), enabled: false, startHour: 23, endHour: 7),
      isFalse,
    );
    expect(
      isWithinQuietHours(DateTime(2026, 12, 28, 10, 0), enabled: true, startHour: 9, endHour: 9),
      isFalse,
    );
  });

  test('mutedAnimeIdsProvider filters out muted titles from notification feed', () async {
    final feed = HomeFeedData(
      heroItems: const <AnimeItem>[],
      trendingWeekly: const <AnimeItem>[],
      latestEpisodes: const <AnimeItem>[
        AnimeItem(
          id: 'muted-id',
          title: 'Muted Title',
          type: 'TV',
          currentEpisode: 5,
          uploadedAgo: 'Baru saja',
        ),
        AnimeItem(
          id: 'visible-id',
          title: 'Visible Title',
          type: 'TV',
          currentEpisode: 8,
          uploadedAgo: 'Baru saja',
        ),
      ],
      donghua: const <AnimeItem>[],
      movies: const <AnimeItem>[],
      upcoming: const <AnimeItem>[],
      todaySchedule: const ScheduleDayGroup(
        daySlug: 'monday',
        dayLabel: 'Senin',
        items: <ScheduleItem>[],
      ),
      isLiveData: true,
    );

    final container = ProviderContainer(
      overrides: [
        homeFeedProvider.overrideWith(() => _FakeHomeFeedNotifier(feed)),
        savedAnimeProvider.overrideWith((ref) => Stream.value(const [])),
      ],
    );
    addTearDown(container.dispose);

    await container.read(homeFeedProvider.future);
    final before = container.read(notificationItemsProvider);
    expect(before.any((e) => e.animeItem?.id == 'muted-id'), isTrue);
    expect(before.any((e) => e.animeItem?.id == 'visible-id'), isTrue);

    final nowMuted = await container.read(mutedAnimeIdsProvider.notifier).toggle('muted-id');
    expect(nowMuted, isTrue);
    expect(container.read(isAnimeMutedProvider('muted-id')), isTrue);

    final after = container.read(notificationItemsProvider);
    expect(after.any((e) => e.animeItem?.id == 'muted-id'), isFalse);
    expect(after.any((e) => e.animeItem?.id == 'visible-id'), isTrue);
  });
}
