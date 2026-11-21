import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:hive_ce_flutter/hive_flutter.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import '../vps/terminal_tab.dart' show TerminalSessionPool;

final serversProvider =
    AsyncNotifierProvider<ServersNotifier, List<ServerProfile>>(
        ServersNotifier.new);

class ServersNotifier extends AsyncNotifier<List<ServerProfile>> {
  @override
  Future<List<ServerProfile>> build() async {
    final box = Hive.box<ServerProfile>('servers');
    final list = box.values.toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    return list;
  }

  Future<void> add(
    ServerProfile profile, {
    String? password,
    String? privateKey,
    String? passphrase,
  }) async {
    final vault = ref.read(credentialVaultProvider);
    if (password != null) await vault.setPassword(profile.id, password);
    if (privateKey != null) await vault.setPrivateKey(profile.id, privateKey);
    if (passphrase != null) await vault.setPassphrase(profile.id, passphrase);
    final box = Hive.box<ServerProfile>('servers');
    await box.put(profile.id, profile);
    ref.invalidateSelf();
  }

  Future<void> updateServer(
    ServerProfile profile, {
    String? password,
    String? privateKey,
    String? passphrase,
  }) async {
    await add(profile, password: password, privateKey: privateKey, passphrase: passphrase);
  }

  void refresh() => ref.invalidateSelf();

  Future<void> delete(String id) async {
    final vault = ref.read(credentialVaultProvider);
    await vault.deleteAll(id);
    // Tear down everything still holding the server open: the pooled SSH
    // connection and any pooled terminal tabs/PTY sessions would otherwise
    // keep the socket and buffers alive after the profile is gone.
    ref.read(connectionManagerProvider).disconnect(id);
    TerminalSessionPool.closeAllForProfile(id);
    final box = Hive.box<ServerProfile>('servers');
    await box.delete(id);
    ref.invalidateSelf();
  }
}
