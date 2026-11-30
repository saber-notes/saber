import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:encrypt/encrypt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/macs/cmac.dart';
import 'package:saber/data/nextcloud/note_crypto.dart';

/// Test vectors for [NoteCrypto].
///
/// Sources:
///  * PBKDF2: Python `hashlib.pbkdf2_hmac` (OpenSSL) oracle.
///  * HKDF: Python `hmac` oracle, using the same fixed empty-salt
///    convention as [NoteCrypto.hkdfSha256] (HMAC with a 32-byte zero key,
///    which is exactly RFC 5869's definition of "no salt").
///  * AES-SIV: RFC 5297 Appendix A.1 (deterministic authenticated
///    encryption example), including its published S2V intermediates.
///  * AES-GCM / AES-CTR: Node.js `crypto` (platform AES) cross-verified
///    against OpenSSL 3.5.7.
class Vectors {
  static final List<int> gcmKey = _h(
      '96b8c0c3a4659debd65c1bea9007d624aefcf4f3e0447565ad48e0715747c05f');
  static final List<int> gcmNonce =
      _h('24cbb38edd2a54a63b0c991b');
  static final List<int> gcmPlaintext = _h(
      '058229ccf4ccdfd5fbaacca1508616cbe9f33f4f31c6ae7435e89edf760716d4'
      '5051d2f625931fa9e1748ce8890878057b1000e3c9ee822c9b5c9feb3c299aae'
      '314de230826c193f7b954d8cec071ab9153e6de6b6a4b4814532e8f529c869c2'
      '1d21c92e4feb2f9b5339fbe81b48389e3beb6d3b6b216964ae6e9683dbab1958'
      '5f8c59f30c750284b8f657c7297187453d3bedad97bcb224c5ff22b4864e6e10'
      'c8de0029d2a5eb6813e7a0a51ee0c2e4dea2541238f5a063ccd10af6bc76dcae'
      '9aa4dbc60b691c227c959a29fac67b4ce32d99df05a58cae051e5a1e44565fd9'
      '1f173d96d303e3d4');
  static final List<int> gcmCiphertext = _h(
      'fe1a092c6b2c38e34cfb389dc7f91aba18b168921ec0556ff37ef2158455749e'
      '6c64386fcfc451bf97146b5e6f76bf88ac5bbdae2460f59b58fd776e6427662a'
      'a949803fa4ca11647fa82f3160d5d39c38521ba3e74b514975ca418aea9283c3'
      '53b5d5a9796d6fa631f3e0016846263f72608505c15a31b9e400ff16d2a529f87'
      '3543ed0da4e20dce55d980041c4c2ea2271be86778c1ddfc416d6b584b3f8ad4'
      '21540b07deee2bf03879f04c2dc3d82957bbbaa9e544f37c611ddd6b2168053da'
      'daeaa70987c351d0adc8facd98287f677ead9f9dfe208a158e3ed6400c30cc4e'
      '6131b7f7611a23');
  static final List<int> gcmTag = _h('5dbe24c74d2144b05971b8e408b2ace2');

  static final List<int> ctrKey = _h(
      '3673a8da2f0117af68984a785539da62e2a428c6b3454225028a977d27c3a4d3');
  static final List<int> ctrIv =
      _h('4dd91aaa97635974777a6be9b2eb53a9');
  static final List<int> ctrPlaintext = _h(
      '7377e9363dbd2a447fa8a95024b0597659e54e16fc2ef87e81396f602e84acce'
      '8fb80ab4220b93003fd2498685ba04490f551fc059a66b95e2e3a25eda802b3e'
      'f1f6d7213f8a3a2cfe752367febfe8283c160c5476d1461e35003a2b9600220d'
      '474f3f57d0b1c2590267d2a9aa00fc08787f1edfc9d08021290f66c548394f81'
      '3b44450176fbded5d3175504fc1579fe0773389e25fb4f3cb4f89a4d5e6b7d40'
      'e1bb0ac1219c85519a36ed5d3ee24d4dff8538cdb0b0036af9a6b01a4650435e'
      '9131d6df4f72f324c79cd6364ea4bb0b81377c9c53bcdfe8d80120d41e152204'
      '9febb9dfad4cacc7');
  static final List<int> ctrCiphertext = _h(
      '8cc408eaccd604e271ad93efa76adc558e05f483def82e90f1689499e350efca'
      '89cce2bd9b7c2e8daae2d40fd4ac0024fb8acdc2668f9f525a10a3bafecb0418'
      '67072e740351be96b2dfa0b868ed4bdb02c1bab71e8bdc577607cdcc6c6807a4'
      'e3d7b65e29a16d10bb7af919022d6d1b1425169ba0224678f06231851bee8e9d'
      '9ccd2f936431f554a390001635a2d7d0aa77220f07b22f3a826c0618ec1b1e09'
      '21624e49a2cedd1e7079c91d26616ba11ae332b0554d562096963de617c6e425'
      '9431c7ecaf7138abea0a483f1f6c36a827f6180f126a20a1c71748a2959adbe4'
      'd810a9efa27139b001e918cd995d1c86');

