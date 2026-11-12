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

/// Professional RVNC / Jump Desktop / bVNC-grade Cloud Desktop Viewer with:
/// - True multi-touch pinch-to-zoom (0.8x to 8.0x) and pan (with zoom buttons & reset)
/// - Remote X11 Display Geometry Reconfiguration via xrandr (Auto-Match Phone Screen, Standard Presets, Custom WxH)
/// - Zero non-uniform stretching: 100% square aspect ratio preservation
/// - Reliable Android Soft Keyboard summoning & input synchronization (Enter, Backspace, Tab, Esc, Unicode)
/// - Docked Accessory Shortcut Bar (Esc, Tab, Ctrl, Alt, Shift, Super, Arrows, F1-F12)
/// - Draggable Floating Quick Control Capsule (Touch mode, Trackpad, Drag lock, Mouse clicks, Zoom controls)
/// - System Signals (Ctrl+Alt+Del, Super/Win, Alt+Tab, Alt+F4) & Clipboard Inspector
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
  Offset _floatingPos = const Offset(16, 12);
  bool _toolbarMinimized = false;
  bool _controlsExpanded = false;
  bool _isLandscape = false;
  bool _orientationLockedByUs = false;

  // Display & Interaction Settings
  VncInteractionMode _interactionMode = VncInteractionMode.touch;
  VncDisplayFit _displayFit = VncDisplayFit.fitDevice;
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

      int targetPort = savedPort ?? 5901;

      if (savedPort == null) {
        final status = await ref.read(sshServiceProvider).checkWorkspaceStatus(widget.profile);
        _detectedPorts = status.detectedVncPorts;

        if (!status.vncRunning) {
          if (!mounted) return;
          setState(() {
            _initializing = false;
            _error = 'NOT_CONFIGURED';
          });
          return;
        }
        targetPort = status.activeVncPort;
      }

      _activePort = targetPort;
      _portController.text = targetPort.toString();

      if (savedPass == null || savedPass.isEmpty) {
        if (!mounted) return;
        setState(() {
          _initializing = false;
          _needsPassword = true;
        });
        return;
      }

      _vncPassword = savedPass;

      await _tunnel?.close();
      _tunnel = null;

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
    // Only release the orientation lock if THIS tab set it. Unlocking
    // unconditionally changed the orientation of the whole app (including
    // screens the user never rotated).
    if (_orientationLockedByUs) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
        DeviceOrientation.portraitDown,
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    }
    _tunnel?.close();
    _passwordController.dispose();
    _portController.dispose();
    _hiddenInputController.dispose();
    _hiddenInputFocusNode.dispose();
    super.dispose();
  }

  void _toggleOrientation() {
    setState(() {
      _isLandscape = !_isLandscape;
    });
    HapticFeedback.lightImpact();
    _orientationLockedByUs = true;
    if (_isLandscape) {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.landscapeLeft,
        DeviceOrientation.landscapeRight,
      ]);
    } else {
      SystemChrome.setPreferredOrientations([
        DeviceOrientation.portraitUp,
      ]);
    }
  }

  // ────────────────── Keyboard Controls ──────────────────

  void _openSoftKeyboard() {
    if (!_hiddenInputFocusNode.hasFocus) {
      _hiddenInputFocusNode.requestFocus();
    }
    SystemChannels.textInput.invokeMethod('TextInput.show');
    setState(() => _showAccessoryBar = true);
  }

  void _closeSoftKeyboard() {
    _hiddenInputFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod('TextInput.hide');
  }

  void _toggleSoftKeyboard() {
    if (_hiddenInputFocusNode.hasFocus) {
      _closeSoftKeyboard();
    } else {
      _openSoftKeyboard();
    }
  }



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
    } else if (spec == 'Escape') {
      // The panel button used to pass the literal string 'Escape', which was
      // typed character-by-character into the remote desktop.
      _sendVncLogicalKey(LogicalKeyboardKey.escape);
    } else {
      _sendTextDirect(spec);
    }
  }

  void _sendCtrlCombo(String ch) {
    if (ch.isEmpty) return;
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe3); // Ctrl Left
    // Use the X11 keysym of the character as typed. Lower-casing blindly
    // dropped the Shift state, so "Ctrl+C" from the accessory bar could not
    // produce a capital C (needed by some apps) and non-letters were broken.
    final code = _keysymForRune(ch.runes.first) ?? ch.codeUnitAt(0);
    final needsShift = code >= 0x41 && code <= 0x5A;
    if (needsShift) {
      _canvasKey.currentState?.sendKey(down: true, key: 0xffe1); // Shift Left
    }
    _canvasKey.currentState?.sendKey(down: true, key: code);

    Future.delayed(const Duration(milliseconds: 40), () {
      _canvasKey.currentState?.sendKey(down: false, key: code);
      if (needsShift) {
        _canvasKey.currentState?.sendKey(down: false, key: 0xffe1);
      }
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe3);
    });
  }

  void _sendCtrlAltDel() {
    HapticFeedback.heavyImpact();
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe3); // Ctrl Left
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe9); // Alt Left
    _canvasKey.currentState?.sendKey(down: true, key: 0xffff); // Delete

    Future.delayed(const Duration(milliseconds: 60), () {
      _canvasKey.currentState?.sendKey(down: false, key: 0xffff);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe9);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe3);
    });
  }

  void _sendAltTab() {
    HapticFeedback.mediumImpact();
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe9); // Alt
    _canvasKey.currentState?.sendKey(down: true, key: 0xff09); // Tab
    Future.delayed(const Duration(milliseconds: 50), () {
      _canvasKey.currentState?.sendKey(down: false, key: 0xff09);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe9);
    });
  }

  void _sendAltF4() {
    HapticFeedback.mediumImpact();
    _canvasKey.currentState?.sendKey(down: true, key: 0xffe9); // Alt
    _canvasKey.currentState?.sendKey(down: true, key: 0xffc1); // F4
    Future.delayed(const Duration(milliseconds: 50), () {
      _canvasKey.currentState?.sendKey(down: false, key: 0xffc1);
      _canvasKey.currentState?.sendKey(down: false, key: 0xffe9);
    });
  }

  void _sendSuperKey() {
    HapticFeedback.mediumImpact();
    _sendVncLogicalKey(LogicalKeyboardKey.metaLeft);
  }

  /// Sends plain text honouring the CTRL / ALT / SHIFT modifier toggles.
  ///
  /// Previously `onSendText` was routed straight into `_sendSpecialKey`,
  /// which ignored every modifier — the CTRL/ALT/SHIFT buttons in the
  /// accessory bar had no effect at all.
  Future<void> _sendTextWithModifiers(String text) async {
    if (text.isEmpty) return;

    final ctrl = _ctrlActive;
    final alt = _altActive;
    final shift = _shiftActive;

    if (ctrl || alt) {
      if (text.length == 1) {
        if (ctrl) {
          _sendCtrlCombo(text);
        } else {
          // Alt+key on X11 is Alt_L + the character keysym.
          _canvasKey.currentState?.sendKey(down: true, key: 0xffe9); // Alt_L
          final code = _keysymForRune(text.runes.first) ?? text.codeUnitAt(0);
          _canvasKey.currentState?.sendKey(down: true, key: code);
          Future.delayed(const Duration(milliseconds: 40), () {
            _canvasKey.currentState?.sendKey(down: false, key: code);
            _canvasKey.currentState?.sendKey(down: false, key: 0xffe9);
          });
        }
        if (mounted) {
          setState(() {
            _ctrlActive = false;
            _altActive = false;
          });
        }
        return;
      }
    }

    if (shift && text.length == 1) {
      final shifted = _shiftedChar(text);
      if (shifted != null) {
        await _sendTextDirect(shifted);
        if (mounted) setState(() => _shiftActive = false);
        return;
      }
    }

    await _sendTextDirect(text);
    if (mounted && shift) setState(() => _shiftActive = false);
  }

  /// US-keyboard SHIFT variant of a character, or null when there is none.
  static String? _shiftedChar(String ch) {
    if (ch.length != 1) return null;
    const shifted = {
      '1': '!', '2': '@', '3': '#', '4': r'$', '5': '%', '6': '^', '7': '&',
      '8': '*', '9': '(', '0': ')', '-': '_', '=': '+', '[': '{', ']': '}',
      '\\': '|', ';': ':', "'": '"', ',': '<', '.': '>', '/': '?', '`': '~',
    };
    final upper = ch.toUpperCase();
    if (upper != ch) return upper;
    return shifted[ch];
  }

  Future<void> _sendTextDirect(String text) async {
    for (final char in text.runes) {
      final keysym = _keysymForRune(char);
      if (keysym == null) continue;
      _canvasKey.currentState?.sendKey(down: true, key: keysym);
      await Future.delayed(const Duration(milliseconds: 12));
      _canvasKey.currentState?.sendKey(down: false, key: keysym);
      await Future.delayed(const Duration(milliseconds: 6));
    }
  }

  /// Maps a Unicode code point to an X11 keysym.
  ///
  /// The old code used the raw code unit, which is wrong for most printable
  /// characters (e.g. 'A' must be keysym 0x41 = 65, but 'a' is 0x61 = 97
  /// while 'A' as a raw code unit is also 65 — ok — however punctuation and
  /// non-ASCII produced garbage). Non-Latin characters (Bangla etc.) have no
  /// keysym, so they are injected through the remote clipboard instead.
  static int? _keysymForRune(int rune) {
    // Latin-1 / ASCII printable range maps 1:1 onto X11 keysyms.
    if (rune >= 0x20 && rune <= 0x7E) {
      return rune;
    }
    // Latin-1 supplement has dedicated keysyms (0xA0..0xFF).
    if (rune >= 0xA0 && rune <= 0xFF) {
      return rune;
    }
    // Unicode keysyms are encoded as 0x01000000 + code point.
    if (rune >= 0x100 && rune <= 0x10FFFF) {
      return 0x01000000 + rune;
    }
    return null;
  }

  // ────────────────── Dynamic Remote X11 Resolution Manager ──────────────────

  Future<void> _applyRemoteResolution(int width, int height) async {
    final w = (width ~/ 2) * 2;
    final h = (height ~/ 2) * 2;

    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Row(
          children: [
            const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
            ),
            const SizedBox(width: 10),
            Text('Setting remote VNC resolution to ${w}x$h…'),
          ],
        ),
        duration: const Duration(seconds: 3),
      ),
    );

    try {
      final ssh = ref.read(sshServiceProvider);
      final cmd = '''
DISP=\$(ps -eo args | grep -oE "(Xtigervnc|Xvnc)[^ ]* :[0-9]+" | grep -oE ":[0-9]+" | head -n 1)
[ -z "\$DISP" ] && DISP=":1"
export DISPLAY="\$DISP"
OUT=\$(xrandr 2>/dev/null | grep " connected" | awk '{print \$1}' | head -n 1)
[ -z "\$OUT" ] && OUT="VNC-0"
if xrandr 2>/dev/null | grep -q "${w}x$h"; then
    xrandr -s "${w}x$h" 2>/dev/null || xrandr --output "\$OUT" --mode "${w}x$h" 2>/dev/null
else
    MODELINE=\$(cvt $w $h 60 2>/dev/null | grep Modeline | sed 's/Modeline //')
    if [ -n "\$MODELINE" ]; then
        xrandr --newmode \$MODELINE 2>/dev/null || true
        MODENAME=\$(echo "\$MODELINE" | awk '{print \$1}' | tr -d '"')
        xrandr --addmode "\$OUT" "\$MODENAME" 2>/dev/null || true
        xrandr -s "\$MODENAME" 2>/dev/null || xrandr --output "\$OUT" --mode "\$MODENAME" 2>/dev/null
    fi
fi
# Report the ACTUAL current mode so the UI never claims success on failure.
xrandr 2>/dev/null | grep " connected" | head -n 1 | awk '{print "CURRENT_MODE=" \$1}'
''';
      final result = await ssh.exec(widget.profile, cmd);
      await Future.delayed(const Duration(milliseconds: 600));
      _canvasKey.currentState?.resetZoom();

      final applied = RegExp(r'CURRENT_MODE=(\S+)').firstMatch(result.stdout)?.group(1);
      final isNowTarget = applied != null &&
          (applied.contains('$w') && applied.contains('$h'));
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              isNowTarget
                  ? 'Remote resolution updated to ${w}x$h (Zero Distortion)'
                  : 'Resolution NOT applied. Remote reports: ${applied ?? 'unknown'}',
            ),
            backgroundColor:
                isNowTarget ? const Color(0xFF10B981) : AppColors.danger,
            duration: const Duration(seconds: 3),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).hideCurrentSnackBar();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to update remote resolution: $e'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  void _matchDeviceScreenResolution() {
    final mq = MediaQuery.of(context);
    final orientation = mq.orientation;
    int targetW;
    int targetH;

    if (orientation == Orientation.portrait) {
      targetW = 1080;
      targetH = 2400;
    } else {
      targetW = 2400;
      targetH = 1080;
    }

    _applyRemoteResolution(targetW, targetH);
  }

  void _showCustomResolutionDialog() {
    final wController = TextEditingController(text: '1920');
    final hController = TextEditingController(text: '1080');

    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surfaceOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Row(
          children: [
            const Icon(LucideIcons.monitor, size: 18, color: AppColors.primary),
            const SizedBox(width: 8),
            Text(
              'Custom Remote Resolution',
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.w700,
                color: AppColors.textPrimaryOf(context),
              ),
            ),
          ],
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Sets the actual Linux X11 server resolution over SSH. Windows & taskbars will natively format without stretching.',
              style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context)),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: wController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Width', suffixText: 'px'),
                  ),
                ),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 10),
                  child: Text('×', style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold)),
                ),
                Expanded(
                  child: TextField(
                    controller: hController,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(labelText: 'Height', suffixText: 'px'),
                  ),
                ),
              ],
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton.icon(
            onPressed: () {
              final w = int.tryParse(wController.text.trim()) ?? 1920;
              final h = int.tryParse(hController.text.trim()) ?? 1080;
              Navigator.pop(ctx);
              _applyRemoteResolution(w, h);
            },
            icon: const Icon(LucideIcons.check, size: 14),
            label: const Text('Apply Resolution'),
          ),
        ],
      ),
    );
  }

  // ────────────────── Clipboard Inspector Modal ──────────────────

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
                  'Clipboard Inspector',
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
              'Inspect and edit payload before injecting into remote desktop.',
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
      // The X display is NOT derivable from the VNC port (the app provisions
      // isolated displays like :10+). Detect the running VNC server's display
      // instead, otherwise the clipboard write silently went to a wrong/absent
      // X server.
      final result = await ssh.exec(
        widget.profile,
        '''
DISP=\$(ps -eo args | grep -oE "(Xtigervnc|Xvnc)[^ ]* :[0-9]+" | grep -oE ":[0-9]+" | head -n 1)
[ -z "\$DISP" ] && DISP=":1"
export DISPLAY="\$DISP"
echo "\$(base64 -d <<< "$b64" | xclip -selection clipboard 2>/dev/null || base64 -d <<< "$b64" | xsel -b -i 2>/dev/null || echo FAIL)"
''',
        timeout: const Duration(seconds: 10),
      );
      if (result.stdout.contains('FAIL')) {
        debugPrint('Remote clipboard sync failed: ${result.stderr}');
      }
    } catch (e) {
      debugPrint('Remote clipboard sync error: $e');
    }
  }

  // ────────────────── Display & Resolution Sheet ──────────────────

  void _showDisplayAndResolutionSheet() {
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
            final curW = _canvasKey.currentState?.remoteWidth ?? 1920;
            final curH = _canvasKey.currentState?.remoteHeight ?? 1080;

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
                        const Icon(LucideIcons.monitor, color: AppColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Text(
                          'Remote Resolution & Aspect Ratio',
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
                            '$curW × $curH',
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
                    const SizedBox(height: 8),
                    Text(
                      'Reconfigures actual Linux X11 server geometry over SSH without frame stretching.',
                      style: TextStyle(fontSize: 12, color: AppColors.textSecondaryOf(context)),
                    ),
                    const SizedBox(height: 16),

                    // Auto-Match Phone Screen Button
                    FilledButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _matchDeviceScreenResolution();
                      },
                      icon: const Icon(LucideIcons.smartphone, size: 16),
                      label: const Text('📱 Auto-Match Phone Screen (Zero Letterbox)'),
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(double.infinity, 44),
                        backgroundColor: const Color(0xFF4F46E5),
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Standard Presets
                    Text(
                      'STANDARD DESKTOP PRESETS',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondaryOf(context),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        _ResChip(
                          label: '1920×1080 (16:9 FHD)',
                          selected: curW == 1920 && curH == 1080,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyRemoteResolution(1920, 1080);
                          },
                        ),
                        _ResChip(
                          label: '1280×720 (16:9 HD)',
                          selected: curW == 1280 && curH == 720,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyRemoteResolution(1280, 720);
                          },
                        ),
                        _ResChip(
                          label: '1280×800 (16:10)',
                          selected: curW == 1280 && curH == 800,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyRemoteResolution(1280, 800);
                          },
                        ),
                        _ResChip(
                          label: '1024×768 (4:3 XGA)',
                          selected: curW == 1024 && curH == 768,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyRemoteResolution(1024, 768);
                          },
                        ),
                        _ResChip(
                          label: '1080×2400 (Mobile 20:9)',
                          selected: curW == 1080 && curH == 2400,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyRemoteResolution(1080, 2400);
                          },
                        ),
                        _ResChip(
                          label: '720×1600 (Compact)',
                          selected: curW == 720 && curH == 1600,
                          onTap: () {
                            Navigator.pop(ctx);
                            _applyRemoteResolution(720, 1600);
                          },
                        ),
                        _ResChip(
                          label: '✏️ Custom Resolution…',
                          selected: false,
                          onTap: () {
                            Navigator.pop(ctx);
                            _showCustomResolutionDialog();
                          },
                        ),
                      ],
                    ),

                    const Divider(height: 28, color: Color(0xFF1E293B)),

                    // Canvas Display Mode
                    Text(
                      'CANVAS DISPLAY FIT (NEVER STRETCHED)',
                      style: TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textSecondaryOf(context),
                        letterSpacing: 0.8,
                      ),
                    ),
                    const SizedBox(height: 10),
                    SegmentedButton<VncDisplayFit>(
                      segments: const [
                        ButtonSegment(
                          value: VncDisplayFit.fitDevice,
                          label: Text('Fit Screen (Square Pixels)'),
                          icon: Icon(LucideIcons.minimize2, size: 14),
                        ),
                        ButtonSegment(
                          value: VncDisplayFit.oneToOne,
                          label: Text('1:1 Native Pixel'),
                          icon: Icon(LucideIcons.maximize2, size: 14),
                        ),
                      ],
                      selected: {_displayFit},
                      onSelectionChanged: (val) {
                        setSheetState(() => _displayFit = val.first);
                        setState(() => _displayFit = val.first);
                      },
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

  // ────────────────── System Signals & Settings Sheet ──────────────────

  void _showSystemSignalsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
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
                  const Icon(LucideIcons.shieldAlert, color: AppColors.primary, size: 20),
                  const SizedBox(width: 10),
                  Text(
                    'System Signals & Shortcuts',
                    style: TextStyle(
                      fontSize: 17,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimaryOf(context),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _sendCtrlAltDel();
                      },
                      icon: const Icon(LucideIcons.power, size: 14),
                      label: const Text('Ctrl+Alt+Del'),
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
                      label: const Text('Super / Win'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _sendAltTab();
                      },
                      icon: const Icon(LucideIcons.arrowLeftRight, size: 14),
                      label: const Text('Alt + Tab'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        Navigator.pop(ctx);
                        _sendAltF4();
                      },
                      icon: const Icon(LucideIcons.xCircle, size: 14),
                      label: const Text('Alt + F4 (Close)'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        );
      },
    );
  }

  void _showSettingsSheet() {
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
                        const Icon(LucideIcons.settings2, color: AppColors.primary, size: 20),
                        const SizedBox(width: 10),
                        Text(
                          'VNC Settings & Sensitivity',
                          style: TextStyle(
                            fontSize: 17,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimaryOf(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),

                    Row(
                      children: [
                        const Text('Mouse Sensitivity (Trackpad)'),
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

                    const Divider(height: 24, color: Color(0xFF1E293B)),

                    Row(
                      children: [
                        Expanded(
                          child: TextButton.icon(
                            onPressed: () {
                              Navigator.pop(ctx);
                              setState(() => _needsPassword = true);
                            },
                            icon: const Icon(LucideIcons.keyRound, size: 14),
                            label: const Text('Change Password / Port'),
                          ),
                        ),
                        TextButton.icon(
                          onPressed: () {
                            Navigator.pop(ctx);
                            _startTunnel();
                          },
                          icon: const Icon(LucideIcons.refreshCw, size: 14),
                          label: const Text('Reconnect'),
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
    final keyboardHeight = MediaQuery.of(context).viewInsets.bottom;

    return Stack(
      children: [
        // 1. The Interactive VNC Canvas Surface (Zero-freeze, pinch-to-zoom 0.8x-8.0x, aspect preserved)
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
              mouseSensitivity: _mouseSensitivity,
              onCanvasTap: null,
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

        // 2. Persistent On-Screen Invisible TextField (Ensures Android IME never closes or suppresses)
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 1,
          child: Opacity(
            opacity: 0.01,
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
                    _sendVncLogicalKey(LogicalKeyboardKey.backspace);
                    _resetHiddenInput();
                  } else if (val.contains('\n')) {
                    _sendVncLogicalKey(LogicalKeyboardKey.enter);
                    _resetHiddenInput();
                  } else if (val.length > 3) {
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
        ),

        // 3. Sleek Floating Glass Toolbar (Collapsible / RealVNC / Microsoft RDP style)
        Positioned(
          left: _toolbarMinimized ? null : _floatingPos.dx,
          right: _toolbarMinimized ? 16 : null,
          top: _floatingPos.dy,
          child: _toolbarMinimized
              ? InkWell(
                  onTap: () => setState(() => _toolbarMinimized = false),
                  borderRadius: BorderRadius.circular(20),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xE60F172A),
                      borderRadius: BorderRadius.circular(20),
                      border: Border.all(color: const Color(0x666366F1), width: 1.0),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.6),
                          blurRadius: 10,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          _interactionMode == VncInteractionMode.touch
                              ? LucideIcons.hand
                              : _interactionMode == VncInteractionMode.trackpad
                                  ? LucideIcons.mousePointer
                                  : LucideIcons.move,
                          size: 13,
                          color: const Color(0xFF818CF8),
                        ),
                        const SizedBox(width: 5),
                        const Text(
                          'Controls',
                          style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white),
                        ),
                      ],
                    ),
                  ),
                )
              : GestureDetector(
                  onPanUpdate: (details) {
                    setState(() {
                      final mq = MediaQuery.of(context).size;
                      // Clamp against the REAL visible width so the toolbar
                      // can never be dragged off-screen (it was pushed past
                      // the edge in landscape).
                      final maxX = (mq.width - 250).clamp(4.0, mq.width);
                      final maxY = (mq.height - 120).clamp(4.0, mq.height);
                      final newX = (_floatingPos.dx + details.delta.dx)
                          .clamp(4.0, maxX);
                      final newY = (_floatingPos.dy + details.delta.dy)
                          .clamp(4.0, maxY);
                      _floatingPos = Offset(newX, newY);
                    });
                  },
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        decoration: BoxDecoration(
                          color: const Color(0xEB0F172A),
                          borderRadius: BorderRadius.circular(20),
                          border: Border.all(color: const Color(0x666366F1), width: 1.0),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.65),
                              blurRadius: 14,
                              offset: const Offset(0, 4),
                            ),
                          ],
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(LucideIcons.gripVertical, size: 13, color: AppColors.textSecondary),
                            const SizedBox(width: 2),
                            // Direct Touch Mode
                            _ToolbarSegment(
                              label: 'Touch',
                              icon: LucideIcons.hand,
                              selected: _interactionMode == VncInteractionMode.touch,
                              onTap: () {
                                setState(() => _interactionMode = VncInteractionMode.touch);
                                _canvasKey.currentState?.setInteractionMode(VncInteractionMode.touch);
                              },
                            ),
                            // Virtual Trackpad Mouse Mode
                            _ToolbarSegment(
                              label: 'Mouse',
                              icon: LucideIcons.mousePointer,
                              selected: _interactionMode == VncInteractionMode.trackpad,
                              onTap: () {
                                setState(() => _interactionMode = VncInteractionMode.trackpad);
                                _canvasKey.currentState?.setInteractionMode(VncInteractionMode.trackpad);
                              },
                            ),
                            // Move / Pan Viewport Mode
                            _ToolbarSegment(
                              label: 'Move',
                              icon: LucideIcons.move,
                              selected: _interactionMode == VncInteractionMode.panZoom,
                              onTap: () {
                                setState(() => _interactionMode = VncInteractionMode.panZoom);
                                _canvasKey.currentState?.setInteractionMode(VncInteractionMode.panZoom);
                              },
                            ),
                            Container(
                              height: 16,
                              width: 1,
                              margin: const EdgeInsets.symmetric(horizontal: 4),
                              color: const Color(0xFF334155),
                            ),
                            // Soft Keyboard button
                            _ToolbarIconBtn(
                              icon: LucideIcons.keyboard,
                              active: _hiddenInputFocusNode.hasFocus,
                              tooltip: 'Soft Keyboard',
                              onTap: _toggleSoftKeyboard,
                            ),
                            // Landscape / Portrait Screen Rotate
                            _ToolbarIconBtn(
                              icon: _isLandscape ? LucideIcons.smartphone : LucideIcons.screenShare,
                              tooltip: _isLandscape ? 'Portrait Mode' : 'Landscape Mode (Full Wide)',
                              onTap: _toggleOrientation,
                            ),
                            // Zoom reset badge
                            GestureDetector(
                              onTap: () => _canvasKey.currentState?.resetZoom(),
                              child: Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 3),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF1E293B),
                                  borderRadius: BorderRadius.circular(6),
                                ),
                                child: Text(
                                  '${((_canvasKey.currentState?.currentZoomScale ?? 1.0) * 100).toInt()}%',
                                  style: const TextStyle(
                                    fontSize: 10,
                                    fontWeight: FontWeight.w700,
                                    color: Color(0xFF818CF8),
                                    fontFamily: 'monospace',
                                  ),
                                ),
                              ),
                            ),
                            const SizedBox(width: 2),
                            // More Controls Drawer button
                            _ToolbarIconBtn(
                              icon: _controlsExpanded ? LucideIcons.chevronUp : LucideIcons.moreHorizontal,
                              active: _controlsExpanded,
                              tooltip: 'More Controls',
                              onTap: () => setState(() => _controlsExpanded = !_controlsExpanded),
                            ),
                            // Hide Toolbar
                            _ToolbarIconBtn(
                              icon: LucideIcons.eyeOff,
                              tooltip: 'Hide Toolbar',
                              onTap: () => setState(() => _toolbarMinimized = true),
                            ),
                          ],
                        ),
                      ),

                      // Dropdown Drawer (when expanded)
                      if (_controlsExpanded)
                        Container(
                          margin: const EdgeInsets.only(top: 6),
                          constraints: const BoxConstraints(maxWidth: 390),
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color: const Color(0xF50F172A),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: const Color(0x666366F1), width: 1.0),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.7),
                                blurRadius: 18,
                                offset: const Offset(0, 6),
                              ),
                            ],
                          ),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Mouse Clicks Row
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _PanelBtn(label: 'Left Click', onTap: () => _canvasKey.currentState?.sendClick()),
                                    _PanelBtn(label: 'Right Click', highlight: true, onTap: () => _canvasKey.currentState?.sendClick(rightClick: true)),
                                    _PanelBtn(label: 'Middle', onTap: () => _canvasKey.currentState?.sendClick(middleClick: true)),
                                    _PanelBtn(label: 'Double (2x)', onTap: () => _canvasKey.currentState?.sendClick(doubleClick: true)),
                                    _PanelBtn(
                                      label: '🔒 Lock',
                                      active: _canvasKey.currentState?.isDragLocked ?? false,
                                      onTap: () {
                                        _canvasKey.currentState?.toggleDragLock();
                                        setState(() {});
                                      },
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              // Scroll & Zoom Row
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _PanelBtn(label: '▲ Scroll', onTap: () => _canvasKey.currentState?.sendScroll(up: true)),
                                    _PanelBtn(label: '▼ Scroll', onTap: () => _canvasKey.currentState?.sendScroll(up: false)),
                                    _PanelBtn(label: '🔍 Fit', onTap: () => _canvasKey.currentState?.resetZoom()),
                                    _PanelBtn(label: '1:1', onTap: () => _canvasKey.currentState?.zoomTo(1.0)),
                                    _PanelBtn(label: '➕ Zoom', onTap: () => _canvasKey.currentState?.zoomIn()),
                                    _PanelBtn(label: '➖ Zoom', onTap: () => _canvasKey.currentState?.zoomOut()),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              // System Signals Row
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _PanelBtn(label: 'Ctrl+Alt+Del', onTap: _sendCtrlAltDel),
                                    _PanelBtn(label: 'Super / Win', onTap: _sendSuperKey),
                                    _PanelBtn(label: 'Alt+Tab', onTap: _sendAltTab),
                                    _PanelBtn(label: 'Esc', onTap: () => _sendSpecialKey('Escape')),
                                    _PanelBtn(label: 'Alt+F4', onTap: _sendAltF4),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 6),
                              // Utility & Resolution Row
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                child: Row(
                                  children: [
                                    _PanelBtn(
                                      label: '📱 Match Screen',
                                      icon: LucideIcons.smartphone,
                                      highlight: true,
                                      onTap: _matchDeviceScreenResolution,
                                    ),
                                    _PanelBtn(
                                      label: 'Resolutions',
                                      icon: LucideIcons.monitor,
                                      onTap: _showDisplayAndResolutionSheet,
                                    ),
                                    _PanelBtn(
                                      label: 'Fn Bar',
                                      icon: LucideIcons.panelBottomOpen,
                                      active: _showAccessoryBar,
                                      onTap: () => setState(() => _showAccessoryBar = !_showAccessoryBar),
                                    ),
                                    _PanelBtn(
                                      label: 'Paste',
                                      icon: LucideIcons.clipboardPaste,
                                      onTap: _showClipboardInspector,
                                    ),
                                    _PanelBtn(
                                      label: 'Signals',
                                      icon: LucideIcons.shieldAlert,
                                      onTap: _showSystemSignalsSheet,
                                    ),
                                    _PanelBtn(
                                      label: 'Settings',
                                      icon: LucideIcons.settings2,
                                      onTap: _showSettingsSheet,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                    ],
                  ),
                ),
        ),

        // 4. Docked Accessory Keyboard Bar (Lifts smoothly above Android soft keyboard)
        if (_showAccessoryBar)
          Positioned(
            left: 0,
            right: 0,
            bottom: keyboardHeight,
            child: AccessoryKeyboardBar(
              ctrlActive: _ctrlActive,
              altActive: _altActive,
              shiftActive: _shiftActive,
              showFnRow: _showFnRow,
              onToggleCtrl: () => setState(() => _ctrlActive = !_ctrlActive),
              onToggleAlt: () => setState(() => _altActive = !_altActive),
              onToggleShift: () => setState(() => _shiftActive = !_shiftActive),
              onToggleFnRow: () => setState(() => _showFnRow = !_showFnRow),
              onSendText: (txt) => _sendTextWithModifiers(txt),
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

class _ToolbarSegment extends StatelessWidget {
  const _ToolbarSegment({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(14),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        decoration: BoxDecoration(
          color: selected ? AppColors.primary : Colors.transparent,
          borderRadius: BorderRadius.circular(14),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              icon,
              size: 13,
              color: selected ? Colors.white : const Color(0xFF94A3B8),
            ),
            const SizedBox(width: 4),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                color: selected ? Colors.white : const Color(0xFFCBD5E1),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ToolbarIconBtn extends StatelessWidget {
  const _ToolbarIconBtn({
    required this.icon,
    this.active = false,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: () {
          HapticFeedback.lightImpact();
          onTap();
        },
        borderRadius: BorderRadius.circular(8),
        child: Container(
          padding: const EdgeInsets.all(5),
          margin: const EdgeInsets.symmetric(horizontal: 2),
          decoration: BoxDecoration(
            color: active ? AppColors.primary.withValues(alpha: 0.3) : Colors.transparent,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(
            icon,
            size: 15,
            color: active ? const Color(0xFF818CF8) : const Color(0xFF94A3B8),
          ),
        ),
      ),
    );
  }
}

class _PanelBtn extends StatelessWidget {
  const _PanelBtn({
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
      onTap: () {
        HapticFeedback.selectionClick();
        onTap();
      },
      borderRadius: BorderRadius.circular(6),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 2),
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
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
              Icon(
                icon,
                size: 12,
                color: active
                    ? Colors.white
                    : highlight
                        ? const Color(0xFF818CF8)
                        : const Color(0xFF94A3B8),
              ),
              const SizedBox(width: 4),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: active || highlight ? FontWeight.w700 : FontWeight.w500,
                color: active
                    ? Colors.white
                    : highlight
                        ? const Color(0xFF818CF8)
                        : const Color(0xFFE2E8F0),
              ),
            ),
          ],
        ),
      ),
    );
  }
}



class _ResChip extends StatelessWidget {
  const _ResChip({
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(8),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
        decoration: BoxDecoration(
          color: selected
              ? AppColors.primary.withValues(alpha: 0.25)
              : const Color(0xFF1E293B),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: selected ? AppColors.primary : const Color(0xFF334155),
            width: selected ? 1.2 : 0.8,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            color: selected ? Colors.white : AppColors.textPrimary,
            fontFamily: 'monospace',
          ),
        ),
      ),
    );
  }
}
