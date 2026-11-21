import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import '../servers/servers_providers.dart';

class MoreScreen extends ConsumerStatefulWidget {
  const MoreScreen({super.key});

  @override
  ConsumerState<MoreScreen> createState() => _MoreScreenState();
}

class _MoreScreenState extends ConsumerState<MoreScreen> {
  static const _storage = FlutterSecureStorage();

  // Terminal Prefs
  double _terminalFontSize = 13.0;
  bool _tmuxAutoAttach = true;
  bool _bellVibration = true;

  // VNC Prefs
  String _vncDefaultMode = 'touch';
  String _vncDisplayFit = 'fit';
  double _mouseSensitivity = 1.0;

  // Security Prefs
  bool _lockEnabled = false;
  bool _biometricEnabled = false;
  bool _hasPin = false;

  bool _isLoading = true;

  @override
  void initState() {
    super.initState();
    _loadPreferences();
  }

  Future<void> _loadPreferences() async {
    final security = ref.read(securityServiceProvider);

    final lock = await security.isLockEnabled();
    final bio = await security.isBiometricEnabled();
    final pin = await security.hasPinCode();

    final fontSizeStr = await _storage.read(key: 'terminal_font_size');
    final tmuxStr = await _storage.read(key: 'terminal_tmux_auto');
    final vibeStr = await _storage.read(key: 'terminal_bell_vibe');
    final vncModeStr = await _storage.read(key: 'vnc_default_mode');
    final vncFitStr = await _storage.read(key: 'vnc_display_fit');
    final vncSensStr = await _storage.read(key: 'vnc_mouse_sensitivity');

    if (mounted) {
      setState(() {
        _terminalFontSize = double.tryParse(fontSizeStr ?? '') ?? 13.0;
        _tmuxAutoAttach = tmuxStr != 'false';
        _bellVibration = vibeStr != 'false';
        _vncDefaultMode = vncModeStr ?? 'touch';
        _vncDisplayFit = vncFitStr ?? 'fit';
        _mouseSensitivity = double.tryParse(vncSensStr ?? '') ?? 1.0;
        _lockEnabled = lock;
        _biometricEnabled = bio;
        _hasPin = pin;
        _isLoading = false;
      });
    }
  }

  Future<void> _savePreference(String key, dynamic val) async {
    await _storage.write(key: key, value: val.toString());
  }

