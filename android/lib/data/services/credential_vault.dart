import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class CredentialVault {
  final _storage = const FlutterSecureStorage();

  Future<void> setPassword(String serverId, String password) =>
      _storage.write(key: 'srv_${serverId}_pw', value: password);
  Future<String?> getPassword(String serverId) =>
      _storage.read(key: 'srv_${serverId}_pw');

  Future<void> setPrivateKey(String serverId, String pem) =>
      _storage.write(key: 'srv_${serverId}_key', value: pem);
  Future<String?> getPrivateKey(String serverId) =>
      _storage.read(key: 'srv_${serverId}_key');

  Future<void> setPassphrase(String serverId, String passphrase) =>
      _storage.write(key: 'srv_${serverId}_pass', value: passphrase);
  Future<String?> getPassphrase(String serverId) =>
      _storage.read(key: 'srv_${serverId}_pass');

  Future<void> setVncPassword(String serverId, String vncPassword) =>
      _storage.write(key: 'srv_${serverId}_vnc_pw', value: vncPassword);
  Future<String?> getVncPassword(String serverId) =>
      _storage.read(key: 'srv_${serverId}_vnc_pw');

  Future<void> setVncPort(String serverId, int port) =>
      _storage.write(key: 'srv_${serverId}_vnc_port', value: port.toString());
  Future<int?> getVncPort(String serverId) async {
    final str = await _storage.read(key: 'srv_${serverId}_vnc_port');
    return str != null ? int.tryParse(str) : null;
  }

  /// Pinned SSH host key fingerprints ("type:fp,type:fp"), used for
  /// trust-on-first-use host verification (MITM protection).
  Future<String?> getHostFingerprints(String serverId) =>
      _storage.read(key: 'srv_${serverId}_hostfp');

  Future<void> setHostFingerprints(String serverId, String value) =>
      _storage.write(key: 'srv_${serverId}_hostfp', value: value);

  Future<void> deleteAll(String serverId) async {
    await _storage.delete(key: 'srv_${serverId}_pw');
    await _storage.delete(key: 'srv_${serverId}_key');
    await _storage.delete(key: 'srv_${serverId}_pass');
    await _storage.delete(key: 'srv_${serverId}_vnc_pw');
    await _storage.delete(key: 'srv_${serverId}_vnc_port');
    await _storage.delete(key: 'srv_${serverId}_hostfp');
  }
}
