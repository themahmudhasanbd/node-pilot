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
import 'scroll_routing.dart';
import 'scroll_cache.dart';
import '../common/accessory_keyboard_bar.dart';

/// Single tab state holding an independent SSH PTY terminal session
class TerminalTabItem {
  TerminalTabItem({
    required this.id,
    required this.slot,
    required this.title,
    required this.terminal,
    required this.controller,
    FocusNode? focusNode,
    ScrollController? scrollController,
  })  : focusNode = focusNode ?? FocusNode(),
        scrollController = scrollController ?? ScrollController();

  final String id;
  final int slot;
  String title;
  final Terminal terminal;
  final TerminalController controller;
  FocusNode focusNode;
  ScrollController scrollController;

  /// Key of the live `TerminalView` so we can read its real cell metrics.
  final GlobalKey<TerminalViewState> terminalViewKey = GlobalKey<TerminalViewState>();

  SSHSession? session;
  StreamSubscription<String>? outSub;
  StreamSubscription<String>? errSub;
  bool booting = true;
  bool isReconnecting = false;
  int reconnectAttempts = 0;
  Timer? reconnectTimer;
  String? error;

  /// Whether the shell's tmux session actually exists on the server.
  ///
  /// Probed with `tmux has-session` after connecting. Defaults to true (tmux
  /// is the standard setup); when false, touch-drag scrolling falls back to
  /// the local xterm buffer instead of the remote tmux history.
  bool tmuxAvailable = true;

  /// Learned per tab: the fullscreen app in this tab does NOT consume
  /// forwarded wheel events — tmux dropped them into its copy-mode, which
  /// is a dead end on alternate-screen panes (history is always 0 there).
  /// Set by the copy-mode sync probe when it detects that trap; while true,
  /// scroll gestures send PageUp/PageDown keys straight to the app. Reset
  /// when the pane leaves the alternate buffer (a different app may
  /// consume wheels properly).
  bool altScrollPageKeys = false;

  /// Client-side scrollback cache for fullscreen apps (v0.4.0): records
  /// the screens the app paints and stitches them into a local
  /// transcript, so scrolling never depends on the remote app reacting
  /// to wheel events or page keys. See scroll_cache.dart.
  final ScrollCache scrollCache = ScrollCache();

  /// Last tmux capture-pane refresh of the local history (v0.5.0).
  DateTime? lastCaptureAt;

  /// Whether the local history has been seeded from the tmux
  /// scrollback on this connection (v0.5.0).
  bool historySeeded = false;

  /// True while the local transcript is purely the seeded tmux shell
  /// history, so a capture refresh may replace it wholesale. Set false
  /// once fullscreen-app screens have been stitched in on top of a
  /// seed — a capture cannot represent those, so refreshes stop
  /// replacing (the app's transcript is worth more than a resync).
  bool cacheSeedIsShellOnly = true;

  void rebindUi() {
    focusNode = FocusNode();
    scrollController = ScrollController();
  }

  void detachUi() {
    try {
      focusNode.dispose();
    } catch (_) {}
    try {
      scrollController.dispose();
    } catch (_) {}
  }

  void disposeAll() {
    reconnectTimer?.cancel();
    outSub?.cancel();
    errSub?.cancel();
    try {
      session?.close();
    } catch (_) {}
    try {
      focusNode.dispose();
    } catch (_) {}
    try {
      controller.dispose();
    } catch (_) {}
    try {
      scrollController.dispose();
    } catch (_) {}
  }
}

/// Global Pool keeping terminal sessions, PTY streams and tabs alive
/// across app navigation, screen exit, and multi-VPS switching.
class TerminalSessionPool {
  static final Map<String, ServerTerminalData> _pool = {};

  static ServerTerminalData getOrCreate(String profileId) {
    return _pool.putIfAbsent(profileId, () => ServerTerminalData());
  }

  static bool hasActiveSessions(String profileId) {
    final data = _pool[profileId];
    return data != null && data.tabs.isNotEmpty;
  }

  static void closeAllForProfile(String profileId) {
    final data = _pool.remove(profileId);
    if (data != null) {
      for (final t in data.tabs) {
        t.disposeAll();
      }
    }
  }
}

class ServerTerminalData {
  final List<TerminalTabItem> tabs = [];
  int activeIndex = 0;
  int nextSlot = 1;
}

/// Advanced Termux / iTerm2-grade Multi-Tab SSH Terminal.
/// Fully optimized to prevent UI thread lockups and handle Android keyboard events.
class LiveTerminal extends ConsumerStatefulWidget {
  const LiveTerminal({super.key, required this.profile});
  final ServerProfile profile;

  @override
  ConsumerState<LiveTerminal> createState() => _LiveTerminalState();
}