  static final List<int> sivKey128 = _h(
      'fffefdfcfbfaf9f8f7f6f5f4f3f2f1f0f0f1f2f3f4f5f6f7f8f9fafbfcfdfeff');
  static final List<int> sivAd = _h(
      '101112131415161718191a1b1c1d1e1f2021222324252627');
  static final List<int> sivPlaintext = _h('112233445566778899aabbccddee');
  static final List<int> sivOutput = _h(
      '85632d07c6e8f37f950acd320a2ecc9340c02b9690c4dc04daef7f6afe5c');
  // RFC 5297 A.1 published S2V intermediates.
  static final List<int> sivCmacZero =
      _h('0e04dfafc1efbf040140582859bf073a');
  static final List<int> sivDouble =
      _h('1c09bf5f83df7e080280b050b37e0e74');
  static final List<int> sivCmacAd =
      _h('f1f922b7f5193ce64ff80cb47d93f23b');
  static final List<int> sivXor =
      _h('edf09de876c642ee4d78bce4ceedfc4f');
  static final List<int> sivDouble2 =
      _h('dbe13bd0ed8c85dc9af179c99ddbf819');
  static final List<int> sivXor2 =
      _h('cac30894b8eaf254035bc20540357819');

  static final hkdfIkm = List<int>.generate(32, (i) => i + 1);
  static final List<int> hkdfOkm = _h(
      'a259f029453147070660a67ad457d952a7b7256fe7226be64e7312934d63bcdb'
      'df6574bd278d231b12dbbd9b18df2dfddd4135a157ba46ba2df58c97add7a3f7');
}

List<int> _h(String hex) => List<int>.generate(
    hex.length ~/ 2,
    (i) => int.parse(hex.substring(i * 2, i * 2 + 2), radix: 16));

List<int> _h2b(String s) => utf8.encode(s);

