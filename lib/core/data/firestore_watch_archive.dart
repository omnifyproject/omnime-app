import 'package:dio/dio.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_auth/firebase_auth.dart';

class FirestoreWatchArchive {
  FirestoreWatchArchive({
    required this.projectId,
    required this.databaseId,
    required this.tokenFor,
    Dio? dio,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 15),
             ),
           );

  factory FirestoreWatchArchive.forDatabase(FirebaseFirestore db) {
    return FirestoreWatchArchive(
      projectId: db.app.options.projectId,
      databaseId: db.databaseId,
      tokenFor: (uid) async {
        final user = FirebaseAuth.instanceFor(app: db.app).currentUser;
        return user?.uid == uid ? user!.getIdToken() : null;
      },
    );
  }

  final String projectId;
  final String databaseId;
  final Future<String?> Function(String uid) tokenFor;
  final Dio _dio;

  Future<List<({String id, Map<String, dynamic> data})>> page(
    String uid,
    String collection, {
    required String? after,
    required int limit,
  }) async {
    final token = await tokenFor(uid);
    if (token == null || token.isEmpty) {
      throw StateError('Watch migration requires the signed-in account');
    }
    final parent =
        'projects/$projectId/databases/$databaseId/documents/users/$uid';
    final uri = Uri.https('firestore.googleapis.com', '/v1/$parent:runQuery');
    final response = await _dio.postUri<List<dynamic>>(
      uri,
      options: Options(
        followRedirects: false,
        headers: {'Authorization': 'Bearer $token'},
      ),
      data: {
        'structuredQuery': {
          'from': [
            {'collectionId': collection},
          ],
          'orderBy': [
            {
              'field': {'fieldPath': '__name__'},
              'direction': 'ASCENDING',
            },
          ],
          if (after != null)
            'startAt': {
              'before': false,
              'values': [
                {'referenceValue': '$parent/$collection/$after'},
              ],
            },
          'limit': limit,
        },
      },
    );
    final results = response.data;
    if (response.statusCode != 200 || results == null || results.isEmpty) {
      throw StateError('Firestore did not return a migration page');
    }
    final rows = <({String id, Map<String, dynamic> data})>[];
    final prefix = '$parent/$collection/';
    for (final result in results.cast<Map<String, dynamic>>()) {
      final document = result['document'] as Map<String, dynamic>?;
      if (document == null) {
        if (result['readTime'] is! String || result.containsKey('error')) {
          throw const FormatException('Invalid Firestore migration response');
        }
        continue;
      }
      final name = document['name'] as String;
      if (!name.startsWith(prefix)) {
        throw const FormatException(
          'Unexpected Firestore migration collection',
        );
      }
      final id = name.substring(prefix.length);
      if (id.isEmpty || id.contains('/')) {
        throw const FormatException('Invalid Firestore migration document ID');
      }
      final fields = document['fields'] as Map<String, dynamic>? ?? {};
      rows.add((
        id: id,
        data: fields.map((key, value) => MapEntry(key, _value(value))),
      ));
    }
    return rows;
  }

  static dynamic _value(dynamic encoded) {
    return switch (encoded) {
      {'nullValue': _} => null,
      {'stringValue': final String value} => value,
      {'integerValue': final String value} => int.parse(value),
      {'doubleValue': final num value} => value,
      {'booleanValue': final bool value} => value,
      {'timestampValue': final String value} => Timestamp.fromDate(
        DateTime.parse(value),
      ),
      {'arrayValue': final Map value} =>
        (value['values'] as List? ?? []).map(_value).toList(),
      _ => throw const FormatException('Unsupported Firestore migration field'),
    };
  }
}
