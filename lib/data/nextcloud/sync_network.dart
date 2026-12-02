import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:logging/logging.dart';
import 'package:saber/data/prefs.dart';

abstract class SyncNetwork {
  static final log = Logger('SyncNetwork');
  static final _connectivity = Connectivity();

  static bool isUnmetered(List<ConnectivityResult> results) =>
      results.contains(ConnectivityResult.wifi) ||
      results.contains(ConnectivityResult.ethernet);

  static Future<bool> isSyncAllowed() async {
    if (!stows.syncOnlyOverWifi.value) return true;
    try {
      return isUnmetered(await _connectivity.checkConnectivity());
    } catch (e, st) {
      log.warning('Failed to check connectivity, allowing sync: $e', e, st);
      return true;
    }
  }

  static StreamSubscription<List<ConnectivityResult>>? _subscription;

  static void listen(void Function() onSyncAllowed) {
    if (_subscription != null) return;

    _subscription = _connectivity.onConnectivityChanged.listen((results) {
      if (stows.syncOnlyOverWifi.value && isUnmetered(results)) {
        log.info('Connected to an unmetered network, resuming sync');
        onSyncAllowed();
      }
    });
    stows.syncOnlyOverWifi.addListener(() {
      if (!stows.syncOnlyOverWifi.value) onSyncAllowed();
    });
  }
}

class SyncNotAllowedOnNetwork implements Exception {
  const SyncNotAllowedOnNetwork();

  @override
  String toString() =>
      'SyncNotAllowedOnNetwork: syncing is limited to Wi-Fi/Ethernet';
}
