// ignore_for_file: deprecated_member_use, prefer_const_constructors_in_immutables
import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import '../../data/services/ssh_service.dart';
import '../common/accessory_keyboard_bar.dart';
import 'vnc_viewer_canvas.dart';

/// Advanced RVNC / bVNC-grade Cloud Desktop Viewer with:
/// - Single Moveable / Draggable Floating Control Capsule (never clutters screen)
/// - High-speed zero-freeze canvas with Direct Touch & Virtual Trackpad Mouse gestures
/// - Auto-Keyboard popup on window/canvas tap + Android Backspace & Enter support
/// - Collapsible F1-F12 Function & Shortcut Accessory Bar (docked above soft keyboard)
/// - Comprehensive VNC Display Controls: Device Fit, Stretch, 1:1 Pixel, Custom Zoom
/// - Remote X11 Resolution Switcher (720p, 1080p, XGA)
class VncDesktopTab extends ConsumerStatefulWidget {
  const VncDesktopTab({
    super.key,
    required this.profile,
    required this.onOpenSetupWizard,
  });

  final ServerProfile profile;
  final VoidCallback onOpenSetupWizard;

  @override
  ConsumerState<VncDesktopTab> createState() => _VncDesktopTabState();
}

class _VncDesktopTabState extends ConsumerState<VncDesktopTab>
    with AutomaticKeepAliveClientMixin {
  final _canvasKey = GlobalKey<VncViewerCanvasState>();

  VncTunnelSession? _tunnel;
  String? _vncPassword;
  int _activePort = 5901;
  List<int> _detectedPorts = [];
  bool _initializing = true;
  String? _error;
  bool _needsPassword = false;

  // Moveable Floating Control State
  Offset _floatingPos = const Offset(16, 24);
  bool _controlsExpanded = false;

  // Display & Interaction Settings
  VncInteractionMode _interactionMode = VncInteractionMode.touch;
  VncDisplayFit _displayFit = VncDisplayFit.fitDevice;
  double _customScale = 1.0;
  double _mouseSensitivity = 1.4;

  // Keyboard & Input Settings
  bool _showAccessoryBar = false;
  bool _showFnRow = false;
  bool _ctrlActive = false;
  bool _altActive = false;
  bool _shiftActive = false;

  final _passwordController = TextEditingController();
  final _portController = TextEditingController();
  final _hiddenInputController = TextEditingController();
  final _hiddenInputFocusNode = FocusNode();

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _resetHiddenInput();
    _startTunnel();
  }

  void _resetHiddenInput() {
    _hiddenInputController.value = const TextEditingValue(
      text: '   ',
      selection: TextSelection.collapsed(offset: 3),
    );
  }

  Future<void> _startTunnel({int? forcePort, String? forcePassword}) async {
    if (!mounted) return;
    setState(() {
      _initializing = true;
      _error = null;
      _needsPassword = false;
    });

    try {
      final vault = ref.read(credentialVaultProvider);
      final savedPass = forcePassword ?? await vault.getVncPassword(widget.profile.id);
      final savedPort = forcePort ?? await vault.getVncPort(widget.profile.id);

      // Check workspace status and find running VNC servers
      final status = await ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
      _detectedPorts = status.detectedVncPorts;

      if (!status.vncRunning && savedPort == null) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _error = 'NOT_CONFIGURED';
        });
        return;
      }

      // Determine target port (saved port -> detected port -> fallback 5901)
      final targetPort = savedPort ?? status.activeVncPort;
      _activePort = targetPort;
      _portController.text = targetPort.toString();

      // If password is not stored, prompt user to enter it
      if (savedPass == null || savedPass.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _needsPassword = true;
        });
        return;
      }

      _vncPassword = savedPass;

      // Close previous tunnel if any
      await _tunnel?.close();
      _tunnel = null;

      // Open secure loopback SSH tunnel (phone 127.0.0.1:auto -> VPS 127.0.0.1:targetPort)
      final tunnel = await ref.read(connectionManagerProvider).openVncTunnel(
            widget.profile,
            remotePort: targetPort,
          );

      if (!mounted) {
        tunnel.close();
        return;
      }

      setState(() {
        _tunnel = tunnel;
        _initializing = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _initializing = false;
      });
    }
  }

  Future<void> _saveAndConnect() async {
    final pass = _passwordController.text.trim();
    final port = int.tryParse(_portController.text.trim()) ?? _activePort;

    if (pass.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please enter your VNC password'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    final vault = ref.read(credentialVaultProvider);
    await vault.setVncPassword(widget.profile.id, pass);
    await vault.setVncPort(widget.profile.id, port);

    _startTunnel(forcePort: port, forcePassword: pass);
  }

  @override
  void dispose() {
    _tunnel?.close();
    _passwordController.dispose();
    _portController.dispose();
    _hiddenInputController.dispose();
    _hiddenInputFocusNode.dispose();
    super.dispose();
  }

  // ── Key Event Synthesis for VNC ──

  void _sendVncLogicalKey(LogicalKeyboardKey key) {
    HapticFeedback.selectionClick();
    _canvasKey.currentState?.sendLogicalKey(key);
  }

  void _sendFunctionKey(int fNum) {
    const map = {
      1: LogicalKeyboardKey.f1,
      2: LogicalKeyboardKey.f2,
      3: LogicalKeyboardKey.f3,
      4: LogicalKeyboardKey.f4,
      5: LogicalKeyboardKey.f5,
      6: LogicalKeyboardKey.f6,
      7: LogicalKeyboardKey.f7,
      8: LogicalKeyboardKey.f8,
      9: LogicalKeyboardKey.f9,
      10: LogicalKeyboardKey.f10,
      11: LogicalKeyboardKey.f11,
      12: LogicalKeyboardKey.f12,
    };
    final key = map[fNum];
    if (key != null) {
      _sendVncLogicalKey(key);
    }
  }

  void _sendSpecialKey(String spec) {
    if (spec == '\x1b') {
      _sendVncLogicalKey(LogicalKeyboardKey.escape);
    } else if (spec == '\t') {
      _sendVncLogicalKey(LogicalKeyboardKey.tab);
    } else if (spec == '\r') {
      _sendVncLogicalKey(LogicalKeyboardKey.enter);
    } else if (spec == '\x7f') {
      _sendVncLogicalKey(LogicalKeyboardKey.backspace);
    } else if (spec == '\x1b[A') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowUp);
    } else if (spec == '\x1b[B') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowDown);
    } else if (spec == '\x1b[D') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowLeft);
    } else if (spec == '\x1b[C') {
      _sendVncLogicalKey(LogicalKeyboardKey.arrowRight);
    } else if (spec == '\x1b[H') {
      _sendVncLogicalKey(LogicalKeyboardKey.home);
    } else if (spec == '\x1b[F') {
      _sendVncLogicalKey(LogicalKeyboardKey.end);
    } else if (spec == '\x1b[5~') {
      _sendVncLogicalKey(LogicalKeyboardKey.pageUp);
    } else if (spec == '\x1b[6~') {
      _sendVncLogicalKey(LogicalKeyboardKey.pageDown);
    } else if (spec == '\x1b[3~') {
      _sendVncLogicalKey(LogicalKeyboardKey.delete);
    } else {
      _sendTextDirect(spec);
    }
  }

  void _sendCtrlCombo(String ch) {
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe3); // Ctrl Left
    final code = ch.toLowerCase().codeUnitAt(0);
    _canvasKey.currentState?.sendKey(down: true, key: code);

    Future.delayed(const Duration(milliseconds: 40), () {
      _canvasKey.currentState?.sendKey(down: false, key: code);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe3);
    });
  }

  void _sendCtrlAltDel() {
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe3); // Ctrl Left
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe9); // Alt Left
    _canvasKey.currentState?.sendKey(down: true, key: 0xffff); // Delete

    Future.delayed(const Duration(milliseconds: 60), () {
      _canvasKey.currentState?.sendKey(down: false, key: 0xffff);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe9);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe3);
    });
  }

  void _sendSuperKey() {
    _sendVncLogicalKey(LogicalKeyboardKey.metaLeft);
  }

  Future<void> _sendTextDirect(String text) async {
    for (final char in text.runes) {
      final code = String.fromCharCode(char).codeUnitAt(0);
      _canvasKey.currentState?.sendKey(down: true, key: code);
      await Future.delayed(const Duration(milliseconds: 15));
      _canvasKey.currentState?.sendKey(down: false, key: code);
      await Future.delayed(const Duration(milliseconds: 10));
    }
  }

  Future<void> _showClipboardInspector() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final clipText = data?.text ?? '';

    if (!mounted) return;

    final controller = TextEditingController(text: clipText);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => Padding(
        padding: EdgeInsets.only(
          bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
          left: 18,
          right: 18,
          top: 14,
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                decoration: BoxDecoration(
                  color: AppColors.borderOf(context),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                const Icon(LucideIcons.clipboardCheck, size: 20, color: AppColors.primary),
                const SizedBox(width: 8),
                Text(
                  'Remote Desktop Clipboard Inspector',
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: AppColors.textPrimaryOf(context),
                  ),
                ),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: AppColors.primary.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    '${clipText.length} chars',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.primary,
                      fontFamily: 'monospace',
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              'Inspect and edit text payload before typing into remote desktop.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context)),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: controller,
              maxLines: 5,
              style: TextStyle(
                fontFamily: 'monospace',
                fontSize: 12.5,
                color: AppColors.textPrimaryOf(context),
              ),
              decoration: InputDecoration(
                hintText: clipText.isEmpty ? 'Clipboard is currently empty' : null,
                filled: true,
                fillColor: AppColors.cardOf(context),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
              ),
            ),
            const SizedBox(height: 14),
            Row(
              children: [
                OutlinedButton(
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel'),
                ),
                const Spacer(),
                FilledButton.icon(
                  onPressed: () {
                    final textToSend = controller.text;
                    Navigator.pop(ctx);
                    if (textToSend.isNotEmpty) {
                      _sendTextDirect(textToSend);
                      _syncToRemoteClipboard(textToSend);
                    }
                  },
                  icon: const Icon(LucideIcons.send, size: 14),
                  label: const Text('Inject into Desktop'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _syncToRemoteClipboard(String text) async {
    try {
      final ssh = ref.read(sshServiceProvider);
      final b64 = base64Encode(utf8.encode(text));
      await ssh.exec(
        widget.profile,
        'export DISPLAY=:${_activePort - 5900}; echo "$b64" | base64 -d | (xclip -selection clipboard 2>/dev/null || xsel -b -i 2>/dev/null || cat > /dev/null)',
      );
    } catch (_) {}
  }

  void _toggleSoftKeyboard() {
    if (_hiddenInputFocusNode.hasFocus) {
      _hiddenInputFocusNode.unfocus();
      setState(() => _showAccessoryBar = false);
    } else {
      _hiddenInputFocusNode.requestFocus();
      setState(() => _showAccessoryBar = true);
    }
  }

  Future<void> _changeRemoteResolution(String res) async {
    try {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Applying resolution $res on remote display…'),
          duration: const Duration(seconds: 2),
        ),
      );
      final ssh = ref.read(sshServiceProvider);
      await ssh.exec(
        widget.profile,
        'export DISPLAY=:${_activePort - 5900}; xrandr -s $res 2>/dev/null || xrandr --fb $res 2>/dev/null',
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to set resolution: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  // ── VNC Settings Modal Sheet ──

  void _showVncSettingsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return StatefulBuilder(
          builder: (context, setSheetState) {
            return Padding(
              padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
              child: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Center(
                      child: Container(
                        width: 40,
                        height: 4,
                        decoration: BoxDecoration(
                          color: AppColors.borderOf(context),
                          borderRadius: BorderRadius.circular(2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        const Icon(LucideIcons.slidersHorizontal, color: AppColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Text(
                          'VNC Desktop & Input Settings',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimaryOf(context),
                          ),
                        ),
                        const Spacer(),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: const Color(0xFF10B981).withValues(alpha: 0.2),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            'Port $_activePort',
                            style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: Color(0xFF10B981),
                              fontFamily: 'monospace',
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // ── Interaction & Mouse Mode ──
                    Text(
                      'INTERACTION & MOUSE MODE',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondaryOf(context),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<VncInteractionMode>(
                      segments: const [
                        ButtonSegment(
                          value: VncInteractionMode.touch,
                          label: Text('Touch'),
                          icon: Icon(LucideIcons.hand, size: 14),
                        ),
                        ButtonSegment(
                          value: VncInteractionMode.trackpad,
                          label: Text('Trackpad'),
                          icon: Icon(LucideIcons.mousePointer, size: 14),
                        ),
                        ButtonSegment(
                          value: VncInteractionMode.panZoom,
                          label: Text('Pan/Zoom'),
                          icon: Icon(LucideIcons.zoomIn, size: 14),
                        ),
                      ],
                      selected: {_interactionMode},
                      onSelectionChanged: (val) {
                        setSheetState(() => _interactionMode = val.first);
                        setState(() => _interactionMode = val.first);
                      },
                    ),
                    const SizedBox(height: 10),
                    Text(
                      _interactionMode == VncInteractionMode.touch
                          ? '• Touch Mode: Tap anywhere to click that exact desktop spot. Long-press = Right Click.'
                          : _interactionMode == VncInteractionMode.trackpad
                              ? '• Trackpad Mode: Drag finger to move visible mouse cursor. 2-finger scroll = Wheel up/down.'
                              : '• Pan/Zoom Mode: Drag freely to pan and pinch-to-zoom across high-res displays.',
                      style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)),
                    ),

                    if (_interactionMode == VncInteractionMode.trackpad) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Text('Mouse Sensitivity', style: TextStyle(fontSize: 13)),
                          const Spacer(),
                          Text('${_mouseSensitivity.toStringAsFixed(1)}x',
                              style: const TextStyle(fontFamily: 'monospace', color: AppColors.primary)),
                        ],
                      ),
                      Slider(
                        min: 0.6,
                        max: 3.0,
                        divisions: 12,
                        value: _mouseSensitivity,
                        onChanged: (val) {
                          setSheetState(() => _mouseSensitivity = val);
                          setState(() => _mouseSensitivity = val);
                        },
                      ),
                    ],

                    const Divider(height: 24, color: Color(0xFF1E293B)),

                    // ── Display & Quality ──
                    const Text(
                      'PICTURE & DISPLAY FIT',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ChoiceChip(
                          label: const Text('Device Fit'),
                          selected: _displayFit == VncDisplayFit.fitDevice,
                          onSelected: (_) {
                            setSheetState(() => _displayFit = VncDisplayFit.fitDevice);
                            setState(() => _displayFit = VncDisplayFit.fitDevice);
                          },
                        ),
                        ChoiceChip(
                          label: const Text('Full Stretch'),
                          selected: _displayFit == VncDisplayFit.stretch,
                          onSelected: (_) {
                            setSheetState(() => _displayFit = VncDisplayFit.stretch);
                            setState(() => _displayFit = VncDisplayFit.stretch);
                          },
                        ),
                        ChoiceChip(
                          label: const Text('1:1 Native Pixel'),
                          selected: _displayFit == VncDisplayFit.oneToOne,
                          onSelected: (_) {
                            setSheetState(() => _displayFit = VncDisplayFit.oneToOne);
                            setState(() => _displayFit = VncDisplayFit.oneToOne);
                          },
                        ),
                        ChoiceChip(
                          label: const Text('Custom Scale'),
                          selected: _displayFit == VncDisplayFit.customScale,
                          onSelected: (_) {
                            setSheetState(() => _displayFit = VncDisplayFit.customScale);
                            setState(() => _displayFit = VncDisplayFit.customScale);
                          },
                        ),
                      ],
                    ),

                    if (_displayFit == VncDisplayFit.customScale) ...[
                      const SizedBox(height: 12),
                      Row(
                        children: [
                          const Text('Zoom Factor', style: TextStyle(fontSize: 13)),
                          const Spacer(),
                          Text('${(_customScale * 100).toInt()}%',
                              style: const TextStyle(fontFamily: 'monospace', color: AppColors.primary)),
                        ],
                      ),
                      Slider(
                        min: 0.5,
                        max: 2.5,
                        divisions: 8,
                        value: _customScale,
                        onChanged: (val) {
                          setSheetState(() => _customScale = val);
                          setState(() => _customScale = val);
                        },
                      ),
                    ],

                    const SizedBox(height: 12),
                    const Text('Change Remote Resolution (X11)', style: TextStyle(fontSize: 12, color: AppColors.textSecondary)),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        _QuickResBtn(label: '1024x768', onTap: () => _changeRemoteResolution('1024x768')),
                        const SizedBox(width: 8),
                        _QuickResBtn(label: '1280x720', onTap: () => _changeRemoteResolution('1280x720')),
                        const SizedBox(width: 8),
                        _QuickResBtn(label: '1920x1080', onTap: () => _changeRemoteResolution('1920x1080')),
                      ],
                    ),

                    const Divider(height: 24, color: Color(0xFF1E293B)),

                    // ── System Signals ──
                    const Text(
                      'SYSTEM SIGNALS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondary,
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _sendCtrlAltDel();
                            },
                            icon: const Icon(LucideIcons.shieldAlert, size: 14),
                            label: const Text('Ctrl+Alt+Del', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: OutlinedButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              _sendSuperKey();
                            },
                            icon: const Icon(LucideIcons.layoutGrid, size: 14),
                            label: const Text('Super / Win', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _showSendTextDialog();
                      },
                      icon: const Icon(LucideIcons.fileText, size: 14),
                      label: const Text('Send Multi-Line Text / Script', style: TextStyle(fontSize: 12)),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(double.infinity, 40)),
                    ),

                    const Divider(height: 24, color: Color(0xFF1E293B)),

                    // ── Port & Password ──
                    Row(
                      children: [
                        Expanded(
                          child: TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              setState(() => _needsPassword = true);
                            },
                            icon: const Icon(LucideIcons.keyRound, size: 14),
                            label: const Text('Change Password / Port', style: TextStyle(fontSize: 12)),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _startTunnel();
                          },
                          icon: const Icon(LucideIcons.refreshCw, size: 14),
                          label: const Text('Reconnect', style: TextStyle(fontSize: 12)),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            );
          },
        );
      },
    );
  }

  void _showSendTextDialog() {
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        title: Text(
          'Send Text to Remote Desktop',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
        content: TextField(
          controller: controller,
          maxLines: 5,
          autofocus: true,
          style: TextStyle(color: AppColors.textPrimaryOf(context), fontSize: 13),
          decoration: const InputDecoration(
            hintText: 'Type or paste commands/text to inject directly into active window...',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () {
              final text = controller.text;
              Navigator.pop(ctx);
              if (text.isNotEmpty) {
                _sendTextDirect(text);
              }
            },
            icon: const Icon(LucideIcons.send, size: 14),
            label: const Text('Inject Text'),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    if (_initializing) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(color: AppColors.primary),
            const SizedBox(height: 16),
            const Text(
              'Opening Secure SSH Loopback Tunnel…',
              style: TextStyle(color: AppColors.textPrimary, fontWeight: FontWeight.w600),
            ),
            const SizedBox(height: 6),
            Text(
              'Forwarding to VPS 127.0.0.1:$_activePort (Zero Public Exposure)',
              style: TextStyle(
                color: AppColors.textSecondary.withValues(alpha: 0.8),
                fontSize: 12,
              ),
            ),
          ],
        ),
      );
    }

    if (_needsPassword) {
      return Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: Container(
            constraints: const BoxConstraints(maxWidth: 420),
            padding: const EdgeInsets.all(22),
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.border),
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF10B981).withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: const Icon(LucideIcons.monitorCheck, color: Color(0xFF10B981), size: 22),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text(
                            'VNC Server Detected',
                            style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
                          ),
                          Text(
                            _detectedPorts.isNotEmpty
                                ? 'Active port: ${_detectedPorts.join(', ')}'
                                : 'Enter port & password',
                            style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 18),
                const Text(
                  'Enter your VNC password to connect. It will be encrypted in your device Keystore.',
                  style: TextStyle(color: AppColors.textSecondary, fontSize: 13, height: 1.4),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: _portController,
                  keyboardType: TextInputType.number,
                  decoration: const InputDecoration(
                    labelText: 'VNC Port',
                    prefixIcon: Icon(LucideIcons.hash, size: 16),
                    helperText: 'Default 5901 or 5999',
                  ),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _passwordController,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'VNC Password',
                    prefixIcon: Icon(LucideIcons.lock, size: 16),
                  ),
                ),
                const SizedBox(height: 20),
                FilledButton.icon(
                  onPressed: _saveAndConnect,
                  icon: const Icon(LucideIcons.arrowRight, size: 16),
                  label: const Text('Connect to Cloud Desktop'),
                  style: FilledButton.styleFrom(
                    minimumSize: const Size(double.infinity, 48),
                  ),
                ),
                const SizedBox(height: 10),
                Center(
                  child: TextButton.icon(
                    onPressed: widget.onOpenSetupWizard,
                    icon: const Icon(LucideIcons.sparkles, size: 14),
                    label: const Text('Or Setup New Isolated VNC (:10+)', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    if (_error == 'NOT_CONFIGURED') {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(28),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.12),
                  shape: BoxShape.circle,
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
                ),
                child: const Icon(LucideIcons.monitor, size: 42, color: AppColors.primary),
              ),
              const SizedBox(height: 20),
              const Text(
                'Cloud Desktop Not Setup',
                style: TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textPrimary,
                ),
              ),
              const SizedBox(height: 10),
              const Text(
                'Persistent Terminal and Secure VNC Desktop are not initialized on this server yet.\n(Setup uses isolated display :10+ to preserve any existing setups).',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 13,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 24),
              FilledButton.icon(
                onPressed: widget.onOpenSetupWizard,
                icon: const Icon(LucideIcons.sparkles, size: 18),
                label: const Text('Setup Desktop & Terminal (1-Click)'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size(260, 48),
                ),
              ),
            ],
          ),
        ),
      );
    }

    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.alertTriangle, size: 42, color: AppColors.danger),
              const SizedBox(height: 16),
              const Text(
                'VNC Connection Failed',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 8),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 24),
              Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  OutlinedButton.icon(
                    onPressed: () => setState(() => _needsPassword = true),
                    icon: const Icon(LucideIcons.keyRound, size: 16),
                    label: const Text('Edit Port / Pass'),
                  ),
                  const SizedBox(width: 12),
                  FilledButton.icon(
                    onPressed: _startTunnel,
                    icon: const Icon(LucideIcons.refreshCw, size: 16),
                    label: const Text('Retry'),
                  ),
                ],
              ),
            ],
          ),
        ),
      );
    }

    final localPort = _tunnel?.localPort ?? 5900;

    return Stack(
      children: [
        // 1. The Interactive VNC Canvas Surface (Zero-freeze, direct touch + virtual trackpad)
        Positioned.fill(
          child: Container(
            color: const Color(0xFF030712),
            child: VncViewerCanvas(
              key: _canvasKey,
              hostName: '127.0.0.1',
              port: localPort,
              password: _vncPassword,
              interactionMode: _interactionMode,
              displayFit: _displayFit,
              customScale: _customScale,
              mouseSensitivity: _mouseSensitivity,
              onCanvasTap: () {
                // Auto-open soft keyboard when tapping canvas so user can type into remote input boxes
                if (!_hiddenInputFocusNode.hasFocus) {
                  _hiddenInputFocusNode.requestFocus();
                  setState(() => _showAccessoryBar = true);
                }
              },
              onError: (err) {
                if (mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text('VNC error: $err (wrong password?)'),
                      backgroundColor: AppColors.danger,
                      action: SnackBarAction(
                        label: 'Change Pass',
                        textColor: Colors.white,
                        onPressed: () => setState(() => _needsPassword = true),
                      ),
                    ),
                  );
                }
              },
            ),
          ),
        ),

        // 2. Hidden TextField for Android Soft Keyboard Auto-Popup & Key Catching (Enter, Backspace, Alphanumerics)
        Positioned(
          left: -100,
          top: -100,
          width: 10,
          height: 10,
          child: Focus(
            focusNode: _hiddenInputFocusNode,
            onKeyEvent: (node, event) {
              if (event is KeyDownEvent) {
                if (event.logicalKey == LogicalKeyboardKey.enter ||
                    event.logicalKey == LogicalKeyboardKey.numpadEnter) {
                  _sendVncLogicalKey(LogicalKeyboardKey.enter);
                  return KeyEventResult.handled;
                } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
                  _sendVncLogicalKey(LogicalKeyboardKey.backspace);
                  return KeyEventResult.handled;
                } else if (event.logicalKey == LogicalKeyboardKey.tab) {
                  _sendVncLogicalKey(LogicalKeyboardKey.tab);
                  return KeyEventResult.handled;
                } else if (event.logicalKey == LogicalKeyboardKey.escape) {
                  _sendVncLogicalKey(LogicalKeyboardKey.escape);
                  return KeyEventResult.handled;
                }
              }
              return KeyEventResult.ignored;
            },
            child: TextField(
              controller: _hiddenInputController,
              autofocus: false,
              enableSuggestions: false,
              autocorrect: false,
              keyboardType: TextInputType.text,
              textInputAction: TextInputAction.none,
              onChanged: (val) {
                if (val.length < 3) {
                  // Backspace was pressed on soft keyboard!
                  _sendVncLogicalKey(LogicalKeyboardKey.backspace);
                  _resetHiddenInput();
                } else if (val.contains('\n')) {
                  // Enter was pressed on soft keyboard!
                  _sendVncLogicalKey(LogicalKeyboardKey.enter);
                  _resetHiddenInput();
                } else if (val.length > 3) {
                  // Characters were typed!
                  final typed = val.substring(3);
                  for (final codeUnit in typed.codeUnits) {
                    _canvasKey.currentState?.sendKey(down: true, key: codeUnit);
                    Future.delayed(const Duration(milliseconds: 25), () {
                      _canvasKey.currentState?.sendKey(down: false, key: codeUnit);
                    });
                  }
                  _resetHiddenInput();
                }
              },
            ),
          ),
        ),

        // 3. SINGLE MOVEABLE / DRAGGABLE FLOATING CONTROL CAPSULE
        Positioned(
          left: _floatingPos.dx,
          top: _floatingPos.dy,
          child: GestureDetector(
            onPanUpdate: (details) {
              setState(() {
                _floatingPos += details.delta;
              });
            },
            child: Material(
              color: Colors.transparent,
              elevation: 8,
              borderRadius: BorderRadius.circular(16),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.94),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.5), width: 1.2),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.6),
                      blurRadius: 12,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header Bar (Move Handle & Collapse/Expand Toggle)
                    InkWell(
                      onTap: () => setState(() => _controlsExpanded = !_controlsExpanded),
                      borderRadius: BorderRadius.circular(8),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(LucideIcons.gripHorizontal, size: 14, color: AppColors.textSecondary),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                            decoration: BoxDecoration(
                              color: AppColors.primary.withValues(alpha: 0.2),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  _interactionMode == VncInteractionMode.touch
                                      ? LucideIcons.hand
                                      : _interactionMode == VncInteractionMode.trackpad
                                          ? LucideIcons.mousePointer
                                          : LucideIcons.zoomIn,
                                  size: 12,
                                  color: AppColors.primary,
                                ),
                                const SizedBox(width: 4),
                                Text(
                                  _interactionMode == VncInteractionMode.touch
                                      ? 'Touch'
                                      : _interactionMode == VncInteractionMode.trackpad
                                          ? 'Mouse'
                                          : 'Pan',
                                  style: const TextStyle(
                                    fontSize: 11,
                                    fontWeight: FontWeight.w700,
                                    color: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 6),
                          Icon(
                            _controlsExpanded ? LucideIcons.chevronUp : LucideIcons.chevronDown,
                            size: 14,
                            color: AppColors.textSecondary,
                          ),
                        ],
                      ),
                    ),

                    // Expanded Controls Panel
                    if (_controlsExpanded) ...[
                      const SizedBox(height: 8),
                      // 1. Mode Switcher
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MiniBtn(
                            label: 'Touch',
                            icon: LucideIcons.hand,
                            active: _interactionMode == VncInteractionMode.touch,
                            onTap: () => setState(() => _interactionMode = VncInteractionMode.touch),
                          ),
                          _MiniBtn(
                            label: 'Mouse',
                            icon: LucideIcons.mousePointer,
                            active: _interactionMode == VncInteractionMode.trackpad,
                            onTap: () => setState(() => _interactionMode = VncInteractionMode.trackpad),
                          ),
                          _MiniBtn(
                            label: 'Pan',
                            icon: LucideIcons.zoomIn,
                            active: _interactionMode == VncInteractionMode.panZoom,
                            onTap: () => setState(() => _interactionMode = VncInteractionMode.panZoom),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // 2. Mouse Clicks & Wheel
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MiniBtn(
                            label: 'Left',
                            onTap: () => _canvasKey.currentState?.sendClick(),
                          ),
                          _MiniBtn(
                            label: 'Right',
                            highlight: true,
                            onTap: () => _canvasKey.currentState?.sendClick(rightClick: true),
                          ),
                          _MiniBtn(
                            label: '2x',
                            onTap: () => _canvasKey.currentState?.sendClick(doubleClick: true),
                          ),
                          _MiniBtn(
                            label: '▲',
                            onTap: () => _canvasKey.currentState?.sendScroll(up: true),
                          ),
                          _MiniBtn(
                            label: '▼',
                            onTap: () => _canvasKey.currentState?.sendScroll(up: false),
                          ),
                        ],
                      ),
                      const SizedBox(height: 6),

                      // 3. Quick Tools Row
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          _MiniIconBtn(
                            icon: LucideIcons.keyboard,
                            tooltip: 'Keyboard',
                            onTap: _toggleSoftKeyboard,
                          ),
                          _MiniIconBtn(
                            icon: _showAccessoryBar ? LucideIcons.panelBottomClose : LucideIcons.panelBottomOpen,
                            tooltip: 'Fn Bar',
                            onTap: () => setState(() => _showAccessoryBar = !_showAccessoryBar),
                          ),
                          _MiniIconBtn(
                            icon: LucideIcons.expand,
                            tooltip: 'Cycle Fit',
                            onTap: () {
                              setState(() {
                                if (_displayFit == VncDisplayFit.fitDevice) {
                                  _displayFit = VncDisplayFit.stretch;
                                } else if (_displayFit == VncDisplayFit.stretch) {
                                  _displayFit = VncDisplayFit.oneToOne;
                                } else {
                                  _displayFit = VncDisplayFit.fitDevice;
                                }
                              });
                            },
                          ),
                          _MiniIconBtn(
                            icon: LucideIcons.clipboardPaste,
                            tooltip: 'Paste',
                            onTap: _showClipboardInspector,
                          ),
                          _MiniIconBtn(
                            icon: LucideIcons.settings2,
                            tooltip: 'Settings',
                            onTap: _showVncSettingsSheet,
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),

        // 4. Optional Collapsible Docked Accessory Keyboard Bar
        if (_showAccessoryBar)
          Positioned(
            left: 0,
            right: 0,
            bottom: 0,
            child: AccessoryKeyboardBar(
              ctrlActive: _ctrlActive,
              altActive: _altActive,
              shiftActive: _shiftActive,
              showFnRow: _showFnRow,
              onToggleCtrl: () => setState(() => _ctrlActive = !_ctrlActive),
              onToggleAlt: () => setState(() => _altActive = !_altActive),
              onToggleShift: () => setState(() => _shiftActive = !_shiftActive),
              onToggleFnRow: () => setState(() => _showFnRow = !_showFnRow),
              onSendText: (txt) => _sendSpecialKey(txt),
              onSendSpecial: (spec) => _sendSpecialKey(spec),
              onSendCtrl: (ch) => _sendCtrlCombo(ch),
              onSendFunctionKey: (fNum) => _sendFunctionKey(fNum),
              onPaste: _showClipboardInspector,
              onToggleKeyboard: _toggleSoftKeyboard,
            ),
          ),
      ],
    );
  }
}

