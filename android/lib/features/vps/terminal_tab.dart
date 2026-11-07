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
import '../common/accessory_keyboard_bar.dart';

/// Single tab state holding an independent SSH PTY terminal session
class TerminalTabItem {
  TerminalTabItem({
    required this.id,
    required this.title,
    required this.terminal,
    required this.controller,
    required this.focusNode,
  });

  final String id;
  String title;
  final Terminal terminal;
  final TerminalController controller;
  final FocusNode focusNode;
  SSHSession? session;
  StreamSubscription<Uint8List>? outSub;
  StreamSubscription<Uint8List>? errSub;
  bool booting = true;
  String? error;
}

/// Advanced Termux / iTerm2-grade Multi-Tab SSH Terminal.
/// Features:
/// - Full Multi-Tab management: Add new tabs (+), switch tabs, rename tabs, close tabs
/// - Independent persistent PTY shells per tab (backed by tmux sessions)
/// - Tab switching preserves complete terminal state and scrollback via IndexedStack
/// - Android soft keyboard shortcut fix (Enter, Backspace/Delete, Tab, Esc)
/// - Pinch-to-zoom & manual font scaling
/// - Termux-style sticky modifier keys (CTRL, ALT, SHIFT) & F1-F12 Accessory Bar
class LiveTerminal extends ConsumerStatefulWidget {
  const LiveTerminal({super.key, required this.profile});
  final ServerProfile profile;

  @override
  ConsumerState<LiveTerminal> createState() => _LiveTerminalState();
}