class _LiveTerminalState extends ConsumerState<LiveTerminal>
    with AutomaticKeepAliveClientMixin, WidgetsBindingObserver {
  ServerTerminalData get _data => TerminalSessionPool.getOrCreate(widget.profile.id);

  List<TerminalTabItem> get _tabs => _data.tabs;
  int get _activeTabIndex => _tabs.isNotEmpty ? _data.activeIndex.clamp(0, _tabs.length - 1) : 0;
  set _activeTabIndex(int val) => _data.activeIndex = val;

  // Modifiers & Display
  bool _ctrlActive = false;
  bool _altActive = false;
  bool _shiftActive = false;
  bool _selectModeActive = false;
  double _fontSize = 13.0;

  // ── tmux copy-mode tracking ────────────────────────────────────────────
  //
  // The shell always runs inside tmux and tmux owns the real scrollback, so
  // scrolling means putting the pane into copy-mode. tmux's `copy-mode`
  // COMMAND cannot do that for a pane which is not the current pane of an
  // attached client (verified live: `pane_in_mode` stays 0), and
  // `send-keys -X scroll-*` is a no-op without copy-mode — only the
  // prefix+[ KEY sequence sent through the client (our SSH PTY) works.
  //
  // While the pane sits in copy-mode every keystroke is consumed by
  // copy-mode instead of reaching the shell, so the keyboard looks dead.
  // The app therefore tracks the state and leaves copy-mode as soon as the
  // user types or scrolls back to the bottom — exactly what tmux's own
  // `copy-mode -e` wheel binding does.
  bool _tmuxCopyMode = false;
  int _tmuxScrollPos = 0;
  int _tmuxHistorySize = 0;

  TerminalTabItem? get _activeTab =>
      _tabs.isNotEmpty && _activeTabIndex < _tabs.length ? _tabs[_activeTabIndex] : null;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (_tabs.isEmpty) {
      _initTabs();
    } else {
      // Re-bind fresh UI controllers to existing running tabs
      for (final tab in _tabs) {
        tab.rebindUi();
        // If session dropped while away, reconnect to persistent tmux session!
        if (tab.session == null) {
          _connectTab(tab);
        } else {
          // If session is already alive, ensure remote PTY geometry matches layout
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (tab.session != null && tab.terminal.viewWidth > 10 && tab.terminal.viewHeight > 5) {
              tab.session?.resizeTerminal(tab.terminal.viewWidth, tab.terminal.viewHeight);
            }
          });
        }
      }
      _updateNotification();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      // Check tabs: if any tab was disconnected while backgrounded, reconnect immediately
      for (final tab in _tabs) {
        if (tab.session == null && !tab.booting && !tab.isReconnecting) {
          _handleSessionDisconnect(tab, reason: 'App resumed');
        }
      }
    }
  }

  int _allocateUniqueSlot([int? preferredSlot]) {
    final usedSlots = _tabs.map((t) => t.slot).toSet();
    if (preferredSlot != null && !usedSlots.contains(preferredSlot)) {
      if (preferredSlot >= _data.nextSlot) {
        _data.nextSlot = preferredSlot + 1;
      }
      return preferredSlot;
    }
    int candidate = 1;
    while (usedSlots.contains(candidate)) {
      candidate++;
    }
    if (candidate >= _data.nextSlot) {
      _data.nextSlot = candidate + 1;
    }
    return candidate;
  }

  Future<void> _initTabs() async {
    final cleanProfile = widget.profile.id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
    try {
      final res = await ref.read(sshServiceProvider).exec(
        widget.profile,
        'tmux list-sessions -F "#{session_name}" 2>/dev/null | grep "^rvps_${cleanProfile}_slot_" | sort -V',
        timeout: const Duration(seconds: 4),
      );
      final lines = res.stdout.trim().split('\n').where((l) => l.trim().isNotEmpty).toList();
      if (lines.isNotEmpty && mounted && _tabs.isEmpty) {
        for (final line in lines) {
          final slotStr = line.replaceFirst('rvps_${cleanProfile}_slot_', '').trim();
          final slot = int.tryParse(slotStr);
          if (slot != null) {
            await _addNewTab(title: '$slot. shell', slot: slot);
          }
        }
        if (_tabs.isNotEmpty) return;
      }
    } catch (_) {}

    if (_tabs.isEmpty && mounted) {
      await _addNewTab(title: '1. main', slot: 1);
    }
  }

  Future<void> _addNewTab({String? title, int? slot}) async {
    final effectiveSlot = _allocateUniqueSlot(slot);
    final tabId = 'tab_${widget.profile.id}_slot_${effectiveSlot}_${DateTime.now().microsecondsSinceEpoch}';
    final tabTitle = title ?? '$effectiveSlot. shell';
    final controller = TerminalController();

    late final Terminal terminal;
    late final TerminalTabItem tabItem;

    terminal = Terminal(
      maxLines: 5000,
      onOutput: (data) {
        if (tabItem.session == null) return;
        // The pane may be sitting in tmux copy-mode (we put it there to
        // scroll the history). Copy-mode swallows keystrokes, so leave it
        // before forwarding anything to the shell.
        if (data.isNotEmpty && _tmuxCopyMode) {
          _leaveTmuxCopyMode(tabItem);
        }
        // Typing always returns to the live screen — the cached
        // scrollback view (v0.4.0) is read-only.
        if (data.isNotEmpty && _cacheScrollOpen) {
          _closeCacheScroll();
        }
        if (_ctrlActive && data.length == 1) {
          _sendCtrlToTab(tabItem, data);
          if (mounted) setState(() => _ctrlActive = false);
          return;
        }
        if (_altActive && data.length == 1) {
          tabItem.session?.write(utf8.encode('\x1b$data'));
          if (mounted) setState(() => _altActive = false);
          return;
        }
        if (_shiftActive && data.length == 1) {
          // The SHIFT toggle was pure decoration: it never reached the wire.
          // Emit the shifted variant of the character.
          final shifted = _shiftedChar(data);
          if (shifted != null) {
            tabItem.session?.write(utf8.encode(shifted));
            if (mounted) setState(() => _shiftActive = false);
            return;
          }
        }
        tabItem.session?.write(utf8.encode(data));
      },
    );

    tabItem = TerminalTabItem(
      id: tabId,
      slot: effectiveSlot,
      title: tabTitle,
      terminal: terminal,
      controller: controller,
    );

    if (mounted) {
      setState(() {
        _tabs.add(tabItem);
        _activeTabIndex = _tabs.length - 1;
      });
    } else {
      _tabs.add(tabItem);
      _activeTabIndex = _tabs.length - 1;
    }

    await _connectTab(tabItem);
  }

  String _buildTmuxCommand(TerminalTabItem tab) {
    final cleanProfile = widget.profile.id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
    final sessionName = 'rvps_${cleanProfile}_slot_${tab.slot}';

    return 'if command -v tmux >/dev/null 2>&1; then '
        'export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 TERM=xterm-256color; '
        'tmux -u new-session -A -D -s "$sessionName" \\; '
        'set -g default-terminal "xterm-256color" \\; '
        'set -g window-size latest \\; '
        'set -w -g aggressive-resize on \\; '
        'set -g mouse on \\; '
        'set-option -t "$sessionName" mouse on \\; '
        'set -g history-limit 50000 \\; '
        'refresh-client; '
        'else '
        'export LANG=en_US.UTF-8 LC_ALL=en_US.UTF-8 TERM=xterm-256color; '
        'shopt -u huponexit 2>/dev/null; trap "" HUP; exec bash; '
        'fi\n';
  }

  Future<void> _connectTab(TerminalTabItem tab) async {
    tab.reconnectTimer?.cancel();
    if (mounted) {
      setState(() {
        tab.booting = true;
        tab.error = null;
        tab.isReconnecting = false;
        tab.reconnectAttempts = 0;
      });
    }

    try {
      tab.terminal.onResize = (w, h, pw, ph) {
        tab.session?.resizeTerminal(w, h, pw, ph);
      };

      // Read current terminal geometry if already calculated by viewport
      final initialCols = tab.terminal.viewWidth > 10 ? tab.terminal.viewWidth : 80;
      final initialRows = tab.terminal.viewHeight > 5 ? tab.terminal.viewHeight : 24;

      final session = await ref.read(connectionManagerProvider).openShell(
            widget.profile,
            cols: initialCols,
            rows: initialRows,
          );

      tab.session = session;
      _setupSessionListeners(tab, session);

      // Immediately synchronize PTY window size with current phone layout
      final curCols = tab.terminal.viewWidth > 10 ? tab.terminal.viewWidth : initialCols;
      final curRows = tab.terminal.viewHeight > 5 ? tab.terminal.viewHeight : initialRows;
      session.resizeTerminal(curCols, curRows);

      // Update ongoing foreground notification
      _updateNotification();

      // Auto-attach isolated deterministic persistent session per slot
      Future.delayed(const Duration(milliseconds: 250), () {
        if (tab.session == null) return;
        tab.session?.resizeTerminal(
          tab.terminal.viewWidth > 10 ? tab.terminal.viewWidth : curCols,
          tab.terminal.viewHeight > 5 ? tab.terminal.viewHeight : curRows,
        );
        final tmuxCmd = _buildTmuxCommand(tab);
        tab.session?.write(utf8.encode(tmuxCmd));
        // Find out (once) whether the tmux session really exists, so scroll
        // gestures can pick the right path (remote tmux vs local buffer).
        Future.delayed(const Duration(milliseconds: 1200), () {
          if (tab.session != null) _probeTmuxAvailable(tab);
        });
      });

      if (mounted) {
        setState(() => tab.booting = false);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && tab.focusNode.canRequestFocus) {
            tab.focusNode.requestFocus();
          }
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        tab.error = e.toString().replaceFirst('Exception: ', '');
        tab.booting = false;
      });
    }
  }

  void _setupSessionListeners(TerminalTabItem tab, SSHSession session) {
    tab.outSub?.cancel();
    tab.errSub?.cancel();

    // Stream UTF-8 decoding with multi-byte chunk preservation
    // so split Unicode/box-drawing/emojis/colored output never get mangled
    tab.scrollCache.clear(); // fresh (re)connection — new recording
    tab.cacheSeedIsShellOnly = true;
    tab.historySeeded = false;
    tab.lastCaptureAt = null;
    // v0.5.0: seed the local history from the tmux scrollback shortly
    // after (re)connect — the persistent session lives server-side, so
    // the phone holds the terminal's full history from first open and
    // capture refreshes keep it in sync in the background.
    Future.delayed(const Duration(milliseconds: 900), () {
      unawaited(_refreshHistoryCapture(tab, force: true));
    });
    tab.outSub = session.stdout
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
      (text) {
        try {
          tab.terminal.write(text);
        } catch (_) {}
        _scheduleSnapshot(tab);
      },
      onError: (err) {
        _handleSessionDisconnect(tab, reason: err.toString());
      },
      onDone: () {
        _handleSessionDisconnect(tab, reason: 'Stream closed');
      },
    );

    tab.errSub = session.stderr
        .cast<List<int>>()
        .transform(const Utf8Decoder(allowMalformed: true))
        .listen(
      (text) {
        try {
          tab.terminal.write(text);
        } catch (_) {}
      },
      onError: (err) {
        _handleSessionDisconnect(tab, reason: err.toString());
      },
    );

    session.done.then((_) {
      _handleSessionDisconnect(tab, reason: 'Session closed');
    });
  }

  void _handleSessionDisconnect(TerminalTabItem tab, {String? reason}) {
    if (tab.booting || tab.isReconnecting) return;

    tab.session = null;
    tab.outSub?.cancel();
    tab.errSub?.cancel();
    tab.isReconnecting = true;
    tab.reconnectAttempts = 0;

    if (mounted) setState(() {});

    _scheduleAutoReconnect(tab);
  }

  void _scheduleAutoReconnect(TerminalTabItem tab) {
    tab.reconnectTimer?.cancel();

    // Fast retries for momentary drops (2-3 sec drops reconnect almost instantly):
    // 600ms, 1200ms, 2000ms, 3000ms, 5000ms, 7000ms...
    const delays = [600, 1200, 2000, 3000, 5000, 7000];
    final delayMs = tab.reconnectAttempts < delays.length
        ? delays[tab.reconnectAttempts]
        : 7000;

    tab.reconnectTimer = Timer(Duration(milliseconds: delayMs), () async {
      if (!tab.isReconnecting) return;
      tab.reconnectAttempts++;
      if (mounted) setState(() {});

      try {
        await _reconnectSession(tab);
      } catch (_) {
        if (tab.reconnectAttempts < 35) {
          _scheduleAutoReconnect(tab);
        } else {
          tab.isReconnecting = false;
          tab.error = 'Connection lost. Tap Retry to reconnect.';
          if (mounted) setState(() {});
        }
      }
    });
  }

  Future<void> _reconnectSession(TerminalTabItem tab) async {
    tab.terminal.onResize = (w, h, pw, ph) {
      tab.session?.resizeTerminal(w, h, pw, ph);
    };

    final currentCols = tab.terminal.viewWidth > 10 ? tab.terminal.viewWidth : 80;
    final currentRows = tab.terminal.viewHeight > 5 ? tab.terminal.viewHeight : 24;

    final session = await ref.read(connectionManagerProvider).openShell(
          widget.profile,
          cols: currentCols,
          rows: currentRows,
        );

    tab.session = session;
    tab.isReconnecting = false;
    tab.reconnectAttempts = 0;
    tab.error = null;

    session.resizeTerminal(currentCols, currentRows);
    _setupSessionListeners(tab, session);

    // Re-attach to isolated persistent tmux session
    final tmuxCmd = _buildTmuxCommand(tab);
    session.write(utf8.encode(tmuxCmd));

    if (mounted) {
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        // Only request focus if this tab is CURRENTLY the active tab
        if (mounted && _activeTab == tab && tab.focusNode.canRequestFocus) {
          tab.focusNode.requestFocus();
        }
      });
    }
  }

  void _cancelAutoReconnect(TerminalTabItem tab) {
    tab.reconnectTimer?.cancel();
    if (mounted) {
      setState(() {
        tab.isReconnecting = false;
        tab.reconnectAttempts = 0;
        tab.error = 'Disconnected. Tap Reconnect to resume.';
      });
    }
  }

  void _updateNotification() {
    if (_tabs.isEmpty) {
      ref.read(notificationServiceProvider).cancelTerminalNotification(widget.profile.id.hashCode);
    } else {
      ref.read(notificationServiceProvider).showTerminalActiveNotification(
        id: widget.profile.id.hashCode,
        serverName: '${widget.profile.name} (${_tabs.length} Tabs)',
        host: widget.profile.host,
        port: widget.profile.port,
      );
    }
  }

  void _closeTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    final tab = _tabs[index];

    // Kill tmux session on server cleanly
    final cleanProfile = widget.profile.id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
    final sessionName = 'rvps_${cleanProfile}_slot_${tab.slot}';
    try {
      tab.session?.write(utf8.encode('exit\n'));
      unawaited(ref.read(sshServiceProvider).exec(
        widget.profile,
        'tmux kill-session -t "$sessionName" 2>/dev/null',
        timeout: const Duration(seconds: 4),
      ));
    } catch (_) {}

    tab.disposeAll();

    if (mounted) {
      setState(() {
        _tabs.removeAt(index);
        if (_tabs.isEmpty) {
          _activeTabIndex = 0;
          _addNewTab(title: '1. main', slot: 1);
        } else {
          if (_activeTabIndex >= _tabs.length) {
            _activeTabIndex = _tabs.length - 1;
          }
        }
      });
    } else {
      _tabs.removeAt(index);
      if (_tabs.isEmpty) {
        _activeTabIndex = 0;
        _addNewTab(title: '1. main', slot: 1);
      }
    }

    _updateNotification();

    if (_tabs.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _tabs[_activeTabIndex].focusNode.canRequestFocus) {
          _tabs[_activeTabIndex].focusNode.requestFocus();
        }
      });
    }
  }

  void _selectTab(int index) {
    if (index < 0 || index >= _tabs.length) return;
    if (index == _activeTabIndex) return;

    // Unfocus previously active tab to isolate keyboard / text inputs
    final oldTab = _activeTab;
    if (oldTab != null) {
      try {
        oldTab.focusNode.unfocus();
      } catch (_) {}
    }

    _cacheScrollOpen = false; // history view belongs to the previous tab
    setState(() => _activeTabIndex = index);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final cur = _activeTab;
      if (cur != null) {
        if (cur.focusNode.canRequestFocus) {
          cur.focusNode.requestFocus();
        }
        if (cur.session != null && cur.terminal.viewWidth > 10 && cur.terminal.viewHeight > 5) {
          cur.session?.resizeTerminal(
            cur.terminal.viewWidth,
            cur.terminal.viewHeight,
          );
        }
      }
    });
  }

  void _renameTab(TerminalTabItem tab) {
    final controller = TextEditingController(text: tab.title);
    showDialog(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        title: Text(
          'Rename Tab',
          style: TextStyle(
            fontSize: 16,
            fontWeight: FontWeight.w700,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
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
    if (data.isNotEmpty && _tmuxCopyMode) _leaveTmuxCopyMode(tab);

    if (_altActive) {
      tab.session?.write(utf8.encode('\x1b$data'));
      setState(() => _altActive = false);
    } else if (_ctrlActive && data.length == 1) {
      _sendCtrlToTab(tab, data);
      setState(() => _ctrlActive = false);
    } else if (_shiftActive && data.length == 1) {
      // SHIFT was a dead toggle in the terminal accessory bar too.
      final shifted = _shiftedChar(data);
      if (shifted != null) {
        tab.session?.write(utf8.encode(shifted));
        setState(() => _shiftActive = false);
        return;
      }
      tab.session?.write(utf8.encode(data));
    } else {
      tab.session?.write(utf8.encode(data));
    }
    if (tab.focusNode.canRequestFocus) {
      tab.focusNode.requestFocus();
    }
  }

  void _sendCtrlToTab(TerminalTabItem tab, String ch) {
    if (tab.session == null) return;
    if (ch.isEmpty) return;
    final code = _ctrlKeyCode(ch);
    if (code != null) {
      tab.session?.write(Uint8List.fromList([code]));
    } else {
      tab.session?.write(utf8.encode(ch));
    }
    if (tab.focusNode.canRequestFocus) {
      tab.focusNode.requestFocus();
    }
  }

  /// Maps a character to its ASCII control code (Ctrl+A -> 0x01).
  ///
  /// Returns `null` when the character has no control-code representation
  /// (digits, punctuation, whitespace) so the caller can fall back to sending
  /// the literal character instead of a bogus/out-of-range byte.
  static int? _ctrlKeyCode(String ch) {
    if (ch.length != 1) return null;
    // Ctrl+@ .. Ctrl+_  =>  0x00 .. 0x1F
    final upper = ch.toUpperCase().codeUnitAt(0);
    if (upper >= 0x40 && upper <= 0x5F) {
      return upper - 0x40;
    }
    // Ctrl+Space => 0x00
    if (ch == ' ') return 0x00;
    return null;
  }

  /// Maps a character to its US-keyboard SHIFT variant.
  /// Returns `null` when the character has no shifted form.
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

  void _sendCtrl(String ch) {
    final tab = _activeTab;
    if (tab != null) {
      _sendCtrlToTab(tab, ch);
    }
  }

  // ──────────────────── Remote (tmux) scrollback control ────────────────────
  //
  // The app ALWAYS runs the shell inside a tmux session, and tmux owns the
  // real scrollback — the local xterm buffer only holds the visible pane.
  //
  // tmux 3.2's `WheelUpPane` binding is guarded by
  // `#{||:#{pane_in_mode},#{mouse_any_flag}}`, and `mouse_any_flag` stays
  // 0 for a plain SSH client, so tmux SILENTLY IGNORES the wheel. The
  // result: the local buffer was empty, the wheel went nowhere and scrolling
  // looked completely dead.
  //
  // Driving tmux's own `scroll-up`/`scroll-down` commands over a second SSH
  // channel is the only reliable way to scroll the history.

  /// Decides how a scroll gesture must be applied.
  ///
  /// ROUTING TABLE (the previous gate was broken: xterm 4.0's scroll position
  /// reports `maxScrollExtent == double.infinity` (InfiniteScrollView applies
  /// content dimensions -inf..+inf), so `maxScrollExtent > 0` was ALWAYS true
  /// and the remote tmux scroll could never be reached — scrolling looked
  /// completely dead):
  ///
  /// - alt buffer (vim/htop/less, OpenCode) → the LOCAL history view once
  ///   the ScrollCache has recorded enough screens; before that, send
  ///   PageUp/PageDown keys to the app (v0.4.1 — forwarded wheel events
  ///   die inside tmux for OpenCode, page keys are proven to work).
  /// - main buffer + shell inside tmux → scroll the REMOTE tmux history via
  ///   a dedicated SSH exec (`copy-mode` + `send-keys -X -N scroll-up/down`),
  ///   verified live on tmux 3.2a (pos 0→10→30→0).
  /// - main buffer + no tmux on the server → do nothing: xterm's native
  ///   touch-drag scroll handles the finite local history.
  void _handleScrollGesture(
    double deltaY,
    double lineHeight,
    Offset localPos,
    bool isAlt,
    bool hasLocal,
  ) {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return;

    // Client-side scrollback (v0.4.0): while the local history view is
    // open, its ListView owns all drags natively — never signal the
    // server.
    if (_cacheScrollOpen) return;

    // Local history (v0.5.0): the transcript is seeded from the tmux
    // scrollback on open and synced in the background, so an upward
    // drag opens the LOCAL history view for the shell AND for
    // fullscreen apps alike — no server signal is involved at all.
    // Below the open threshold nothing is sent anywhere, so the paths
    // below never fire first and get pre-empted mid-gesture.
    if (tab.scrollCache.hasHistory) {
      if (deltaY < 0) {
        _cacheOpenAccumulator += deltaY;
        if (_cacheOpenAccumulator <= -28) {
          _cacheOpenAccumulator = 0;
          _frozenHistory = List<String>.of(tab.scrollCache.lines);
          if (!isAlt) unawaited(_refreshHistoryCapture(tab));
          setState(() => _cacheScrollOpen = true);
        }
      } else {
        _cacheOpenAccumulator = 0;
        // Down-drag at the live edge: a fullscreen app may still be
        // scrolled up internally (e.g. after the PgUp toolbar button),
        // so keep sending it page keys; the shell is already at its
        // bottom and needs nothing.
        if (isAlt) _sendPageKeys(deltaY, lineHeight);
      }
      return;
    }

    // Leaving the fullscreen app clears the page-keys learning: whatever
    // runs next may consume wheel events properly.
    if (!isAlt && tab.altScrollPageKeys) tab.altScrollPageKeys = false;

    // Fullscreen app, no recorded history yet: PageUp/PageDown keys are
    // the one scroll signal every fullscreen app understands (the
    // toolbar PgUp button scrolls OpenCode — user-verified on device).
    // Forwarded wheel events die for OpenCode inside tmux, and the
    // v0.3.11 route only learned that (altScrollPageKeys) AFTER a wheel
    // had already frozen the pane in copy-mode "[0/0]". So alt-buffer
    // drags send page keys directly; once the ScrollCache has history,
    // the local history view above takes over and nothing is sent.
    if (isAlt) {
      _sendPageKeys(deltaY, lineHeight);
      return;
    }

    switch (terminalScrollRoute(
      isAltBuffer: isAlt,
      tmuxAvailable: tab.tmuxAvailable,
      wheelEncodable: tab.terminal.mouseMode != MouseMode.none &&
          tab.terminal.mouseReportMode == MouseReportMode.sgr,
    )) {
      case TerminalScrollRoute.wheelForward:
        final handled = _forwardWheelRemote(deltaY, lineHeight, localPos);
        if (!handled) {
          // Mouse mode flipped off between the check and the event (rare).
          // In a fullscreen app the fallback is page keys (tmux copy-mode
          // has zero history on the alternate screen); in a plain shell
          // tmux still owns the real scrollback.
          if (isAlt) {
            _sendPageKeys(deltaY, lineHeight);
          } else if (tab.tmuxAvailable) {
            _scrollTmux(deltaY, lineHeight);
          }
        }
        return;
      case TerminalScrollRoute.pageKeys:
        // Fullscreen app without mouse reporting: it owns its scrollback,
        // so ask IT to scroll with PageUp/PageDown.
        _sendPageKeys(deltaY, lineHeight);
        return;
      case TerminalScrollRoute.tmuxHistory:
        // The shell runs inside tmux — tmux OWNS the real scrollback.
        _scrollTmux(deltaY, lineHeight);
        return;
      case TerminalScrollRoute.localNative:
        // No tmux on the server: xterm's native touch-drag scroll handles the
        // finite local history (this branch intentionally does nothing).
        return;
    }
  }

  double _pageKeyAccumulator = 0.0;

  /// Scrolls a fullscreen (alternate-buffer) app by sending it
  /// PageUp/PageDown keys over the PTY — no SSH exec, no tmux copy-mode.
  ///
  /// Sign convention mirrors [_forwardWheelRemote] (the previous
  /// alt-buffer path): dragging UP (negative deltaY) moves BACK into the
  /// app's history → PageUp; dragging down → PageDown. About a third of
  /// a screen of drag produces one page key, capped per gesture burst
  /// (v0.5.0: a full screen per key — the v0.4.1 span — meant a normal
  /// phone drag of a few hundred px never sent a single key).
  void _sendPageKeys(double deltaY, double lineHeight) {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return;
    _pageKeyAccumulator += deltaY;
    final rows = tab.terminal.viewHeight > 5 ? tab.terminal.viewHeight : 24;
    final pageSpan = lineHeight * rows * 0.35;
    if (pageSpan <= 0) return;
    final pages = (_pageKeyAccumulator / pageSpan).toInt();
    if (pages == 0) return;
    _pageKeyAccumulator -= pages * pageSpan;
    final seq = pages < 0 ? '\x1b[5~' : '\x1b[6~';
    final count = pages.abs() > 5 ? 5 : pages.abs();
    for (int i = 0; i < count; i++) {
      tab.session?.write(utf8.encode(seq));
    }
  }

  // ── Client-side fullscreen scrollback (v0.4.0) ──────────────────────
  //
  // While a fullscreen app runs, its painted screens are snapshotted
  // into the tab's ScrollCache. A scroll drag then opens a LOCAL history
  // view over the stitched transcript — no signal is sent to the server,
  // so it behaves identically for OpenCode, vim, less and every future
  // app, and it works on a dead network too.

  bool _cacheScrollOpen = false;
  double _cacheOpenAccumulator = 0.0;
  Timer? _snapshotTimer;

  /// Transcript copy frozen when the local history view opens
  /// (v0.6.0): the ScrollCache keeps syncing in the background,
  /// but the open view renders this fixed list, so rows never
  /// shift or re-measure under the finger mid-fling — that churn
  /// (live stitching + capture refreshes swapping the list) was
  /// the lag reported on v0.5.0.
  List<String> _frozenHistory = const [];

  /// Debounced snapshot of the active fullscreen app's screen into the
  /// tab's cache. Runs off the stdout stream; cheap (one buffer read per
  /// 200ms burst) and never blocks the terminal.
  void _scheduleSnapshot(TerminalTabItem tab) {
    if (_snapshotTimer?.isActive ?? false) return;
    _snapshotTimer = Timer(const Duration(milliseconds: 200), () {
      _snapshotTimer = null;
      if (!mounted) return;
      if (!tab.terminal.isUsingAltBuffer) {
        // Shell mode: the transcript is the seeded tmux history, kept
        // in sync by capture refreshes — never wipe it here. (v0.4.x
        // cleared the cache when a fullscreen app exited, which also
        // erased the app's stitched transcript.)
        return;
      }
      try {
        final buffer = tab.terminal.buffer;
        final rows = buffer.lines.length;
        final width = tab.terminal.viewWidth;
        if (rows <= 0 || width <= 0) return;
        final text = buffer.getText(
          BufferRangeLine(
            const CellOffset(0, 0),
            CellOffset(width - 1, rows - 1),
          ),
        );
        final snapRows = text.split('\n').map((l) => l.trimRight()).toList();
        // The local buffer's last row is tmux's own status bar — tmux
        // draws it into the client terminal, so it is not pane content
        // (capture-pane never returns it) and its clock makes it a
        // false volatile line. Drop it before recording.
        if (snapRows.isNotEmpty && snapRows.last.startsWith('[rvps_')) {
          snapRows.removeLast();
        }
        tab.scrollCache.ingest(snapRows);
        if (tab.historySeeded) tab.cacheSeedIsShellOnly = false;
      } catch (_) {}
    });
  }

  void _closeCacheScroll() {
    if (!_cacheScrollOpen) return;
    _frozenHistory = const [];
    if (mounted) {
      setState(() => _cacheScrollOpen = false);
    } else {
      _cacheScrollOpen = false;
    }
  }

  /// The read-only local history view: the stitched transcript in a
  /// reversed ListView (newest line at the bottom = the live edge), so
  /// dragging UP walks back through history exactly like the wheel did,
  /// and the "Live" pill returns to the real terminal.
  Widget _buildCacheOverlay(TerminalTabItem tab) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final lines = _frozenHistory;
    return Positioned.fill(
      child: Container(
        color: isDark ? const Color(0xFF090D16) : const Color(0xFFF8FAFC),
        child: Stack(
          children: [
            ListView.builder(
              reverse: true,
              // Fixed row extent (fontSize x the 1.25 line height
              // below): the scroll engine never measures text
              // mid-fling, which keeps flick scrolling smooth.
              itemExtent: _fontSize * 1.25,
              padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
              itemCount: lines.length,
              itemBuilder: (ctx, i) {
                final line = lines[lines.length - 1 - i];
                return Text(
                  line.isEmpty ? ' ' : line,
                  style: TextStyle(
                    fontSize: _fontSize,
                    fontFamily: 'JetBrainsMono',
                    height: 1.25,
                    color: isDark
                        ? const Color(0xFFF1F5F9)
                        : const Color(0xFF0F172A),
                  ),
                  softWrap: false,
                );
              },
            ),
            Positioned(
              right: 12,
              bottom: 12,
              child: Material(
                color: AppColors.primary,
                borderRadius: BorderRadius.circular(20),
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: _closeCacheScroll,
                  child: const Padding(
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(LucideIcons.arrowDown,
                            size: 16, color: Colors.white),
                        SizedBox(width: 6),
                        Text(
                          'Live',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Forwards a wheel gesture to the remote application (vim, htop, tmux ...).
  ///
  /// ROOT CAUSE of dead scrolling (fixed here): xterm 4.0's
  /// `TerminalMouseButton.wheelUp` reports SGR button **68** (`64 + 4` in the
  /// enum — the +4 bit collides with the SHIFT modifier). tmux parses `<68`
  /// as SHIFT+wheel-up, which its default `WheelUpPane` binding does NOT
  /// match — the wheel went nowhere and touch scrolling was completely dead
  /// whenever mouse reporting was on. The same applies to wheelDown (69).
  ///
  /// The correct SGR wheel buttons are **64** (up) and **65** (down), so we
  /// emit them ourselves. This is safe: we only emit when the REMOTE has
  /// enabled mouse reporting (it told us via DECSET escapes), so the bytes
  /// can never land in the remote shell as literal text.
  ///
  /// Returns true when the wheel was emitted; false when the remote app is
  /// not listening for mouse events (caller falls back to the tmux exec).
  bool _forwardWheelRemote(double deltaY, double lineHeight, Offset localPos) {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return false;

    _remoteWheelAccumulator += deltaY;
    final lines = (_remoteWheelAccumulator / lineHeight).toInt();
    if (lines == 0) return true; // nothing to send yet, but no fallback either
    _remoteWheelAccumulator -= (lines * lineHeight);

    // Dragging the content UP (negative deltaY) must scroll BACK in history.
    final up = lines < 0;
    final cell = _cellFromLocalOffsetFor(tab, localPos);

    // Only emit when the remote explicitly enabled wheel reporting in SGR
    // mode (what tmux with `mouse on` sends). Anything else would be typed
    // into the remote shell as garbage.
    if (tab.terminal.mouseMode == MouseMode.none ||
        tab.terminal.mouseReportMode != MouseReportMode.sgr) {
      return false;
    }

    // SGR wheel: button 64 = up, 65 = down; 1-based col/row.
    final btn = up ? 64 : 65;
    final seq = '\x1b[<$btn;${cell.x + 1};${cell.y + 1}M';
    for (int i = 0; i < lines.abs(); i++) {
      tab.session?.write(utf8.encode(seq));
    }

    // tmux's WheelUpPane binding enters `copy-mode -e`, which swallows
    // keystrokes until copy-mode is left. Track it so the next keystroke
    // sends ESC first (keeps the keyboard alive), then re-sync the real
    // state from the server (tmux auto-exits at the bottom via -e).
    if (tab.tmuxAvailable) {
      if (up) {
        _tmuxCopyMode = true;
        _tmuxScrollPos += lines.abs();
      } else {
        _tmuxScrollPos = (_tmuxScrollPos - lines.abs()).clamp(0, 1 << 30);
      }
      _scheduleCopyModeSync();
    }
    return true;
  }

  Timer? _copyModeSyncTimer;

  /// Debounced pane-state probe: keeps the app's copy-mode tracking in
  /// sync with tmux (which auto-exits copy-mode at the bottom when entered
  /// through the `-e` wheel binding) — and detects the alternate-screen
  /// copy-mode DEAD END.
  ///
  /// The trap (user video, 2026-11-25): inside a fullscreen app that does
  /// not consume wheel events (OpenCode), a forwarded wheel makes tmux
  /// enter copy-mode on a pane whose history_size is 0 — the screen shows
  /// "[0/0]", nothing can scroll, and copy-mode swallows the keyboard.
  /// When the probe sees pane_in_mode=1 + alternate_on=1 + history_size=0
  /// it heals the tab on the spot: cancel copy-mode, remember that this
  /// app needs PageUp/PageDown scrolling, and send one PageUp so the
  /// user's scroll gesture still does what they meant.
  void _scheduleCopyModeSync() {
    _copyModeSyncTimer?.cancel();
    _copyModeSyncTimer = Timer(const Duration(milliseconds: 400), () {
      _copyModeSyncTimer = null;
      final tab = _activeTab;
      if (tab == null || tab.session == null || !tab.tmuxAvailable) return;
      final sess = _tmuxSessionName(tab);
      ref
          .read(sshServiceProvider)
          .exec(
            widget.profile,
            'tmux display-message -p -t "$sess" '
            '"#{pane_in_mode} #{alternate_on} #{history_size} #{scroll_position}"',
            timeout: const Duration(seconds: 5),
          )
          .then((res) {
        final parts = res.stdout
            .trim()
            .split(RegExp(r'\s+'))
            .map(int.tryParse)
            .toList();
        if (parts.length < 4 || parts.any((p) => p == null)) return;
        final inMode = parts[0] == 1;
        final altOn = parts[1] == 1;
        final historySize = parts[2] ?? 0;

        if (inMode && altOn && historySize == 0 && !tab.altScrollPageKeys) {
          // Alternate-screen copy-mode dead end — heal it.
          tab.altScrollPageKeys = true;
          ref
              .read(sshServiceProvider)
              .exec(
                widget.profile,
                'tmux send-keys -t "$sess" -X cancel 2>/dev/null',
                timeout: const Duration(seconds: 5),
              )
              .then((_) {}, onError: (_) {});
          if (mounted) {
            setState(() {
              _tmuxCopyMode = false;
              _tmuxScrollPos = 0;
            });
          } else {
            _tmuxCopyMode = false;
            _tmuxScrollPos = 0;
          }
          // Honour the scroll the user just attempted.
          tab.session?.write(utf8.encode('\x1b[5~'));
          return;
        }

        final mode = inMode ? 1 : 0;
        if (mounted && _tmuxCopyMode != (mode == 1)) {
          setState(() => _tmuxCopyMode = mode == 1);
          if (mode == 0) _tmuxScrollPos = 0;
        }
      }, onError: (_) {});
    });
  }

  double _remoteWheelAccumulator = 0.0;

  /// Cell offset for a local pointer position (real cell metrics).
  CellOffset _cellFromLocalOffsetFor(TerminalTabItem tab, Offset localPos) {
    const padLeft = 2.0;
    const padTop = 4.0;
    final cell = _cellSizeFor(tab);
    final charWidth =
        cell != null && cell.width > 0 ? cell.width : (_fontSize * 0.6);
    final lineHeight =
        cell != null && cell.height > 0 ? cell.height : (_fontSize * 1.25);
    final scrollY =
        tab.scrollController.hasClients ? tab.scrollController.offset : 0.0;

    final x = (localPos.dx - padLeft).clamp(0.0, double.infinity);
    final y = (localPos.dy - padTop + scrollY).clamp(0.0, double.infinity);

    final viewWidth = tab.terminal.viewWidth > 0 ? tab.terminal.viewWidth : 80;
    final col = (x / charWidth).floor().clamp(0, viewWidth - 1);
    final linesCount = tab.terminal.buffer.lines.length;
    final maxRow = linesCount > 0 ? linesCount - 1 : 0;
    final row = (y / lineHeight).floor().clamp(0, maxRow);
    return CellOffset(col, row);
  }

  Size? _cellSizeFor(TerminalTabItem tab) {
    final state = tab.terminalViewKey.currentState;
    if (state == null) return null;
    try {
      return state.renderTerminal.cellSize;
    } catch (_) {
      return null;
    }
  }

  /// Probes whether the tab's tmux session exists on the server.
  ///
  /// `new-session -A` attaches an EXISTING session when one is around, but if
  /// tmux is missing (or the session died) the shell runs plain and touch
  /// scrolling must use the LOCAL buffer instead of remote tmux commands.
  Future<void> _probeTmuxAvailable(TerminalTabItem tab) async {
    Future<bool> probe() async {
      try {
        final res = await ref
            .read(sshServiceProvider)
            .exec(
              widget.profile,
              'tmux has-session -t "${_tmuxSessionName(tab)}" 2>/dev/null',
              timeout: const Duration(seconds: 6),
            );
        return res.exitCode == 0;
      } catch (_) {
        return true; // network hiccup — keep the optimistic default
      }
    }

    var exists = await probe();
    // The PTY may still be mid-attach when the first probe runs; give a slow
    // shell one more chance before committing to the no-tmux path.
    if (!exists) {
      await Future.delayed(const Duration(milliseconds: 2000));
      exists = await probe();
    }
    if (mounted && tab.tmuxAvailable != exists) {
      setState(() => tab.tmuxAvailable = exists);
    }
  }

  String _tmuxSessionName(TerminalTabItem tab) =>
      'rvps_${widget.profile.id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_')}_slot_${tab.slot}';

  /// Scrolls the remote tmux history by [steps] lines.
  ///
  /// The app's own SSH PTY IS the tmux client, so the reliable way to scroll
  /// tmux's scrollback is to send tmux the keys it binds for that:
  /// `C-b` (prefix) + `[` enters copy-mode, then tmux's `scroll-up`
  /// command moves the viewport.
  ///
  /// Scrolls the remote tmux history by [steps] wheel notches.
  ///
  /// The shell always runs inside tmux and tmux owns the real scrollback, so
  /// the scroll has to be performed by tmux itself. This is done by injecting
  /// the terminal's SGR mouse-wheel sequence into the SSH PTY:
  ///
  ///   wheel up   -> ESC [ < 64 ; x ; y M
  ///   wheel down -> ESC [ < 65 ; x ; y M
  ///
  /// tmux (with `mouse on`, which the app sets) parses that and runs its own
  /// bindings:
  ///
  ///   WheelUpPane             -> copy-mode -e
  ///   copy-mode WheelUpPane   -> send-keys -X -N 5 scroll-up
  ///   copy-mode WheelDownPane -> send-keys -X -N 5 scroll-down
  ///
  /// The `-e` flag makes tmux leave copy-mode again when the bottom of the
  /// history is reached, so the pane returns to the live prompt by itself.
  ///
  /// This is race-free (everything travels through the client PTY, no extra
  /// SSH channel) and reproduces the native tmux behaviour exactly. The
  /// earlier approach — writing prefix+[ and then issuing
  /// `send-keys -X scroll-*` over a separate SSH exec — was both racy (the
  /// exec could arrive before copy-mode was active) and left the pane stuck
  /// in copy-mode, which swallowed every keystroke and made the keyboard
  /// look completely dead.
  void _runTmuxScroll(String direction, int steps) {
    final tab = _activeTab;
    final session = tab?.session;
    if (tab == null || session == null) return;

    // SINGLE PATH - drive tmux over a dedicated SSH exec, bypassing the
    // PTY entirely. Device-independent: no gesture-arena fight with xterm's
    // Scrollable, no mouse-flag requirements. Verified live on tmux 3.2a
    // (copy-mode entry + send-keys -X -N 5 scroll-up: pos 0 -> 5).
    //
    // NOTE: the old SGR wheel injection into the PTY is intentionally GONE.
    // When tmux's mouse binding does not consume the bytes (mouse off,
    // version differences), the raw ESC[<64;..M sequence is typed into the
    // shell as LITERAL GARBAGE — it visibly pollutes the prompt.
    _tmuxExecScroll(direction, steps);
  }

  int _tmuxExecScrollPending = 0;
  Timer? _tmuxExecScrollTimer;

  /// Drives the remote tmux scrollback over a direct SSH exec.
  /// Fast swipes are coalesced (120ms debounce) into ONE exec.
  void _tmuxExecScroll(String direction, int steps) {
    _tmuxExecScrollPending += direction == 'up' ? steps : -steps;
    _tmuxExecScrollTimer ??= Timer(const Duration(milliseconds: 120), () {
      _tmuxExecScrollTimer = null;
      final pending = _tmuxExecScrollPending;
      _tmuxExecScrollPending = 0;
      if (pending == 0) return;
      final t = _activeTab;
      if (t == null) return;
      final dir = pending > 0 ? 'scroll-up' : 'scroll-down';
      final amount = pending.abs().clamp(1, 200);
      final sess = _tmuxSessionName(t);
      if (pending > 0 && _tmuxHistorySize == 0) {
        _ensureTmuxHistorySize(t);
      }
      var cmd = 'tmux copy-mode -t "$sess" 2>/dev/null; '
          'tmux send-keys -t "$sess" -X -N $amount $dir 2>/dev/null';
      if (dir == 'scroll-up') {
        _tmuxCopyMode = true;
        _tmuxScrollPos += amount;
      }
      // Scrolling back down to the live prompt: exit copy-mode so the
      // keyboard goes to the shell again (mirrors tmux's copy-mode -e).
      if (dir == 'scroll-down') {
        _tmuxScrollPos -= amount;
        if (_tmuxScrollPos <= 0) {
          _tmuxScrollPos = 0;
          _tmuxCopyMode = false;
          cmd += '; tmux send-keys -t "$sess" -X cancel 2>/dev/null';
        }
      }
      ref
          .read(sshServiceProvider)
          .exec(widget.profile, cmd, timeout: const Duration(seconds: 6))
          .then((_) {}, onError: (_) {});
    });
  }

  /// Fetches and caches the remote tmux history size for the scrollbar.
  Future<void> _ensureTmuxHistorySize(TerminalTabItem tab) async {
    try {
      final res = await ref.read(sshServiceProvider).exec(
            widget.profile,
            'tmux display-message -p -t "${_tmuxSessionName(tab)}" "#{history_size}"',
            timeout: const Duration(seconds: 8),
          );
      final value = int.tryParse(res.stdout.trim());
      if (value != null && value > 0 && mounted) {
        setState(() => _tmuxHistorySize = value);
      }
    } catch (_) {
      // Scrollbar falls back to a heuristic max; scrolling still works.
    }
  }

  /// Leaves tmux copy-mode and returns the pane to the live shell prompt.
  ///
  /// Must be called before any user input is forwarded: while the pane is in
  /// copy-mode the tmux client swallows every keystroke, so the keyboard
  /// looks completely dead after scrolling.
  void _leaveTmuxCopyMode(TerminalTabItem tab) {
    if (!_tmuxCopyMode) return;
    _tmuxCopyMode = false;
    _tmuxScrollPos = 0;
    tab.session?.write(utf8.encode('\x1b'));
    if (mounted) setState(() {});
  }

  /// Jumps the remote tmux scrollback back to the bottom (live prompt).
  void _scrollTmuxToBottom() {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return;
    // ESC leaves copy-mode and returns to the live pane.
    _tmuxCopyMode = false;
    _tmuxScrollPos = 0;
    tab.session?.write(utf8.encode('\x1b'));
    if (mounted) setState(() {});
  }

  /// Accumulates wheel deltas so a partial line still scrolls.
  double _tmuxWheelAccumulator = 0.0;

  void _scrollTmux(double deltaY, double lineHeight) {
    _tmuxWheelAccumulator += deltaY;
    final lines = (_tmuxWheelAccumulator / lineHeight).toInt();
    if (lines == 0) return;
    _tmuxWheelAccumulator -= (lines * lineHeight);

    // Dragging the content DOWN (positive deltaY) walks BACK into history.
    // tmux's `scroll-up` moves one line per repetition, so `lines` is the
    // step count.
    _runTmuxScroll(lines > 0 ? 'up' : 'down', lines.abs());
  }

  /// v0.5.0: seed / refresh the tab's LOCAL history from the server's
  /// tmux scrollback. capture-pane returns the full shell history even
  /// while a fullscreen app is running (verified on tmux 3.2a), so on
  /// open the phone immediately holds the terminal's history; snapshot
  /// stitching then appends fullscreen-app screens on top, and shell
  /// refreshes (throttled to one per 3s) keep the shell portion in sync
  /// in the background. A refresh replaces the transcript only while it
  /// is purely shell history — once app screens are stitched in, the
  /// capture can no longer represent the transcript and is skipped.
  Future<void> _refreshHistoryCapture(TerminalTabItem tab,
      {bool force = false}) async {
    if (!tab.tmuxAvailable || tab.session == null) return;
    final now = DateTime.now();
    if (!force &&
        tab.lastCaptureAt != null &&
        now.difference(tab.lastCaptureAt!) < const Duration(seconds: 3)) {
      return;
    }
    tab.lastCaptureAt = now;
    try {
      final res = await ref.read(sshServiceProvider).exec(
            widget.profile,
            'tmux capture-pane -t "${_tmuxSessionName(tab)}" '
            '-p -J -S -5000 2>/dev/null',
            timeout: const Duration(seconds: 12),
          );
      final lines = res.stdout.split('\n').map((l) => l.trimRight()).toList();
      while (lines.isNotEmpty && lines.last.isEmpty) {
        lines.removeLast();
      }
      if (lines.isEmpty) return;
      if (!tab.historySeeded || tab.cacheSeedIsShellOnly) {
        tab.scrollCache.seed(lines);
        tab.historySeeded = true;
        if (_cacheScrollOpen && mounted && _activeTab == tab) {
          setState(() {});
        }
      }
    } catch (_) {}
  }

  /// Fetches the full remote scrollback of the tmux session.
  Future<String> _fetchTmuxScrollback() async {
    final tab = _activeTab;
    if (tab == null) return '';
    final res = await ref.read(sshServiceProvider).exec(
          widget.profile,
          'tmux -t "${_tmuxSessionName(tab)}" capture-pane -p -S - 2>/dev/null',
          timeout: const Duration(seconds: 12),
        );
    return res.stdout;
  }

  /// Searches the REAL remote scrollback (tmux history) for [query].
  ///
  /// The local xterm buffer only contains the visible pane when the shell
  /// runs inside tmux, so a local search always came back empty.
  void _searchTmuxScrollback(String query, void Function(List<String>) onDone) {
    final tab = _activeTab;
    if (tab == null) {
      onDone(const []);
      return;
    }
    final q = query.replaceAll("'", "'\\''");
    final cmd = 'tmux -t "${_tmuxSessionName(tab)}" capture-pane -p -S - 2>/dev/null '
        "| grep -n -i -- '$q' | head -n 120";

    try {
      ref.read(sshServiceProvider)
          .exec(
            widget.profile,
            cmd,
            timeout: const Duration(seconds: 12),
          )
          .then((res) {
            final matches = <String>[];
            for (final rawLine in res.stdout.split('\n')) {
              final line = rawLine.trim();
              if (line.isEmpty) continue;
              // grep -n prefixes "123:" — keep it as a line reference.
              matches.add(line);
              if (matches.length >= 120) break;
            }
            onDone(matches);
          })
          .catchError((_) => onDone(const []));
    } catch (_) {
      onDone(const []);
    }
  }

  /// Whether the draggable scrollbar overlay should be visible.
  ///
  /// Inside tmux the local buffer has no scrollback, so the local
  /// ScrollController can never report a position. In that case the
  /// scrollbar is driven by the REMOTE history instead.
  bool get _showScrollbar {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return false;
    if (tab.tmuxAvailable) return true;
    return tab.scrollController.hasClients &&
        tab.scrollController.position.maxScrollExtent > 0;
  }

  /// Normalised scroll position (0 = oldest, 1 = newest) for the scrollbar thumb.
  double get _scrollFraction {
    final tab = _activeTab;
    if (tab == null) return 1;
    if (tab.tmuxAvailable) {
      // Remote tmux scrollback: derive the thumb from the tracked remote
      // scroll position (the local controller is always empty under tmux).
      if (_tmuxScrollPos <= 0) return 1;
      final max = _tmuxHistorySize > 0 ? _tmuxHistorySize : 200;
      return (1 - _tmuxScrollPos / max).clamp(0.0, 1.0);
    }
    if (!tab.scrollController.hasClients) return 1;
    final pos = tab.scrollController.position;
    final range = pos.maxScrollExtent - pos.minScrollExtent;
    if (range <= 0) return 1;
    return ((pos.pixels - pos.minScrollExtent) / range).clamp(0.0, 1.0);
  }

  /// Right-edge draggable scrollbar.
  ///
  /// The previous "scrollbar" was a static 4px decoration with no
  /// behaviour: it looked like a scrollbar but could never be dragged. This
  /// one is draggable and also works for the remote tmux scrollback.
  Widget _buildDraggableScrollbar() {
    final fraction = _scrollFraction;
    final tab = _activeTab;
    if (tab == null) return const SizedBox.shrink();
    return Positioned(
      right: 0,
      top: 12,
      bottom: 12,
      width: 26,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onVerticalDragUpdate: (details) {
          final delta = details.delta.dy;
          if (delta.abs() < 0.5) return;
          if (tab.tmuxAvailable) {
            // Remote scrollback: one drag step == a few history lines.
            _scrollTmux(delta, 14);
          } else {
            final pos = tab.scrollController.position;
            final range = pos.maxScrollExtent - pos.minScrollExtent;
            if (range <= 0) return;
            final next = (pos.pixels + delta * 3).clamp(
              pos.minScrollExtent,
              pos.maxScrollExtent,
            );
            tab.scrollController.jumpTo(next);
          }
        },
        onTapDown: (details) {
          if (tab.tmuxAvailable) {
            _scrollTmux(details.localPosition.dy, 60);
          } else {
            final pos = tab.scrollController.position;
            final range = pos.maxScrollExtent - pos.minScrollExtent;
            if (range <= 0) return;
            final target = pos.minScrollExtent +
                (details.localPosition.dy / 400).clamp(0.0, 1.0) * range;
            tab.scrollController.jumpTo(target);
          }
        },
        child: Align(
          alignment: Alignment(0, (fraction * 2) - 1),
          child: Container(
            width: 5,
            height: 46,
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.85),
              borderRadius: BorderRadius.circular(3),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 5,
                  offset: const Offset(0, 2),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
  /// live SSH PTY must be re-sized — not only the visible one. Otherwise the
  /// background tabs keep a stale cols/rows and their output renders garbled
  /// when you switch back to them.
  void _resizeAllTabPtys() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final tab in _tabs) {
        final session = tab.session;
        if (session == null) continue;
        if (tab.terminal.viewWidth <= 10) continue;
        session.resizeTerminal(tab.terminal.viewWidth, tab.terminal.viewHeight);
      }
    });
  }

  Future<void> _showClipboardInspector() async {
    final tab = _activeTab;
    if (tab == null || tab.session == null) return;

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
                  'Clipboard Content Preview',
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
                    '${clipText.length} chars • ${clipText.isEmpty ? 0 : clipText.split('\n').length} lines',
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
              'Inspect and edit your clipboard payload before sending to the root shell.',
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
                      tab.session?.write(utf8.encode(textToSend));
                      if (tab.focusNode.canRequestFocus) {
                        tab.focusNode.requestFocus();
                      }
                    }
                  },
                  icon: const Icon(LucideIcons.send, size: 14),
                  label: const Text('Send to Shell'),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _copyAllTerminalOutput() async {
    final tab = _activeTab;
    if (tab == null) return;
    try {
      // Inside tmux the local buffer only holds the visible pane, so "copy
      // all" copied almost nothing. Pull the real scrollback from tmux.
      final text =
          tab.tmuxAvailable ? await _fetchTmuxScrollback() : tab.terminal.buffer.getText();
      if (!mounted) return;
      if (text.trim().isEmpty) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Terminal buffer is currently empty'),
            duration: Duration(seconds: 1),
          ),
        );
        return;
      }
      // Copy to Android device clipboard
      await Clipboard.setData(ClipboardData(text: text));

      // Also silently sync to remote VPS tmux buffer / clipboard over SSH
      _syncToVpsClipboard(text);

      if (mounted) {
        final lineCount = text.split('\n').length;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Copied $lineCount lines (Synced to Android & VPS clipboard)'),
            backgroundColor: const Color(0xFF10B981),
            duration: const Duration(seconds: 2),
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Copy failed: $e'), backgroundColor: AppColors.danger),
        );
      }
    }
  }

  void _syncToVpsClipboard(String text) {
    if (text.isEmpty) return;
    try {
      final b64 = base64Encode(utf8.encode(text));
      unawaited(
        ref.read(sshServiceProvider).exec(
          widget.profile,
          'if command -v tmux >/dev/null 2>&1; then echo "$b64" | base64 -d | tmux load-buffer -; fi',
          timeout: const Duration(seconds: 4),
        ),
      );
    } catch (_) {}
  }

  void _showSearchDialog() {
    final tab = _activeTab;
    if (tab == null) return;

    final searchController = TextEditingController();
    List<String> matchResults = [];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          void doSearch(String query) {
            if (query.trim().isEmpty) {
              setSheetState(() => matchResults = []);
              return;
            }

            // Inside tmux the local xterm buffer only holds the VISIBLE
            // pane, so searching it always came back empty. Pull the real
            // scrollback from tmux instead.
            if (tab.tmuxAvailable) {
              setSheetState(() => matchResults = []);
              _searchTmuxScrollback(query, (results) {
                if (!mounted) return;
                setSheetState(() => matchResults = results);
              });
              return;
            }

            final fullText = tab.terminal.buffer.getText();
            final lines = fullText.split('\n');
            final matches = <String>[];
            final q = query.toLowerCase();

            for (int i = 0; i < lines.length; i++) {
              final line = lines[i];
              if (line.toLowerCase().contains(q)) {
                matches.add('L${i + 1}: ${line.trim()}');
              }
            }
            setSheetState(() => matchResults = matches);
          }

          return Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(ctx).viewInsets.bottom + 16,
              left: 16,
              right: 16,
              top: 16,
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
                    const Icon(LucideIcons.search, size: 18, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Text(
                      'Search Terminal Scrollback',
                      style: TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.w700,
                        color: AppColors.textPrimaryOf(context),
                      ),
                    ),
                    const Spacer(),
                    if (matchResults.isNotEmpty)
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(
                          color: AppColors.primary.withValues(alpha: 0.15),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          '${matchResults.length} found',
                          style: const TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w600,
                            color: AppColors.primary,
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: searchController,
                  autofocus: true,
                  onChanged: doSearch,
                  style: TextStyle(color: AppColors.textPrimaryOf(context), fontSize: 13),
                  decoration: InputDecoration(
                    hintText: 'Type keyword to filter scrollback buffer...',
                    prefixIcon: const Icon(LucideIcons.search, size: 16),
                    suffixIcon: IconButton(
                      icon: const Icon(LucideIcons.x, size: 16),
                      onPressed: () {
                        searchController.clear();
                        doSearch('');
                      },
                    ),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  ),
                ),
                const SizedBox(height: 10),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 240),
                  child: matchResults.isEmpty
                      ? Padding(
                          padding: const EdgeInsets.symmetric(vertical: 24),
                          child: Center(
                            child: Text(
                              searchController.text.isEmpty
                                  ? 'Enter text to search terminal history'
                                  : 'No matches found',
                              style: TextStyle(
                                fontSize: 12,
                                color: AppColors.textSecondaryOf(context),
                              ),
                            ),
                          ),
                        )
                      : ListView.separated(
                          shrinkWrap: true,
                          itemCount: matchResults.length,
                          separatorBuilder: (_, _) => Divider(
                            height: 1,
                            color: AppColors.borderOf(context).withValues(alpha: 0.5),
                          ),
                          itemBuilder: (ctx, idx) {
                            final match = matchResults[idx];
                            return ListTile(
                              dense: true,
                              contentPadding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
                              title: Text(
                                match,
                                style: TextStyle(
                                  fontSize: 11.5,
                                  fontFamily: 'monospace',
                                  color: AppColors.textPrimaryOf(context),
                                ),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                              ),
                              trailing: IconButton(
                                icon: const Icon(LucideIcons.copy, size: 14),
                                tooltip: 'Copy Line',
                                onPressed: () {
                                  final cleanText = match.replaceFirst(RegExp(r'^L\d+:\s*'), '');
                                  Clipboard.setData(ClipboardData(text: cleanText));
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    const SnackBar(
                                      content: Text('Line copied to clipboard'),
                                      duration: Duration(seconds: 1),
                                    ),
                                  );
                                },
                              ),
                            );
                          },
                        ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }

  void _showSnippetsSheet() {
    final tab = _activeTab;
    if (tab == null) return;

    final snippets = [
      {
        'category': 'System Health',
        'icon': LucideIcons.activity,
        'commands': [
          {'title': 'System Uptime & Load', 'cmd': 'uptime'},
          {'title': 'Memory Usage (Human-readable)', 'cmd': 'free -m -h'},
          {'title': 'Disk Space Usage', 'cmd': 'df -h'},
          {'title': 'Top 10 Memory Heavy Processes', 'cmd': 'ps aux --sort=-%mem | head -n 11'},
          {'title': 'Top 10 CPU Heavy Processes', 'cmd': 'ps aux --sort=-%cpu | head -n 11'},
          {'title': 'Kernel & OS Information', 'cmd': 'uname -a && cat /etc/os-release'},
        ],
      },
      {
        'category': 'Network & Ports',
        'icon': LucideIcons.network,
        'commands': [
          {'title': 'Listening TCP/UDP Ports', 'cmd': 'ss -tulpn || netstat -tulpn'},
          {'title': 'Network Interfaces & IPs', 'cmd': 'ip -br addr show'},
          {'title': 'Ping Cloudflare (4 packets)', 'cmd': 'ping -c 4 1.1.1.1'},
          {'title': 'Test Local HTTP Headers', 'cmd': 'curl -I -L http://127.0.0.1'},
          {'title': 'Count Active TCP Connections', 'cmd': 'netstat -an | grep ESTABLISHED | wc -l'},
        ],
      },
      {
        'category': 'Docker Containers',
        'icon': LucideIcons.boxes,
        'commands': [
          {'title': 'List All Containers', 'cmd': 'docker ps -a'},
          {'title': 'Container Live Stats (1 pass)', 'cmd': 'docker stats --no-stream'},
          {'title': 'List Docker Images', 'cmd': 'docker images'},
          {'title': 'Docker Compose Services Status', 'cmd': 'docker compose ps'},
          {'title': 'Docker Disk Footprint', 'cmd': 'docker system df'},
        ],
      },
      {
        'category': 'PM2 & Web Services',
        'icon': LucideIcons.cpu,
        'commands': [
          {'title': 'PM2 Process Status', 'cmd': 'pm2 status'},
          {'title': 'PM2 Recent Logs', 'cmd': 'pm2 logs --lines 50 --nostream'},
          {'title': 'Restart All PM2 Apps', 'cmd': 'pm2 restart all'},
          {'title': 'Test Nginx Syntax', 'cmd': 'nginx -t'},
          {'title': 'Reload Nginx Daemon', 'cmd': 'systemctl reload nginx'},
          {'title': 'Nginx Service Status', 'cmd': 'systemctl status nginx --no-pager'},
        ],
      },
      {
        'category': 'Logs & Diagnostics',
        'icon': LucideIcons.fileText,
        'commands': [
          {'title': 'Recent Critical Systemd Errors', 'cmd': 'journalctl -p 3 -xb -n 40 --no-pager'},
          {'title': 'Failed Systemd Services', 'cmd': 'systemctl --failed'},
          {'title': 'Recent Auth / SSH Logins', 'cmd': 'journalctl -u ssh -n 30 --no-pager || tail -n 30 /var/log/auth.log'},
          {'title': 'Kernel Ring Buffer Messages', 'cmd': 'dmesg -T | tail -n 30'},
        ],
      },
    ];

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surfaceOf(context),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => DraggableScrollableSheet(
        initialChildSize: 0.65,
        minChildSize: 0.4,
        maxChildSize: 0.9,
        expand: false,
        builder: (ctx, scrollController) => Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
          child: Column(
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
                  const Icon(LucideIcons.terminal, size: 18, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Text(
                    'Sysadmin Command Snippets',
                    style: TextStyle(
                      fontSize: 16,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textPrimaryOf(context),
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 18),
                    onPressed: () => Navigator.pop(ctx),
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Text(
                'Tap "Run" to execute immediately or "Type" to insert into terminal',
                style: TextStyle(fontSize: 11.5, color: AppColors.textSecondaryOf(context)),
              ),
              const SizedBox(height: 12),
              Expanded(
                child: ListView.builder(
                  controller: scrollController,
                  itemCount: snippets.length,
                  itemBuilder: (ctx, catIdx) {
                    final category = snippets[catIdx];
                    final catName = category['category'] as String;
                    final catIcon = category['icon'] as IconData;
                    final commands = category['commands'] as List<Map<String, String>>;

                    return Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Icon(catIcon, size: 14, color: AppColors.primary),
                              const SizedBox(width: 6),
                              Text(
                                catName.toUpperCase(),
                                style: const TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w700,
                                  letterSpacing: 0.8,
                                  color: AppColors.primary,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 8),
                          ...commands.map((cmdItem) {
                            final title = cmdItem['title']!;
                            final cmd = cmdItem['cmd']!;
                            return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: AppColors.cardOf(context),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(color: AppColors.borderOf(context), width: 0.8),
                              ),
                              child: Row(
                                children: [
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment: CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          title,
                                          style: TextStyle(
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w600,
                                            color: AppColors.textPrimaryOf(context),
                                          ),
                                        ),
                                        const SizedBox(height: 3),
                                        Text(
                                          cmd,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontFamily: 'monospace',
                                            color: AppColors.textSecondaryOf(context),
                                          ),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 8),
                                  // Insert only button
                                  OutlinedButton(
                                    style: OutlinedButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 8),
                                      minimumSize: const Size(40, 30),
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      tab.session?.write(utf8.encode(cmd));
                                      if (tab.focusNode.canRequestFocus) {
                                        tab.focusNode.requestFocus();
                                      }
                                    },
                                    child: const Text('Type', style: TextStyle(fontSize: 11)),
                                  ),
                                  const SizedBox(width: 6),
                                  // Run (Execute) button
                                  FilledButton(
                                    style: FilledButton.styleFrom(
                                      visualDensity: VisualDensity.compact,
                                      padding: const EdgeInsets.symmetric(horizontal: 10),
                                      minimumSize: const Size(46, 30),
                                      backgroundColor: AppColors.primary,
                                    ),
                                    onPressed: () {
                                      Navigator.pop(ctx);
                                      tab.session?.write(utf8.encode('$cmd\n'));
                                      if (tab.focusNode.canRequestFocus) {
                                        tab.focusNode.requestFocus();
                                      }
                                    },
                                    child: const Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Icon(LucideIcons.play, size: 10),
                                        SizedBox(width: 4),
                                        Text('Run', style: TextStyle(fontSize: 11)),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            );
                          }),
                        ],
                      ),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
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
    } else if (tab.focusNode.canRequestFocus) {
      tab.focusNode.requestFocus();
    }
  }

  void _scrollPageUp() {
    final tab = _activeTab;
    if (tab == null) return;
    final hasLocal = tab.scrollController.hasClients && tab.scrollController.position.maxScrollExtent > 0;
    // Fullscreen app (OpenCode/vim/less): IT owns the scrollback and tmux
    // copy-mode is a zero-history dead end on its pane — send the app a
    // real PageUp key instead.
    if (tab.terminal.isUsingAltBuffer) {
      tab.session?.write(utf8.encode('\x1b[5~'));
      return;
    }
    // tmux owns the real scrollback and ignores raw wheel events from a
    // plain SSH client, so scroll the remote tmux history directly.
    if (tab.tmuxAvailable) {
      _runTmuxScroll('up', 5);
      return;
    }
    // NOTE: do NOT gate on `mouseMode != MouseMode.none`. The app always runs
    // inside tmux with `set -g mouse on`, so mouseMode is ALWAYS active and
    // that check made local scrollback unreachable.
    if (!hasLocal || tab.terminal.isUsingAltBuffer) {
      final handled = tab.terminal.mouseInput(
        TerminalMouseButton.wheelUp,
        TerminalMouseButtonState.down,
        const CellOffset(0, 0),
      );
      if (!handled) {
        tab.session?.write(utf8.encode('\x1b[5~'));
      }
    } else if (tab.scrollController.hasClients) {
      final pos = tab.scrollController.position;
      final pageHeight = pos.viewportDimension * 0.8;
      tab.scrollController.animateTo(
        (pos.pixels - pageHeight).clamp(pos.minScrollExtent, pos.maxScrollExtent),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  void _scrollPageDown() {
    final tab = _activeTab;
    if (tab == null) return;
    final hasLocal = tab.scrollController.hasClients && tab.scrollController.position.maxScrollExtent > 0;
    // Fullscreen app: send IT a PageDown key (see _scrollPageUp).
    if (tab.terminal.isUsingAltBuffer) {
      tab.session?.write(utf8.encode('\x1b[6~'));
      return;
    }
    if (tab.tmuxAvailable) {
      _runTmuxScroll('down', 5);
      return;
    }
    if (!hasLocal || tab.terminal.isUsingAltBuffer) {
      final handled = tab.terminal.mouseInput(
        TerminalMouseButton.wheelDown,
        TerminalMouseButtonState.down,
        const CellOffset(0, 0),
      );
      if (!handled) {
        tab.session?.write(utf8.encode('\x1b[6~'));
      }
    } else if (tab.scrollController.hasClients) {
      final pos = tab.scrollController.position;
      final pageHeight = pos.viewportDimension * 0.8;
      tab.scrollController.animateTo(
        (pos.pixels + pageHeight).clamp(pos.minScrollExtent, pos.maxScrollExtent),
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOut,
      );
    }
  }

  void _syncAndRedrawDisplay() {
    final tab = _activeTab;
    if (tab == null) return;

    final w = tab.terminal.viewWidth;
    final h = tab.terminal.viewHeight;
    if (w > 10 && h > 5) {
      tab.session?.resizeTerminal(w, h);
    }

    // Send redraw / clear-line signal (Ctrl+L) to refresh readline/curses/htop
    tab.session?.write(utf8.encode('\x0c'));

    // If tmux is running, refresh-client and enforce window-size latest
    final cleanProfile = widget.profile.id.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
    final sessionName = 'rvps_${cleanProfile}_slot_${tab.slot}';
    unawaited(ref.read(sshServiceProvider).exec(
      widget.profile,
      'tmux refresh-client -t "$sessionName" 2>/dev/null; tmux set -t "$sessionName" -g window-size latest 2>/dev/null',
      timeout: const Duration(seconds: 2),
    ));

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Terminal display redrawn ($w×$h cells)'),
        duration: const Duration(milliseconds: 1200),
        behavior: SnackBarBehavior.floating,
        backgroundColor: const Color(0xFF1E293B),
      ),
    );
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    // When navigating away from this VPS or closing the screen,
    // detach UI controllers (focusNode, scrollController) so they don't leak
    // or throw "attached to multiple scroll views" errors when re-mounted,
    // but KEEP SSH sessions, background streams, and tmux tabs alive in TerminalSessionPool!
    for (final tab in _tabs) {
      tab.detachUi();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    final bg = AppColors.bgOf(context);
    final surface = AppColors.surfaceOf(context);
    final border = AppColors.borderOf(context);

    return Column(
      children: [
        // ── 1. Top Multi-Tab Bar & Utility Controls ──
        Container(
          color: surface,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Tab Strip
              Container(
                height: 40,
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: border, width: 1)),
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

              // Horizontally Scrollable Utility Row (Zoom, Search, Snippets, Copy, Clear, Paste Inspector, Reconnect)
              Container(
                height: 38,
                padding: const EdgeInsets.symmetric(horizontal: 8),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  physics: const BouncingScrollPhysics(),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                        decoration: BoxDecoration(
                          color: const Color(0xFF10B981).withValues(alpha: 0.12),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.circle, size: 6, color: Color(0xFF10B981)),
                            const SizedBox(width: 4),
                            Text(
                              _tabs.isEmpty
                                  ? 'TAB 0/0'
                                  : 'TAB ${_activeTabIndex + 1}/${_tabs.length}',
                              style: const TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w700,
                                color: Color(0xFF10B981),
                                letterSpacing: 0.5,
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      // Font zoom out
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.zoomOut, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Decrease font',
                        onPressed: () {
                          if (_fontSize > 9) {
                            setState(() => _fontSize = (_fontSize - 1).clamp(9.0, 24.0));
                            _resizeAllTabPtys();
                          }
                        },
                      ),
                      Text(
                        '${_fontSize.toStringAsFixed(1)} pt',
                        style: TextStyle(
                          fontSize: 10.5,
                          color: AppColors.textSecondaryOf(context),
                          fontFamily: 'monospace',
                        ),
                      ),
                      // Font zoom in
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.zoomIn, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Increase font',
                        onPressed: () {
                          if (_fontSize < 24) {
                            setState(() => _fontSize = (_fontSize + 1).clamp(9.0, 24.0));
                            _resizeAllTabPtys();
                          }
                        },
                      ),
                      const SizedBox(width: 4),
                      // Redraw & Fix Display Layout
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: const Icon(LucideIcons.scanLine, size: 15, color: Color(0xFF10B981)),
                        tooltip: 'Redraw / Fix Display Layout',
                        onPressed: _syncAndRedrawDisplay,
                      ),
                      const SizedBox(width: 6),
                      // Search scrollback
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.search, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Search scrollback',
                        onPressed: _showSearchDialog,
                      ),
                      const SizedBox(width: 4),
                      // Scroll Page Up
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.chevronUp, size: 16, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Scroll Up (PgUp)',
                        onPressed: _scrollPageUp,
                      ),
                      const SizedBox(width: 4),
                      // Scroll Page Down
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.chevronDown, size: 16, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Scroll Down (PgDn)',
                        onPressed: _scrollPageDown,
                      ),
                      const SizedBox(width: 4),
                      // Sysadmin Snippets
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: const Icon(LucideIcons.code, size: 15, color: AppColors.primary),
                        tooltip: 'Sysadmin Snippets',
                        onPressed: _showSnippetsSheet,
                      ),
                      const SizedBox(width: 4),
                      // Text Selection Mode Toggle
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(
                          LucideIcons.mousePointerClick,
                          size: 15,
                          color: _selectModeActive ? AppColors.primary : AppColors.textSecondaryOf(context),
                        ),
                        tooltip: _selectModeActive ? 'Exit Selection Mode' : 'Text Selection Mode (Drag to select)',
                        onPressed: () {
                          setState(() => _selectModeActive = !_selectModeActive);
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              content: Text(
                                _selectModeActive
                                    ? 'Text Selection Mode ON: Drag finger across terminal to select'
                                    : 'Text Selection Mode OFF: Normal scroll active',
                              ),
                              duration: const Duration(seconds: 1),
                              behavior: SnackBarBehavior.floating,
                              backgroundColor: const Color(0xFF1E293B),
                            ),
                          );
                        },
                      ),
                      const SizedBox(width: 4),
                      // Copy All Terminal Output
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.copy, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Copy all scrollback (Android & VPS)',
                        onPressed: _copyAllTerminalOutput,
                      ),
                      const SizedBox(width: 4),
                      // Clipboard Inspector & Paste
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.clipboardCheck, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Inspect & Paste Clipboard',
                        onPressed: _showClipboardInspector,
                      ),
                      const SizedBox(width: 4),
                      // Clear screen
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.trash2, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Clear terminal',
                        onPressed: () => _sendCtrl('l'),
                      ),
                      const SizedBox(width: 4),
                      // Reconnect active tab
                      IconButton(
                        visualDensity: VisualDensity.compact,
                        padding: EdgeInsets.zero,
                        icon: Icon(LucideIcons.refreshCw, size: 15, color: AppColors.textSecondaryOf(context)),
                        tooltip: 'Reconnect active tab',
                        onPressed: () {
                          if (_activeTab != null) {
                            _connectTab(_activeTab!);
                          }
                        },
                      ),
                      const SizedBox(width: 6),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),

        // ── Auto-Reconnection Status Banner (Appears during network hiccup / drops) ──
        if (_activeTab != null && _activeTab!.isReconnecting)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
            color: const Color(0xFFD97706).withValues(alpha: 0.16),
            child: Row(
              children: [
                const SizedBox(
                  width: 12,
                  height: 12,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFFF59E0B)),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Network interrupted • Reconnecting (Attempt ${_activeTab!.reconnectAttempts})…',
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                      color: Color(0xFFF59E0B),
                    ),
                  ),
                ),
                TextButton(
                  onPressed: () {
                    final cur = _activeTab;
                    if (cur != null) {
                      cur.reconnectTimer?.cancel();
                      cur.reconnectAttempts = 0;
                      cur.isReconnecting = true;
                      setState(() {});
                      _reconnectSession(cur);
                    }
                  },
                  style: TextButton.styleFrom(
                    visualDensity: VisualDensity.compact,
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                  ),
                  child: const Text('Retry Now', style: TextStyle(fontSize: 12)),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.x, size: 14, color: AppColors.textSecondary),
                  padding: EdgeInsets.zero,
                  visualDensity: VisualDensity.compact,
                  tooltip: 'Cancel',
                  onPressed: () => _cancelAutoReconnect(_activeTab!),
                ),
              ],
            ),
          ),

        // ── 2. Terminal Views (IndexedStack keeps all background sessions alive) ──
        Expanded(
          child: Container(
            color: bg,
            child: _tabs.isEmpty
                ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                : IndexedStack(
                    index: _activeTabIndex,
                    children: _tabs.asMap().entries.map((entry) {
                      final idx = entry.key;
                      final tab = entry.value;
                      final isActive = idx == _activeTabIndex;
                      return KeyedSubtree(
                        key: ValueKey(tab.id),
                        child: ExcludeFocus(
                          excluding: !isActive,
                          child: _buildTabView(tab),
                        ),
                      );
                    }).toList(),
                  ),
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
          onSendCtrl: (ch) => _sendCtrl(ch),          onSendFunctionKey: (fNum) => _sendFunctionKey(fNum),
          onPaste: _showClipboardInspector,
          onToggleKeyboard: _toggleSoftKeyboard,
          selectModeActive: _selectModeActive,
          onToggleSelectMode: () => setState(() => _selectModeActive = !_selectModeActive),
        ),
      ],
    );
  }

  Widget _buildTabChip(TerminalTabItem tab, int index, bool isActive) {
    final border = AppColors.borderOf(context);
    final card = AppColors.cardOf(context);
    final elevated = AppColors.cardElevatedOf(context);

    return GestureDetector(
      onTap: () => _selectTab(index),
      onLongPress: () => _renameTab(tab),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        margin: const EdgeInsets.only(right: 6),
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
        decoration: BoxDecoration(
          color: isActive ? elevated : card,
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: isActive ? AppColors.primary : border,
            width: isActive ? 1.2 : 0.8,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.circle,
              size: 6,
              color: tab.isReconnecting
                  ? Colors.amber
                  : tab.session != null
                      ? const Color(0xFF10B981)
                      : Colors.red,
            ),
            const SizedBox(width: 6),
            Text(
              tab.title,
              style: TextStyle(
                fontSize: 12,
                fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                color: isActive ? AppColors.textPrimaryOf(context) : AppColors.textSecondaryOf(context),
                fontFamily: 'monospace',
              ),
            ),
            if (_tabs.length > 1) ...[
              const SizedBox(width: 6),
              GestureDetector(
                onTap: () => _closeTab(index),
                child: Container(
                  padding: const EdgeInsets.all(2),
                  child: Icon(LucideIcons.x, size: 12, color: AppColors.textSecondaryOf(context)),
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
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const CircularProgressIndicator(color: AppColors.primary),
            const SizedBox(height: 14),
            Text(
              'Connecting to persistent shell…',
              style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13),
            ),
          ],
        ),
      );
    }

    if (tab.error != null && !tab.isReconnecting) {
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
                style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13),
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

    // Direct TerminalView with built-in onKeyEvent (No duplicate Focus wrapper, eliminating focus loops/hangs!)
    final isDark = Theme.of(context).brightness == Brightness.dark;

    // Direct native scrollable TerminalView with scrollController and gesture wrapper
    final terminalWidget = TerminalView(
      tab.terminal,
      key: tab.terminalViewKey,
      controller: tab.controller,
      scrollController: tab.scrollController,
      autofocus: false,
      focusNode: tab.focusNode,
      onTapUp: (details, cell) {
        // Explicitly open the soft keyboard. Depending on xterm's internal
        // tap handling alone left the keyboard closed on some devices.
        final view = tab.terminalViewKey.currentState;
        if (view != null) {
          view.requestKeyboard();
        } else if (tab.focusNode.canRequestFocus) {
          tab.focusNode.requestFocus();
        }
      },
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent) {
          // Hardware keys bypass Terminal.onOutput, so they need the same
          // copy-mode escape hatch.
          if (_tmuxCopyMode) _leaveTmuxCopyMode(tab);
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
      deleteDetection: true,
      backgroundOpacity: 1,
      theme: isDark ? _remoteVpsTerminalDarkTheme : _remoteVpsTerminalLightTheme,
      textStyle: TerminalStyle(
        fontSize: _fontSize,
        fontFamily: 'JetBrainsMono',
        height: 1.25,
      ),
      padding: const EdgeInsets.symmetric(horizontal: 2, vertical: 4),
      hardwareKeyboardOnly: false,
      keyboardType: TextInputType.text,
    );

    final gestureArea = _TerminalScrollGestureWrapper(
      tab: tab,
      fontSize: _fontSize,
      selectModeActive: _selectModeActive,
      onSyncVpsClipboard: _syncToVpsClipboard,
      onScroll: (deltaY, lineHeight, pos, isAlt, hasLocal) =>
          _handleScrollGesture(deltaY, lineHeight, pos, isAlt, hasLocal),
      showScrollbar: _showScrollbar,
      buildScrollbar: (ctx) => _buildDraggableScrollbar(),
      onScrollToBottom: _scrollTmuxToBottom,
      showBottomPill: _tmuxCopyMode,
      child: terminalWidget,
    );

    // Client-side history view (v0.4.0) overlays the live terminal.
    if (!_cacheScrollOpen) return gestureArea;
    return Stack(
      children: [gestureArea, _buildCacheOverlay(tab)],
    );
  }
}

