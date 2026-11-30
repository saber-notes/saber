import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:encrypt/encrypt.dart';
import 'package:http/io_client.dart';
import 'package:nextcloud/nextcloud.dart';
import 'package:nextcloud/provisioning_api.dart';
import 'package:nextcloud/webdav.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/data/nextcloud/errors.dart';
import 'package:saber/data/nextcloud/note_crypto.dart';
import 'package:saber/data/prefs.dart';
import 'package:saber/data/version.dart';

/// Library-level state: extensions cannot hold instance state, so the
/// resolved crypto context lives here and is exposed through the
/// [NextcloudClientExtension.crypto] instance getter.
NoteCryptoContext? _crypto;
var _cryptoInvalidationInstalled = false;

extension NextcloudClientExtension on NextcloudClient {
  static final Uri defaultNextcloudUri = Uri.parse(
    'https://nc.saber.adil.hanney.org',
  );

  static final userAgent =
      'Saber/$buildName '
      '(${Platform.operatingSystem}) '
      'Dart/${Platform.version.split(' ').first}';
  static IOClient newHttpClient() =>
      IOClient(HttpClient()..userAgent = userAgent);

  static const String appRootDirectoryPrefix =
      FileManager.appRootDirectoryPrefix;
  static const configFileName = 'config.sbc';
  static final configFileUri = PathUri.parse(
    '$appRootDirectoryPrefix/$configFileName',
  );

  static const _utf8Decoder = Utf8Decoder(allowMalformed: true);

  /// Fixed salt so the same password derives the same key on every device.
  static const reproducibleSalt = r'8MnPs64@R&mF8XjWeLrD';

  /// Config file fields.
  ///
  /// `key`/`iv` are the v1 (legacy) fields, kept on upgraded accounts so
  /// that older client versions can still read their config.
  /// `key_v2`/`version` are the v2 fields.
  static const _keyField = 'key';
  static const _ivField = 'iv';
  static const _keyV2Field = 'key_v2';
  static const _versionField = 'version';

  /// The resolved crypto context for the logged-in account.
  ///
  /// Only valid after [loadEncryptionKey] has run, or after
  /// [withSavedDetails] has restored the context from the secure stows.
  NoteCryptoContext get crypto {
    final context = _crypto;
    if (context == null) {
      throw StateError(
        'Note crypto is not initialized. '
        'Call loadEncryptionKey (or withSavedDetails) first.',
      );
    }
    return context;
  }

  static void _resetCrypto() {
    _crypto = null;
  }

  /// The crypto context is derived from the encryption password, so any
  /// change to it (login, logout, password change) must invalidate it.
  static void _installCryptoInvalidation() {
    if (_cryptoInvalidationInstalled) return;
    _cryptoInvalidationInstalled = true;
    stows.encPassword.addListener(_resetCrypto);
  }

  /// Restores the crypto context from the secure stows without any server
  /// round trip. This is what makes background sync work; the data key is
  /// persisted by [loadEncryptionKey].
  static void _restoreCryptoFromStows() {
    _installCryptoInvalidation();
    if (_crypto != null) return;
    if (!stows.loggedIn || stows.key.value.isEmpty) return;
    try {
      _crypto = NoteCryptoContext(
        dataKey: Key.fromBase64(stows.key.value),
        password: stows.encPassword.value,
        salt: reproducibleSalt,
        legacyIv: stows.iv.value.isNotEmpty
            ? IV.fromBase64(stows.iv.value)
            : null,
      );
    } catch (_) {
      _crypto = null;
    }
  }

  static NextcloudClient? withSavedDetails() {
    if (!stows.loggedIn) return null;

    _restoreCryptoFromStows();

    final url = stows.url.value;
    final username = stows.username.value;
    final ncPassword = stows.ncPassword.value;

    final client = NextcloudClient(
      url.isNotEmpty ? Uri.parse(url) : defaultNextcloudUri,
      loginName: username,
      password: ncPassword,
      appPassword: ncPassword,
      httpClient: NextcloudClientExtension.newHttpClient(),
    );

    void deAuth() {
      // Logout if the username changes
      if (stows.username.value == username) return;
      stows.username.removeListener(deAuth);
      client.authentications?.clear();
    }

    stows.username.addListener(deAuth);

    return client;
  }

  /// Downloads the config from Nextcloud
  Future<Map<String, String>> getConfig() async {
    final Uint8List bytes;
    try {
      bytes = await webdav.get(configFileUri);
    } on DynamiteApiException {
      return {};
    }

    final json = _utf8Decoder.convert(bytes);
    final decoded = jsonDecode(json) as Map<String, dynamic>;
    return decoded.cast<String, String>();
  }

  /// Uploads the given config to Nextcloud
  Future<void> setConfig(Map<String, String> config) async {
    final json = jsonEncode(config);
    final file = Uint8List.fromList(json.codeUnits);
    try {
      await webdav.mkcol(PathUri.parse(appRootDirectoryPrefix));
    } on DynamiteStatusCodeException catch (e) {
      if (e.statusCode != HttpStatus.methodNotAllowed) rethrow;
    }
    await webdav.put(file, configFileUri);
  }

