import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/macs/cmac.dart';

/// Thrown when the data key wrapped in the server config cannot be
/// decrypted, e.g. the user's encryption password no longer matches.
class DataKeyUnwrapFailure implements Exception {
  const new();

  @override
  String toString() => 'DataKeyUnwrapFailure: could not unwrap the data key';
}

/// Constants and pure helpers for Saber's note sync cryptography.
///
/// v1 (legacy) format — kept only for reading data written by old clients:
///   * Files and file names: AES-256-CTR ("SIC" mode) with PKCS7 plaintext
///     padding, a key derived by a single SHA-256 hash of the password, and
///     ONE fixed IV per account reused for every message, with no
///     authentication. (Known weaknesses: IV reuse leaks identical prefixes
///     across files and enables known-plaintext password-guessing; the KDF
///     has no key stretching.)
/// v2 format (this file):
///   * Files: AES-256-GCM with a fresh random 12-byte nonce per file:
///     `magic('SBR2') || nonce || ciphertext || 16-byte tag`.
///   * File names: AES-SIV (RFC 5297) — deterministic, authenticated, and
///     reversible only with the key. Deterministic so the same note always
///     maps to the same server name across devices and sessions.
///   * Password key: PBKDF2-HMAC-SHA256, 600,000 iterations (RFC 2898,
///     OWASP-recommended for SHA-256).
///
/// Key hierarchy:
///   * A random 256-bit account data key is generated once per account.
///     It is stored on the server wrapped (GCM) with the PBKDF2-derived
///     password key. All file contents and file names are protected by the
///     data key, so the expensive KDF only ever runs once per session.
///
/// IMPORTANT: the v1 legacy functions below must keep using the *default*
/// parameters of `AES(key)` (CTR/"SIC" mode with PKCS7 plaintext padding) —
/// that is exactly what the v1 client used. Do not "fix" this to CBC.
abstract final class NoteCrypto {
  static const kVersion = 2;

  /// OWASP-recommended PBKDF2-HMAC-SHA256 iteration count.
  static const kPbkdf2Iterations = 600_000;

  /// Magic header prepended to every v2 file and wrapped key.
  static const kMagic = <int>[0x53, 0x42, 0x52, 0x32]; // 'SBR2'

  static const kGcmNonceLen = 12;

  /// Domain-separation prefix for file name tokens (SIV associated data).
  static const kNameDomain = 'saber-v2/path-name';

  /// Domain-separation info for the HKDF derivation of the SIV key.
  static const kSivHkdfInfo = 'saber-v2/siv-name-key';

  /// v1 legacy password key: a single SHA-256 hash.
  ///
  /// Kept only to decrypt data written by v1 clients.
  static Key deriveLegacyPasswordKey(String password, String salt) => Key(
        Uint8List.fromList(
          sha256.convert(utf8.encode(password + salt)).bytes,
        ),
      );

  /// v2 password key: PBKDF2-HMAC-SHA256 with [kPbkdf2Iterations].
  static Key derivePasswordKey(String password, String salt) => Key(pbkdf2HmacSha256(
        utf8.encode(password),
        utf8.encode(salt),
        kPbkdf2Iterations,
        32,
      ));

  /// PBKDF2 with HMAC-SHA256 (RFC 2898).
  static Uint8List pbkdf2HmacSha256(
    List<int> password,
    List<int> salt,
    int iterations,
    int dkLength,
  ) {
    final out = BytesBuilder();
    var blockIndex = 1;
    while (out.length < dkLength) {
      var u = Hmac(sha256, password)
          .convert([
            ...salt,
            (blockIndex >> 24) & 0xff,
            (blockIndex >> 16) & 0xff,
            (blockIndex >> 8) & 0xff,
            blockIndex & 0xff,
          ])
          .bytes;
      final t = List<int>.from(u);
      for (var i = 1; i < iterations; ++i) {
        u = Hmac(sha256, password).convert(u).bytes;
        for (var j = 0; j < t.length; ++j) {
          t[j] ^= u[j];
        }
      }
      out.add(t);
      ++blockIndex;
    }
    return Uint8List.fromList(out.toBytes().sublist(0, dkLength));
  }

