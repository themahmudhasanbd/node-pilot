import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/providers.dart';

class MoreScreen extends ConsumerStatefulWidget {
  const MoreScreen({super.key});

  @override
  ConsumerState<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends ConsumerState<MoreScreen> {
  bool _lockEnabled = false;
  bool _bioEnabled = false;
  bool _hasPin = false;
  bool _canBio = false;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _loadSecuritySettings();
  }

  Future<void> _loadSecuritySettings() async {
    final sec = ref.read(securityServiceProvider);
    final lock = await sec.isLockEnabled();
    final bio = await sec.isBiometricEnabled();
    final hasPin = await sec.hasPinCode();
    final canBio = await sec.canCheckBiometrics();

    if (mounted) {
      setState(() {
        _lockEnabled = lock;
        _bioEnabled = bio;
        _hasPin = hasPin;
        _canBio = canBio;
        _loading = false;
      });
    }
  }

  Future<void> _toggleLock(bool val) async {
    final sec = ref.read(securityServiceProvider);
    if (val && !_hasPin) {
      // Must set PIN first
      _showSetPinDialog(onSuccess: () async {
        await sec.setLockEnabled(true);
        setState(() {
          _lockEnabled = true;
          _hasPin = true;
        });
      });
      return;
    }

    await sec.setLockEnabled(val);
    setState(() => _lockEnabled = val);
  }

