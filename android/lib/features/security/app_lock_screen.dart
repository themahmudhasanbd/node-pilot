import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/providers.dart';

class AppLockScreen extends ConsumerStatefulWidget {
  const AppLockScreen({super.key, required this.onUnlocked});
  final VoidCallback onUnlocked;

  @override
  ConsumerState<AppLockScreen> createState() => _AppLockScreenState();
}

class _AppLockScreenState extends ConsumerState<AppLockScreen> {
  String _pin = '';
  String? _error;
  bool _authenticating = false;
  bool _biometricAvailable = false;

  @override
  void initState() {
    super.initState();
    _checkBiometricsAndPrompt();
  }

  Future<void> _checkBiometricsAndPrompt() async {
    final sec = ref.read(securityServiceProvider);
    final bioEnabled = await sec.isBiometricEnabled();
    final canCheck = await sec.canCheckBiometrics();

    if (mounted) {
      setState(() {
        _biometricAvailable = bioEnabled && canCheck;
      });
    }

    if (bioEnabled && canCheck) {
      await Future.delayed(const Duration(milliseconds: 300));
      _promptBiometrics();
    }
  }

  Future<void> _promptBiometrics() async {
    if (_authenticating) return;
    setState(() {
      _authenticating = true;
      _error = null;
    });

    final sec = ref.read(securityServiceProvider);
    final success = await sec.authenticateWithBiometrics(
      reason: 'Scan fingerprint or Face to unlock RemoteVPS',
    );

    if (mounted) {
      setState(() => _authenticating = false);
      if (success) {
        HapticFeedback.lightImpact();
        widget.onUnlocked();
      } else {
        HapticFeedback.heavyImpact();
        setState(() => _error = 'Biometric authentication failed or cancelled');
      }
    }
  }

  void _onDigit(String d) {
    if (_pin.length >= 6) return;
    HapticFeedback.lightImpact();
    setState(() {
      _pin += d;
      _error = null;
    });
    if (_pin.length >= 4) {
      _verifyPin();
    }
  }

  void _onBackspace() {
    if (_pin.isEmpty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  Future<void> _verifyPin() async {
    final sec = ref.read(securityServiceProvider);
    final valid = await sec.verifyPinCode(_pin);
    if (valid) {
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } else {
      if (_pin.length >= 6) {
        HapticFeedback.heavyImpact();
        setState(() {
          _error = 'Incorrect Passcode';
          _pin = '';
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(28),
                  child: BackdropFilter(
                    filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                    child: Container(
                      padding: const EdgeInsets.all(24),
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          colors: [
                            AppColors.primary.withValues(alpha: 0.3),
                            Colors.transparent,
                          ],
                        ),
                        shape: BoxShape.circle,
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.3),
                          width: 1.5,
                        ),
                      ),
                      child: const Icon(LucideIcons.shieldCheck, size: 44, color: AppColors.accent),
                    ),
                  ),
                ),
                const SizedBox(height: 24),
                const Text(
                  'RemoteVPS Protected',
                  style: TextStyle(
                    fontSize: 22,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.5,
                    color: AppColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 6),
                const Text(
                  'Enter device passcode or scan biometrics',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
                const SizedBox(height: 28),

                // PIN Dots
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(6, (i) {
                    final filled = i < _pin.length;
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 8),
                      width: 14,
                      height: 14,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: filled ? AppColors.accent : Colors.transparent,
                        border: Border.all(
                          color: filled ? AppColors.accent : Colors.white.withValues(alpha: 0.25),
                          width: 2,
                        ),
                        boxShadow: filled
                            ? [
                                BoxShadow(
                                  color: AppColors.accent.withValues(alpha: 0.5),
                                  blurRadius: 10,
                                ),
                              ]
                            : null,
                      ),
                    );
                  }),
                ),

                if (_error != null) ...[
                  const SizedBox(height: 16),
                  Text(_error!, style: const TextStyle(color: AppColors.danger, fontSize: 13, fontWeight: FontWeight.w600)),
                ] else ...[
                  const SizedBox(height: 16),
                ],

                const SizedBox(height: 16),

                // Keypad
                Container(
                  constraints: const BoxConstraints(maxWidth: 290),
                  child: Column(
                    children: [
                      _buildRow(['1', '2', '3']),
                      const SizedBox(height: 16),
                      _buildRow(['4', '5', '6']),
                      const SizedBox(height: 16),
                      _buildRow(['7', '8', '9']),
                      const SizedBox(height: 16),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          if (_biometricAvailable)
                            IconButton(
                              icon: const Icon(LucideIcons.fingerprint, size: 28, color: AppColors.accent),
                              onPressed: _promptBiometrics,
                            )
                          else
                            const SizedBox(width: 68),
                          _buildNumBtn('0'),
                          IconButton(
                            icon: const Icon(LucideIcons.delete, size: 24, color: AppColors.textSecondary),
                            onPressed: _onBackspace,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRow(List<String> digits) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceAround,
      children: digits.map((d) => _buildNumBtn(d)).toList(),
    );
  }

  Widget _buildNumBtn(String digit) {
    return InkWell(
      onTap: () => _onDigit(digit),
      borderRadius: BorderRadius.circular(36),
      child: Container(
        width: 68,
        height: 68,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: Colors.white.withValues(alpha: 0.06),
          border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
        ),
        alignment: Alignment.center,
        child: Text(
          digit,
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600, color: Colors.white),
        ),
      ),
    );
  }
}
