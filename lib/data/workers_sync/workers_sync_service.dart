import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/workers_sync/workers_sync_client.dart';
import 'package:saber/data/workers_sync/workers_sync_engine.dart';
import 'package:saber/data/workers_sync/workers_sync_state.dart';

/// App-wide configuration and lifecycle wrapper for [WorkersSyncEngine].
///
/// When unconfigured (default), all local hooks are fast no-ops so Saber runs
/// identically to upstream.
class WorkersSyncService extends ChangeNotifier {
  WorkersSyncService._();

  static final instance = WorkersSyncService._();

  static const _serverUrlKey = 'workers_sync_server_url';
  static const _deviceTokenKey = 'workers_sync_device_token';
  static const _stateFileName = '.workers_sync_state.json';

  final _storage = const FlutterSecureStorage();

  String? _serverUrl;
  String? _deviceToken;
  WorkersSyncEngine? _engine;

  String? get serverUrl => _serverUrl;
  bool get hasToken => _deviceToken != null && _deviceToken!.isNotEmpty;
  bool get isConfigured => _engine != null;
  WorkersSyncEngine? get engine => _engine;

  bool get isSyncing => _engine?.isSyncing ?? false;
  int get pendingCount => _engine?.pendingCount ?? 0;
  int? get lastSyncAtMs => _engine?.lastSyncAtMs;
  String? get lastError => _engine?.lastError;

  Future<void> init() async {
    final url = await _storage.read(key: _serverUrlKey);
    final token = await _storage.read(key: _deviceTokenKey);
    if (url != null && url.isNotEmpty && token != null && token.isNotEmpty) {
      await _activate(url, token);
    }
  }

  Future<void> configure({
    required String serverUrl,
    required String deviceToken,
  }) async {
    final trimmedUrl = serverUrl.trim();
    final trimmedToken = deviceToken.trim();
    await _storage.write(key: _serverUrlKey, value: trimmedUrl);
    await _storage.write(key: _deviceTokenKey, value: trimmedToken);
    await _activate(trimmedUrl, trimmedToken);
  }

  Future<void> clearConfig() async {
    _engine?.removeListener(_relayEngineUpdates);
    _engine?.client.close();
    _engine = null;
    _serverUrl = null;
    _deviceToken = null;
    await _storage.delete(key: _serverUrlKey);
    await _storage.delete(key: _deviceTokenKey);
    notifyListeners();
  }

  Future<void> _activate(String url, String token) async {
    _engine?.removeListener(_relayEngineUpdates);
    _engine?.client.close();

    final stateFile = File('${FileManager.documentsDirectory}/$_stateFileName');
    final state = await WorkersSyncState.loadFromFile(stateFile);
    final client = WorkersSyncClient(
      baseUrl: Uri.parse(url),
      deviceToken: token,
    );

    _serverUrl = url;
    _deviceToken = token;
    _engine = WorkersSyncEngine(
      client: client,
      state: state,
      stateFile: stateFile,
      local: _createFileManagerAdapter(),
    )..addListener(_relayEngineUpdates);

    notifyListeners();
  }

  void _relayEngineUpdates() => notifyListeners();

  WorkersSyncLocalAdapter _createFileManagerAdapter() =>
      WorkersSyncLocalAdapter(
        readBytes: (notePath, assetKey) async {
          final target = assetKey == 'main' ? notePath : '$notePath.$assetKey';
          return await FileManager.readFile(target);
        },
        writeBytes: (notePath, assetKey, bytes) async {
          final target = assetKey == 'main' ? notePath : '$notePath.$assetKey';
          await FileManager.writeFile(
            target,
            bytes,
            awaitWrite: true,
            alsoUpload: false,
          );
        },
        deleteFile: (notePath) async {
          await FileManager.deleteFile(notePath, alsoUpload: false);
        },
        moveFile: (fromPath, toPath) async {
          await FileManager.moveFile(fromPath, toPath, alsoUpload: false);
        },
        listAssetKeys: (notePath) async {
          final keys = <String>[];
          if (FileManager.doesFileExist(notePath)) {
            keys.add('main');
          }
          if (FileManager.doesFileExist('$notePath.p')) {
            keys.add('p');
          }
          for (var i = 0; ; i++) {
            if (!FileManager.doesFileExist('$notePath.$i')) break;
            keys.add('$i');
          }
          return keys;
        },
      );

  /// Fire-and-forget hooks invoked from [FileManager].
  void onLocalWrite(String relativePath) {
    final engine = _engine;
    if (engine == null) return;
    engine.enqueueLocalWrite(relativePath);
  }

  void onLocalMove(String fromPath, String toPath) {
    final engine = _engine;
    if (engine == null) return;
    engine.enqueueLocalMove(fromPath, toPath);
  }

  void onLocalDelete(String relativePath) {
    final engine = _engine;
    if (engine == null) return;
    engine.enqueueLocalDelete(relativePath);
  }

  Future<void> syncNow() async {
    final engine = _engine;
    if (engine == null) return;
    await engine.syncNow();
  }
}