class _MiniBtn extends StatelessWidget {
  const _MiniBtn({
    required this.label,
    this.icon,
    this.active = false,
    this.highlight = false,
    required this.onTap,
  });

  final String label;
  final IconData? icon;
  final bool active;
  final bool highlight;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primary
              : highlight
                  ? const Color(0xFF6366F1).withValues(alpha: 0.25)
                  : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(
            color: active
                ? AppColors.primary
                : highlight
                    ? const Color(0xFF818CF8)
                    : const Color(0xFF334155),
            width: 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 11, color: active ? Colors.white : AppColors.textSecondary),
              const SizedBox(width: 3),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 10.5,
                fontWeight: active || highlight ? FontWeight.w700 : FontWeight.w500,
                color: active
                    ? Colors.white
                    : highlight
                        ? const Color(0xFF818CF8)
                        : AppColors.textPrimary,
                fontFamily: 'monospace',
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniIconBtn extends StatelessWidget {
  const _MiniIconBtn({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          color: const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(6),
          border: Border.all(color: const Color(0xFF334155), width: 0.8),
        ),
        child: Icon(icon, size: 14, color: AppColors.textSecondary),
      ),
    );
  }
}

class _QuickResBtn extends StatelessWidget {
  const _QuickResBtn({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Expanded(
      child: OutlinedButton(
        onPressed: onTap,
        style: OutlinedButton.styleFrom(
          visualDensity: VisualDensity.compact,
          padding: EdgeInsets.zero,
        ),
        child: Text(label, style: const TextStyle(fontSize: 11)),
      ),
    );
  }
}