void main() {
  group('PBKDF2-HMAC-SHA256 (RFC 2898)', () {
    final password = _h2b('password');
    final salt = _h2b('salt');
    test('iteration count 1200', () {
      expect(
        NoteCrypto.pbkdf2HmacSha256(password, salt, 1200, 64),
        _h('b81bbf129aec8d6cec144d20a798a2f6a7bc047bddf4bf4c6ccf92abad'
           '2b2bbd509fa5832d3f1b7ac2dd987af6051d0d3b4dfdc8f80408e12cb7'
           '4e8ed26a0a90'),
      );
    });
    test('iteration count 2000', () {
      expect(
        NoteCrypto.pbkdf2HmacSha256(password, salt, 2000, 64),
        _h('9209a0c90243e88b89488f99cd7ea010c244cc7a9d4bf65c157f2d8f64'
           '2eb952fa659c2fdfabfaee3f0707944cbd541310c97cda914ae7845fa1'
           '8539d47e7849'),
      );
    });
    test('iteration count 4096 (multi-block output)', () {
      expect(
        NoteCrypto.pbkdf2HmacSha256(password, salt, 4096, 64),
        _h('c5e478d59288c841aa530db6845c4c8d962893a001ce4e11a4963873aa'
           '98134af7ad98c1b458ce3fd74ca35beba3cda7b8d1038d6a87071b918f'
           '837405f3fe77'),
      );
    });
  });

  group('HKDF-SHA256 (RFC 5869, empty-salt convention)', () {
    test('matches Python hmac oracle', () {
      expect(
        NoteCrypto.hkdfSha256(Vectors.hkdfIkm, NoteCrypto.kSivHkdfInfo, 64),
        Vectors.hkdfOkm,
      );
    });
    test('different info produces different output', () {
      expect(
        NoteCrypto.hkdfSha256(Vectors.hkdfIkm, 'other-info', 64),
        isNot(Vectors.hkdfOkm),
      );
    });
  });

  group('Password key derivation', () {
    test('v1 legacy key is a single SHA-256 of password+salt', () {
      expect(
        NoteCrypto.deriveLegacyPasswordKey('pw', 'salt').bytes,
        sha256.convert(utf8.encode('pw' 'salt')).bytes,
      );
    });
    test('v2 key is 32 bytes, deterministic, and password-sensitive', () {
      final a = NoteCrypto.derivePasswordKey('pw', 'salt');
      final b = NoteCrypto.derivePasswordKey('pw', 'salt');
      final c = NoteCrypto.derivePasswordKey('different', 'salt');
      expect(a.bytes.length, 32);
      expect(a.bytes, b.bytes);
      expect(a.bytes, isNot(c.bytes));
    });
  });

  group('AES-SIV (RFC 5297)', () {
    final siv = SivCipher(Key(Uint8List.fromList(Vectors.sivKey128)));

    test('RFC 5297 A.1 known-answer (deterministic output)', () {
      expect(
        siv
            .encrypt(Vectors.sivPlaintext, associatedData: Vectors.sivAd)
            .bytes,
        Vectors.sivOutput,
      );
    });

    test('S2V intermediates match the published RFC trace', () {
      // Re-derive the S2V intermediates the same way the implementation
      // does, and compare each to the values printed in RFC 5297 A.1.
      // (The RFC's doubling is GF(2^128) field multiplication on the
      // big-endian block — NOT the RFC 4493 CMAC doubling.)
      Uint8List dblField(List<int> b) {
        final out = Uint8List(16);
        for (var i = 0; i < 15; ++i) {
          out[i] = (b[i] << 1) | (b[i + 1] >> 7);
        }
        out[15] = b[15] << 1;
        if ((b[0] & 0x80) != 0) out[15] ^= 0x87;
        return out;
      }

      // CMAC under K1 (the first 16 bytes of the SIV key), via
      // pointycastle (independent of the production code path only in
      // that it is the same library; the values are cross-checked
      // against the RFC-published intermediates below).
      Uint8List cmac(List<int> m) {
        final mac = CMac.fromCipher(AESEngine())
          ..init(KeyParameter(Uint8List.sublistView(
              Uint8List.fromList(Vectors.sivKey128), 0, 16)));
        return mac.process(Uint8List.fromList(m));
      }

      expect(cmac(List.filled(16, 0)), Vectors.sivCmacZero);

      final d1 = dblField(Vectors.sivCmacZero);
      expect(d1, Vectors.sivDouble);

      final adMac = cmac(Vectors.sivAd);
      expect(adMac, Vectors.sivCmacAd);

      final x = Uint8List(16);
      for (var i = 0; i < 16; ++i) {
        x[i] = d1[i] ^ adMac[i];
      }
      expect(x, Vectors.sivXor);

      final d2 = dblField(x);
      expect(d2, Vectors.sivDouble2);

      final pad = Uint8List(16)
        ..setRange(0, Vectors.sivPlaintext.length, Vectors.sivPlaintext)
        ..[Vectors.sivPlaintext.length] = 0x80;
      final x2 = Uint8List(16);
      for (var i = 0; i < 16; ++i) {
        x2[i] = d2[i] ^ pad[i];
      }
      expect(x2, Vectors.sivXor2);
      expect(cmac(x2),
          Uint8List.sublistView(Uint8List.fromList(Vectors.sivOutput), 0, 16));
    });

    test('decrypt roundtrip', () {
      final token =
          siv.encrypt(Vectors.sivPlaintext, associatedData: Vectors.sivAd);
      expect(
        siv.decrypt(token.bytes, associatedData: Vectors.sivAd),
        Vectors.sivPlaintext,
      );
    });

    test('tampered token fails authentication', () {
      final token =
          siv.encrypt(Vectors.sivPlaintext, associatedData: Vectors.sivAd);
      final tampered = Uint8List.fromList(token.bytes)
        ..[0] ^= 0x01;
      expect(
        () => siv.decrypt(tampered, associatedData: Vectors.sivAd),
        throwsFormatException,
      );
    });

    test('tampered associated data fails authentication', () {
      final token =
          siv.encrypt(Vectors.sivPlaintext, associatedData: Vectors.sivAd);
      expect(
        () => siv.decrypt(
            token.bytes,
            associatedData: Vectors.sivAd.map((b) => b ^ 1).toList()),
        throwsFormatException,
      );
    });

    test('empty plaintext (token is the 16-byte V)', () {
      final token = siv.encrypt([], associatedData: Vectors.sivAd);
      expect(token.bytes.length, 16);
      expect(siv.decrypt(token.bytes, associatedData: Vectors.sivAd), []);
    });
  });

  group('AES-256-GCM (v2 file format)', () {
    test('known-answer: matches Node.js/OpenSSL ciphertext+tag', () {
      final out = NoteCrypto.gcmEncrypt(
        Key(Uint8List.fromList(Vectors.gcmKey)),
        Vectors.gcmNonce,
        Vectors.gcmPlaintext,
      );
      expect(out, [...Vectors.gcmCiphertext, ...Vectors.gcmTag]);
    });

    test('context decryptFile accepts the same bytes (magic || nonce || ct||tag)',
        () {
      final ctx = NoteCryptoContext(
        dataKey: Key(Uint8List.fromList(Vectors.gcmKey)),
        password: 'pw',
        salt: 'salt',
      );
      final v2File = Uint8List.fromList([
        ...NoteCrypto.kMagic,
        ...Vectors.gcmNonce,
        ...Vectors.gcmCiphertext,
        ...Vectors.gcmTag,
      ]);
      expect(ctx.isV2File(v2File), isTrue);
      expect(
        ctx.decryptFile(v2File, legacyIsJson: false),
        Vectors.gcmPlaintext,
      );
    });

    test('v2 roundtrip: fresh nonce per file, empty plaintext supported', () {
      final ctx = NoteCryptoContext(
        dataKey: Key.fromSecureRandom(32),
        password: 'pw',
        salt: 'salt',
      );
      final pt = Uint8List.fromList(List.generate(1000, (i) => i % 256));
      final c1 = ctx.encryptFile(pt);
      final c2 = ctx.encryptFile(pt);
      expect(ctx.isV2File(c1), isTrue);
      // Same plaintext, different random nonces -> different ciphertext.
      expect(c1, isNot(c2));
      expect(ctx.decryptFile(c1, legacyIsJson: false), pt);
      expect(ctx.decryptFile(c2, legacyIsJson: false), pt);

      final empty = ctx.encryptFile(Uint8List(0));
      expect(empty.sublist(0, 4), NoteCrypto.kMagic);
      expect(ctx.decryptFile(empty, legacyIsJson: false), isEmpty);
    });

    test('tampered GCM tag is rejected', () {
      final ctx = NoteCryptoContext(
        dataKey: Key.fromSecureRandom(32),
        password: 'pw',
        salt: 'salt',
      );
      final c = ctx.encryptFile(Uint8List.fromList(List.filled(100, 7)));
      c[c.length - 1] ^= 0x01; // corrupt the tag
      expect(() => ctx.decryptFile(c, legacyIsJson: false), throwsA(anything));
    });

    test('corrupted v2 file on a v2-only account throws (no silent fallback)',
        () {
      final ctx = NoteCryptoContext(
        dataKey: Key.fromSecureRandom(32),
        password: 'pw',
        salt: 'salt',
      );
      final c = ctx.encryptFile(Uint8List.fromList(List.filled(100, 7)));
      c[c.length - 1] ^= 0x01;
      // legacyIv is null -> the legacy fallback is impossible; it must
      // throw rather than return garbage.
      expect(() => ctx.decryptFile(c, legacyIsJson: false), throwsA(anything));
      expect(() => ctx.decryptFile(c, legacyIsJson: true), throwsA(anything));
    });
  });

  group('v1 legacy format (AES-256-CTR, fixed IV — read-only compat)', () {
    test('known-answer: matches Node.js/OpenSSL CTR vector', () {
      final key = Key(Uint8List.fromList(Vectors.ctrKey));
      final iv = IV(Uint8List.fromList(Vectors.ctrIv));
      expect(
        NoteCrypto.legacyDecrypt(key, iv, Vectors.ctrCiphertext),
        Vectors.ctrPlaintext,
      );
      // The v1 client PKCS7-padded the plaintext before CTR, so
      // re-encrypting reproduces the exact ciphertext.
      expect(
        NoteCrypto.legacyEncrypt(key, iv, Vectors.ctrPlaintext),
        Vectors.ctrCiphertext,
      );
    });

    test('context.decryptFile reads v1 binary and v1 JSON (base64) files', () {
      const password = 'pw';
      const salt = 'salt';
      final legacyKey = NoteCrypto.deriveLegacyPasswordKey(password, salt);
      final iv = IV.fromSecureRandom(16);
      final ctx = NoteCryptoContext(
        dataKey: Key.fromSecureRandom(32),
        password: password,
        salt: salt,
        legacyIv: iv,
      );
      final pt = Uint8List.fromList(List.generate(232, (i) => (i * 7) % 256));

      // v1 binary file: raw CTR ciphertext.
      final v1bin = NoteCrypto.legacyEncrypt(legacyKey, iv, pt);
      expect(ctx.decryptFile(v1bin, legacyIsJson: false), pt);

      // v1 JSON note: the server file is the base64 TEXT of the ciphertext.
      final v1json = Uint8List.fromList(
        utf8.encode(base64.encode(v1bin)),
      );
      expect(ctx.decryptFile(v1json, legacyIsJson: true), pt);
    });
  });

  group('Data key wrapping (server config)', () {
    const password = 'pw';
    const salt = 'salt';

    test('v2 wrap/unwrap roundtrip', () {
      final dataKey = Key.fromSecureRandom(32);
      final wrapped = NoteCrypto.wrapDataKey(dataKey, password, salt);
      // v2 wrapped keys carry the magic header.
      expect(
        NoteCrypto.hasMagic(Uint8List.fromList(base64.decode(wrapped))),
        isTrue,
      );
      expect(
        NoteCrypto
            .unwrapDataKey(wrapped, password: password, salt: salt)
            .bytes,
        dataKey.bytes,
      );
    });

    test('wrong password fails to unwrap (v2)', () {
      final wrapped =
          NoteCrypto.wrapDataKey(Key.fromSecureRandom(32), password, salt);
      expect(
        () => NoteCrypto.unwrapDataKey(wrapped,
            password: 'wrong', salt: salt),
        throwsA(isA<DataKeyUnwrapFailure>()),
      );
    });

    test('v1 config key format unwraps (exact v1 shape)', () {
      final dataKey = Key.fromSecureRandom(32);
      final iv = IV.fromSecureRandom(16);
      final legacyKey = NoteCrypto.deriveLegacyPasswordKey(password, salt);
      // v1: config['key'] = base64( CTR(PKCS7( utf8(dataKey.base64) )) ).
      final v1Wrapped = base64.encode(NoteCrypto.legacyEncrypt(
        legacyKey,
        iv,
        utf8.encode(dataKey.base64),
      ));
      expect(
        NoteCrypto
            .unwrapDataKey(v1Wrapped,
                password: password, salt: salt, legacyIv: iv)
            .bytes,
        dataKey.bytes,
      );
      expect(
        () => NoteCrypto.unwrapDataKey(v1Wrapped,
            password: 'wrong', salt: salt, legacyIv: iv),
        throwsA(isA<DataKeyUnwrapFailure>()),
      );
    });

    test('v1 without IV, and corrupted values, fail cleanly', () {
      // 'aGVsbG8=' decodes to 'hello' (no magic header, no IV supplied).
      expect(
        () => NoteCrypto.unwrapDataKey('aGVsbG8=',
            password: password, salt: salt),
        throwsA(isA<DataKeyUnwrapFailure>()),
      );
      expect(
        () => NoteCrypto.unwrapDataKey('!!!not-base64!!!',
            password: password, salt: salt),
        throwsA(isA<DataKeyUnwrapFailure>()),
      );
    });
  });

  group('Magic-byte collision (v1 files that look like v2)', () {
    test('v1 JSON file whose base64 text starts with the v2 magic still '
        'decrypts via the fallback path', () {
      const password = 'pw';
      const salt = 'salt';
      final legacyKey = NoteCrypto.deriveLegacyPasswordKey(password, salt);
      final iv = IV.fromSecureRandom(16);
      final ctx = NoteCryptoContext(
        dataKey: Key.fromSecureRandom(32),
        password: password,
        salt: salt,
        legacyIv: iv,
      );

      // The base64 text 'SBR2' begins with the bytes 0x48 0x14 0x76.
      final target3 = [0x48, 0x14, 0x76];

      // The first CTR keystream block is E(IV), so we can choose the
      // plaintext so that C1 = keystream XOR P1 starts with the magic.
      final aes = AESEngine()..init(true, KeyParameter(legacyKey.bytes));
      final keystream1 = Uint8List(16);
      aes.processBlock(Uint8List.fromList(iv.bytes), 0, keystream1, 0);
      final p1 = Uint8List(16);
      for (var i = 0; i < 3; ++i) {
        p1[i] = keystream1[i] ^ target3[i];
      }
      for (var i = 3; i < 16; ++i) {
        p1[i] = i;
      }
      final p2 = Uint8List(16)..fillRange(0, 16, 16); // PKCS7 block
      final pt = Uint8List.fromList([...p1, ...p2]);

      final v1bin = NoteCrypto.legacyEncrypt(legacyKey, iv, pt);
      final serverBytes =
          Uint8List.fromList(utf8.encode(base64.encode(v1bin)));

      // Test precondition: the collision must actually exist.
      expect(utf8.decode(serverBytes).startsWith('SBR2'), isTrue,
          reason: 'v1 file must start with the v2 magic characters');

      // Without the GCM-failure fallback this would throw.
      expect(ctx.decryptFile(serverBytes, legacyIsJson: true), pt);
    });
  });

  group('File name tokens (v2 AES-SIV, v1 CTR fallback)', () {
    const password = 'pw';
    const salt = 'salt';
    final legacyKey = NoteCrypto.deriveLegacyPasswordKey(password, salt);
    final iv = IV.fromSecureRandom(16);
    final ctx = NoteCryptoContext(
      dataKey: Key.fromSecureRandom(32),
      password: password,
      salt: salt,
      legacyIv: iv,
    );
    final v2Only = NoteCryptoContext(
      dataKey: Key.fromSecureRandom(32),
      password: password,
      salt: salt,
    );

    test('deterministic, reversible, path-sensitive', () {
      final paths = [
        '/a/b.sbn2',
        '/x.sbn2',
        '/0123456789abcde', // exactly 16 bytes (S2V Sn >= 16 branch)
        '/0123456789abcdef', // 17 bytes (S2V Sn > 16 branch)
        '/deep/nested/note folder/file.sbn2',
      ];
      for (final path in paths) {
        final t1 = ctx.encryptPathName(path);
        final t2 = ctx.encryptPathName(path);
        expect(t1, t2, reason: 'token for $path must be deterministic');
        expect(ctx.decryptPathName(t1), path);
        expect(ctx.decryptPathNameAny(t1), path);
      }
      expect(ctx.encryptPathName('/a'), isNot(ctx.encryptPathName('/ab')));
      expect(ctx.encryptPathName('/a/b.sbn2'),
          isNot(ctx.encryptPathName('/a/c.sbn2')));
    });

    test('non-path plaintext is rejected on decrypt', () {
      // A SIV token whose plaintext does not start with '/' must not be
      // accepted as a file name, even though it authenticates fine.
      expect(ctx.decryptPathName(ctx.encryptPathName('no-leading-slash')),
          isNull);
      expect(ctx.decryptPathName(ctx.encryptPathName('')), isNull);
    });

    test('tampered or garbage tokens are rejected', () {
      final token = ctx.encryptPathName('/a/b.sbn2');
      final tampered = Uint8List.fromList(Encrypted.fromBase16(token).bytes)
        ..[5] ^= 0xff;
      expect(ctx.decryptPathName(Encrypted(tampered).base16), isNull);

      final garbage =
          Encrypted(Uint8List.fromList(List.filled(32, 0xab))).base16;
      expect(ctx.decryptPathName(garbage), isNull);
      expect(ctx.decryptPathName('deadbeef'), isNull);
    });

    test('v1 (legacy CTR) names still decrypt; they are not mistaken for v2',
        () {
      const path = '/legacy/note.sbn2';
      final v1Name =
          Encrypted(NoteCrypto.legacyEncrypt(
            legacyKey,
            iv,
            utf8.encode(path),
          )).base16;
      expect(ctx.legacyPathName(v1Name), path);
      expect(ctx.decryptPathName(v1Name), isNull,
          reason: 'a v1 name must not be mistaken for a v2 token');
      expect(ctx.decryptPathNameAny(v1Name), path);

      // A v1 name whose plaintext does not start with '/' is rejected.
      final bad = Encrypted(NoteCrypto.legacyEncrypt(
        legacyKey,
        iv,
        utf8.encode('bad'),
      )).base16;
      expect(ctx.legacyPathName(bad), isNull);
    });

    test('v2-only account: v1 names are not decryptable, v2 still works', () {
      final v1Name = Encrypted(NoteCrypto.legacyEncrypt(
        legacyKey,
        iv,
        utf8.encode('/legacy.sbn2'),
      )).base16;
      expect(v2Only.legacyPathName(v1Name), isNull);
      expect(v2Only.decryptPathNameAny(v1Name), isNull);

      final t = v2Only.encryptPathName('/n.sbn2');
      expect(v2Only.decryptPathNameAny(t), '/n.sbn2');
    });
  });
}
