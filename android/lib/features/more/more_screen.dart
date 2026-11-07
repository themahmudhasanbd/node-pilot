import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';

class MoreScreen extends StatelessWidget {
  const MoreScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('More')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Card(
            child: ListTile(
              leading: const Icon(LucideIcons.info, color: AppColors.primary),
              title: const Text('RemoteVPS', style: TextStyle(fontWeight: FontWeight.w600)),
              subtitle: const Text('Version 0.1.0 • Built with Flutter & SSH', style: TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              trailing: const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textSecondary),
              onTap: () => _showAboutSheet(context),
            ),
          ),
          const SizedBox(height: 12),
          const Card(
            child: Padding(
              padding: EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Security', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 15)),
                  SizedBox(height: 8),
                  Text('All credentials are stored encrypted using Android Keystore-backed secure storage. No data leaves your device except direct SSH connections to your servers.', style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.5)),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

void _showAboutSheet(BuildContext context) {
  showModalBottomSheet(
    context: context,
    backgroundColor: AppColors.surface,
    shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
    builder: (_) => Padding(
      padding: const EdgeInsets.all(24),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text('RemoteVPS', style: TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          const Text('Version 0.1.0 (release)', style: TextStyle(color: AppColors.textSecondary)),
          const SizedBox(height: 16),
          const Text('A clean, minimal VPS manager for Android. Built on Flutter with dartssh2, Riverpod, Hive, and flutter_secure_storage.', style: TextStyle(color: AppColors.textSecondary, height: 1.5)),
        ],
      ),
    ),
  );
}