  /// HKDF-SHA256 (RFC 5869) with an empty salt.
  static Uint8List hkdfSha256(List<int> ikm, String info, int length) {
    // Empty-salt convention: PRK = HMAC(key = 0x00*32, ikm).
    final prk = Hmac(sha256, List.filled(32, 0)).convert(ikm).bytes;
    final infoBytes = utf8.encode(info);
    final okm = BytesBuilder();
    var t = <int>[];
    var counter = 1;
    while (okm.length < length) {
      t = Hmac(sha256, prk).convert([...t, ...infoBytes, counter]).bytes;
      okm.add(t);
      ++counter;
    }
    return Uint8List.fromList(okm.toBytes().sublist(0, length));
  }

  static bool hasMagic(List<int> bytes) =>
      bytes.length >= 4 &&
      bytes[0] == kMagic[0] &&
      bytes[1] == kMagic[1] &&
      bytes[2] == kMagic[2] &&
      bytes[3] == kMagic[3];

  /// Wraps [dataKey] for storage in the server config (v2).
  ///
  /// The result is base64 of `magic || nonce || GCM(kt, utf8(dataKey))`.
  static String wrapDataKey(
    Key dataKey,
    String password,
    String salt,
  ) {
    final encrypter = Encrypter(AES(derivePasswordKey(password, salt), mode: AESMode.gcm));
    final nonce = _randomBytes(kGcmNonceLen);
    final ciphertext =
        encrypter.encryptBytes(utf8.encode(dataKey.base64), iv: IV(nonce)).bytes;
    return base64.encode([...kMagic, ...nonce, ...ciphertext]);
  }

  /// Unwraps a data key from the server config.
  ///
  /// Accepts both v2 (GCM, magic header) and v1 (fixed-IV CTR) encodings.
  /// Throws [DataKeyUnwrapFailure] when [wrappedBase64] cannot be decrypted
  /// with this password (wrong password or corrupted config).
  static Key unwrapDataKey(
    String wrappedBase64, {
    required String password,
    required String salt,
    IV? legacyIv,
  }) {
    try {
      final bytes = Uint8List.fromList(base64.decode(wrappedBase64));
      if (hasMagic(bytes)) {
        final nonce = bytes.sublist(4, 4 + kGcmNonceLen);
        final ciphertext = bytes.sublist(4 + kGcmNonceLen);
        final encrypter =
            Encrypter(AES(derivePasswordKey(password, salt), mode: AESMode.gcm));
        final keyBase64 =
            utf8.decode(encrypter.decryptBytes(Encrypted(ciphertext), iv: IV(nonce)));
        return Key.fromBase64(keyBase64);
      }
      final iv = legacyIv;
      if (iv == null) throw const FormatException('v1 key without legacy IV');
      // v1 (legacy) format: default mode (CTR/"SIC") with PKCS7 padding.
      final encrypter =
          Encrypter(AES(deriveLegacyPasswordKey(password, salt)));
      final keyBase64 = utf8.decode(
        encrypter.decryptBytes(Encrypted(bytes), iv: iv),
      );
      return Key.fromBase64(keyBase64);
    } on FormatException {
      // Never leak which step failed (base64, GCM tag, padding, utf8).
      throw const DataKeyUnwrapFailure();
    } catch (_) {
      throw const DataKeyUnwrapFailure();
    }
  }

  /// AES-256-GCM with an explicit nonce.
  ///
  /// Exposed so tests can compare against independent (Node.js/openssl)
  /// test vectors. [ciphertext] is `ct || 16-byte tag`.
  static Uint8List gcmEncrypt(
    Key key,
    List<int> nonce,
    List<int> plaintext,
  ) =>
      Encrypter(AES(key, mode: AESMode.gcm))
          .encryptBytes(Uint8List.fromList(plaintext),
              iv: IV(Uint8List.fromList(nonce)))
          .bytes;

  /// v1 legacy AES-256-CTR ("SIC" mode, PKCS7 plaintext padding)
  /// encryption, exposed for tests. Must match the v1 client exactly.
  static Uint8List legacyEncrypt(
    Key legacyPasswordKey,
    IV iv,
    List<int> plaintext,
  ) =>
      Encrypter(AES(legacyPasswordKey))
          .encryptBytes(Uint8List.fromList(plaintext), iv: iv)
          .bytes;