  void _exportServersJson(BuildContext context) {
    final servers = ref.read(serversProvider).asData?.value ?? [];
    final jsonList = servers.map((s) => s.toMap()).toList();
    final jsonStr = jsonEncode(jsonList);
    Clipboard.setData(ClipboardData(text: jsonStr));
    HapticFeedback.lightImpact();
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text('Server profiles exported to clipboard as JSON!'),
        backgroundColor: AppColors.success,
      ),
    );
  }

  void _showImportDialog(BuildContext context) {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Import Servers JSON',
            style: TextStyle(color: AppColors.textPrimaryOf(context), fontWeight: FontWeight.bold)),
        content: TextField(
          controller: controller,
          maxLines: 6,
          decoration: const InputDecoration(
            hintText: 'Paste server profiles JSON array here...',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              try {
                final list = jsonDecode(controller.text);
                if (list is List) {
                  int count = 0;
                  final notifier = ref.read(serversProvider.notifier);
                  for (final item in list) {
                    if (item is Map<String, dynamic>) {
                      final profile = ServerProfile.fromMap(item);
                      await notifier.add(profile);
                      count++;
                    }
                  }
                  if (ctx.mounted) Navigator.pop(ctx);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text('Successfully imported $count server(s)!'),
                        backgroundColor: AppColors.success,
                      ),
                    );
                  }
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('Failed to import: $e'),
                      backgroundColor: AppColors.danger,
                    ),
                  );
                }
              }
            },
            child: const Text('Import'),
          ),
        ],
      ),
    );
  }

  void _showSetPinDialog(BuildContext context) {
    final pinController = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Set New App Lock PIN',
            style: TextStyle(color: AppColors.textPrimaryOf(context), fontWeight: FontWeight.bold)),
        content: TextField(
          controller: pinController,
          keyboardType: TextInputType.number,
          maxLength: 6,
          obscureText: true,
          decoration: const InputDecoration(
            hintText: 'Enter 4-6 digit numeric PIN',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final pin = pinController.text.trim();
              if (pin.length < 4) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('PIN must be at least 4 digits')),
                );
                return;
              }
              final security = ref.read(securityServiceProvider);
              await security.setPinCode(pin);
              setState(() => _hasPin = true);
              if (ctx.mounted) Navigator.pop(ctx);
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(
                    content: Text('App Lock PIN updated successfully!'),
                    backgroundColor: AppColors.success,
                  ),
                );
              }
            },
            child: const Text('Save PIN'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final security = ref.read(securityServiceProvider);
    final themeMode = ref.watch(themeModeProvider);

    if (_isLoading) {
      return Scaffold(
        backgroundColor: AppColors.bgOf(context),
        body: const Center(child: CircularProgressIndicator(color: AppColors.primary)),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bgOf(context),
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
              ),
              child: const Icon(LucideIcons.slidersHorizontal, color: AppColors.primary, size: 18),
            ),
            const SizedBox(width: 10),
            Text(
              'Settings & Preferences',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 19,
                letterSpacing: -0.4,
                color: AppColors.textPrimaryOf(context),
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 32),
        children: [
          // ── Theme / Appearance Section ──
          _buildSectionHeader('Appearance & Theme', LucideIcons.palette),
          const SizedBox(height: 10),
          _buildCard(
            children: [
              Padding(
                padding: const EdgeInsets.all(14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'App Theme Mode',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: AppColors.textPrimaryOf(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Default is System (automatically matches your device)',
                      style: TextStyle(
                        fontSize: 12,
                        color: AppColors.textSecondaryOf(context),
                      ),
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        _buildThemeOption(
                          label: 'System',
                          icon: LucideIcons.smartphone,
                          isSelected: themeMode == ThemeMode.system,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            ref.read(themeModeProvider.notifier).setTheme(ThemeMode.system);
                          },
                        ),
                        const SizedBox(width: 8),
                        _buildThemeOption(
                          label: 'Dark',
                          icon: LucideIcons.moon,
                          isSelected: themeMode == ThemeMode.dark,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            ref.read(themeModeProvider.notifier).setTheme(ThemeMode.dark);
                          },
                        ),
                        const SizedBox(width: 8),
                        _buildThemeOption(
                          label: 'Light',
                          icon: LucideIcons.sun,
                          isSelected: themeMode == ThemeMode.light,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            ref.read(themeModeProvider.notifier).setTheme(ThemeMode.light);
                          },
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),

          // ── Security Section ──
          _buildSectionHeader('Security & Biometrics', LucideIcons.shieldCheck),
          const SizedBox(height: 10),
          _buildCard(
            children: [
              SwitchListTile(
                secondary: const Icon(LucideIcons.lock, color: AppColors.primary),
                title: Text('Require App Lock on Launch',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('Protect VPS credentials with biometric/PIN',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                value: _lockEnabled,
                onChanged: (val) async {
                  HapticFeedback.lightImpact();
                  if (val) {
                    // Guard against a permanent lockout: without a PIN and
                    // without working biometrics there is NO way to unlock,
                    // ever (only clearing app data would recover).
                    final hasPin = await security.hasPinCode();
                    final bioUsable =
                        await security.canCheckBiometrics() && _biometricEnabled;
                    if (!hasPin && !bioUsable) {
                      if (mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                                'Set a PIN (or enable biometrics) before enabling App Lock'),
                            backgroundColor: AppColors.danger,
                          ),
                        );
                      }
                      return;
                    }
                  }
                  await security.setLockEnabled(val);
                  setState(() => _lockEnabled = val);
                },
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              SwitchListTile(
                secondary: const Icon(LucideIcons.fingerprint, color: AppColors.accent),
                title: Text('Biometric Authentication',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('Fingerprint or Face Unlock if supported',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                value: _biometricEnabled,
                onChanged: _lockEnabled
                    ? (val) async {
                        HapticFeedback.lightImpact();
                        await security.setBiometricEnabled(val);
                        setState(() => _biometricEnabled = val);
                      }
                    : null,
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              ListTile(
                leading: const Icon(LucideIcons.keyRound, color: AppColors.warning),
                title: Text('Change App Lock PIN',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text(_hasPin ? 'PIN is configured' : 'No PIN set (Set one for fallback)',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                trailing: Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textMutedOf(context)),
                onTap: () {
                  HapticFeedback.lightImpact();
                  _showSetPinDialog(context);
                },
              ),
            ],
          ),
          const SizedBox(height: 22),

          // ── VNC Desktop Section ──
          _buildSectionHeader('VNC Cloud Desktop Preferences', LucideIcons.monitor),
          const SizedBox(height: 10),
          _buildCard(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.mousePointer, color: AppColors.accent),
                title: Text('Default Pointer Mode',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text(_vncDefaultMode == 'touch'
                    ? 'Direct Touch (Finger taps directly on desktop)'
                    : 'Virtual Trackpad (Finger moves visible mouse cursor)',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                trailing: DropdownButton<String>(
                  value: _vncDefaultMode,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.cardOf(context),
                  onChanged: (val) {
                    if (val != null) {
                      HapticFeedback.selectionClick();
                      setState(() => _vncDefaultMode = val);
                      _savePreference('vnc_default_mode', val);
                    }
                  },
                  items: const [
                    DropdownMenuItem(value: 'touch', child: Text('Direct Touch')),
                    DropdownMenuItem(value: 'trackpad', child: Text('Virtual Mouse')),
                  ],
                ),
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              ListTile(
                leading: const Icon(LucideIcons.sliders, color: AppColors.success),
                title: Text('Mouse Sensitivity',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Slider(
                  value: _mouseSensitivity,
                  min: 0.5,
                  max: 2.5,
                  divisions: 8,
                  label: '${_mouseSensitivity.toStringAsFixed(1)}x',
                  onChanged: (val) {
                    setState(() => _mouseSensitivity = val);
                    _savePreference('vnc_mouse_sensitivity', val);
                  },
                ),
                trailing: Text('${_mouseSensitivity.toStringAsFixed(1)}x',
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimaryOf(context))),
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              ListTile(
                leading: const Icon(LucideIcons.scaling, color: AppColors.primary),
                title: Text('Default Display Fit',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text(_vncDisplayFit == 'fit'
                    ? 'Fit Screen (Scale entire desktop inside phone)'
                    : '1:1 Original Size (Scrollable canvas)',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                trailing: DropdownButton<String>(
                  value: _vncDisplayFit,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.cardOf(context),
                  onChanged: (val) {
                    if (val != null) {
                      HapticFeedback.selectionClick();
                      setState(() => _vncDisplayFit = val);
                      _savePreference('vnc_display_fit', val);
                    }
                  },
                  items: const [
                    DropdownMenuItem(value: 'fit', child: Text('Fit Screen')),
                    DropdownMenuItem(value: 'original', child: Text('1:1 Scale')),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 22),

          // ── SSH Terminal Preferences ──
          _buildSectionHeader('SSH Terminal Preferences', LucideIcons.terminal),
          const SizedBox(height: 10),
          _buildCard(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.type, color: AppColors.primary),
                title: Text('Terminal Font Size',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Slider(
                  value: _terminalFontSize,
                  min: 10.0,
                  max: 20.0,
                  divisions: 10,
                  label: '${_terminalFontSize.toInt()} pt',
                  onChanged: (val) {
                    setState(() => _terminalFontSize = val);
                    _savePreference('terminal_font_size', val);
                  },
                ),
                trailing: Text('${_terminalFontSize.toInt()} pt',
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimaryOf(context))),
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              SwitchListTile(
                secondary: const Icon(LucideIcons.cpu, color: AppColors.success),
                title: Text('Auto-Attach TMUX Sessions',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('Keeps terminal commands running even if phone network drops',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                value: _tmuxAutoAttach,
                onChanged: (val) {
                  HapticFeedback.lightImpact();
                  setState(() => _tmuxAutoAttach = val);
                  _savePreference('terminal_tmux_auto', val);
                },
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              SwitchListTile(
                secondary: const Icon(LucideIcons.vibrate, color: AppColors.warning),
                title: Text('Haptic Feedback on Key',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('Subtle haptics when tapping soft terminal keys',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                value: _bellVibration,
                onChanged: (val) {
                  HapticFeedback.lightImpact();
                  setState(() => _bellVibration = val);
                  _savePreference('terminal_bell_vibe', val);
                },
              ),
            ],
          ),
          const SizedBox(height: 22),

          // ── Backup & Sync ──
          _buildSectionHeader('Backup & Data Sync', LucideIcons.database),
          const SizedBox(height: 10),
          _buildCard(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.uploadCloud, color: AppColors.primary),
                title: Text('Export Server Fleet Profiles',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('Copy JSON profiles to clipboard',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                trailing: Icon(LucideIcons.copy, size: 18, color: AppColors.textMutedOf(context)),
                onTap: () => _exportServersJson(context),
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              ListTile(
                leading: const Icon(LucideIcons.downloadCloud, color: AppColors.accent),
                title: Text('Import Server Fleet Profiles',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('Paste JSON backup to restore servers',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                trailing: Icon(LucideIcons.plusCircle, size: 18, color: AppColors.textMutedOf(context)),
                onTap: () => _showImportDialog(context),
              ),
            ],
          ),
          const SizedBox(height: 22),

          // ── About ──
          _buildSectionHeader('About Node Pailot', LucideIcons.info),
          const SizedBox(height: 10),
          _buildCard(
            children: [
              ListTile(
                leading: CircleAvatar(
                  radius: 17,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.15),
                  child: const Icon(LucideIcons.server, size: 16, color: AppColors.primary),
                ),
                title: Text('Node Pailot Pro',
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimaryOf(context))),
                subtitle: Text('v0.2.0 • Professional Sysadmin Toolkit',
                    style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 12)),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
                  ),
                  child: const Text('PRO',
                      style: TextStyle(
                          color: AppColors.primary,
                          fontSize: 10,
                          fontWeight: FontWeight.w900)),
                ),
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              Padding(
                padding: const EdgeInsets.all(14),
                child: Text(
                  'Clean, secure remote server management with persistent TMUX shells, direct touch & trackpad VNC desktop, and end-to-end encrypted tunnels.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondaryOf(context), height: 1.4),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
        ],
      ),
    );
  }

  Widget _buildThemeOption({
    required String label,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final primary = Theme.of(context).colorScheme.primary;
    final card = AppColors.cardOf(context);
    final border = AppColors.borderOf(context);

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          padding: const EdgeInsets.symmetric(vertical: 10),
          decoration: BoxDecoration(
            color: isSelected ? primary.withValues(alpha: 0.12) : card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: isSelected ? primary : border,
              width: isSelected ? 1.5 : 1,
            ),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 18,
                color: isSelected ? primary : AppColors.textSecondaryOf(context),
              ),
              const SizedBox(height: 6),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                  color: isSelected ? primary : AppColors.textPrimaryOf(context),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 15, color: AppColors.primary),
        const SizedBox(width: 8),
        Text(
          title,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w700,
            letterSpacing: -0.2,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
      ],
    );
  }

  Widget _buildCard({required List<Widget> children}) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        borderRadius: BorderRadius.circular(16),
        boxShadow: AppColors.shadowOf(context, elevation: 1.0),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: children,
      ),
    );
  }
}
