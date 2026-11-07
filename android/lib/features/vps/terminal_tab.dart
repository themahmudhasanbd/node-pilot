import 'dart:async';
import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:dartssh2/dartssh2.dart';
import 'package:xterm/xterm.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';

/// A real, fully interactive SSH terminal backed by a PTY shell.
/// Session persists across tab switches / keyboard opening-closing.
/// Only leaves the app (or explicit disconnect) kills it.
class LiveTerminal extends ConsumerStatefulWidget {
  const LiveTerminal({super.key, required this.profile});
  final ServerProfile profile;

  @override
  ConsumerState<LiveTerminal> createState() => _LiveTerminalState();
}

class _LiveTerminalState extends ConsumerState<LiveTerminal>
    with AutomaticKeepAliveClientMixin {
  Terminal? _terminal;
  SSHSession? _session;
  StreamSubscription<Uint8List>? _outSub;
  final _focusNode = FocusNode();
  final _terminalController = TerminalController();
  bool _booting = true;
  String? _error;
  

  // Ctrl toggles so next key is sent as Ctrl+X

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (!mounted) return;
    setState(() { _booting = true; _error = null; });
    try {
      _terminal ??= Terminal(
        maxLines: 10000,
        onOutput: (data) {
          _session?.write(utf8.encode(data));
        },
      );
      _terminal!.onResize = (w, h, pw, ph) => _session?.resizeTerminal(w, h, pw, ph);

      final session = await ref.read(connectionManagerProvider).openShell(
        widget.profile,
        cols: 80,
        rows: 24,
      );
      if (!mounted) {
        session.close();
        return;
      }
      _session = session;
      _outSub = session.stdout.listen((data) {
        _terminal?.write(utf8.decode(data, allowMalformed: true));
      });
      session.stderr.listen((d) {
        _terminal?.write(utf8.decode(d, allowMalformed: true));
      });
      session.done.then((_) {
        if (!mounted) return;
        _terminal?.write('\r\n\x1b[90m[Session closed - reconnect to start a new one]\x1b[0m\r\n');
      });

      setState(() => _booting = false);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _booting = false;
      });
    }
  }

  void _sendSpecial(String data) {
    _session?.write(utf8.encode(data));
    _focusNode.requestFocus();

  }

  void _sendCtrl(String ch) {
    // Ctrl+letter -> ascii code of the letter minus 64
    final code = ch.toUpperCase().codeUnitAt(0) - 64;
    if (code >= 1 && code <= 26) {
      _session?.write(Uint8List.fromList([code]));
    }
    _focusNode.requestFocus();
  }

  @override
  void dispose() {
    _outSub?.cancel();
    // NOTE: do NOT close the SSH session here.
    // The session stays alive as long as the connection manager holds the client.
    _focusNode.dispose();
    _terminalController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    if (_booting) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: AppColors.primary),
            SizedBox(height: 14),
            Text('Opening SSH shell…', style: TextStyle(color: AppColors.textSecondary)),
          ],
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
              const Icon(LucideIcons.alertTriangle, size: 40, color: AppColors.warning),
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _start,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    // resizeToAvoidBottomInset handled by parent Scaffold.
    // Wrap in MediaQuery viewInsets handler so keyboard doesn't push the terminal off
    return Column(
      children: [
        Expanded(
          child: TerminalView(
            _terminal!,
            controller: _terminalController,
            autofocus: false,
            focusNode: _focusNode,
            onTapUp: (details, cell) => _focusNode.requestFocus(),
            deleteDetection: true,
            backgroundOpacity: 1,
            theme: _remoteVpsTerminalTheme,
            textStyle: const TerminalStyle(fontSize: 13.5, fontFamily: 'monospace', height: 1.35),
            padding: const EdgeInsets.all(10),
            hardwareKeyboardOnly: false,
            keyboardType: TextInputType.text,
          ),
        ),

        // ── Special keys bar ──
        Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border, width: 1)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              child: Row(
                children: [
                  _Key(label: 'ESC', onTap: () => _sendSpecial('\x1b')),
                  _Key(label: 'TAB', onTap: () => _sendSpecial('	')),
                  const _Divider(),
                  _KeyWide(icon: LucideIcons.arrowUp, onTap: () => _sendSpecial('\x1b[A')),
                  _KeyWide(icon: LucideIcons.arrowDown, onTap: () => _sendSpecial('\x1b[B')),
                  _KeyWide(icon: LucideIcons.arrowLeft, onTap: () => _sendSpecial('\x1b[D')),
                  _KeyWide(icon: LucideIcons.arrowRight, onTap: () => _sendSpecial('\x1b[C')),
                  const _Divider(),
                  _Key(label: '/', onTap: () => _sendSpecial('/')),
                  _Key(label: '-', onTap: () => _sendSpecial('-')),
                  _Key(label: '|', onTap: () => _sendSpecial('|')),
                  _Key(label: '~', onTap: () => _sendSpecial('~')),
                  const _Divider(),
                  _Key(label: 'Ctrl+C', onTap: () => _sendCtrl('c')),
                  _Key(label: 'Ctrl+D', onTap: () => _sendCtrl('d')),
                  _Key(label: 'Ctrl+L', onTap: () => _sendCtrl('l')),
                  _Key(label: 'Ctrl+U', onTap: () => _sendCtrl('u')),
                  _Key(label: 'Ctrl+W', onTap: () => _sendCtrl('w')),
                  const _Divider(),
                  _Key(label: 'PGUP', onTap: () => _sendSpecial('\x1b[5~')),
                  _Key(label: 'PGDN', onTap: () => _sendSpecial('\x1b[6~')),
                  _Key(label: 'HOME', onTap: () => _sendSpecial('\x1b[H')),
                  _Key(label: 'END', onTap: () => _sendSpecial('\x1b[F')),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _Key extends StatelessWidget {
  const _Key({required this.label, required this.onTap});
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Text(
              label,
              style: const TextStyle(color: AppColors.textPrimary, fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ),
    );
  }
}


class _KeyWide extends StatelessWidget {
  const _KeyWide({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 3),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Icon(icon, size: 16, color: AppColors.textPrimary),
          ),
        ),
      ),
    );
  }
}

class _Divider extends StatelessWidget {
  const _Divider();
  @override
  Widget build(BuildContext context) => Container(
        width: 1, height: 24, margin: const EdgeInsets.symmetric(horizontal: 6),
        color: AppColors.border,
      );
}

// Custom dark theme tuned for RemoteVPS
const _remoteVpsTerminalTheme = TerminalTheme(
  cursor: Color(0xFF22D3EE),
  selection: Color(0xFF6366F1),
  foreground: Color(0xFFE6EBF5),
  background: Color(0xFF0A0E1A),
  black: Color(0xFF0A0E1A),
  red: Color(0xFFF87171),
  green: Color(0xFF34D399),
  yellow: Color(0xFFFBBF24),
  blue: Color(0xFF6366F1),
  magenta: Color(0xFFC084FC),
  cyan: Color(0xFF22D3EE),
  white: Color(0xFFE6EBF5),
  brightBlack: Color(0xFF6B7280),
  brightRed: Color(0xFFEF4444),
  brightGreen: Color(0xFF10B981),
  brightYellow: Color(0xFFFCD34D),
  brightBlue: Color(0xFF818CF8),
  brightMagenta: Color(0xFFE879F9),
  brightCyan: Color(0xFF67E8F9),
  brightWhite: Color(0xFFF9FAFB),
  searchHitBackground: Color(0xFF6366F1),
  searchHitBackgroundCurrent: Color(0xFF22D3EE),
  searchHitForeground: Color(0xFFF9FAFB),
);