  /// v1 legacy AES-256-CTR decryption, exposed for tests.
  static Uint8List legacyDecrypt(
    Key legacyPasswordKey,
    IV iv,
    List<int> ciphertext,
  ) =>
      Uint8List.fromList(
        Encrypter(AES(legacyPasswordKey))
            .decryptBytes(Encrypted(Uint8List.fromList(ciphertext)), iv: iv),
      );

  static final _rng = Random.secure();

  static Uint8List _randomBytes(int count) {
    final bytes = Uint8List(count);
    for (var i = 0; i < count; ++i) {
      bytes[i] = _rng.nextInt(256);
    }
    return bytes;
  }
}

/// Resolved crypto state for a logged-in account.
///
/// Build once per login (see [NextcloudClientExtension.loadEncryptionKey])
/// or restore from the secure storage stows (e.g. background sync).
class NoteCryptoContext {
  new({
    required this.dataKey,
    required this.password,
    required this.salt,
    this.legacyIv,
  }) {
    // SIV-AES-256: a 32-byte key, split into 16-byte K1 (S2V) / K2 (CTR).
    // (64-byte keys would break pointycastle's CMac, whose internal
    // zero-IV is sized to the key rather than the block.)
    _siv = SivCipher(Key(NoteCrypto.hkdfSha256(
      dataKey.bytes,
      NoteCrypto.kSivHkdfInfo,
      32,
    )));
  }

  /// The random 256-bit account data key (unwrapped from the server config).
  final Key dataKey;

  /// The user's note-encryption password.
  ///
  /// Only used to lazily derive the cheap legacy v1 password key.
  final String password;

  final String salt;

  /// The v1 fixed IV. Null for accounts created with v2.
  final IV? legacyIv;

  late final SivCipher _siv;
  Key? _legacyPasswordKey;
  Encrypter? _fileGcm;

  Encrypter get _files =>
      _fileGcm ??= Encrypter(AES(dataKey, mode: AESMode.gcm));

  /// v1 (legacy) encrypter — must keep the default parameters
  /// (CTR/"SIC" mode with PKCS7 plaintext padding), exactly as the v1
  /// client used them.
  Encrypter get _legacy => Encrypter(
        AES(
          _legacyPasswordKey ??= NoteCrypto.deriveLegacyPasswordKey(
            password,
            salt,
          ),
        ),
      );

  // -- file contents ------------------------------------------------------

  bool isV2File(Uint8List bytes) => NoteCrypto.hasMagic(bytes);

  /// Encrypts file bytes for upload. Always produces v2 format.
  Uint8List encryptFile(Uint8List plaintext) {
    final nonce = NoteCrypto._randomBytes(NoteCrypto.kGcmNonceLen);
    final ciphertext = _files.encryptBytes(plaintext, iv: IV(nonce)).bytes;
    return Uint8List.fromList([...NoteCrypto.kMagic, ...nonce, ...ciphertext]);
  }

  /// Decrypts file bytes received from the server.
  ///
  /// [bytes] may be v2 (magic header, GCM) or v1 legacy (fixed-IV CTR).
  /// For v1 JSON notes ([legacyIsJson] == true) the server bytes are
  /// base64-encoded CTR ciphertext.
  Uint8List decryptFile(Uint8List bytes, {required bool legacyIsJson}) {
    if (NoteCrypto.hasMagic(bytes)) {
      try {
        final nonce = bytes.sublist(4, 4 + NoteCrypto.kGcmNonceLen);
        final ciphertext = bytes.sublist(4 + NoteCrypto.kGcmNonceLen);
        return Uint8List.fromList(
          _files.decryptBytes(Encrypted(ciphertext), iv: IV(nonce)),
        );
      } catch (_) {
        // The magic bytes matched but GCM authentication failed. This can
        // only happen for a v1 file whose (base64) text happens to start
        // with the four magic characters; fall through to the legacy paths.
      }
    }
    final iv = legacyIv;
    if (iv == null) {
      throw StateError(
        'Encountered a v1 file on an account without a v1 IV. '
        'This should not happen.',
      );
    }
    if (legacyIsJson) {
      final base64Text = utf8.decode(bytes);
      return Uint8List.fromList(
        _legacy.decryptBytes(
          Encrypted(Uint8List.fromList(base64.decode(base64Text))),
          iv: iv,
        ),
      );
    }
    return Uint8List.fromList(
      _legacy.decryptBytes(Encrypted(bytes), iv: iv),
    );
  }

