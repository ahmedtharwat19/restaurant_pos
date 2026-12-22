// lib/core/license/license_crypto.dart
//
// نفس محتوى التشفير مستخدم في تطبيق restaurant_pos وأداة إدارة التراخيص.
// المفاتيح أدناه هي مفاتيح v2 التي أصدرت بها التراخيص الحالية.
// لا تُغيّر هنا وحدك: أي تغيير يجب أن يُطبّق في الأداة والتطبيق معًا،
// وسيُبطل كل ملفات .lic الصادرة ما لم تُعد توليدها.
// =========================================================================

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' show sha256;
import 'package:cryptography/cryptography.dart';

// =========================================================================
// مفاتيح v2 quorum - متوافقة مع license_admin_tool.
// للتدوير الآمن: ولّد مفاتيح جديدة في الأداة، وأعد إصدار التراخيص،
// ثم حدّث التطبيق والأداة في نفس النشر.
// =========================================================================
const List<int> _keyPart1 = [
  111, 77, 185, 112, 170, 25, 111, 160, 136, 107, 206, 94, 63, 151, 41, 175,
  123, 37, 41, 246, 184, 57, 8, 148, 164, 219, 88, 147, 220, 145, 222, 129,
];
const List<int> _keyPart2 = [
  39, 139, 73, 242, 109, 31, 191, 41, 161, 43, 114, 15, 89, 133, 83, 29, 37,
  146, 164, 240, 134, 17, 175, 55, 15, 129, 138, 36, 81, 143, 108, 173, 89,
];

List<int> _combineKeyParts() =>
    List<int>.generate(32, (i) => _keyPart1[i] ^ _keyPart2[i]);

// =========================================================================

const List<String> _planTable = [
  'demo',
  'monthly',
  'quarterly',
  'semiannual',
  'yearly',
  'lifetime',
  'custom',
];

int _planToByteStrict(String plan) {
  final i = _planTable.indexOf(plan);
  if (i == -1) {
    throw ArgumentError.value(
      plan, 'plan', 'Unknown plan. Allowed: ${_planTable.join(', ')}');
  }
  return i;
}

String _planFromByte(int b) =>
    (b >= 0 && b < _planTable.length) ? _planTable[b] : 'custom';

Uint8List _uint16(int v) =>
    Uint8List(2)..buffer.asByteData().setUint16(0, v, Endian.big);

Uint8List _int64(int v) =>
    Uint8List(8)..buffer.asByteData().setInt64(0, v, Endian.big);

int _readUint16(List<int> b, int offset) =>
    ByteData.sublistView(Uint8List.fromList(b), offset, offset + 2)
        .getUint16(0, Endian.big);

int _readInt64(List<int> b, int offset) =>
    ByteData.sublistView(Uint8List.fromList(b), offset, offset + 8)
        .getInt64(0, Endian.big);

class LicenseCrypto {
  static const int nonceLength = 12;
  static const int macLength = 16;
  static const int signatureLength = 64;
  static const int fingerprintHashLength = 32;
  static const int maxLicenseFileSize = 64 * 1024;

  static const int envelopeVersion = 2;
  static const int payloadVersion = 2;

  static final _aesAlgorithm = AesGcm.with256bits();
  static final _ed25519 = Ed25519();

  // -----------------------------------------------------------------------
  // Encode v2 payload
  // -----------------------------------------------------------------------
  static Uint8List encodePayload({
    required String customerName,
    required int maxUsers,
    required int maxDevices,
    required DateTime issuedAt,
    required DateTime? expiresAt,
    required String plan,
    required String deviceFingerprint,
    required int slotNumber,
  }) {
    if (slotNumber < 0 || slotNumber > 255) {
      throw ArgumentError('slotNumber must be in 0..255, got $slotNumber');
    }
    if (maxUsers < 0 || maxUsers > 0xFFFF) {
      throw ArgumentError('maxUsers must be in 0..65535, got $maxUsers');
    }
    if (maxDevices < 0 || maxDevices > 0xFFFF) {
      throw ArgumentError('maxDevices must be in 0..65535, got $maxDevices');
    }
    if (expiresAt != null && expiresAt.isBefore(issuedAt)) {
      throw ArgumentError('expiresAt must be after issuedAt');
    }
    final nameBytes = utf8.encode(customerName);
    if (nameBytes.length > 255) {
      throw ArgumentError(
        'customerName too long (max 255 UTF-8 bytes, got ${nameBytes.length})');
    }
    final fpHash = sha256.convert(utf8.encode(deviceFingerprint)).bytes;

    final b = BytesBuilder()
      ..addByte(payloadVersion)
      ..addByte(_planToByteStrict(plan))
      ..add(_uint16(maxUsers))
      ..add(_uint16(maxDevices))
      ..add(_int64(issuedAt.millisecondsSinceEpoch))
      ..add(_int64(expiresAt?.millisecondsSinceEpoch ?? -1))
      ..addByte(slotNumber)
      ..add(fpHash)
      ..addByte(nameBytes.length)
      ..add(nameBytes);
    return b.toBytes();
  }