class _TerminalScrollGestureWrapper extends StatefulWidget {
  const _TerminalScrollGestureWrapper({
    required this.tab,
    required this.fontSize,
    required this.selectModeActive,
    required this.child,
    this.onSyncVpsClipboard,
    this.onScroll,
    this.showScrollbar = false,
    this.buildScrollbar,
    this.onScrollToBottom,
    this.showBottomPill = false,
  });

  final TerminalTabItem tab;
  final double fontSize;
  final bool selectModeActive;
  final Widget child;
  final ValueChanged<String>? onSyncVpsClipboard;

  /// Handles a scroll gesture. The parent owns the SSH client, so it decides
  /// whether to scroll the remote tmux history, forward a wheel to the remote
  /// app, or leave the local scrollback to xterm.
  final void Function(
    double deltaY,
    double lineHeight,
    Offset localPos,
    bool isAlt,
    bool hasLocal,
  )? onScroll;

  /// Whether the draggable scrollbar overlay should be shown.
  final bool showScrollbar;

  /// Builds the scrollbar overlay (the parent needs SSH access for it).
  final Widget Function(BuildContext context)? buildScrollbar;

  /// Jumps the remote tmux scrollback back to the bottom.
  final VoidCallback? onScrollToBottom;
  final bool showBottomPill;

