import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:omnime/core/data/supabase_watch_store.dart';
import 'package:omnime/core/data/user_profile_repository.dart';
import 'package:omnime/core/data/watch_completion_outbox.dart';
import 'package:omnime/core/models/user_profile_models.dart';

void main() {
  test(
    'failed completion survives a restart and retries the same operation',
    () async {
      final root = await Directory.systemTemp.createTemp('watch-outbox-test');
      addTearDown(() => root.delete(recursive: true));
      final calls = <String>[];
      var online = false;
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (req, handler) {
              if (req.uri.path.endsWith('/rpc/watch_migration_state')) {
                handler.resolve(
                  Response<dynamic>(
                    requestOptions: req,
                    statusCode: 200,
                    data: {'status': 'ready', 'cursors': {}, 'finished': []},
                  ),
                );
                return;
              }
              expect(req.uri.path, '/rest/v1/rpc/complete_watch_episode');
              final payload = req.data as Map;
              expect(payload['p_uid'], 'viewer');
              calls.add(payload['p_operation_id'] as String);
              handler.resolve(
                Response(
                  requestOptions: req,
                  statusCode: online ? 200 : 503,
                  data: online
                      ? {'applied': true, 'retired_revision': null}
                      : null,
                ),
              );
            },
          ),
        );
      UserProfileRepository repository() => UserProfileRepository(
        completionOutbox: WatchCompletionOutbox(
          rootDirectory: () async => root,
        ),
        supabaseStore: SupabaseWatchStore(
          baseUrl: 'https://fixture.example.org',
          anonKey: 'public-fixture',
          dio: dio,
          tokenProvider: ({forceRefresh = false}) async => 'fixture-id-token',
        ),
      );

      final first = repository();
      await first.recordCompletedEpisode(
        uid: 'viewer',
        animeId: 'title',
        title: 'Title',
        episodeNumber: 1,
        episodeLabel: 'EP 1',
        watchedMinutes: 2,
        deferSync: true,
      );
      await first.flushPendingCompletions('viewer');
      expect(calls, hasLength(1));
      final restored = repository();
      await restored.flushPendingCompletions('someone-else');
      expect(calls, hasLength(1));
      online = true;
      await restored.flushPendingCompletions('viewer');
      await repository().flushPendingCompletions('viewer');
      expect(calls, [calls.first, calls.first]);
    },
  );

  test(
    'completion is durable before an in-flight checkpoint acknowledges',
    () async {
      final root = await Directory.systemTemp.createTemp('watch-playback-test');
      addTearDown(() => root.delete(recursive: true));
      final outbox = WatchCompletionOutbox(rootDirectory: () async => root);
      final checkpoint = Completer<Map>();
      final allowAck = Completer<void>();
      final completion = Completer<Map>();
      final dio = Dio()
        ..interceptors.add(
          InterceptorsWrapper(
            onRequest: (request, result) async {
              final Map data;
              switch (request.uri.path.split('/').last) {
                case 'watch_migration_state':
                  data = {'status': 'ready', 'cursors': {}, 'finished': []};
                case 'watch_playback_state':
                  data = {'revision': 4, 'history_generation': 3};
                case 'save_watch_checkpoint':
                  final args = request.data as Map;
                  checkpoint.complete(args);
                  await allowAck.future;
                  data = {...(args['p_entry'] as Map), 'revision': 5};
                case 'complete_watch_episode':
                  completion.complete(request.data as Map);
                  data = {'applied': true, 'retired_revision': 5};
                default:
                  result.resolve(
                    Response<dynamic>(
                      requestOptions: request,
                      statusCode: 200,
                      data: [],
                    ),
                  );
                  return;
              }
              result.resolve(
                Response<dynamic>(
                  requestOptions: request,
                  statusCode: 200,
                  data: data,
                ),
              );
            },
          ),
        );
      final store = SupabaseWatchStore(
        baseUrl: 'https://fixture.example.org',
        anonKey: 'fixture-key',
        dio: dio,
        tokenProvider: ({bool forceRefresh = false}) async => 'fixture-token',
      );
      final repo = UserProfileRepository(
        supabaseStore: store,
        completionOutbox: outbox,
      );
      final playback = repo.startWatchPlayback(
        uid: 'viewer',
        animeId: 'show',
        episode: 1,
      );
      final saving = repo.saveWatchProgress(
        uid: 'viewer',
        playback: playback,
        entry: WatchProgressEntry(
          animeId: 'show',
          title: 'Show',
          episodeNumber: 1,
          episodeLabel: 'EP 1',
          positionSeconds: 80,
          durationSeconds: 100,
          updatedAt: DateTime.utc(2026),
        ),
      );
      final sentCheckpoint = await checkpoint.future;
      expect(sentCheckpoint['p_expected_revision'], 4);
      await repo.recordCompletedEpisode(
        uid: 'viewer',
        animeId: 'show',
        title: 'Show',
        episodeNumber: 1,
        episodeLabel: 'EP 1',
        playback: playback,
        deferSync: true,
      );
      final sentCompletion = await completion.future.timeout(
        const Duration(seconds: 2),
      );
      expect(allowAck.isCompleted, isFalse);
      expect(
        sentCompletion['p_operation_id'],
        (sentCheckpoint['p_entry'] as Map)['playback_id'],
      );
      expect((sentCompletion['p_entry'] as Map)['history_generation'], 3);
      allowAck.complete();
      await saving;
      await repo.flushPendingCompletions('viewer');
      expect(await outbox.pending('viewer'), isEmpty);
      expect(await store.watchContinueWatching('viewer').first, isEmpty);
    },
  );
}