  // -- file names ----------------------------------------------------------

  /// Deterministic v2 token for a local path (AES-SIV).
  ///
  /// The same path always maps to the same token, on every device and
  /// across app restarts, without revealing the path to the server.
  String encryptPathName(String path) => _siv
      .encrypt(
        utf8.encode(path),
        associatedData: utf8.encode(NoteCrypto.kNameDomain),
      )
      .base16;

  /// Reverses [encryptPathName].
  ///
  /// Returns null when [nameHex] is not a valid v2 token
  /// (authentication failure or a non-path plaintext).
  String? decryptPathName(String nameHex) {
    try {
      final bytes = Encrypted.fromBase16(nameHex).bytes;
      final plaintext = _siv.decrypt(
        bytes,
        associatedData: utf8.encode(NoteCrypto.kNameDomain),
      );
      final path = utf8.decode(plaintext);
      if (!path.startsWith('/')) return null;
      return path;
    } catch (_) {
      return null;
    }
  }

  /// Reverses a server file name in either the v2 (AES-SIV) or the v1
  /// (legacy fixed-IV CTR) format.
  ///
  /// Returns null when [nameHex] is not a valid name in either format.
  String? decryptPathNameAny(String nameHex) {
    final v2 = decryptPathName(nameHex);
    if (v2 != null) return v2;
    return legacyPathName(nameHex);
  }

  /// Reverses a v1 (legacy fixed-IV CTR) file name.
  ///
  /// Returns null when [nameHex] is not a valid v1 name.
  String? legacyPathName(String nameHex) {
    final iv = legacyIv;
    if (iv == null) return null;
    try {
      final path = _legacy.decrypt16(nameHex, iv: iv);
      if (!path.startsWith('/')) return null;
      return path;
    } catch (_) {
      return null;
    }
  }
}

/// AES-SIV (RFC 5297) — deterministic, nonce-less authenticated encryption.
///
/// Used for file name tokens, which must be deterministic (the same note
/// must map to the same server name across devices and sessions) and
/// reversible only by a holder of the key.
class SivCipher {
  /// [key] must be 32 bytes (AES-SIV-CMAC-128) or 64 bytes
  /// (AES-SIV-CMAC-256): the first half is used for S2V (CMAC),
  /// the second half for CTR.
  ///
  /// Production usage always uses 64 bytes (see [NoteCryptoContext]).
  /// 32-byte support exists so the RFC 5297 test vectors can be verified.
  new(Key key) {
    final bytes = key.bytes;
    if (bytes.length != 32 && bytes.length != 64) {
      throw ArgumentError('AES-SIV-CMAC requires a 32- or 64-byte key');
    }
    final half = bytes.length ~/ 2;
    _s2vKey = Uint8List.sublistView(bytes, 0, half);
    _ctrKey = Uint8List.sublistView(bytes, half, bytes.length);
  }

  late final Uint8List _s2vKey;
  late final Uint8List _ctrKey;

  Uint8List _cmac(Uint8List key, Uint8List message) {
    final mac = CMac.fromCipher(AESEngine())
      ..init(KeyParameter(Uint8List.fromList(key)));
    return mac.process(message);
  }

  /// S2V doubling: multiplication by x in GF(2^128), with the block
  /// interpreted as a big-endian 128-bit value (RFC 5297 §2.3).
  ///
  /// Note: this is NOT the RFC 4493 CMAC doubling. The reduction constant
  /// 0x87 lands in the LAST byte here, which is what makes the RFC 5297
  /// A.1 published intermediates reproduce.
  static Uint8List _double(Uint8List block) {
    final out = Uint8List(16);
    for (var i = 0; i < 15; ++i) {
      out[i] = (block[i] << 1) | (block[i + 1] >> 7);
    }
    out[15] = block[15] << 1;
    if ((block[0] & 0x80) != 0) {
      out[15] ^= 0x87;
    }
    return out;
  }

