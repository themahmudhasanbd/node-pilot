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
  bool _error = false;
  bool _authenticating = false;
  String _statusMsg = 'Enter PIN or use Biometrics';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _tryBiometrics();
    });
  }

  Future<void> _tryBiometrics() async {
    if (_authenticating) return;
    final sec = ref.read(securityServiceProvider);
    final isBio = await sec.isBiometricEnabled();
    if (!isBio) {
      if (mounted) {
        setState(() => _statusMsg = 'Enter 4-Digit App PIN');
      }
      return;
    }

    setState(() {
      _authenticating = true;
      _statusMsg = 'Scan fingerprint / face to unlock…';
    });

    final success = await sec.authenticateWithBiometrics(
      reason: 'Unlock RemoteVPS Vault & Active Sessions',
    );
    if (!mounted) return;

    setState(() => _authenticating = false);

    if (success) {
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } else {
      setState(() {
        _statusMsg = 'Biometrics not verified. Enter PIN.';
      });
    }
  }

  void _onDigit(String d) {
    if (_pin.length < 4) {
      HapticFeedback.lightImpact();
      setState(() {
        _pin += d;
        _error = false;
      });

      if (_pin.length == 4) {
        _verifyPin();
      }
    }
  }

  void _onDelete() {
    if (_pin.isNotEmpty) {
      HapticFeedback.selectionClick();
      setState(() {
        _pin = _pin.substring(0, _pin.length - 1);
        _error = false;
      });
    }
  }

  Future<void> _verifyPin() async {
    final sec = ref.read(securityServiceProvider);
    final ok = await sec.verifyPinCode(_pin);
    if (!mounted) return;

    if (ok) {
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } else {
      HapticFeedback.heavyImpact();
      setState(() {
        _error = true;
        _pin = '';
        _statusMsg = 'Incorrect PIN. Try again.';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF070B14),
      body: SafeArea(
        child: Column(
          children: [
            const Spacer(flex: 2),
            // Vault Icon Badge
            Container(
              padding: const EdgeInsets.all(22),
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  colors: [
                    AppColors.primary.withValues(alpha: 0.25),
                    AppColors.primary.withValues(alpha: 0.05),
                  ],
                ),
                shape: BoxShape.circle,
                border: Border.all(
                  color: _error ? AppColors.danger : AppColors.primary.withValues(alpha: 0.5),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: _error
                        ? AppColors.danger.withValues(alpha: 0.25)
                        : AppColors.primary.withValues(alpha: 0.2),
                    blurRadius: 24,
                    spreadRadius: 2,
                  ),
                ],
              ),
              child: Icon(
                _error ? LucideIcons.shieldAlert : LucideIcons.shieldCheck,
                size: 42,
                color: _error ? AppColors.danger : AppColors.primary,
              ),
            ),
            const SizedBox(height: 24),
            const Text(
              'RemoteVPS Vault',
              style: TextStyle(
                fontSize: 22,
                fontWeight: FontWeight.w800,
                color: AppColors.textPrimary,
                letterSpacing: 0.5,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              _statusMsg,
              style: TextStyle(
                fontSize: 13,
                color: _error ? AppColors.danger : AppColors.textSecondary,
                fontWeight: _error ? FontWeight.w600 : FontWeight.w400,
              ),
            ),
            const SizedBox(height: 28),

            // PIN Dots Indicator
            Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(4, (index) {
                final filled = index < _pin.length;
                return AnimatedContainer(
                  duration: const Duration(milliseconds: 200),
                  margin: const EdgeInsets.symmetric(horizontal: 10),
                  width: filled ? 18 : 14,
                  height: filled ? 18 : 14,
                  decoration: BoxDecoration(
                    color: filled
                        ? (_error ? AppColors.danger : AppColors.primary)
                        : Colors.transparent,
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _error
                          ? AppColors.danger
                          : (filled ? AppColors.primary : AppColors.border),
                      width: 2,
                    ),
                    boxShadow: filled
                        ? [
                            BoxShadow(
                              color: (_error ? AppColors.danger : AppColors.primary)
                                  .withValues(alpha: 0.5),
                              blurRadius: 8,
                            )
                          ]
                        : null,
                  ),
                );
              }),
            ),

            const Spacer(flex: 3),

            // Keypad
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 40),
              child: Column(
                children: [
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _KeypadBtn(digit: '1', onTap: () => _onDigit('1')),
                      _KeypadBtn(digit: '2', onTap: () => _onDigit('2')),
                      _KeypadBtn(digit: '3', onTap: () => _onDigit('3')),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _KeypadBtn(digit: '4', onTap: () => _onDigit('4')),
                      _KeypadBtn(digit: '5', onTap: () => _onDigit('5')),
                      _KeypadBtn(digit: '6', onTap: () => _onDigit('6')),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _KeypadBtn(digit: '7', onTap: () => _onDigit('7')),
                      _KeypadBtn(digit: '8', onTap: () => _onDigit('8')),
                      _KeypadBtn(digit: '9', onTap: () => _onDigit('9')),
                    ],
                  ),
                  const SizedBox(height: 16),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    children: [
                      _ActionBtn(
                        icon: LucideIcons.fingerprint,
                        tooltip: 'Use Biometrics',
                        onTap: _tryBiometrics,
                      ),
                      _KeypadBtn(digit: '0', onTap: () => _onDigit('0')),
                      _ActionBtn(
                        icon: LucideIcons.delete,
                        tooltip: 'Backspace',
                        onTap: _onDelete,
                      ),
                    ],
                  ),
                ],
              ),
            ),
            const Spacer(flex: 2),
          ],
        ),
      ),
    );
  }
}

class _KeypadBtn extends StatelessWidget {
  const _KeypadBtn({required this.digit, required this.onTap});
  final String digit;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: const Color(0xFF131D31),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            border: Border.all(color: AppColors.border.withValues(alpha: 0.6)),
          ),
          child: Text(
            digit,
            style: const TextStyle(
              fontSize: 26,
              fontWeight: FontWeight.w600,
              color: AppColors.textPrimary,
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionBtn extends StatelessWidget {
  const _ActionBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });
  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: Container(
          width: 72,
          height: 72,
          alignment: Alignment.center,
          child: Icon(icon, size: 24, color: AppColors.primary),
        ),
      ),
    );
  }
}