  // -----------------------------------------------------------------------
  // Decode payload (v2 only)
  // -----------------------------------------------------------------------
  static Map<String, dynamic>? decodePayload(List<int> bytes) {
    try {
      const minLen =
          1 + 1 + 2 + 2 + 8 + 8 + 1 + fingerprintHashLength + 1;
      if (bytes.length < minLen) return null;

      var offset = 0;
      final version = bytes[offset++];
      if (version != payloadVersion) return null;

      final planByte = bytes[offset++];
      final maxUsers = _readUint16(bytes, offset);
      offset += 2;
      final maxDevices = _readUint16(bytes, offset);
      offset += 2;
      final issuedAtMs = _readInt64(bytes, offset);
      offset += 8;
      final expiresAtMs = _readInt64(bytes, offset);
      offset += 8;
      final slotNumber = bytes[offset++];
      final fpHash = bytes.sublist(offset, offset + fingerprintHashLength);
      offset += fingerprintHashLength;
      final nameLen = bytes[offset++];
      if (offset + nameLen > bytes.length) return null;
      final customerName = utf8.decode(
        bytes.sublist(offset, offset + nameLen));
      offset += nameLen;

      if (offset != bytes.length) return null;

      return {
        'plan': _planFromByte(planByte),
        'maxUsers': maxUsers,
        'maxDevices': maxDevices,
        'issuedAt':
          DateTime.fromMillisecondsSinceEpoch(issuedAtMs),
        'expiresAt': expiresAtMs == -1
          ? null
          : DateTime.fromMillisecondsSinceEpoch(expiresAtMs),
        'slotNumber': slotNumber,
        'deviceFingerprintHash': fpHash,
        'customerName': customerName,
      };
    } catch (_) {
      return null;
    }
  }

  // -----------------------------------------------------------------------
  // Encrypt + sign (admin tool only)
  // -----------------------------------------------------------------------
  static Future<Uint8List> encryptAndSign({
    required List<int> payloadBytes,
    required SimpleKeyPair signingKeyPair,
  }) async {
    final secretKey = SecretKey(_combineKeyParts());
    final nonce = _aesAlgorithm.newNonce();
    final secretBox = await _aesAlgorithm.encrypt(
      payloadBytes,
      secretKey: secretKey,
      nonce: nonce,
    );

    final signedPart = (BytesBuilder()
      ..addByte(envelopeVersion)
      ..add(secretBox.nonce)
      ..add(secretBox.cipherText)
      ..add(secretBox.mac.bytes))
        .toBytes();

    final signature = await _ed25519.sign(signedPart, keyPair: signingKeyPair);

    return (BytesBuilder()
      ..add(signedPart)
      ..add(signature.bytes))
        .toBytes();
  }

  // -----------------------------------------------------------------------
  // Verify + decrypt (client app)
  // -----------------------------------------------------------------------
  static Future<Map<String, dynamic>?> verifyAndDecode({
    required List<int> licenseFileBytes,
    required String publicKeyBase64Url,
  }) async {
    try {
      if (licenseFileBytes.isEmpty) return null;
      if (licenseFileBytes.length > maxLicenseFileSize) return null;

      final version = licenseFileBytes[0];
      if (version != envelopeVersion) return null;

      const minLen = 1 + nonceLength + macLength + signatureLength;
      if (licenseFileBytes.length < minLen) return null;

      final sigStart = licenseFileBytes.length - signatureLength;
      final signedPart = licenseFileBytes.sublist(0, sigStart);
      final signatureBytes = licenseFileBytes.sublist(sigStart);

      final publicKey = SimplePublicKey(
        base64Url.decode(publicKeyBase64Url),
        type: KeyPairType.ed25519,
      );

      final isValid = await _ed25519.verify(
        signedPart,
        signature: Signature(signatureBytes, publicKey: publicKey),
      );
      if (!isValid) return null;

      final sealed = signedPart.sublist(1);
      final nonce = sealed.sublist(0, nonceLength);
      final macBytes = sealed.sublist(sealed.length - macLength);
      final cipherText = sealed.sublist(nonceLength, sealed.length - macLength);

      final secretKey = SecretKey(_combineKeyParts());
      final clear = await _aesAlgorithm.decrypt(
        SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes)),
        secretKey: secretKey,
      );

      return decodePayload(clear);
    } catch (_) {
      return null;
    }
  }

  static bool fingerprintMatches(
    String currentFingerprint,
    List<int> storedHash,
  ) {
    final currentHash = sha256.convert(utf8.encode(currentFingerprint)).bytes;
    if (currentHash.length != storedHash.length) return false;
    var diff = 0;
    for (var i = 0; i < currentHash.length; i++) {
      diff |= currentHash[i] ^ storedHash[i];
    }
    return diff == 0;
  }
}
