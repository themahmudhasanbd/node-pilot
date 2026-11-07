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

/// A real, fully interactive Termux-style SSH terminal backed by a PTY shell.
/// Features:
/// - Persistent session (auto-attaches to tmux session so network drops don't lose tasks)
/// - Termux-style sticky modifier keys (CTRL, ALT)
/// - Pinch-to-zoom & manual font scaling
/// - Comprehensive extra keys row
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

  // Termux modifiers
  bool _ctrlActive = false;
  bool _altActive = false;
  double _fontSize = 13.5;
  double _baseFontSize = 13.5;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _start();
  }

  Future<void> _start() async {
    if (!mounted) return;
    setState(() {
      _booting = true;
      _error = null;
    });
    try {
      _terminal ??= Terminal(
        maxLines: 10000,
        onOutput: (data) {
          if (_ctrlActive && data.length == 1) {
            _sendCtrl(data);
            setState(() => _ctrlActive = false);
            return;
          }
          if (_altActive && data.length == 1) {
            _session?.write(utf8.encode('\x1b$data'));
            setState(() => _altActive = false);
            return;
          }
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

      // Auto-attach tmux persistent session if available on server
      Future.delayed(const Duration(milliseconds: 350), () {
        _session?.write(utf8.encode(
          'if command -v tmux >/dev/null 2>&1; then '
          'tmux new-session -A -s remotevps; '
          'fi\n',
        ));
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
    if (_altActive) {
      _session?.write(utf8.encode('\x1b$data'));
      setState(() => _altActive = false);
    } else {
      _session?.write(utf8.encode(data));
    }
    _focusNode.requestFocus();
  }

  void _sendCtrl(String ch) {
    final code = ch.toUpperCase().codeUnitAt(0) - 64;
    if (code >= 1 && code <= 26) {
      _session?.write(Uint8List.fromList([code]));
    } else {
      _session?.write(utf8.encode(ch));
    }
    _focusNode.requestFocus();
  }

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      _session?.write(utf8.encode(data.text!));
      _focusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    _outSub?.cancel();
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
            Text('Connecting to persistent shell…',
                style: TextStyle(color: AppColors.textSecondary)),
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
              Text(_error!,
                  textAlign: TextAlign.center,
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

    return Column(
      children: [
        // ── Termux Quick Top Utility Bar ──
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          color: const Color(0xFF070B14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(4),
                  border: Border.all(color: AppColors.primary.withValues(alpha: 0.4), width: 1),
                ),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.circle, size: 7, color: Color(0xFF34D399)),
                    SizedBox(width: 4),
                    Text(
                      'PERSISTENT',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w700,
                        color: Color(0xFF34D399),
                        letterSpacing: 0.5,
                      ),
                    ),
                  ],
                ),
              ),
              const Spacer(),
              // Font size controls
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: const Icon(LucideIcons.zoomOut, size: 15, color: AppColors.textSecondary),
                tooltip: 'Decrease font',
                onPressed: () {
                  if (_fontSize > 9) {
                    setState(() => _fontSize = (_fontSize - 1).clamp(9.0, 24.0));
                  }
                },
              ),
              Text(
                '${_fontSize.toStringAsFixed(1)} pt',
                style: const TextStyle(fontSize: 10, color: AppColors.textSecondary, fontFamily: 'monospace'),
              ),
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: const Icon(LucideIcons.zoomIn, size: 15, color: AppColors.textSecondary),
                tooltip: 'Increase font',
                onPressed: () {
                  if (_fontSize < 24) {
                    setState(() => _fontSize = (_fontSize + 1).clamp(9.0, 24.0));
                  }
                },
              ),
              const SizedBox(width: 4),
              // Paste
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: const Icon(LucideIcons.clipboardPaste, size: 15, color: AppColors.textSecondary),
                tooltip: 'Paste',
                onPressed: _pasteFromClipboard,
              ),
              // Clear screen
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: const Icon(LucideIcons.trash2, size: 15, color: AppColors.textSecondary),
                tooltip: 'Clear screen',
                onPressed: () => _sendCtrl('l'),
              ),
              // Reconnect
              IconButton(
                visualDensity: VisualDensity.compact,
                padding: EdgeInsets.zero,
                icon: const Icon(LucideIcons.refreshCw, size: 15, color: AppColors.textSecondary),
                tooltip: 'Reconnect',
                onPressed: _start,
              ),
            ],
          ),
        ),

        // ── Terminal Viewport with Pinch-to-Zoom ──
        Expanded(
          child: GestureDetector(
            onScaleStart: (details) => _baseFontSize = _fontSize,
            onScaleUpdate: (details) {
              if (details.scale != 1.0) {
                final newSize = (_baseFontSize * details.scale).clamp(9.0, 24.0);
                if ((newSize - _fontSize).abs() > 0.5) {
                  setState(() => _fontSize = newSize);
                }
              }
            },
            child: TerminalView(
              _terminal!,
              controller: _terminalController,
              autofocus: false,
              focusNode: _focusNode,
              onTapUp: (details, cell) => _focusNode.requestFocus(),
              deleteDetection: true,
              backgroundOpacity: 1,
              theme: _remoteVpsTerminalTheme,
              textStyle: TerminalStyle(
                fontSize: _fontSize,
                fontFamily: 'monospace',
                height: 1.35,
              ),
              padding: const EdgeInsets.all(10),
              hardwareKeyboardOnly: false,
              keyboardType: TextInputType.text,
            ),
          ),
        ),

        // ── Termux-Style Special Keys Bar ──
        Container(
          decoration: const BoxDecoration(
            color: AppColors.surface,
            border: Border(top: BorderSide(color: AppColors.border, width: 1)),
          ),
          child: SafeArea(
            top: false,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
              child: Row(
                children: [
                  _Key(label: 'ESC', onTap: () => _sendSpecial('\x1b')),
                  _Key(label: 'TAB', onTap: () => _sendSpecial('\t')),
                  _KeyToggle(
                    label: 'CTRL',
                    active: _ctrlActive,
                    onTap: () => setState(() => _ctrlActive = !_ctrlActive),
                  ),
                  _KeyToggle(
                    label: 'ALT',
                    active: _altActive,
                    onTap: () => setState(() => _altActive = !_altActive),
                  ),
                  const _Divider(),
                  _KeyWide(icon: LucideIcons.arrowUp, onTap: () => _sendSpecial('\x1b[A')),
                  _KeyWide(icon: LucideIcons.arrowDown, onTap: () => _sendSpecial('\x1b[B')),
                  _KeyWide(icon: LucideIcons.arrowLeft, onTap: () => _sendSpecial('\x1b[D')),
                  _KeyWide(icon: LucideIcons.arrowRight, onTap: () => _sendSpecial('\x1b[C')),
                  const _Divider(),
                  _Key(label: '/', onTap: () => _sendSpecial('/')),
                  _Key(label: '-', onTap: () => _sendSpecial('-')),
                  _Key(label: '~', onTap: () => _sendSpecial('~')),
                  _Key(label: '|', onTap: () => _sendSpecial('|')),
                  _Key(label: '\\', onTap: () => _sendSpecial('\\')),
                  _Key(label: '`', onTap: () => _sendSpecial('`')),
                  _Key(label: '\$', onTap: () => _sendSpecial('\$')),
                  _Key(label: '&', onTap: () => _sendSpecial('&')),
                  _Key(label: ';', onTap: () => _sendSpecial(';')),
                  _Key(label: ':', onTap: () => _sendSpecial(':')),
                  _Key(label: '"', onTap: () => _sendSpecial('"')),
                  _Key(label: '\'', onTap: () => _sendSpecial('\'')),
                  _Key(label: '_', onTap: () => _sendSpecial('_')),
                  _Key(label: '=', onTap: () => _sendSpecial('=')),
                  _Key(label: '+', onTap: () => _sendSpecial('+')),
                  const _Divider(),
                  _Key(label: 'Ctrl+C', onTap: () => _sendCtrl('c')),
                  _Key(label: 'Ctrl+D', onTap: () => _sendCtrl('d')),
                  _Key(label: 'Ctrl+Z', onTap: () => _sendCtrl('z')),
                  _Key(label: 'Ctrl+L', onTap: () => _sendCtrl('l')),
                  _Key(label: 'Ctrl+U', onTap: () => _sendCtrl('u')),
                  _Key(label: 'Ctrl+W', onTap: () => _sendCtrl('w')),
                  const _Divider(),
                  _Key(label: 'PGUP', onTap: () => _sendSpecial('\x1b[5~')),
                  _Key(label: 'PGDN', onTap: () => _sendSpecial('\x1b[6~')),
                  _Key(label: 'HOME', onTap: () => _sendSpecial('\x1b[H')),
                  _Key(label: 'END', onTap: () => _sendSpecial('\x1b[F')),
                  _Key(label: 'DEL', onTap: () => _sendSpecial('\x1b[3~')),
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
      padding: const EdgeInsets.symmetric(horizontal: 2.5),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Text(
              label,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                fontFamily: 'monospace',
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyToggle extends StatelessWidget {
  const _KeyToggle({
    required this.label,
    required this.active,
    required this.onTap,
  });
  final String label;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 2.5),
      child: Material(
        color: active ? AppColors.primary : AppColors.card,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Text(
              label,
              style: TextStyle(
                color: active ? Colors.white : AppColors.textPrimary,
                fontSize: 11.5,
                fontWeight: FontWeight.w700,
                fontFamily: 'monospace',
              ),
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
      padding: const EdgeInsets.symmetric(horizontal: 2.5),
      child: Material(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(6),
        child: InkWell(
          borderRadius: BorderRadius.circular(6),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            child: Icon(icon, size: 15, color: AppColors.textPrimary),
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
        width: 1,
        height: 22,
        margin: const EdgeInsets.symmetric(horizontal: 4),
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