  /// One-shot upgrade of a v1 account's config to v2, for returning users
  /// who do not re-login after updating the app.
  ///
  /// Adds `key_v2` (the existing data key re-wrapped with the new PBKDF2
  /// password key) while keeping the v1 fields, and schedules a one-time
  /// full resync so every file is re-uploaded in the v2 format.
  ///
  /// Idempotent and safe to call repeatedly; failures are retried on the
  /// next app start.
  Future<void> upgradeConfigIfLegacy() async {
    if (!stows.loggedIn || stows.key.value.isEmpty) return;

    final config = await getConfig();
    if (config.containsKey(_keyV2Field)) return; // already v2

    final dataKey = Key.fromBase64(stows.key.value);
    config[_keyV2Field] = NoteCrypto.wrapDataKey(
      dataKey,
      stows.encPassword.value,
      reproducibleSalt,
    );
    config[_versionField] = '${NoteCrypto.kVersion}';
    await setConfig(config);

    // One-time full resync: every file gets re-uploaded in the v2 format,
    // and the old v1 file names are cleaned up on upload.
    stows.fileSyncResyncEverythingDate.value = DateTime.now();
  }

  /// Loads (or generates) the note-encryption keys for the logged-in
  /// account, and upgrades a v1 config in place.
  ///
  /// - New account: generates a random 256-bit data key and a v2 config.
  /// - Existing account: unwraps the data key with the user's password
  ///   (v2 PBKDF2, or the legacy v1 derivation when `key_v2` is absent).
  ///
  /// Throws [EncLoginFailure] when the password does not match the
  /// server config (e.g. the user changed their password).
  Future<String> loadEncryptionKey({bool generateKeyIfMissing = true}) async {
    _installCryptoInvalidation();
    final config = await getConfig();

    if (config.containsKey(_keyV2Field) || config.containsKey(_keyField)) {
      final password = stows.encPassword.value;
      final legacyIv = config[_ivField] != null
          ? IV.fromBase64(config[_ivField]!)
          : null;

      // Prefer the v2 (PBKDF2-wrapped) key, but fall back to the v1 field
      // if it is missing or corrupted: upgraded accounts always keep the
      // v1 fields so older clients can still read the config.
      final candidates = <MapEntry<String, String>>[
        if (config[_keyV2Field] != null) MapEntry(_keyV2Field, config[_keyV2Field]!),
        if (config[_keyField] != null) MapEntry(_keyField, config[_keyField]!),
      ];
      Key? dataKey;
      String? usedField;
      for (final entry in candidates) {
        try {
          dataKey = NoteCrypto.unwrapDataKey(
            entry.value,
            password: password,
            salt: reproducibleSalt,
            legacyIv: legacyIv,
          );
          usedField = entry.key;
          break;
        } on DataKeyUnwrapFailure {
          // Try the next field.
        }
      }
      if (dataKey == null) {
        _crypto = null;
        throw EncLoginFailure();
      }

      _crypto = NoteCryptoContext(
        dataKey: dataKey,
        password: stows.encPassword.value,
        salt: reproducibleSalt,
        legacyIv: legacyIv,
      );
      stows.key.value = dataKey.base64;
      if (legacyIv != null) stows.iv.value = legacyIv.base64;

      // Upgrade a v1 config in place (also repairs a corrupted key_v2
      // field: re-wrap the key we just successfully unwrapped). The v1
      // fields are kept so that older client versions can still read it.
      if (usedField != _keyV2Field) {
        _crypto!
          ..upgradeConfigFromV1(config)
          ..persistUpgradedConfig(config, this);
      }
      return dataKey.base64;
    }

    if (!generateKeyIfMissing) throw EncLoginFailure();

    // New account: v2 from the start.
    final dataKey = Key.fromSecureRandom(32);
    final context = NoteCryptoContext(
      dataKey: dataKey,
      password: stows.encPassword.value,
      salt: reproducibleSalt,
      legacyIv: null,
    );
    _crypto = context;
    config[_keyV2Field] = NoteCrypto.wrapDataKey(
      dataKey,
      stows.encPassword.value,
      reproducibleSalt,
    );
    config[_versionField] = '${NoteCrypto.kVersion}';
    await setConfig(config);
    stows.key.value = dataKey.base64;
    return dataKey.base64;
  }

  Future<String> getUsername() async {
    final user = await provisioningApi.users.getCurrentUser();
    return user.body.ocs.data.id;
  }
}

/// Config upgrade helpers, kept out of the extension to avoid a self
/// reference in [NextcloudClientExtension.loadEncryptionKey].
extension NoteCryptoContextUpgrade on NoteCryptoContext {
  /// Adds the v2 fields to a v1 [config], in place.
  void upgradeConfigFromV1(Map<String, String> config) {
    config['key_v2'] = NoteCrypto.wrapDataKey(dataKey, password, salt);
    config['version'] = '${NoteCrypto.kVersion}';
  }

  /// Persists the upgraded config and schedules the one-time full resync
  /// that re-uploads every file in the v2 format.
  Future<void> persistUpgradedConfig(
    Map<String, String> config,
    NextcloudClient client,
  ) async {
    await client.setConfig(config);
    stows.fileSyncResyncEverythingDate.value = DateTime.now();
  }
}
