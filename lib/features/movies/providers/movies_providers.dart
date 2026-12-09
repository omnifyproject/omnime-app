import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../core/auth/auth_service.dart';
import '../../../core/data/home_cache_store.dart';
import '../../../core/models/anime_models.dart';
import '../../home/providers/home_providers.dart';

/// Selected genre filter on `06 / Movies - Omnime` (`Semua`, `Action`, `Drama`, `Thriller`, `Sci-Fi`).
final selectedMovieGenreProvider = StateProvider<String>((ref) => 'Semua');

/// Selected content-type filter on Movies: `Semua` (anime + live-action film),
/// `Anime` (exclude live-action), or `Film` (only live-action). Filtered client-side
/// from the `category` field on each catalog item.
final selectedMovieCategoryProvider = StateProvider<String>((ref) => 'Semua');

/// Indicates whether the Movies catalog is currently fetching the next page.
final moviesLoadingMoreProvider = StateProvider<bool>((ref) => false);

final _moviesAuthUidProvider = Provider<String?>((ref) {
  final streamUid = ref.watch(authStateProvider.select((s) => s.value?.uid));
  return streamUid ?? ref.read(authServiceProvider).currentUser?.uid;
});

/// Stale-While-Revalidate (SWR) Anime Movies catalog controller:
/// - Instant 0ms render from RAM/disk cache on reopen or tab switch.
/// - Silent background revalidation when cached data is older than 10 minutes.
/// - Deduplicated infinite-scroll pagination (`loadMore()`) and Pull-to-Refresh (`forceRefresh()`).
class MoviesCatalogNotifier extends AsyncNotifier<MoviesCatalogData> {
  static const Duration _freshTtl = Duration(minutes: 10);
  static const int _perPage = 24;

  bool _revalidating = false;
  bool _loadingMore = false;

  /// Maps the UI category chip to the API `?category=` value (`null` = all/mixed).
  String? get _categoryParam {
    final selection = ref.read(selectedMovieCategoryProvider);
    if (selection == 'Anime') return 'anime';
    if (selection == 'Film') return 'film';
    return null;
  }

  @override
  FutureOr<MoviesCatalogData> build() {
    final uid = ref.watch(_moviesAuthUidProvider);
    // Rebuild (showing the loading skeleton) whenever the category filter changes.
    final selection = ref.watch(selectedMovieCategoryProvider);
    final category = selection == 'Anime'
        ? 'anime'
        : selection == 'Film'
            ? 'film'
            : null;
    if (uid == null) {
      return MoviesCatalogData.seedFallback();
    }

    // Non-default categories are filtered server-side; the shared single-slot cache
    // only holds the default ('Semua') mixed catalog.
    if (category != null) {
      return _loadFromDiskOrNetwork(category);
    }

    final memCached = HomeCacheStore.memoryMovies;
    if (memCached != null && memCached.data.items.isNotEmpty) {
      if (!memCached.isFresh(_freshTtl)) {
        unawaited(_revalidateInBackground());
      }
      return memCached.data;
    }

    return _loadFromDiskOrNetwork();
  }

  Future<MoviesCatalogData> _loadFromDiskOrNetwork([String? category]) async {
    if (category == null) {
      final diskCached = await HomeCacheStore.readMovies();
      if (diskCached != null && diskCached.data.items.isNotEmpty) {
        if (!diskCached.isFresh(_freshTtl)) {
          unawaited(_revalidateInBackground());
        }
        return diskCached.data;
      }
    }

    final repo = ref.read(omnifyRepositoryProvider);
    final fresh = await repo.fetchMoviesCatalogPage(
      page: 1,
      perPage: _perPage,
      category: category,
    );
    if (category == null && fresh.items.isNotEmpty) {
      unawaited(HomeCacheStore.writeMovies(fresh));
    }
    return fresh;
  }

  Future<void> _revalidateInBackground() async {
    if (_revalidating) return;
    _revalidating = true;
    try {
      final repo = ref.read(omnifyRepositoryProvider);
      final fresh = await repo.fetchMoviesCatalogPage(
        page: 1,
        perPage: _perPage,
      );
      if (fresh.items.isEmpty) return;

      final current = state.valueOrNull;
      if (current != null && current.currentPage > 1) {
        final merged = _mergeUnique(fresh.items, current.items);
        final updated = current.copyWith(
          items: merged,
          totalItems: fresh.totalItems > merged.length
              ? fresh.totalItems
              : merged.length,
          isLiveData: true,
        );
        await HomeCacheStore.writeMovies(fresh);
        state = AsyncData<MoviesCatalogData>(updated);
      } else {
        await HomeCacheStore.writeMovies(fresh);
        state = AsyncData<MoviesCatalogData>(fresh);
      }
    } catch (_) {
      // Keep stale cached catalog visible smoothly if background refresh fails.
    } finally {
      _revalidating = false;
    }
  }

  /// Pull-to-refresh live reload from page 1.
  Future<void> forceRefresh() async {
    final uid = ref.read(_moviesAuthUidProvider);
    if (uid == null) {
      state = AsyncData<MoviesCatalogData>(MoviesCatalogData.seedFallback());
      return;
    }

    final repo = ref.read(omnifyRepositoryProvider);
    try {
      final category = _categoryParam;
      final fresh = await repo.fetchMoviesCatalogPage(
        page: 1,
        perPage: _perPage,
        category: category,
      );
      if (fresh.items.isNotEmpty) {
        if (category == null) await HomeCacheStore.writeMovies(fresh);
        state = AsyncData<MoviesCatalogData>(fresh);
      }
    } catch (error, stackTrace) {
      if (!state.hasValue) {
        state = AsyncError<MoviesCatalogData>(error, stackTrace);
      }
    }
  }

  /// Appends the next page of movies for infinite scrolling / genre discovery.
  Future<void> loadMore() async {
    final uid = ref.read(_moviesAuthUidProvider);
    final current = state.valueOrNull;
    if (uid == null ||
        current == null ||
        !current.hasNextPage ||
        _loadingMore) {
      return;
    }

    _loadingMore = true;
    ref.read(moviesLoadingMoreProvider.notifier).state = true;
    try {
      final nextPage = current.currentPage + 1;
      final repo = ref.read(omnifyRepositoryProvider);
      final pageData = await repo.fetchMoviesCatalogPage(
        page: nextPage,
        perPage: _perPage,
        category: _categoryParam,
      );
      final merged = _mergeUnique(current.items, pageData.items);
      final addedAny = merged.length > current.items.length;
      final updated = MoviesCatalogData(
        items: merged,
        currentPage: nextPage,
        totalItems: pageData.totalItems > merged.length
            ? pageData.totalItems
            : merged.length,
        hasNextPage: addedAny && pageData.hasNextPage,
        isLiveData: true,
      );
      state = AsyncData<MoviesCatalogData>(updated);
    } catch (_) {
      // Fail silently on pagination; user can scroll again to retry.
    } finally {
      _loadingMore = false;
      ref.read(moviesLoadingMoreProvider.notifier).state = false;
    }
  }

  static List<AnimeItem> _mergeUnique(
    List<AnimeItem> primary,
    List<AnimeItem> secondary,
  ) {
    final seen = <String>{};
    final out = <AnimeItem>[];
    for (final item in [...primary, ...secondary]) {
      final key = item.id.isNotEmpty ? item.id : item.title.toLowerCase();
      if (seen.add(key)) {
        out.add(item);
      }
    }
    return out;
  }
}

final moviesCatalogProvider =
    AsyncNotifierProvider<MoviesCatalogNotifier, MoviesCatalogData>(
  MoviesCatalogNotifier.new,
);
