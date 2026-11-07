import 'dart:convert';
import 'dart:ui';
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
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Import Servers JSON',
            style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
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
          ElevatedButton(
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
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: const Text('Set New App Lock PIN',
            style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.bold)),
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
          ElevatedButton(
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

    if (_isLoading) {
      return const Scaffold(
        backgroundColor: AppColors.bg,
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [AppColors.primary, Color(0xFFC084FC)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(LucideIcons.slidersHorizontal, color: Colors.white, size: 18),
            ),
            const SizedBox(width: 10),
            const Text(
              'Settings & Security',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 20,
                letterSpacing: -0.6,
              ),
            ),
          ],
        ),
      ),
      body: ListView(
        physics: const AlwaysScrollableScrollPhysics(
          parent: BouncingScrollPhysics(),
        ),
        padding: const EdgeInsets.fromLTRB(18, 12, 18, 110),
        children: [
          // Security Section
          _buildSectionHeader('Security & Biometrics', LucideIcons.shieldCheck),
          const SizedBox(height: 12),
          _buildCard(
            children: [
              SwitchListTile(
                secondary: const Icon(LucideIcons.lock, color: AppColors.primary),
                title: const Text('Require App Lock on Launch',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: const Text('Protect VPS credentials with biometric/PIN',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                value: _lockEnabled,
                onChanged: (val) async {
                  HapticFeedback.lightImpact();
                  await security.setLockEnabled(val);
                  setState(() => _lockEnabled = val);
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(LucideIcons.fingerprint, color: AppColors.accent),
                title: const Text('Biometric Authentication',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: const Text('Fingerprint or Face Unlock if supported',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                value: _biometricEnabled,
                onChanged: _lockEnabled
                    ? (val) async {
                        HapticFeedback.lightImpact();
                        await security.setBiometricEnabled(val);
                        setState(() => _biometricEnabled = val);
                      }
                    : null,
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(LucideIcons.keyRound, color: AppColors.warning),
                title: const Text('Change App Lock PIN',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: Text(_hasPin ? 'PIN is configured' : 'No PIN set (Set one for fallback)',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                trailing: const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textMuted),
                onTap: () {
                  HapticFeedback.lightImpact();
                  _showSetPinDialog(context);
                },
              ),
            ],
          ),
          const SizedBox(height: 24),

          // VNC Cloud Desktop Section
          _buildSectionHeader('VNC Cloud Desktop Preferences', LucideIcons.monitor),
          const SizedBox(height: 12),
          _buildCard(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.mousePointer, color: AppColors.accent),
                title: const Text('Default Pointer Mode',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: Text(_vncDefaultMode == 'touch'
                    ? 'Direct Touch (Finger acts as direct screen touch)'
                    : 'Virtual Trackpad (Finger drives visible mouse pointer)',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                trailing: DropdownButton<String>(
                  value: _vncDefaultMode,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.card,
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
              const Divider(height: 1),
              ListTile(
                leading: const Icon(LucideIcons.sliders, color: AppColors.success),
                title: const Text('Mouse Sensitivity',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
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
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(LucideIcons.scaling, color: AppColors.primary),
                title: const Text('Default Display Fit',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: Text(_vncDisplayFit == 'fit'
                    ? 'Fit Screen (Scale entire desktop inside phone)'
                    : '1:1 Original Size (Scrollable canvas)',
                    style: const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                trailing: DropdownButton<String>(
                  value: _vncDisplayFit,
                  underline: const SizedBox(),
                  dropdownColor: AppColors.card,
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
          const SizedBox(height: 24),

          // Terminal Preferences
          _buildSectionHeader('SSH Terminal Preferences', LucideIcons.terminal),
          const SizedBox(height: 12),
          _buildCard(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.type, color: AppColors.primary),
                title: const Text('Terminal Font Size',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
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
                    style: const TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(LucideIcons.cpu, color: AppColors.success),
                title: const Text('Auto-Attach TMUX Sessions',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: const Text('Keeps terminal commands running even if phone network drops',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                value: _tmuxAutoAttach,
                onChanged: (val) {
                  HapticFeedback.lightImpact();
                  setState(() => _tmuxAutoAttach = val);
                  _savePreference('terminal_tmux_auto', val);
                },
              ),
              const Divider(height: 1),
              SwitchListTile(
                secondary: const Icon(LucideIcons.vibrate, color: AppColors.warning),
                title: const Text('Haptic Feedback on Key/Bell',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: const Text('Subtle haptics when tapping soft terminal keys',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                value: _bellVibration,
                onChanged: (val) {
                  HapticFeedback.lightImpact();
                  setState(() => _bellVibration = val);
                  _savePreference('terminal_bell_vibe', val);
                },
              ),
            ],
          ),
          const SizedBox(height: 24),

          // Backup & Data
          _buildSectionHeader('Backup & Data Sync', LucideIcons.database),
          const SizedBox(height: 12),
          _buildCard(
            children: [
              ListTile(
                leading: const Icon(LucideIcons.uploadCloud, color: AppColors.primary),
                title: const Text('Export Server Fleet Profiles',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: const Text('Copy JSON profiles to clipboard',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                trailing: const Icon(LucideIcons.copy, size: 18, color: AppColors.textMuted),
                onTap: () => _exportServersJson(context),
              ),
              const Divider(height: 1),
              ListTile(
                leading: const Icon(LucideIcons.downloadCloud, color: AppColors.accent),
                title: const Text('Import Server Fleet Profiles',
                    style: TextStyle(fontWeight: FontWeight.w700, color: AppColors.textPrimary)),
                subtitle: const Text('Paste JSON backup to restore servers',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                trailing: const Icon(LucideIcons.plusCircle, size: 18, color: AppColors.textMuted),
                onTap: () => _showImportDialog(context),
              ),
            ],
          ),
          const SizedBox(height: 24),

          // About App
          _buildSectionHeader('About RemoteVPS', LucideIcons.info),
          const SizedBox(height: 12),
          _buildCard(
            children: [
              ListTile(
                leading: CircleAvatar(
                  radius: 17,
                  backgroundColor: AppColors.primary.withValues(alpha: 0.2),
                  child: const Icon(LucideIcons.server,
                      size: 16, color: AppColors.accent),
                ),
                title: const Text('RemoteVPS iOS 26 Pro Edition',
                    style: TextStyle(fontWeight: FontWeight.w800, color: AppColors.textPrimary)),
                subtitle: const Text('v0.1.9 (Build 10) • Ultra Performance',
                    style: TextStyle(color: AppColors.textSecondary, fontSize: 12)),
                trailing: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: AppColors.success.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: AppColors.success.withValues(alpha: 0.3)),
                  ),
                  child: const Text('PRO',
                      style: TextStyle(
                          color: AppColors.success,
                          fontSize: 10,
                          fontWeight: FontWeight.w900)),
                ),
              ),
              const Divider(height: 1),
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Engineered with an isolated isolate pipeline, zero-freeze VNC frame decoders, persistent TMUX shell synchronizers, and iOS 26 frosted glass aesthetics.',
                  style: TextStyle(fontSize: 12.5, color: AppColors.textSecondary, height: 1.5),
                ),
              ),
            ],
          ),
          const SizedBox(height: 32),
        ],
      ),
    );
  }

  Widget _buildSectionHeader(String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 16, color: AppColors.accent),
        const SizedBox(width: 8),
        Text(
          title,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w800,
            letterSpacing: -0.2,
            color: AppColors.textPrimary,
          ),
        ),
      ],
    );
  }

  Widget _buildCard({required List<Widget> children}) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(20),
      child: BackdropFilter(
        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
        child: Container(
          decoration: BoxDecoration(
            color: const Color(0xB3111C35),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: children,
          ),
        ),
      ),
    );
  }
}