class _LiveTerminalState extends ConsumerState<LiveTerminal>
    with AutomaticKeepAliveClientMixin {
  final List<TerminalTabItem> _tabs = [];
  int _activeTabIndex = 0;
  int _tabCounter = 1;

  // Modifiers & Display
  bool _ctrlActive = false;
  bool _altActive = false;
  bool _shiftActive = false;
  double _fontSize = 13.5;
  double _baseFontSize = 13.5;

  TerminalTabItem? get _activeTab =>
      _tabs.isNotEmpty && _activeTabIndex < _tabs.length ? _tabs[_activeTabIndex] : null;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _addNewTab(title: '1. main');
  }

  Future<void> _addNewTab({String? title}) async {
    final tabId = 'tab_${DateTime.now().millisecondsSinceEpoch}_${_tabCounter++}';
    final tabTitle = title ?? '$_tabCounter. shell';
    final controller = TerminalController();
    final focusNode = FocusNode();

    late final Terminal terminal;
    late final TerminalTabItem tabItem;

    terminal = Terminal(
      maxLines: 10000,
      onOutput: (data) {
        if (!mounted || tabItem.session == null) return;
        if (_ctrlActive && data.length == 1) {
          _sendCtrlToTab(tabItem, data);
          setState(() => _ctrlActive = false);
          return;
        }
        if (_altActive && data.length == 1) {
          tabItem.session?.write(utf8.encode('\x1b$data'));
          setState(() => _altActive = false);
          return;
        }
        tabItem.session?.write(utf8.encode(data));
      },
    );

    tabItem = TerminalTabItem(
      id: tabId,
      title: tabTitle,
      terminal: terminal,
      controller: controller,
      focusNode: focusNode,
    );

    setState(() {
      _tabs.add(tabItem);
      _activeTabIndex = _tabs.length - 1;
    });

    await _connectTab(tabItem);
  }

  Future<void> _connectTab(TerminalTabItem tab) async {
    setState(() {
      tab.booting = true;
      tab.error = null;
    });

    try {
      tab.terminal.onResize = (w, h, pw, ph) {
        tab.session?.resizeTerminal(w, h, pw, ph);
      };

      final session = await ref.read(connectionManagerProvider).openShell(
            widget.profile,
            cols: 80,
            rows: 24,
          );

      if (!mounted) {
        session.close();
        return;
      }

      tab.session = session;
      tab.outSub = session.stdout.listen((data) {
        tab.terminal.write(utf8.decode(data, allowMalformed: true));
      });
      tab.errSub = session.stderr.listen((data) {
        tab.terminal.write(utf8.decode(data, allowMalformed: true));
      });

      session.done.then((_) {
        if (!mounted) return;
        tab.terminal.write('\r\n\x1b[90m[Session closed - tap Reconnect to start a new one]\x1b[0m\r\n');
        setState(() {});
      });

      // Update ongoing foreground notification
      ref.read(notificationServiceProvider).showTerminalActiveNotification(
            id: widget.profile.id.hashCode,
            serverName: '${widget.profile.name} (${_tabs.length} Tabs)',
            host: widget.profile.host,
            port: widget.profile.port,
          );

      // Auto-attach tmux persistent session or new window
      Future.delayed(const Duration(milliseconds: 350), () {
        final tmuxCmd = _tabs.length == 1
            ? 'if command -v tmux >/dev/null 2>&1; then tmux new-session -A -s remotevps; fi\n'
            : 'if command -v tmux >/dev/null 2>&1; then tmux new-window -t remotevps || bash; else bash; fi\n';
        tab.session?.write(utf8.encode(tmuxCmd));
      });

      if (mounted) {
        setState(() => tab.booting = false);
        tab.focusNode.requestFocus();
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        tab.error = e.toString().replaceFirst('Exception: ', '');
        tab.booting = false;
      });
    }
  }

  void _closeTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final tab = _tabs[index];

    tab.outSub?.cancel();
    tab.errSub?.cancel();
    tab.session?.close();
    tab.focusNode.dispose();
    tab.controller.dispose();

    setState(() {
      _tabs.removeAt(index);
      if (_tabs.isEmpty) {
        // Automatically create a new tab if last tab is closed
        _activeTabIndex = 0;
        _addNewTab(title: '1. main');
      } else {
        if (_activeTabIndex >= _tabs.length) {
          _activeTabIndex = _tabs.length - 1;
        }
      }
    });

    if (_tabs.isNotEmpty) {
      _tabs[_activeTabIndex].focusNode.requestFocus();
    }
  }

  void _selectTab(int index) {
    if (index == _activeTabIndex) return;
    setState(() => _activeTabIndex = index);
    if (_activeTab != null) {
      _activeTab!.focusNode.requestFocus();
    }
  }

  void _renameTab(TerminalTabItem tab) {
    final controller = TextEditingController(text: tab.title);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Rename Tab', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
        content: TextField(
          controller: controller,
          autofocus: true,
          decoration: const InputDecoration(
            labelText: 'Tab Title',
            prefixIcon: Icon(LucideIcons.terminal, size: 16),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (controller.text.trim().isNotEmpty) {
                setState(() => tab.title = controller.text.trim());
              }
              Navigator.pop(ctx);
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _sendSpecial(String data) {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return;

    if (_altActive) {
      tab.session?.write(utf8.encode('\x1b$data'));
      setState(() => _altActive = false);
    } else {
      tab.session?.write(utf8.encode(data));
    }
    tab.focusNode.requestFocus();
  }

  void _sendCtrlToTab(TerminalTabItem tab, String ch) {
    if (tab.session == null) return;
    final code = ch.toUpperCase().codeUnitAt(0) - 64;
    if (code >= 1 && code <= 26) {
      tab.session?.write(Uint8List.fromList([code]));
    } else {
      tab.session?.write(utf8.encode(ch));
    }
    tab.focusNode.requestFocus();
  }

  void _sendCtrl(String ch) {
    final tab = _activeTab;
    if (tab != null) {
      _sendCtrlToTab(tab, ch);
    }
  }

  Future<void> _pasteFromClipboard() async {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return;

    final data = await Clipboard.getData(Clipboard.kTextPlain);
    if (data?.text != null && data!.text!.isNotEmpty) {
      tab.session?.write(utf8.encode(data.text!));
      tab.focusNode.requestFocus();
    }
  }

  void _sendFunctionKey(int fNum) {
    const fKeyMap = {
      1: '\x1bOP',
      2: '\x1bOQ',
      3: '\x1bOR',
      4: '\x1bOS',
      5: '\x1b[15~',
      6: '\x1b[17~',
      7: '\x1b[18~',
      8: '\x1b[19~',
      9: '\x1b[20~',
      10: '\x1b[21~',
      11: '\x1b[23~',
      12: '\x1b[24~',
    };
    final seq = fKeyMap[fNum];
    if (seq != null) {
      _sendSpecial(seq);
    }
  }

  void _toggleSoftKeyboard() {
    final tab = _activeTab;
    if (tab == null) return;
    if (tab.focusNode.hasFocus) {
      tab.focusNode.unfocus();
    } else {
      tab.focusNode.requestFocus();
    }
  }

  @override
  void dispose() {
    ref.read(notificationServiceProvider).cancelTerminalNotification(widget.profile.id.hashCode);
    for (final tab in _tabs) {
      tab.outSub?.cancel();
      tab.errSub?.cancel();
      tab.session?.close();
      tab.focusNode.dispose();
      tab.controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return Column(
      children: [
        // ── 1. Top Multi-Tab Bar & Utility Controls ──
        Container(
          color: const Color(0xFF070B14),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Tab Strip
              Container(
                height: 40,
                decoration: const BoxDecoration(
                  border: Border(
                    bottom: BorderSide(color: Color(0xFF1E293B), width: 1),
                  ),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: ListView.builder(
                        scrollDirection: Axis.horizontal,
                        itemCount: _tabs.length,
                        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                        itemBuilder: (context, index) {
                          final tab = _tabs[index];
                          final isActive = index == _activeTabIndex;
                          return _buildTabChip(tab, index, isActive);
                        },
                      ),
                    ),
                    // New Tab (+) Button
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(LucideIcons.plus, size: 16, color: AppColors.primary),
                      tooltip: 'New Terminal Tab',
                      onPressed: () => _addNewTab(),
                    ),
                    const SizedBox(width: 4),
                  ],
                ),
              ),

              // Utility Row (Zoom, Clear, Paste, Reconnect)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                child: Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.15),
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(color: AppColors.primary.withValues(alpha: 0.4), width: 1),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.circle, size: 7, color: Color(0xFF34D399)),
                          const SizedBox(width: 4),
                          Text(
                            'TAB ${_activeTabIndex + 1}/${_tabs.length}',
                            style: const TextStyle(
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
                    // Font zoom out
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
                    // Font zoom in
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
                    // Clear screen
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      icon: const Icon(LucideIcons.trash2, size: 15, color: AppColors.textSecondary),
                      tooltip: 'Clear terminal',
                      onPressed: () => _sendCtrl('l'),
                    ),
                    // Paste
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      icon: const Icon(LucideIcons.clipboardPaste, size: 15, color: AppColors.textSecondary),
                      tooltip: 'Paste',
                      onPressed: _pasteFromClipboard,
                    ),
                    // Reconnect active tab
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      icon: const Icon(LucideIcons.refreshCw, size: 15, color: AppColors.textSecondary),
                      tooltip: 'Reconnect active tab',
                      onPressed: () {
                        if (_activeTab != null) {
                          _connectTab(_activeTab!);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),

        // ── 2. Terminal Views (IndexedStack keeps all background sessions alive) ──
        Expanded(
          child: _tabs.isEmpty
              ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
              : IndexedStack(
                  index: _activeTabIndex,
                  children: _tabs.map((tab) => _buildTabView(tab)).toList(),
                ),
        ),

        // ── 3. Docked Accessory Keyboard Bar ──
        AccessoryKeyboardBar(
          ctrlActive: _ctrlActive,
          altActive: _altActive,
          shiftActive: _shiftActive,
          onToggleCtrl: () => setState(() => _ctrlActive = !_ctrlActive),
          onToggleAlt: () => setState(() => _altActive = !_altActive),
          onToggleShift: () => setState(() => _shiftActive = !_shiftActive),
          onSendText: (txt) => _sendSpecial(txt),
          onSendSpecial: (spec) => _sendSpecial(spec),
          onSendCtrl: (ch) => _sendCtrl(ch),
          onSendFunctionKey: (fNum) => _sendFunctionKey(fNum),
          onPaste: _pasteFromClipboard,
          onToggleKeyboard: _toggleSoftKeyboard,
        ),
      ],
    );
  }

  Widget _buildTabChip(TerminalTabItem tab, int index, bool isActive) {
    return GestureDetector(
      onTap: () => _selectTab(index),
      onLongPress: () => _renameTab(tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isActive ? const Color(0xFF1E293B) : const Color(0xFF0F172A),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? AppColors.primary : const Color(0xFF1E293B),
            width: isActive ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.circle,
              size: 6,
              color: tab.session != null ? const Color(0xFF10B981) : Colors.amber,
            ),
            const SizedBox(width: 6),
            Text(
              tab.title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive ? Colors.white : AppColors.textSecondary,
                fontFamily: 'monospace',
              ),
            ),
            if (_tabs.length > 1) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () => _closeTab(index),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  decoration: BoxDecoration(
                    color: Colors.transparent,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: const Icon(LucideIcons.x, size: 12, color: AppColors.textSecondary),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _buildTabView(TerminalTabItem tab) {
    if (tab.booting) {
      return const Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            CircularProgressIndicator(color: AppColors.primary),
            SizedBox(height: 14),
            Text('Connecting to persistent shell…', style: TextStyle(color: AppColors.textSecondary)),
          ],
        ),
      );
    }

    if (tab.error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.alertTriangle, size: 40, color: AppColors.warning),
              const SizedBox(height: 16),
              Text(
                tab.error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
              ),
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: () => _connectTab(tab),
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Try Again'),
              ),
            ],
          ),
        ),
      );
    }

    // Wrap TerminalView with Focus widget that traps Android Keyboard Shortcuts (Enter, Backspace, Tab, Esc)
    return GestureDetector(
      onScaleStart: (_) => _baseFontSize = _fontSize,
      onScaleUpdate: (details) {
        if (details.scale != 1.0) {
          final newSize = (_baseFontSize * details.scale).clamp(9.0, 24.0);
          if ((newSize - _fontSize).abs() > 0.5) {
            setState(() => _fontSize = newSize);
          }
        }
      },
      child: Focus(
        focusNode: tab.focusNode,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter) {
              tab.session?.write(utf8.encode('\r'));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.backspace) {
              tab.session?.write(Uint8List.fromList([0x7f]));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.tab) {
              tab.session?.write(utf8.encode('\t'));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.escape) {
              tab.session?.write(utf8.encode('\x1b'));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
              tab.session?.write(utf8.encode('\x1b[A'));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
              tab.session?.write(utf8.encode('\x1b[B'));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              tab.session?.write(utf8.encode('\x1b[D'));
              return KeyEventResult.handled;
            } else if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              tab.session?.write(utf8.encode('\x1b[C'));
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        child: TerminalView(
          tab.terminal,
          controller: tab.controller,
          autofocus: false,
          focusNode: tab.focusNode,
          onTapUp: (details, cell) => tab.focusNode.requestFocus(),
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
    );
  }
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
