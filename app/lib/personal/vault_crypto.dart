import 'dart:convert';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as legacy;
import 'package:webcrypto/webcrypto.dart';

/// End-to-end encryption for the document vault and encrypted backups. Everything is encrypted on the
/// device with a key derived from a passphrase that never leaves it; the server only ever stores ciphertext.
///
/// Current format (v2), all through BoringSSL (Android, iOS, desktop) or the browser's Web Crypto (web):
/// - Key: PBKDF2-HMAC-SHA256, 600,000 iterations (OWASP 2023), 16-byte random salt per vault or backup,
///   → a 256-bit AES key. The passphrase and the key never leave the device.
/// - Cipher: AES-256-GCM (authenticated encryption), a fresh random 96-bit nonce for every item,
///   128-bit tag. The 3-byte header is bound in as additional data, so it can't be swapped either.
/// - Layout: "SV2" | nonce (12) | ciphertext | tag (16). A wrong passphrase or any changed byte fails the
///   tag check, and nothing is returned.
///
/// Older vaults (v1: HMAC-SHA256 in counter mode + encrypt-then-MAC, 150,000 PBKDF2 rounds) can still be
/// opened, and are re-encrypted to v2 on first unlock.

const kdfRounds = 600000;
const _v2 = [0x53, 0x56, 0x32]; // "SV2"
const _v1 = [0x53, 0x56, 0x31]; // "SV1"
const legacyRounds = 150000;

final _rng = Random.secure();

/// Cryptographically secure random bytes.
Uint8List randomBytes(int n) {
  final out = Uint8List(n);
  fillRandomBytes(out);
  return out;
}

class VaultException implements Exception {
  const VaultException(this.message);
  final String message;
  @override
  String toString() => message;
}

class VaultKey {
  VaultKey._(this._aes, this._legacy);
  final AesGcmSecretKey? _aes;
  final _LegacyKey? _legacy;

  /// The current (v2) key for [passphrase] and [salt].
  static Future<VaultKey> derive(String passphrase, List<int> salt, {int rounds = kdfRounds}) async {
    if (salt.length < 16) throw const VaultException('The salt is too short.');
    final pbkdf2 = await Pbkdf2SecretKey.importRawKey(utf8.encode(passphrase));
    final bits = await pbkdf2.deriveBits(256, Hash.sha256, salt, rounds);
    return VaultKey._(await AesGcmSecretKey.importRawKey(bits), null);
  }

  /// A key that opens items made with the original (v1) format, for upgrading old vaults.
  static Future<VaultKey> deriveLegacy(String passphrase, List<int> salt) async {
    final bytes = await Isolate.run(() => _pbkdf2Legacy(utf8.encode(passphrase), salt, legacyRounds, 64));
    return VaultKey._(null, _LegacyKey(bytes.sublist(0, 32), bytes.sublist(32)));
  }

  bool get isLegacy => _aes == null;

  Future<Uint8List> seal(Uint8List plain) async {
    final aes = _aes;
    if (aes == null) throw const VaultException('Upgrade the vault before adding to it.');
    final nonce = randomBytes(12);
    final ct = await aes.encryptBytes(plain, nonce, additionalData: _v2, tagLength: 128);
    final out = Uint8List(3 + 12 + ct.length)
      ..setAll(0, _v2)
      ..setAll(3, nonce)
      ..setAll(15, ct);
    return out;
  }

  Future<Uint8List> open(Uint8List box) async {
    if (_starts(box, _v2)) {
      final aes = _aes;
      if (aes == null || box.length < 3 + 12 + 16) throw const VaultException('Wrong passphrase, or the item was changed.');
      try {
        return await aes.decryptBytes(Uint8List.sublistView(box, 15), Uint8List.sublistView(box, 3, 15), additionalData: _v2, tagLength: 128);
      } catch (_) {
        throw const VaultException('Wrong passphrase, or the item was changed.');
      }
    }
    if (_starts(box, _v1)) {
      final l = _legacy;
      if (l == null) throw const VaultException('This item uses the old format. Unlock the vault to upgrade it.');
      final e = l.enc, m = l.mac;
      return box.length > 64 * 1024 ? Isolate.run(() => _decryptLegacy(e, m, box)) : _decryptLegacy(e, m, box);
    }
    throw const VaultException('This item is not in a format the vault understands.');
  }

  Future<String> sealText(Map<String, dynamic> json) async => base64Encode(await seal(Uint8List.fromList(utf8.encode(jsonEncode(json)))));