  @override
  State<_TerminalScrollGestureWrapper> createState() =>
      _TerminalScrollGestureWrapperState();
}

class _TerminalScrollGestureWrapperState
    extends State<_TerminalScrollGestureWrapper> {
  bool _isScrolledUp = false;

  // Text selection gesture state
  CellOffset? _selectStartCell;
  CellOffset? _selectCurrentCell;
  Timer? _longPressTimer;
  bool _isLongPressSelecting = false;
  Offset? _pointerDownPos;

  /// Whether the current pointer drag actually scrolled the terminal (used to
  /// cycle the IME focus on web after scroll-drags — see onPointerUp).
  bool _scrolledDuringDrag = false;

  static final Map<double, double> _charWidthCache = {};

  double _getCharWidth(double fontSize) {
    return _charWidthCache.putIfAbsent(fontSize, () {
      final textPainter = TextPainter(
        text: TextSpan(
          text: 'mmmmmmmmmm',
          style: TextStyle(
            fontFamily: 'JetBrainsMono',
            fontSize: fontSize,
            height: 1.25,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      final w = textPainter.width / 10.0;
      textPainter.dispose();
      return w > 0 ? w : (fontSize * 0.6);
    });
  }

  /// Real rendered cell metrics of the terminal viewport.
  ///
  /// The previous implementation estimated the cell box from the font size
  /// (`fontSize * 1.25`), which does NOT match how xterm lays out cells
  /// (see xterm `RenderTerminal.cellSize`). That mismatch made long-press word
  /// selection pick the wrong word / wrong line.
  Size? get _cellSize {
    final state = widget.tab.terminalViewKey.currentState;
    if (state == null) return null;
    try {
      return state.renderTerminal.cellSize;
    } catch (_) {
      return null;
    }
  }

  double get _lineHeight {
    final cell = _cellSize;
    if (cell != null && cell.height > 0) return cell.height;
    return widget.fontSize * 1.25;
  }

  CellOffset _cellFromLocalOffset(Offset localPos) {
    const padLeft = 2.0;
    const padTop = 4.0;
    final cell = _cellSize;
    final charWidth = cell != null && cell.width > 0 ? cell.width : _getCharWidth(widget.fontSize);
    final lineHeight = _lineHeight;
    final scrollY = widget.tab.scrollController.hasClients
        ? widget.tab.scrollController.offset
        : 0.0;

    final x = (localPos.dx - padLeft).clamp(0.0, double.infinity);
    final y = (localPos.dy - padTop + scrollY).clamp(0.0, double.infinity);

    final viewWidth = widget.tab.terminal.viewWidth > 0 ? widget.tab.terminal.viewWidth : 80;
    final col = (x / charWidth).floor().clamp(0, viewWidth - 1);
    final linesCount = widget.tab.terminal.buffer.lines.length;
    final maxRow = linesCount > 0 ? linesCount - 1 : 0;
    final row = (y / lineHeight).floor().clamp(0, maxRow);

    return CellOffset(col, row);
  }

  @override
  void initState() {
    super.initState();
    widget.tab.scrollController.addListener(_onScrollUpdated);
    widget.tab.controller.addListener(_onSelectionUpdated);
  }

  @override
  void didUpdateWidget(covariant _TerminalScrollGestureWrapper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.tab.scrollController != widget.tab.scrollController) {
      oldWidget.tab.scrollController.removeListener(_onScrollUpdated);
      widget.tab.scrollController.addListener(_onScrollUpdated);
    }
    if (oldWidget.tab.controller != widget.tab.controller) {
      oldWidget.tab.controller.removeListener(_onSelectionUpdated);
      widget.tab.controller.addListener(_onSelectionUpdated);
    }
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    widget.tab.scrollController.removeListener(_onScrollUpdated);
    widget.tab.controller.removeListener(_onSelectionUpdated);
    super.dispose();
  }

  void _onSelectionUpdated() {
    if (mounted) setState(() {});
  }

  void _onScrollUpdated() {
    if (!mounted) return;
    if (widget.tab.scrollController.hasClients) {
      final pos = widget.tab.scrollController.position;
      final scrolledUp = pos.pixels < (pos.maxScrollExtent - 40);
      if (scrolledUp != _isScrolledUp) {
        setState(() => _isScrolledUp = scrolledUp);
      }
    }
  }

  void _scrollToBottom() {
    if (widget.tab.scrollController.hasClients) {
      final pos = widget.tab.scrollController.position;
      widget.tab.scrollController.animateTo(
        pos.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    }
    // Ask the parent to jump the REMOTE tmux scrollback back to the bottom
    // (the local buffer has no scrollback of its own).
    widget.onScrollToBottom?.call();

    if (widget.tab.terminal.isUsingAltBuffer) {
      // Alt-buffer apps (vim/htop/less) own their own viewport. Exit copy-mode
      // instead of sending a literal 'q' which would QUIT the remote app.
      widget.tab.session?.write(utf8.encode('\x1b[3~'));
    }
  }

  Future<void> _copySelection(String text) async {
    await Clipboard.setData(ClipboardData(text: text));
    HapticFeedback.mediumImpact();

    widget.onSyncVpsClipboard?.call(text);

    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('✓ Copied ${text.length} characters to clipboard'),
          duration: const Duration(milliseconds: 1400),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF1E293B),
        ),
      );
    }
    widget.tab.controller.clearSelection();
  }

  void _selectCurrentLine() {
    final selection = widget.tab.controller.selection;
    final buffer = widget.tab.terminal.buffer;
    if (buffer.lines.length == 0) return;
    final startRow = selection != null ? selection.begin.y.clamp(0, buffer.lines.length - 1) : 0;
    final endRow = selection != null ? selection.end.y.clamp(0, buffer.lines.length - 1) : startRow;
    final maxCol = (widget.tab.terminal.viewWidth - 1).clamp(0, 500);

    widget.tab.controller.setSelection(
      buffer.createAnchor(0, startRow),
      buffer.createAnchor(maxCol, endRow),
      mode: SelectionMode.line,
    );
    HapticFeedback.selectionClick();
  }

  void _selectAll() {
    final buffer = widget.tab.terminal.buffer;
    if (buffer.lines.length == 0) return;
    final maxRow = (buffer.lines.length - 1).clamp(0, 50000);
    final maxCol = (widget.tab.terminal.viewWidth - 1).clamp(0, 500);

    widget.tab.controller.setSelection(
      buffer.createAnchor(0, 0),
      buffer.createAnchor(maxCol, maxRow),
      mode: SelectionMode.line,
    );
    HapticFeedback.mediumImpact();
  }

  @override
  Widget build(BuildContext context) {
    final selection = widget.tab.controller.selection;
    final hasSelection = selection != null;
    final selectedText = hasSelection ? widget.tab.terminal.buffer.getText(selection) : '';

    return Stack(
      children: [
        Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (event) {
            _pointerDownPos = event.localPosition;
            _longPressTimer?.cancel();
            if (widget.selectModeActive) {
              _selectStartCell = _cellFromLocalOffset(event.localPosition);
              _selectCurrentCell = _selectStartCell;
              if (_selectStartCell != null) {
                widget.tab.controller.setSelection(
                  widget.tab.terminal.buffer.createAnchorFromOffset(_selectStartCell!),
                  widget.tab.terminal.buffer.createAnchorFromOffset(_selectStartCell!),
                  mode: SelectionMode.line,
                );
                HapticFeedback.selectionClick();
              }
            } else {
              // (accumulator now lives in the parent)
              // Detect touch long-press (380ms) for direct word selection
              _longPressTimer = Timer(const Duration(milliseconds: 380), () {
                if (!mounted) return;
                final cell = _cellFromLocalOffset(event.localPosition);
                final boundary = widget.tab.terminal.buffer.getWordBoundary(cell);
                if (boundary != null) {
                  widget.tab.controller.setSelection(
                    widget.tab.terminal.buffer.createAnchorFromOffset(boundary.begin),
                    widget.tab.terminal.buffer.createAnchorFromOffset(boundary.end),
                    mode: SelectionMode.line,
                  );
                  _selectStartCell = boundary.begin;
                  _selectCurrentCell = boundary.end;
                  _isLongPressSelecting = true;
                  HapticFeedback.mediumImpact();
                  if (mounted) setState(() {});
                }
              });
            }
          },
          onPointerMove: (event) {
            if (_pointerDownPos != null) {
              final distance = (event.localPosition - _pointerDownPos!).distance;
              if (distance > 10.0) {
                _longPressTimer?.cancel();
              }
            }

            if (widget.selectModeActive || _isLongPressSelecting) {
              if (_selectStartCell == null) return;
              final currentCell = _cellFromLocalOffset(event.localPosition);
              if (currentCell != _selectCurrentCell) {
                _selectCurrentCell = currentCell;
                final range = BufferRangeLine(_selectStartCell!, currentCell).normalized;
                widget.tab.controller.setSelection(
                  widget.tab.terminal.buffer.createAnchorFromOffset(range.begin),
                  widget.tab.terminal.buffer.createAnchorFromOffset(range.end),
                  mode: SelectionMode.line,
                );
                HapticFeedback.selectionClick();
              }
              return;
            }

            final deltaY = event.localDelta.dy;
            if (deltaY.abs() < 0.2) return;

            final lineHeight = _lineHeight;
            final isAlt = widget.tab.terminal.isUsingAltBuffer;
            final hasLocal = widget.tab.scrollController.hasClients &&
                widget.tab.scrollController.position.maxScrollExtent > 0;

            // The app ALWAYS runs the shell inside tmux, and tmux OWNS the
            // real scrollback. tmux 3.2 ignores raw wheel events from a
            // plain SSH client (its WheelUpPane binding needs
            // mouse_any_flag, which stays 0), so the local xterm buffer is
            // empty and the wheel went nowhere -> scrolling looked dead.
            //
            // The parent owns the SSH client, so it performs the scroll.
            widget.onScroll?.call(deltaY, lineHeight, event.localPosition, isAlt, hasLocal);
            _scrolledDuringDrag = true;
          },
          onPointerUp: (_) {
            _longPressTimer?.cancel();
            _isLongPressSelecting = false;
            _pointerDownPos = null;
            // WEB FIX: a pointer drag that scrolled the remote history leaves
            // the browser-side IME connection detached (Flutter web engine
            // quirk) — taps afterwards no longer reopen the hidden text
            // input, so typing looks dead until the tab is reopened. Cycling
            // focus restarts the IME connection deterministically.
            if (_scrolledDuringDrag) {
              _scrolledDuringDrag = false;
              FocusManager.instance.primaryFocus?.unfocus();
              widget.tab.focusNode.requestFocus();
            }
          },
          onPointerCancel: (_) {
            _longPressTimer?.cancel();
            _isLongPressSelecting = false;
            _pointerDownPos = null;
          },
          child: widget.child,
        ),

        // ── Floating Selection Action Capsule ──
        if (hasSelection && selectedText.isNotEmpty)
          Positioned(
            top: 10,
            left: 12,
            right: 12,
            child: Material(
              color: Colors.transparent,
              elevation: 10,
              borderRadius: BorderRadius.circular(14),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: const Color(0xFF0F172A).withValues(alpha: 0.96),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: AppColors.primary.withValues(alpha: 0.7),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.primary.withValues(alpha: 0.2),
                      blurRadius: 14,
                      offset: const Offset(0, 4),
                    ),
                    BoxShadow(
                      color: Colors.black.withValues(alpha: 0.6),
                      blurRadius: 10,
                      offset: const Offset(0, 2),
                    ),
                  ],
                ),
                child: Row(
                  children: [
                    const Icon(LucideIcons.textSelect, size: 14, color: AppColors.primary),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${selectedText.length} chars selected',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          fontFamily: 'monospace',
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    const SizedBox(width: 6),

                    // Copy button
                    Material(
                      color: AppColors.primary,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        onTap: () => _copySelection(selectedText),
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(LucideIcons.copy, size: 13, color: Colors.white),
                              SizedBox(width: 4),
                              Text(
                                'Copy',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: 11.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),

                    // Line button
                    Material(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        onTap: _selectCurrentLine,
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          child: Text(
                            'Line',
                            style: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 5),

                    // All button
                    Material(
                      color: const Color(0xFF1E293B),
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        onTap: _selectAll,
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                          child: Text(
                            'All',
                            style: TextStyle(
                              color: Color(0xFF94A3B8),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),

                    // Dismiss button
                    Material(
                      color: Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      child: InkWell(
                        onTap: () => widget.tab.controller.clearSelection(),
                        borderRadius: BorderRadius.circular(8),
                        child: const Padding(
                          padding: EdgeInsets.all(5),
                          child: Icon(LucideIcons.x, size: 15, color: Color(0xFF94A3B8)),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),

        // Floating "Scroll to Bottom" indicator pill when scrolled back in history
        if (widget.showBottomPill || _isScrolledUp)
          Positioned(
            right: 16,
            bottom: 16,
            child: Material(
              color: Colors.transparent,
              elevation: 6,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                onTap: _scrollToBottom,
                borderRadius: BorderRadius.circular(20),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
                  decoration: BoxDecoration(
                    color: AppColors.primary,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.4),
                        blurRadius: 8,
                        offset: const Offset(0, 3),
                      ),
                    ],
                  ),
                  child: const Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(LucideIcons.arrowDown, size: 14, color: Colors.white),
                      SizedBox(width: 6),
                      Text(
                        'Bottom',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

        // ── Draggable scrollbar ──
        // (built by the parent, which owns the SSH client and therefore the
        // remote tmux history the thumb has to represent)
        if (widget.showScrollbar && widget.buildScrollbar != null)
          widget.buildScrollbar!(context),
      ],
    );
  }
}

// Pro Dark Terminal Theme
const _remoteVpsTerminalDarkTheme = TerminalTheme(
  cursor: Color(0xFF38BDF8),
  selection: Color(0xFF2563EB),
  foreground: Color(0xFFF1F5F9),
  background: Color(0xFF090D16),
  black: Color(0xFF090D16),
  red: Color(0xFFF87171),
  green: Color(0xFF34D399),
  yellow: Color(0xFFFBBF24),
  blue: Color(0xFF60A5FA),
  magenta: Color(0xFFC084FC),
  cyan: Color(0xFF38BDF8),
  white: Color(0xFFF1F5F9),
  brightBlack: Color(0xFF64748B),
  brightRed: Color(0xFFEF4444),
  brightGreen: Color(0xFF10B981),
  brightYellow: Color(0xFFFCD34D),
  brightBlue: Color(0xFF93C5FD),
  brightMagenta: Color(0xFFE879F9),
  brightCyan: Color(0xFF7DD3FC),
  brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFF3B82F6),
  searchHitBackgroundCurrent: Color(0xFF0EA5E9),
  searchHitForeground: Color(0xFFFFFFFF),
);

// Pro Light Terminal Theme
const _remoteVpsTerminalLightTheme = TerminalTheme(
  cursor: Color(0xFF2563EB),
  selection: Color(0xFFBFDBFE),
  foreground: Color(0xFF0F172A),
  background: Color(0xFFF8FAFC),
  black: Color(0xFF0F172A),
  red: Color(0xFFDC2626),
  green: Color(0xFF059669),
  yellow: Color(0xFFD97706),
  blue: Color(0xFF2563EB),
  magenta: Color(0xFF9333EA),
  cyan: Color(0xFF0284C7),
  white: Color(0xFFF8FAFC),
  brightBlack: Color(0xFF475569),
  brightRed: Color(0xFFB91C1C),
  brightGreen: Color(0xFF047857),
  brightYellow: Color(0xFFB45309),
  brightBlue: Color(0xFF1D4ED8),
  brightMagenta: Color(0xFF7E22CE),
  brightCyan: Color(0xFF0369A1),
  brightWhite: Color(0xFFFFFFFF),
  searchHitBackground: Color(0xFFBFDBFE),
  searchHitBackgroundCurrent: Color(0xFF2563EB),
  searchHitForeground: Color(0xFFFFFFFF),
);
