import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:logging/logging.dart';

/// Parsed real-time event received from the SyncHub Durable Object.
class WorkersSyncEvent {
  const WorkersSyncEvent({
    required this.type,
    required this.noteId,
    required this.payload,
    this.senderDeviceId,
    this.serverTs,
  });

  final String type;
  final String noteId;
  final Map<String, dynamic> payload;
  final String? senderDeviceId;
  final int? serverTs;

  factory WorkersSyncEvent.fromJson(Map<String, dynamic> json) =>
      WorkersSyncEvent(
        type: json['type'] as String,
        noteId: json['noteId'] as String,
        payload: json,
        senderDeviceId: json['senderDeviceId'] as String?,
        serverTs: (json['serverTs'] as num?)?.toInt(),
      );
}

/// WebSocket client for Phase 2 real-time sync using `dart:io` (no extra deps).
///
/// Features:
/// - Sends `Authorization: Bearer <token>` in headers (token never appears in URL)
/// - Exponential backoff auto-reconnect (1s -> 30s)
/// - Fires [onReconnected] so the engine can run `GET /changes?since=<cursor>`
///   to catch up on events missed while disconnected.
class WorkersSyncWsClient {
  WorkersSyncWsClient({
    required Uri baseUrl,
    required String deviceToken,
    this.onReconnected,
  }) : _wsUri = _toWsUri(baseUrl),
       _deviceToken = deviceToken;

  static final log = Logger('WorkersSyncWsClient');

  final Uri _wsUri;
  final String _deviceToken;
  final void Function()? onReconnected;

  final _eventController = StreamController<WorkersSyncEvent>.broadcast();
  Stream<WorkersSyncEvent> get events => _eventController.stream;

  WebSocket? _socket;
  StreamSubscription? _subscription;
  Timer? _reconnectTimer;
  bool _disposed = false;
  bool _isConnecting = false;
  bool _hasConnectedBefore = false;
  int _retryAttempt = 0;

  bool get isConnected =>
      _socket != null && _socket!.readyState == WebSocket.open;

  static Uri _toWsUri(Uri baseUrl) {
    final scheme = baseUrl.scheme == 'https' ? 'wss' : 'ws';
    final path = baseUrl.path.endsWith('/')
        ? '${baseUrl.path}ws'
        : '${baseUrl.path}/ws';
    return baseUrl.replace(scheme: scheme, path: path, query: null);
  }

  Future<void> connect() async {
    if (_disposed || _isConnecting || isConnected) return;
    _isConnecting = true;
    _reconnectTimer?.cancel();

    try {
      final socket = await WebSocket.connect(
        _wsUri.toString(),
        headers: {'Authorization': 'Bearer $_deviceToken'},
      );
      if (_disposed) {
        await socket.close();
        return;
      }

      _socket = socket;
      _retryAttempt = 0;

      final isReconnect = _hasConnectedBefore;
      _hasConnectedBefore = true;
      if (isReconnect) {
        onReconnected?.call();
      }

      _subscription = socket.listen(
        _handleMessage,
        onDone: _handleDisconnect,
        onError: (Object error) {
          log.warning('WebSocket error: $error');
          _handleDisconnect();
        },
        cancelOnError: true,
      );
    } catch (e) {
      log.warning('WebSocket connection failed: $e');
      _scheduleReconnect();
    } finally {
      _isConnecting = false;
    }
  }

  void _handleMessage(dynamic data) {
    if (data is! String) return;
    try {
      final decoded = jsonDecode(data);
      if (decoded is! Map<String, dynamic>) return;
      final type = decoded['type'];
      if (type == 'pong' || type == 'error') return;
      if (type is String && decoded['noteId'] is String) {
        _eventController.add(WorkersSyncEvent.fromJson(decoded));
      }
    } catch (e) {
      log.fine('Ignored malformed WS message: $e');
    }
  }

  void _handleDisconnect() {
    _subscription?.cancel();
    _subscription = null;
    _socket = null;
    _scheduleReconnect();
  }

  void _scheduleReconnect() {
    if (_disposed) return;
    _reconnectTimer?.cancel();
    final delaySeconds = min(30, pow(2, _retryAttempt).toInt());
    _retryAttempt = min(_retryAttempt + 1, 5);
    _reconnectTimer = Timer(Duration(seconds: delaySeconds), () {
      connect();
    });
  }

  void sendStrokeAdd({
    required String noteId,
    required int pageIndex,
    required Map<String, dynamic> strokeJson,
  }) {
    _send({
      'type': 'stroke_add',
      'noteId': noteId,
      'pageIndex': pageIndex,
      'stroke': strokeJson,
    });
  }

  void sendStrokeDelete({
    required String noteId,
    required String strokeId,
  }) {
    _send({
      'type': 'stroke_delete',
      'noteId': noteId,
      'strokeId': strokeId,
    });
  }

  void sendNoteUpdated({
    required String noteId,
    required int version,
  }) {
    _send({
      'type': 'note_updated',
      'noteId': noteId,
      'version': version,
    });
  }

  void _send(Map<String, dynamic> payload) {
    if (!isConnected) return;
    try {
      _socket!.add(jsonEncode(payload));
    } catch (e) {
      log.fine('Failed to send WS message: $e');
    }
  }

  Future<void> dispose() async {
    _disposed = true;
    _reconnectTimer?.cancel();
    await _subscription?.cancel();
    await _socket?.close();
    await _eventController.close();
  }
}