  Future<Map<String, dynamic>> openText(String b64) async => (jsonDecode(utf8.decode(await open(base64Decode(b64)))) as Map).cast<String, dynamic>();
}

/// Which format an item is in: 2, 1, or 0 for unknown.
int formatOf(Uint8List box) => _starts(box, _v2) ? 2 : _starts(box, _v1) ? 1 : 0;
int formatOfText(String b64) {
  try {
    return formatOf(base64Decode(b64));
  } catch (_) {
    return 0;
  }
}

bool _starts(Uint8List b, List<int> magic) => b.length >= 3 && b[0] == magic[0] && b[1] == magic[1] && b[2] == magic[2];

// ---- v1, kept only to read and upgrade old vaults ------------------------------------------------------

class _LegacyKey {
  _LegacyKey(this.enc, this.mac);
  final List<int> enc, mac;
}

Uint8List _pbkdf2Legacy(List<int> password, List<int> salt, int rounds, int length) {
  final hmac = legacy.Hmac(legacy.sha256, password);
  final out = BytesBuilder();
  for (var block = 1; out.length < length; block++) {
    var u = hmac.convert([...salt, block >> 24 & 0xff, block >> 16 & 0xff, block >> 8 & 0xff, block & 0xff]).bytes;
    final t = Uint8List.fromList(u);
    for (var i = 1; i < rounds; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    out.add(t);
  }
  return Uint8List.fromList(out.toBytes().sublist(0, length));
}

Uint8List _decryptLegacy(List<int> enc, List<int> mac, Uint8List box) {
  if (box.length < 3 + 16 + 32) throw const VaultException('This item is damaged.');
  final body = Uint8List.sublistView(box, 0, box.length - 32);
  final tag = Uint8List.sublistView(box, box.length - 32);
  final expected = legacy.Hmac(legacy.sha256, mac).convert(body).bytes;
  var diff = 0;
  for (var i = 0; i < 32; i++) {
    diff |= expected[i] ^ tag[i];
  }
  if (diff != 0) throw const VaultException('Wrong passphrase, or the item was changed.');
  final nonce = Uint8List.sublistView(box, 3, 19);
  final data = Uint8List.sublistView(box, 19, box.length - 32);
  final h = legacy.Hmac(legacy.sha256, enc);
  final out = Uint8List(data.length);
  final input = Uint8List(nonce.length + 8)..setAll(0, nonce);
  for (var block = 0, off = 0; off < data.length; block++, off += 32) {
    var c = block;
    for (var i = 7; i >= 0; i--) {
      input[nonce.length + i] = c & 0xff;
      c >>= 8;
    }
    final ks = h.convert(input).bytes;
    final n = min(32, data.length - off);
    for (var i = 0; i < n; i++) {
      out[off + i] = data[off + i] ^ ks[i];
    }
  }
  return out;
}

/// Only for tests: makes a v1 item, to check old vaults still open.
Uint8List sealLegacyForTest(List<int> enc, List<int> mac, Uint8List plain) {
  final nonce = List<int>.generate(16, (_) => _rng.nextInt(256));
  final ks = _decryptLegacyKeystream(enc, nonce, plain);
  final body = Uint8List.fromList([..._v1, ...nonce, ...ks]);
  final tag = legacy.Hmac(legacy.sha256, mac).convert(body).bytes;
  return Uint8List.fromList([...body, ...tag]);
}

Uint8List _decryptLegacyKeystream(List<int> enc, List<int> nonce, Uint8List data) {
  final h = legacy.Hmac(legacy.sha256, enc);
  final out = Uint8List(data.length);
  final input = Uint8List(nonce.length + 8)..setAll(0, nonce);
  for (var block = 0, off = 0; off < data.length; block++, off += 32) {
    var c = block;
    for (var i = 7; i >= 0; i--) {
      input[nonce.length + i] = c & 0xff;
      c >>= 8;
    }
    final ks = h.convert(input).bytes;
    final n = min(32, data.length - off);
    for (var i = 0; i < n; i++) {
      out[off + i] = data[off + i] ^ ks[i];
    }
  }
  return out;
}

/// Only for tests: the raw v1 key material for a passphrase.
Future<(List<int>, List<int>)> legacyKeyBytesForTest(String passphrase, List<int> salt) async {
  final b = await Isolate.run(() => _pbkdf2Legacy(utf8.encode(passphrase), salt, legacyRounds, 64));
  return (b.sublist(0, 32), b.sublist(32));
}