  static Uint8List _pad(Uint8List message) {
    final remainder = message.length % 16;
    final padded =
        Uint8List(message.length + (remainder == 0 ? 16 : 16 - remainder));
    padded.setRange(0, message.length, message);
    padded[message.length] = 0x80;
    return padded;
  }

  static Uint8List _xor16(Uint8List a, Uint8List b) {
    final out = Uint8List(16);
    for (var i = 0; i < 16; ++i) {
      out[i] = a[i] ^ b[i];
    }
    return out;
  }

  /// S2V (RFC 5297 §2.4).
  ///
  /// [inputs] must contain at least one element; the last element is the
  /// final string Sn.
  Uint8List _s2v(List<Uint8List> inputs) {
    if (inputs.isEmpty) {
      final one = Uint8List(16)..[0] = 1;
      return _cmac(_s2vKey, one);
    }
    var d = _cmac(_s2vKey, Uint8List(16));
    for (var i = 0; i < inputs.length - 1; ++i) {
      d = _xor16(_double(d), _cmac(_s2vKey, inputs[i]));
    }
    final sn = inputs.last;
    final Uint8List t;
    if (sn.length >= 16) {
      t = Uint8List.fromList(sn);
      for (var i = 0; i < 16; ++i) {
        t[t.length - 16 + i] ^= d[i];
      }
    } else {
      t = _xor16(_double(d), _pad(sn));
    }
    return _cmac(_s2vKey, t);
  }

  static void _increment128(Uint8List counter) {
    var i = 15;
    while (i >= 0) {
      final value = (counter[i] + 1) & 0xff;
      counter[i] = value;
      if (value != 0) return;
      --i;
    }
  }

  Uint8List _ctrXor(Uint8List counter, Uint8List data) {
    final cipher =
        AESEngine()..init(true, KeyParameter(Uint8List.fromList(_ctrKey)));
    final out = Uint8List(data.length);
    final c = Uint8List.fromList(counter);
    final block = Uint8List(16);
    var offset = 0;
    while (offset < data.length) {
      cipher.processBlock(c, 0, block, 0);
      final n = data.length - offset < 16 ? data.length - offset : 16;
      for (var i = 0; i < n; ++i) {
        out[offset + i] = data[offset + i] ^ block[i];
      }
      offset += n;
      _increment128(c);
    }
    return out;
  }

  /// Clears the 31st and 63rd counter bits (RFC 5297 §2.5; the rightmost
  /// bit is bit 0, i.e. the top bit of bytes 8 and 12) so the counter
  /// can be incremented as a 64-bit value.
  static Uint8List _clearCounterBits(Uint8List v) {
    final q = Uint8List.fromList(v);
    q[8] &= 0x7f;
    q[12] &= 0x7f;
    return q;
  }

  /// SIV-ENCRYPT (RFC 5297 §2.6).
  ///
  /// [associatedData] and [plaintext] are the S2V inputs (plaintext last);
  /// the plaintext is CTR-encrypted under the synthetic IV.
  /// Returns `V || C`.
  Encrypted encrypt(
    List<int> plaintext, {
    required List<int> associatedData,
  }) {
    final pt = Uint8List.fromList(plaintext);
    final v = _s2v([Uint8List.fromList(associatedData), pt]);
    final c = _ctrXor(_clearCounterBits(v), pt);
    return Encrypted(Uint8List.fromList([...v, ...c]));
  }

  /// SIV-DECRYPT (RFC 5297 §2.7).
  ///
  /// Throws a [FormatException] when authentication fails.
  Uint8List decrypt(
    Uint8List z, {
    required List<int> associatedData,
  }) {
    if (z.length < 16) throw const FormatException('SIV output too short');
    final v = Uint8List.sublistView(z, 0, 16);
    final c = Uint8List.sublistView(z, 16);
    final pt = _ctrXor(_clearCounterBits(v), c);
    final t = _s2v([Uint8List.fromList(associatedData), pt]);
    if (!_constantTimeEquals(t, v)) {
      throw const FormatException('SIV authentication failed');
    }
    return pt;
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; ++i) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
