import 'package:flutter_riverpod/flutter_riverpod.dart';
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