  Future<void> _toggleBio(bool val) async {
    final sec = ref.read(securityServiceProvider);
    if (val) {
      final ok = await sec.authenticateWithBiometrics(
        reason: 'Scan fingerprint to enable Biometric Unlock',
      );
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Biometric verification cancelled or not recognized.'),
              backgroundColor: AppColors.warning,
            ),
          );
        }
        return;
      }
    }
    await sec.setBiometricEnabled(val);
    setState(() => _bioEnabled = val);
  }

  void _showSetPinDialog({VoidCallback? onSuccess}) {
    final pinController = TextEditingController();
    final confirmController = TextEditingController();
    String? errorText;

    showDialog(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDialogState) {
          return AlertDialog(
            backgroundColor: AppColors.surface,
            title: const Row(
              children: [
                Icon(LucideIcons.keyRound, color: AppColors.primary, size: 20),
                SizedBox(width: 10),
                Text('Set 4-Digit App PIN', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w700)),
              ],
            ),
            content: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const Text(
                  'This PIN protects your servers, SSH credentials, and active terminals.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: pinController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: InputDecoration(
                    labelText: 'Enter 4-Digit PIN',
                    prefixIcon: const Icon(LucideIcons.lock, size: 16),
                    counterText: '',
                    errorText: errorText,
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: confirmController,
                  obscureText: true,
                  keyboardType: TextInputType.number,
                  maxLength: 4,
                  inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                  decoration: const InputDecoration(
                    labelText: 'Confirm PIN',
                    prefixIcon: Icon(LucideIcons.checkCheck, size: 16),
                    counterText: '',
                  ),
                ),
              ],
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () async {
                  if (pinController.text.length != 4) {
                    setDialogState(() => errorText = 'PIN must be exactly 4 digits');
                    return;
                  }
                  if (pinController.text != confirmController.text) {
                    setDialogState(() => errorText = 'PINs do not match');
                    return;
                  }

                  await ref.read(securityServiceProvider).setPinCode(pinController.text);
                  if (context.mounted) {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('App PIN set successfully!'),
                        backgroundColor: AppColors.success,
                      ),
                    );
                    setState(() => _hasPin = true);
                    onSuccess?.call();
                  }
                },
                child: const Text('Save PIN'),
              ),
            ],
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('Settings & Security', style: TextStyle(fontWeight: FontWeight.w700)),
      ),
      body: _loading
          ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
          : ListView(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              children: [
                // ── Security Header Card ──
                Container(
                  padding: const EdgeInsets.all(18),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [
                        AppColors.primary.withValues(alpha: 0.15),
                        const Color(0xFF6366F1).withValues(alpha: 0.08),
                      ],
                    ),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
                  ),
                  child: Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.2),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(LucideIcons.shieldCheck, size: 28, color: AppColors.primary),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Hardware-Backed Security',
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                                color: AppColors.textPrimary,
                              ),
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Private keys & passwords sealed in Android Keystore',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondary.withValues(alpha: 0.9),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                const _SectionTitle(title: 'App Lock & Biometrics'),
                const SizedBox(height: 8),

                Card(
                  child: Column(
                    children: [
                      SwitchListTile(
                        secondary: const Icon(LucideIcons.lockKeyhole, color: AppColors.primary),
                        title: const Text('Require App Lock', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                        subtitle: Text(
                          _lockEnabled ? 'Protected with PIN / Biometrics' : 'App opens immediately without lock',
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                        ),
                        value: _lockEnabled,
                        onChanged: _toggleLock,
                      ),
                      if (_lockEnabled && _canBio) ...[
                        const Divider(height: 1),
                        SwitchListTile(
                          secondary: const Icon(LucideIcons.fingerprint, color: Color(0xFF34D399)),
                          title: const Text('Biometric Authentication', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                          subtitle: const Text('Unlock with Fingerprint or Face ID', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                          value: _bioEnabled,
                          onChanged: _toggleBio,
                        ),
                      ],
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(LucideIcons.keyRound, color: AppColors.warning),
                        title: Text(_hasPin ? 'Change App PIN' : 'Set 4-Digit PIN', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                        subtitle: Text(
                          _hasPin ? 'Current PIN is configured' : 'Set a 4-digit numeric fallback PIN',
                          style: const TextStyle(color: AppColors.textSecondary, fontSize: 12),
                        ),
                        trailing: const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textSecondary),
                        onTap: () => _showSetPinDialog(),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                const _SectionTitle(title: 'Cloud Desktop & Terminal'),
                const SizedBox(height: 8),

                Card(
                  child: Column(
                    children: [
                      ListTile(
                        leading: const Icon(LucideIcons.monitorCheck, color: Color(0xFF60A5FA)),
                        title: const Text('Safe VNC Isolation', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                        subtitle: const Text('Uses dedicated display :10+ to preserve host VNC setups', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('ACTIVE', style: TextStyle(color: Color(0xFF10B981), fontSize: 10, fontWeight: FontWeight.w700)),
                        ),
                      ),
                      const Divider(height: 1),
                      ListTile(
                        leading: const Icon(LucideIcons.terminal, color: Color(0xFFA78BFA)),
                        title: const Text('Persistent Shell Engine', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                        subtitle: const Text('Auto tmux session attaches across network drops', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                        trailing: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF6366F1).withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: const Text('TMUX', style: TextStyle(color: Color(0xFF818CF8), fontSize: 10, fontWeight: FontWeight.w700)),
                        ),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 24),
                const _SectionTitle(title: 'About RemoteVPS'),
                const SizedBox(height: 8),

                Card(
                  child: ListTile(
                    leading: const Icon(LucideIcons.info, color: AppColors.primary),
                    title: const Text('RemoteVPS Pro', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 14)),
                    subtitle: const Text('Version 0.1.5 • ThunderNexus Mobile Engine', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                    trailing: const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textSecondary),
                    onTap: () => _showAboutSheet(context),
                  ),
                ),
                const SizedBox(height: 32),
              ],
            ),
    );
  }
}

class _SectionTitle extends StatelessWidget {
  const _SectionTitle({required this.title});
  final String title;

  @override
  Widget build(BuildContext context) {
    return Text(
      title,
      style: const TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w700,
        color: AppColors.textSecondary,
        letterSpacing: 0.5,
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
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.2),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(LucideIcons.server, color: AppColors.primary, size: 24),
              ),
              const SizedBox(width: 14),
              const Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('RemoteVPS Pro', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w800)),
                  Text('Version 0.1.5 (Release)', style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                ],
              ),
            ],
          ),
          const SizedBox(height: 18),
          const Text(
            'High-performance SSH & VNC client for Android with Termux-style terminal, RVNC-style Cloud Desktop over encrypted SSH tunneling, and hardware-backed credential protection.',
            style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 24),
        ],
      ),
    ),
  );
}
