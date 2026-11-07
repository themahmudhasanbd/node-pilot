import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'services/credential_vault.dart';
import 'services/ssh_service.dart';
import 'services/sftp_service.dart';
import 'services/security_service.dart';
import 'services/notification_service.dart';

final credentialVaultProvider = Provider((ref) => CredentialVault());
final connectionManagerProvider =
    Provider((ref) => SshConnectionManager(ref.read(credentialVaultProvider)));
final sshServiceProvider =
    Provider((ref) => SshService(ref.read(connectionManagerProvider)));
final sftpServiceProvider =
    Provider((ref) => SftpService(ref.read(connectionManagerProvider)));
final securityServiceProvider = Provider((ref) => SecurityService());
final notificationServiceProvider = Provider((ref) => NotificationService.instance);

class ThemeModeNotifier extends Notifier<ThemeMode> {
  static const _storage = FlutterSecureStorage();
  static const _key = 'app_theme_mode';

  @override
  ThemeMode build() {
    _init();
    return ThemeMode.system; // Default to system theme!
  }

  Future<void> _init() async {
    try {
      final saved = await _storage.read(key: _key);
      if (saved == 'dark') {
        state = ThemeMode.dark;
      } else if (saved == 'light') {
        state = ThemeMode.light;
      } else {
        state = ThemeMode.system;
      }
    } catch (_) {}
  }

  Future<void> setTheme(ThemeMode mode) async {
    state = mode;
    try {
      final str = mode == ThemeMode.dark
          ? 'dark'
          : (mode == ThemeMode.light ? 'light' : 'system');
      await _storage.write(key: _key, value: str);
    } catch (_) {}
  }
}

final themeModeProvider =
    NotifierProvider<ThemeModeNotifier, ThemeMode>(ThemeModeNotifier.new);
