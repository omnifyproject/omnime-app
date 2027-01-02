import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:path_provider/path_provider.dart';

import 'supabase_client_helper.dart';

class WatchCompletion {
  WatchCompletion({
    required this.uid,
    required this.animeId,
    required this.title,
    required this.posterUrl,
    required this.episode,
    required this.label,
    required this.minutes,
    required this.completedAt,
    required this.progressRevision,
    this.historyGeneration = 0,
    this.fromSupabase = false,
    String? id,
  }) : id = id ?? newOperationId();

  final String uid;
  final String id;
  final String animeId;
  final String title;
  final String? posterUrl;
  final int episode;
  final String label;
  final int minutes;
  final DateTime completedAt;
  final int? progressRevision;
  final int historyGeneration;
  final bool fromSupabase;

  static String newOperationId() {
    final random = Random.secure();
    return List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ).join();
  }

  factory WatchCompletion.fromJson(Map<String, dynamic> data) =>
      WatchCompletion(
        uid: data['uid'] as String,
        id: data['id'] as String,
        animeId: data['animeId'] as String,
        title: data['title'] as String,
        posterUrl: data['posterUrl'] as String?,
        episode: data['episode'] as int,
        label: data['label'] as String,
        minutes: data['minutes'] as int,
        completedAt: DateTime.parse(data['completedAt'] as String),
        progressRevision: data['progressRevision'] as int?,
        historyGeneration: data['historyGeneration'] as int? ?? 0,
        fromSupabase: data['fromSupabase'] as bool? ?? false,
      );

  Map<String, Object?> toJson() => {
    'uid': uid,
    'id': id,
    'animeId': animeId,
    'title': title,
    'posterUrl': posterUrl,
    'episode': episode,
    'label': label,
    'minutes': minutes,
    'completedAt': completedAt.toUtc().toIso8601String(),
    'progressRevision': progressRevision,
    'historyGeneration': historyGeneration,
    'fromSupabase': fromSupabase,
  };
}

class WatchCompletionOutbox {
  WatchCompletionOutbox({Future<Directory> Function()? rootDirectory})
    : _rootDirectory = rootDirectory ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _rootDirectory;
  static final _operationId = RegExp(r'^[a-f0-9]{32}$');

  Future<Directory> _accountDir(String uid) async {
    final root = await _rootDirectory();
    return Directory('${root.path}/watch-completions/${encodeAccountKey(uid)}');
  }

  Future<void> enqueue(WatchCompletion completion) async {
    if (!_operationId.hasMatch(completion.id)) {
      throw ArgumentError('Invalid completion ID');
    }
    final folder = await (await _accountDir(
      completion.uid,
    )).create(recursive: true);
    final temporary = File('${folder.path}/${completion.id}.tmp');
    await temporary.writeAsString(jsonEncode(completion.toJson()), flush: true);
    await temporary.rename('${folder.path}/${completion.id}.json');
  }

  Future<List<WatchCompletion>> pending(String uid) async {
    final folder = await _accountDir(uid);
    if (!await folder.exists()) return [];
    final queue = <WatchCompletion>[];
    await for (final entry in folder.list(followLinks: false)) {
      if (entry is! File || !entry.path.endsWith('.json')) continue;
      try {
        final completion = WatchCompletion.fromJson(
          jsonDecode(await entry.readAsString()) as Map<String, dynamic>,
        );
        if (completion.uid == uid && _operationId.hasMatch(completion.id)) {
          queue.add(completion);
        }
      } on FormatException {
        // Leave damaged entries on disk for recovery.
      } on TypeError {
        continue;
      }
    }
    return queue..sort((a, b) => a.completedAt.compareTo(b.completedAt));
  }

  Future<void> acknowledge(WatchCompletion completion) async {
    if (!_operationId.hasMatch(completion.id)) return;
    final folder = await _accountDir(completion.uid);
    await File('${folder.path}/${completion.id}.json').delete();
  }
}
