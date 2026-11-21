import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:crypto/crypto.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:local_auth/local_auth.dart';

class SecurityService {
  final _storage = const FlutterSecureStorage();
  final _auth = LocalAuthentication();

  static const _kLockEnabled = 'sec_lock_enabled';
  static const _kBiometricEnabled = 'sec_bio_enabled';
  static const _kPinHash = 'sec_pin_hash';

  Future<bool> canCheckBiometrics() async {
    try {
      final canAuthenticateWithBiometrics = await _auth.canCheckBiometrics;
      final isDeviceSupported = await _auth.isDeviceSupported();
      return canAuthenticateWithBiometrics || isDeviceSupported;
    } catch (_) {
      return false;
    }
  }

  Future<bool> isLockEnabled() async {
    final val = await _storage.read(key: _kLockEnabled);
    return val == 'true';
  }

  Future<void> setLockEnabled(bool enabled) async {
    await _storage.write(key: _kLockEnabled, value: enabled ? 'true' : 'false');
  }

  Future<bool> isBiometricEnabled() async {
    final val = await _storage.read(key: _kBiometricEnabled);
    return val == 'true';
  }

  Future<void> setBiometricEnabled(bool enabled) async {
    await _storage.write(key: _kBiometricEnabled, value: enabled ? 'true' : 'false');
  }

  Future<bool> hasPinCode() async {
    final val = await _storage.read(key: _kPinHash);
    return val != null && val.isNotEmpty;
  }

  /// Hashes [pin] with a random salt and [iterations] rounds of SHA-256.
  ///
  /// A bare SHA-256 of a 4-6 digit PIN covers at most 1,110,000 inputs and can
  /// be brute-forced instantly if the hash leaks, so we store a salted, keyed,
  /// iterated digest instead. Format: `v2:<iters>:<saltB64>:<hashB64>`.
  Future<String> _hashPin(String pin, {int iterations = _pinIterations, String? saltB64}) async {
    final salt = saltB64 != null ? base64Decode(saltB64) : _randomSalt();
    var digest = sha256.convert(utf8.encode('nodepailot-pin|${base64Encode(salt)}|$pin'));
    for (var i = 1; i < iterations; i++) {
      digest = sha256.convert([...digest.bytes, ...utf8.encode(pin)]);
    }
    return 'v2:$iterations:${base64Encode(salt)}:${base64Encode(digest.bytes)}';
  }

  static const int _pinIterations = 10000;

  Uint8List _randomSalt() {
    final rnd = Random.secure();
    return Uint8List.fromList(List.generate(16, (_) => rnd.nextInt(256)));
  }

  Future<void> setPinCode(String pin) async {
    final hash = await _hashPin(pin);
    await _storage.write(key: _kPinHash, value: hash);
  }

  Future<bool> verifyPinCode(String pin) async {
    final savedHash = await _storage.read(key: _kPinHash);
    if (savedHash == null) return false;

    if (savedHash.startsWith('v2:')) {
      final parts = savedHash.split(':');
      if (parts.length != 4) return false;
      final iterations = int.tryParse(parts[1]) ?? _pinIterations;
      final recomputed = await _hashPin(pin, iterations: iterations, saltB64: parts[2]);
      return _constantEquals(recomputed, savedHash);
    }

    // Legacy unsalted SHA-256 (pre-0.3.6). Verify, then transparently migrate
    // to the salted format on the next save/verify success.
    final legacy = sha256.convert(utf8.encode(pin)).toString();
    if (legacy == savedHash) {
      await setPinCode(pin);
      return true;
    }
    return false;
  }

  /// Timing-safe comparison so verifying a wrong PIN takes the same time as a
  /// right one (no length/prefix early-exit signal).
  bool _constantEquals(String a, String b) {
    if (a.length != b.length) return false;
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  Future<List<BiometricType>> getAvailableBiometrics() async {
    try {
      return await _auth.getAvailableBiometrics();
    } catch (_) {
      return [];
    }
  }

  Future<bool> authenticateWithBiometrics({
    String reason = 'Authenticate to access Node Pailot',
  }) async {
    try {
      final canCheck = await canCheckBiometrics();
      if (!canCheck) return false;

      // Try strictly biometric authentication first (Fingerprint / Face ID)
      return await _auth.authenticate(
        localizedReason: reason,
        biometricOnly: true,
        persistAcrossBackgrounding: true,
      );
    } catch (_) {
      try {
        // Fallback to allow device passcode if pure biometrics failed on specific Android OEM
        return await _auth.authenticate(
          localizedReason: reason,
          biometricOnly: false,
          persistAcrossBackgrounding: true,
        );
      } catch (_) {
        return false;
      }
    }
  }
}
