import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:saber/data/workers_sync/workers_sync_models.dart';

/// HTTP client for `sync_server` (Cloudflare Workers + D1 + R2).
///
/// Kept isolated under `lib/data/workers_sync/` to minimize merge conflicts
/// with upstream Saber.
class WorkersSyncClient {
  WorkersSyncClient({
    required Uri baseUrl,
    required String deviceToken,
    http.Client? httpClient,
    Duration requestTimeout = const Duration(seconds: 15),
    Duration assetTimeout = const Duration(seconds: 60),
  }) : _baseUrl = _normalizeBaseUrl(baseUrl),
       _deviceToken = deviceToken,
       _http = httpClient ?? http.Client(),
       _requestTimeout = requestTimeout,
       _assetTimeout = assetTimeout;

  final Uri _baseUrl;
  final String _deviceToken;
  final http.Client _http;
  final Duration _requestTimeout;
  final Duration _assetTimeout;

  static Uri _normalizeBaseUrl(Uri uri) {
    final s = uri.toString();
    return Uri.parse(s.endsWith('/') ? s.substring(0, s.length - 1) : s);
  }

  Uri _uri(String path, [Map<String, String>? queryParameters]) {
    final base = '$_baseUrl$path';
    return queryParameters == null
        ? Uri.parse(base)
        : Uri.parse(base).replace(queryParameters: queryParameters);
  }

  Map<String, String> _authHeaders({Map<String, String>? extra}) => {
    'Authorization': 'Bearer $_deviceToken',
    ...?extra,
  };

  Never _throwForStatus(http.Response res) {
    String message = res.body;
    Map<String, dynamic>? jsonBody;
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        jsonBody = decoded;
        if (decoded['error'] is String) message = decoded['error'] as String;
      }
    } catch (_) {
      // Keep raw body text
    }

    if (res.statusCode == 409) {
      final currentJson = jsonBody?['current'];
      throw WorkersSyncConflictException(
        message: message,
        current: currentJson is Map<String, dynamic>
            ? SyncNoteMeta.fromJson(currentJson)
            : null,
        conflictNoteId: jsonBody?['conflictNoteId'] as String?,
      );
    }

    throw WorkersSyncException(res.statusCode, message);
  }

  /// GET /health (unauthenticated)
  Future<bool> checkHealth() async {
    final res = await _http.get(_uri('/health')).timeout(_requestTimeout);
    if (res.statusCode != 200) return false;
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return json['ok'] == true;
  }

  /// GET /me (verifies token and returns device identity)
  Future<({String deviceId, String name})> getMe() async {
    final res = await _http
        .get(_uri('/me'), headers: _authHeaders())
        .timeout(_requestTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return (
      deviceId: json['deviceId'] as String,
      name: json['name'] as String,
    );
  }

  /// GET /changes?since=<cursor>&limit=<1..500>
  Future<SyncChangesPage> getChanges({int since = 0, int limit = 100}) async {
    final res = await _http
        .get(
          _uri('/changes', {
            'since': '$since',
            'limit': '$limit',
          }),
          headers: _authHeaders(),
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    return SyncChangesPage.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  /// GET /notes
  Future<List<SyncNoteMeta>> listNotes({bool includeDeleted = false}) async {
    final res = await _http
        .get(
          _uri('/notes', includeDeleted ? {'includeDeleted': 'true'} : null),
          headers: _authHeaders(),
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return (json['notes'] as List<dynamic>)
        .map((e) => SyncNoteMeta.fromJson(e as Map<String, dynamic>))
        .toList(growable: false);
  }

  /// GET /notes/:noteId
  Future<SyncNoteDetail> getNote(String noteId) async {
    final res = await _http
        .get(
          _uri('/notes/${Uri.encodeComponent(noteId)}'),
          headers: _authHeaders(),
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    return SyncNoteDetail.fromJson(
      jsonDecode(res.body) as Map<String, dynamic>,
    );
  }

  /// PUT /notes/:noteId
  Future<SyncNoteMeta> putNote({
    required String noteId,
    required String path,
    int? expectedVersion,
    List<String>? deletedStrokeIds,
  }) async {
    final res = await _http
        .put(
          _uri('/notes/${Uri.encodeComponent(noteId)}'),
          headers: _authHeaders(extra: {'Content-Type': 'application/json'}),
          body: jsonEncode({
            'path': path,
            if (expectedVersion != null) 'expectedVersion': expectedVersion,
            if (deletedStrokeIds != null && deletedStrokeIds.isNotEmpty)
              'deletedStrokeIds': deletedStrokeIds,
          }),
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200 && res.statusCode != 201) _throwForStatus(res);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return SyncNoteMeta.fromJson(json['note'] as Map<String, dynamic>);
  }

  /// DELETE /notes/:noteId (soft delete)
  Future<SyncNoteMeta> deleteNote(String noteId) async {
    final res = await _http
        .delete(
          _uri('/notes/${Uri.encodeComponent(noteId)}'),
          headers: _authHeaders(),
        )
        .timeout(_requestTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return SyncNoteMeta.fromJson(json['note'] as Map<String, dynamic>);
  }

  /// PUT /notes/:noteId/assets/:assetKey
  /// Automatically computes and sends `X-Content-SHA256` for server-side verification.
  Future<SyncAssetMeta> putAsset({
    required String noteId,
    required String assetKey,
    required Uint8List bytes,
    String contentType = 'application/octet-stream',
  }) async {
    final digestHex = sha256.convert(bytes).toString();
    final res = await _http
        .put(
          _uri(
            '/notes/${Uri.encodeComponent(noteId)}/assets/${Uri.encodeComponent(assetKey)}',
          ),
          headers: _authHeaders(
            extra: {
              'Content-Type': contentType,
              'X-Content-SHA256': digestHex,
            },
          ),
          body: bytes,
        )
        .timeout(_assetTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    final json = jsonDecode(res.body) as Map<String, dynamic>;
    return SyncAssetMeta.fromJson(json);
  }

  /// GET /notes/:noteId/assets/:assetKey
  Future<DownloadedAsset> getAsset({
    required String noteId,
    required String assetKey,
  }) async {
    final res = await _http
        .get(
          _uri(
            '/notes/${Uri.encodeComponent(noteId)}/assets/${Uri.encodeComponent(assetKey)}',
          ),
          headers: _authHeaders(),
        )
        .timeout(_assetTimeout);
    if (res.statusCode != 200) _throwForStatus(res);
    return DownloadedAsset(
      bytes: res.bodyBytes,
      sha256: res.headers['x-content-sha256'],
    );
  }

  void close() => _http.close();
}
