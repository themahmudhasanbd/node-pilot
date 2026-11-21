import 'dart:async';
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

  // Brute-force protection: after 5 wrong attempts the keypad locks with an
  // exponentially growing cooldown (30s, 60s, 120s… capped at 15 minutes).
  int _failedAttempts = 0;
  DateTime? _lockUntil;
  Timer? _lockTimer;

  // The PIN is verified eagerly at 4 digits so 4-digit PINs unlock instantly.
  // A failure at 4-5 digits may just be a PARTIAL 6-digit entry, so it only
  // counts as an attempt after 1s of no further typing.
  Timer? _pendingFailTimer;

  bool get _isLockedOut {
    final until = _lockUntil;
    return until != null && DateTime.now().isBefore(until);
  }

  @override
  void initState() {
    super.initState();
    _checkBiometricsAndPrompt();
  }

  @override
  void dispose() {
    _lockTimer?.cancel();
    _pendingFailTimer?.cancel();
    super.dispose();
  }

  void _registerFailedAttempt(String attemptedPin) {
    _failedAttempts++;
    if (_failedAttempts >= 5) {
      final cooldown =
          const Duration(seconds: 30) * (1 << (_failedAttempts - 5).clamp(0, 5));
      final capped = cooldown > const Duration(minutes: 15)
          ? const Duration(minutes: 15)
          : cooldown;
      _lockUntil = DateTime.now().add(capped);
      _startLockCountdown();
      HapticFeedback.heavyImpact();
    }
    setState(() {
      _error = _lockoutText.isNotEmpty ? _lockoutText : 'Incorrect Passcode';
      _pin = '';
    });
  }

  void _startLockCountdown() {
    _lockTimer?.cancel();
    _lockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      if (!_isLockedOut) {
        _lockTimer?.cancel();
        setState(() {
          _error = null;
        });
      } else {
        setState(() {}); // refresh countdown text
      }
    });
  }

  String get _lockoutText {
    final until = _lockUntil;
    if (until == null) return '';
    final secs = until.difference(DateTime.now()).inSeconds;
    if (secs <= 0) return '';
    final m = secs ~/ 60;
    final s = secs % 60;
    return 'Too many wrong attempts — locked for ${m > 0 ? '${m}m ' : ''}${s}s';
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
      reason: 'Scan fingerprint or Face to unlock Node Pailot',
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
    if (_isLockedOut) return;
    if (_pin.length >= 6) return;
    // User is still typing — a pending partial-entry failure is not final yet.
    _pendingFailTimer?.cancel();
    _pendingFailTimer = null;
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
    _pendingFailTimer?.cancel();
    _pendingFailTimer = null;
    setState(() {
      _pin = _pin.substring(0, _pin.length - 1);
      _error = null;
    });
  }

  Future<void> _verifyPin() async {
    if (_isLockedOut) {
      setState(() => _error = _lockoutText);
      return;
    }
    final sec = ref.read(securityServiceProvider);
    final attempted = _pin;
    final valid = await sec.verifyPinCode(attempted);
    if (valid) {
      HapticFeedback.mediumImpact();
      widget.onUnlocked();
    } else if (attempted.length >= 6) {
      // Definite wrong entry — count immediately.
      _registerFailedAttempt(attempted);
    } else {
      // Possibly a partial 6-digit PIN — count only after 1s idle.
      _pendingFailTimer?.cancel();
      _pendingFailTimer = Timer(const Duration(seconds: 1), () {
        if (mounted && _pin.length == attempted.length && !_isLockedOut) {
          _registerFailedAttempt(attempted);
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final primary = Theme.of(context).colorScheme.primary;

    return Scaffold(
      backgroundColor: AppColors.bgOf(context),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.symmetric(horizontal: 28),
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  padding: const EdgeInsets.all(22),
                  decoration: BoxDecoration(
                    color: primary.withValues(alpha: 0.12),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: primary.withValues(alpha: 0.25),
                      width: 1.5,
                    ),
                  ),
                  child: Icon(LucideIcons.shieldCheck, size: 40, color: primary),
                ),
                const SizedBox(height: 20),
                Text(
                  'Node Pailot Protected',
                  style: TextStyle(
                    fontSize: 20,
                    fontWeight: FontWeight.w800,
                    letterSpacing: -0.4,
                    color: AppColors.textPrimaryOf(context),
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  'Enter device passcode or scan biometrics',
                  style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13),
                ),
                const SizedBox(height: 24),

                // PIN Dots
                Row(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: List.generate(6, (i) {
                    final filled = i < _pin.length;
                    return Container(
                      margin: const EdgeInsets.symmetric(horizontal: 7),
                      width: 13,
                      height: 13,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: filled ? primary : Colors.transparent,
                        border: Border.all(
                          color: filled ? primary : AppColors.borderOf(context),
                          width: 1.5,
                        ),
                      ),
                    );
                  }),
                ),

                if (_error != null || _isLockedOut) ...[
                  const SizedBox(height: 14),
                  Text(
                    _isLockedOut ? _lockoutText : _error!,
                    style: const TextStyle(color: AppColors.danger, fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
                ] else ...[
                  const SizedBox(height: 14),
                ],

                const SizedBox(height: 14),

                // Keypad
                Container(
                  constraints: const BoxConstraints(maxWidth: 280),
                  child: Column(
                    children: [
                      _buildRow(['1', '2', '3']),
                      const SizedBox(height: 14),
                      _buildRow(['4', '5', '6']),
                      const SizedBox(height: 14),
                      _buildRow(['7', '8', '9']),
                      const SizedBox(height: 14),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceAround,
                        children: [
                          if (_biometricAvailable)
                            IconButton(
                              icon: Icon(LucideIcons.fingerprint, size: 28, color: primary),
                              onPressed: _promptBiometrics,
                            )
                          else
                            const SizedBox(width: 64),
                          _buildNumBtn('0'),
                          IconButton(
                            icon: Icon(LucideIcons.delete, size: 22, color: AppColors.textSecondaryOf(context)),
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
      borderRadius: BorderRadius.circular(32),
      child: Container(
        width: 64,
        height: 64,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          color: AppColors.cardOf(context),
          border: Border.all(color: AppColors.borderOf(context)),
        ),
        alignment: Alignment.center,
        child: Text(
          digit,
          style: TextStyle(
            fontSize: 22,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
      ),
    );
  }
}
