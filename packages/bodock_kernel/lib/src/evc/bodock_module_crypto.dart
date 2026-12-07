import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// Authenticated encryption/decryption for Bo-dock `.evc` module bytecode (`.bdec`).
///
/// Binary envelope format:
///   [0..3]   Magic bytes: `BDEC` (0x42, 0x44, 0x45, 0x43)
///   [4]      Format version: `1`
///   [5..20]  16-byte random nonce
///   [21..52] 32-byte HMAC-SHA256 authentication tag over (header + nonce + moduleId + ciphertext)
///   [53..]   CTR-mode SHA-256 keystream ciphertext
///
/// Pure Dart (zero native FFI dependency) so it works identically across
/// Windows, Android, macOS, Linux, Web, and the Node.js Mac packager CLI.
class BodockModuleCrypto {
  static const List<int> magic = <int>[0x42, 0x44, 0x45, 0x43]; // 'BDEC'
  static const int formatVersion = 1;
  static const int nonceLength = 16;
  static const int tagLength = 32;
  static const int headerLength = 4 + 1 + nonceLength + tagLength; // 53 bytes

  /// Default built-in key material (can be overridden at compile time via
  /// `--dart-define=BODOCK_MODULE_KEY=...`).
  static const String defaultMasterKey = String.fromEnvironment(
    'BODOCK_MODULE_KEY',
    defaultValue: 'bodock-vnext-evc-shield-2026-hiJiwho-microkernel-key',
  );

  /// Returns true if [bytes] begins with the `BDEC` encrypted envelope header.
  static bool isEncryptedEnvelope(Uint8List bytes) {
    if (bytes.length < headerLength) return false;
    return bytes[0] == magic[0] &&
        bytes[1] == magic[1] &&
        bytes[2] == magic[2] &&
        bytes[3] == magic[3] &&
        bytes[4] == formatVersion;
  }

  /// Computes lowercase hex SHA-256 digest of [bytes].
  static String sha256Hex(Uint8List bytes) => sha256.convert(bytes).toString();

  /// Encrypts raw `.evc` [plaintext] for [moduleId] into an authenticated `.bdec` envelope.
  static Uint8List encrypt({
    required Uint8List plaintext,
    required String moduleId,
    String? masterKey,
    Uint8List? nonceOverride,
  }) {
    final key = masterKey ?? defaultMasterKey;
    final nonce = nonceOverride ?? _randomBytes(nonceLength);
    if (nonce.length != nonceLength) {
      throw ArgumentError('Nonce must be exactly $nonceLength bytes.');
    }

    final encKey = _deriveSubkey(key, moduleId, nonce, 'enc');
    final macKey = _deriveSubkey(key, moduleId, nonce, 'mac');

    final ciphertext = _xorKeystream(plaintext, encKey, nonce);
    final tag = _computeTag(macKey, nonce, moduleId, ciphertext);

    final out = Uint8List(headerLength + ciphertext.length);
    out.setRange(0, 4, magic);
    out[4] = formatVersion;
    out.setRange(5, 5 + nonceLength, nonce);
    out.setRange(5 + nonceLength, headerLength, tag);
    out.setRange(headerLength, out.length, ciphertext);
    return out;
  }

  /// Verifies HMAC-SHA256 integrity tag and decrypts a `.bdec` [envelope] for [moduleId].
  /// Throws [FormatException] if the header is invalid or tampered with.
  static Uint8List decrypt({
    required Uint8List envelope,
    required String moduleId,
    String? masterKey,
  }) {
    if (!isEncryptedEnvelope(envelope)) {
      throw const FormatException('Invalid BDEC encrypted module header.');
    }
    final key = masterKey ?? defaultMasterKey;
    final nonce = Uint8List.sublistView(envelope, 5, 5 + nonceLength);
    final storedTag = Uint8List.sublistView(
      envelope,
      5 + nonceLength,
      headerLength,
    );
    final ciphertext = Uint8List.sublistView(envelope, headerLength);

    final encKey = _deriveSubkey(key, moduleId, nonce, 'enc');
    final macKey = _deriveSubkey(key, moduleId, nonce, 'mac');

    final expectedTag = _computeTag(macKey, nonce, moduleId, ciphertext);
    if (!_constantTimeEquals(storedTag, expectedTag)) {
      throw FormatException(
        'BDEC integrity check failed for module "$moduleId" (tampered or wrong key).',
      );
    }

    return _xorKeystream(ciphertext, encKey, nonce);
  }

  static Uint8List _deriveSubkey(
    String masterKey,
    String moduleId,
    Uint8List nonce,
    String purpose,
  ) {
    final hmac = Hmac(sha256, utf8.encode(masterKey));
    final input = BytesBuilder(copy: false)
      ..add(utf8.encode('bodock:$purpose:$moduleId:'))
      ..add(nonce);
    return Uint8List.fromList(hmac.convert(input.toBytes()).bytes);
  }

  static Uint8List _computeTag(
    Uint8List macKey,
    Uint8List nonce,
    String moduleId,
    Uint8List ciphertext,
  ) {
    final hmac = Hmac(sha256, macKey);
    final input = BytesBuilder(copy: false)
      ..add(magic)
      ..addByte(formatVersion)
      ..add(nonce)
      ..add(utf8.encode(moduleId))
      ..add(ciphertext);
    return Uint8List.fromList(hmac.convert(input.toBytes()).bytes);
  }

  static Uint8List _xorKeystream(
    Uint8List data,
    Uint8List encKey,
    Uint8List nonce,
  ) {
    final out = Uint8List(data.length);
    final hmac = Hmac(sha256, encKey);
    var offset = 0;
    var counter = 0;
    final counterBytes = Uint8List(4);
    final counterView = ByteData.sublistView(counterBytes);

    while (offset < data.length) {
      counterView.setUint32(0, counter, Endian.big);
      final blockInput = BytesBuilder(copy: false)
        ..add(nonce)
        ..add(counterBytes);
      final keystream = hmac.convert(blockInput.toBytes()).bytes;
      final chunk = (data.length - offset) < keystream.length
          ? (data.length - offset)
          : keystream.length;
      for (var i = 0; i < chunk; i++) {
        out[offset + i] = data[offset + i] ^ keystream[i];
      }
      offset += chunk;
      counter++;
    }
    return out;
  }

  static Uint8List _randomBytes(int length) {
    final rng = Random.secure();
    return Uint8List.fromList(List<int>.generate(length, (_) => rng.nextInt(256)));
  }

  static bool _constantTimeEquals(Uint8List a, Uint8List b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a[i] ^ b[i];
    }
    return diff == 0;
  }
}
