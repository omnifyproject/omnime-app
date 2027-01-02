import 'package:dio/dio.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:firebase_core/firebase_core.dart';

import '../security/network_security_guard.dart';
import 'supabase_client_helper.dart';

/// Pure HTTPS REST reader used solely for one-time legacy Firestore migration
/// when `ENABLE_LEGACY_FIRESTORE_MIGRATION=true` (zero `cloud_firestore` SDK).
class FirestoreWatchArchive {
  FirestoreWatchArchive({
    required this.projectId,
    this.databaseId = '(default)',
    required this.tokenFor,
    Dio? dio,
  }) : _dio =
           dio ??
           Dio(
             BaseOptions(
               connectTimeout: const Duration(seconds: 10),
               receiveTimeout: const Duration(seconds: 15),
               validateStatus: (status) => status != null && status < 600,
             ),
           );

  static FirestoreWatchArchive? forDefaultApp() {
    if (Firebase.apps.isEmpty) return null;
    final app = Firebase.app();
    final projectId = app.options.projectId.trim();
    if (projectId.isEmpty) return null;
    return FirestoreWatchArchive(
      projectId: projectId,
      tokenFor: (uid) async {
        final user = FirebaseAuth.instanceFor(app: app).currentUser;
        return user?.uid == uid ? user!.getIdToken() : null;
      },
    );
  }

  final String projectId;
  final String databaseId;
  final Future<String?> Function(String uid) tokenFor;
  final Dio _dio;

  String _userDocPath(String uid) =>
      'projects/$projectId/databases/$databaseId/documents/users/$uid';

  Future<Map<String, dynamic>?> readUserDoc(String uid) async {
    final sec = await NetworkSecurityService.ensureSafe();
    if (sec.isBlocked) {
      throw StateError('Koneksi diblokir saat VPN atau proxy aktif.');
    }
    final token = await tokenFor(uid);
    if (token == null || token.isEmpty) {
      throw StateError('Watch migration requires the signed-in account');
    }
    final uri = Uri.https(
      'firestore.googleapis.com',
      '/v1/${_userDocPath(uid)}',
    );
    final response = await _dio.getUri<dynamic>(
      uri,
      options: Options(
        followRedirects: false,
        headers: {'Authorization': 'Bearer $token'},
      ),
    );
    if (response.statusCode == 404) return null;
    if (response.statusCode != 200 || response.data is! Map) {
      throw StateError(
        'Firestore legacy profile read failed (${response.statusCode})',
      );
    }
    final fields = (response.data as Map)['fields'];
    if (fields is! Map) return const <String, dynamic>{};
    return fields.map((k, v) => MapEntry(k.toString(), _value(v)));
  }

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
    final parent = _userDocPath(uid);
    final uri = Uri.https('firestore.googleapis.com', '/v1/$parent:runQuery');
    final response = await _dio.postUri<dynamic>(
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
    if (response.statusCode != 200 || results is! List || results.isEmpty) {
      throw StateError(
        'Firestore did not return a migration page (${response.statusCode})',
      );
    }
    final rows = <({String id, Map<String, dynamic> data})>[];
    final prefix = '$parent/$collection/';
    for (final raw in results) {
      if (raw is! Map) {
        throw const FormatException('Invalid Firestore migration response');
      }
      final result = asStringMap(raw);
      final document = result['document'];
      if (document == null) {
        if (result['readTime'] is! String || result.containsKey('error')) {
          throw const FormatException('Invalid Firestore migration response');
        }
        continue;
      }
      if (document is! Map) {
        throw const FormatException('Invalid Firestore migration document');
      }
      final name = document['name'];
      if (name is! String || !name.startsWith(prefix)) {
        throw const FormatException(
          'Unexpected Firestore migration collection',
        );
      }
      final id = name.substring(prefix.length);
      if (id.isEmpty || id.contains('/')) {
        throw const FormatException('Invalid Firestore migration document ID');
      }
      final rawFields = document['fields'] as Map? ?? const {};
      rows.add((
        id: id,
        data: rawFields.map((k, v) => MapEntry(k.toString(), _value(v))),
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
      {'doubleValue': final String value} => double.tryParse(value),
      {'booleanValue': final bool value} => value,
      {'timestampValue': final String value} => DateTime.parse(value).toUtc(),
      {'arrayValue': final Map value} =>
        (value['values'] as List? ?? []).map(_value).toList(),
      {'mapValue': final Map value} => (value['fields'] as Map? ?? const {})
          .map((k, v) => MapEntry(k.toString(), _value(v))),
      {'referenceValue': _} ||
      {'bytesValue': _} ||
      {'geoPointValue': _} => null,
      _ => throw const FormatException('Unsupported Firestore migration field'),
    };
  }
}
