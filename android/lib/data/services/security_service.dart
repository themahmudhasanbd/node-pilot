import 'dart:convert';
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

  Future<void> setPinCode(String pin) async {
    final hash = sha256.convert(utf8.encode(pin)).toString();
    await _storage.write(key: _kPinHash, value: hash);
  }

  Future<bool> verifyPinCode(String pin) async {
    final savedHash = await _storage.read(key: _kPinHash);
    if (savedHash == null) return false;
    final inputHash = sha256.convert(utf8.encode(pin)).toString();
    return savedHash == inputHash;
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
