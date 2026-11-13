import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';

/// One executed command + its captured output (ava-mobile TerminalScreen style).
class TerminalEntry {
  TerminalEntry({
    required this.id,
    required this.command,
    required this.output,
    required this.exitCode,
    required this.timestamp,
  });

  final int id;
  final String command;
  final String output;
  final int exitCode;
  final int timestamp;

  Map<String, dynamic> toJson() => {
        'id': id,
        'command': command,
        'output': output,
        'exitCode': exitCode,
        'timestamp': timestamp,
      };

  factory TerminalEntry.fromJson(Map<String, dynamic> j) => TerminalEntry(
        id: (j['id'] as num?)?.toInt() ?? 0,
        command: (j['command'] as String?) ?? '',
        output: (j['output'] as String?) ?? '',
        exitCode: (j['exitCode'] as num?)?.toInt() ?? 0,
        timestamp: (j['timestamp'] as num?)?.toInt() ?? 0,
      );
}

/// Per-VPS terminal state: tab list + cwd, kept alive across navigation.
class ServerTerminalData {
  final List<TerminalTabState> tabs = [];
  int activeIndex = 0;
  int nextSlot = 1;
}

class TerminalTabState {
  TerminalTabState({
    required this.id,
    required this.slot,
    required this.title,
    required this.cwd,
  });

  final String id;
  final int slot;
  String title;
  String cwd;
  final List<TerminalEntry> history = [];
  final List<String> commandHistory = [];
  int historyIndex = -1;
  bool busy = false;

  String? runningProcessId;
}

/// Pool keeping terminal state alive across app navigation & VPS switching.
class TerminalSessionPool {
  static final Map<String, ServerTerminalData> _pool = {};

  static ServerTerminalData getOrCreate(String profileId) =>
      _pool.putIfAbsent(profileId, () => ServerTerminalData());

  static void closeAllForProfile(String profileId) => _pool.remove(profileId);
}

/// Entry-based terminal (ava-code/ava-mobile TerminalScreen design port):
///   - native ListView scroll (touch scroll always works, no tmux tricks)
///   - command input bar with send button, history up/down
///   - pill-style CTRL/SYM key rows (toggleable)
///   - per-tab command history, cwd tracking via `cd && pwd`
///   - real SSH exec through SshService (same backend as the rest of the app)
class LiveTerminal extends ConsumerStatefulWidget {
  const LiveTerminal({super.key, required this.profile});
  final ServerProfile profile;

  @override
  ConsumerState<LiveTerminal> createState() => _LiveTerminalState();
}

class _LiveTerminalState extends ConsumerState<LiveTerminal> {
  ServerTerminalData get _data => TerminalSessionPool.getOrCreate(widget.profile.id);
  int get _activeTabIndex =>
      _data.tabs.isNotEmpty ? _data.activeIndex.clamp(0, _data.tabs.length - 1) : 0;
  TerminalTabState? get _activeTab =>
      _data.tabs.isNotEmpty && _activeTabIndex < _data.tabs.length ? _data.tabs[_activeTabIndex] : null;

  final TextEditingController _inputController = TextEditingController();
  final FocusNode _inputFocus = FocusNode();
  final ScrollController _logScroll = ScrollController();
  final GlobalKey _logKey = GlobalKey();

  bool _nearBottom = true;
  bool _showCtrl = true;
  bool _showSym = false;
  bool _connecting = false;
  String? _connectionError;
  int _entrySeq = 0;
  final Set<int> _expandedIds = {};
  final Set<int> _copiedIds = {};

  static const _controlKeys = [
    {'label': 'ESC', 'key': 'ESC'},
    {'label': 'TAB', 'key': 'TAB'},
    {'label': '▲', 'key': 'HIST_UP'},
    {'label': '▼', 'key': 'HIST_DOWN'},
    {'label': 'C', 'key': 'CTRL_C', 'danger': '1'},
    {'label': 'CLR', 'key': 'CLEAR'},
  ];

  static const _symbolRows = [
    ['|', '~', '/', '\\', '-', '_', '*', '&', '&&', '\$'],
    ['#', '@', '!', '?', ';', ':', '<', '>', '>>', '='],
    ['+', '(', ')', '[', ']', '{', '}', '"', "'", '`'],
  ];

  @override
  void initState() {
    super.initState();
    _ensureTab();
    _logScroll.addListener(_onLogScroll);
  }

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocus.dispose();
    _logScroll.removeListener(_onLogScroll);
    _logScroll.dispose();
    super.dispose();
  }

  int _nextEntryId() {
    _entrySeq += 1;
    return DateTime.now().millisecondsSinceEpoch * 1000 + (_entrySeq % 1000);
  }

  Future<void> _ensureTab() async {
    if (_data.tabs.isNotEmpty) return;
    if (_connecting) return;
    _connecting = true;

    // Probe a cheap SSH exec so the connection manager warms up and errors
    // surface before the user types.
    try {
      await ref.read(sshServiceProvider).exec(
            widget.profile,
            'echo ok',
            timeout: const Duration(seconds: 20),
          );
      if (!mounted) return;
      setState(() {
        _connectionError = null;
        _addTab();
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _connectionError = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      _connecting = false;
    }
  }

  void _addTab() {
    final slot = _data.nextSlot;
    _data.nextSlot += 1;
    final tab = TerminalTabState(
      id: 'tab_${DateTime.now().millisecondsSinceEpoch}_$slot',
      slot: slot,
      title: 'bash-$slot',
      cwd: '~',
    );
    _data.tabs.add(tab);
    _data.activeIndex = _data.tabs.length - 1;
  }

  void _closeTab(int index) {
    if (_data.tabs.length <= 1) return;
    _data.tabs.removeAt(index);
    _data.activeIndex = (_data.activeIndex - 1).clamp(0, _data.tabs.length - 1);
    setState(() {});
  }

  void _selectTab(int index) {
    setState(() => _data.activeIndex = index);
    _jumpToBottomSoon();
  }

  void _onLogScroll() {
    if (!_logScroll.hasClients) return;
    final pos = _logScroll.position;
    final isBottom = pos.pixels >= pos.maxScrollExtent - 60;
    if (isBottom != _nearBottom && mounted) setState(() => _nearBottom = isBottom);
  }

  void _jumpToBottomSoon() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_logScroll.hasClients) return;
      _logScroll.jumpTo(_logScroll.position.maxScrollExtent);
    });
  }

  void _appendEntry(TerminalTabState tab, TerminalEntry entry) {
    tab.history.add(entry);
    while (tab.history.length > 200) {
      tab.history.removeAt(0);
    }
    _nearBottom = true;
    _jumpToBottomSoon();
  }

  Future<void> _exec(String raw) async {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) return;
    final tab = _activeTab;
    if (tab == null || tab.busy) return;
    if (_connectionError != null) {
      await _ensureTab();
      if (_connectionError != null) return;
    }

    setState(() {
      _inputController.clear();
      tab.commandHistory
        ..remove(trimmed)
        ..insert(0, trimmed);
      if (tab.commandHistory.length > 200) tab.commandHistory.removeLast();
      tab.historyIndex = -1;
      tab.busy = true;
    });
    _jumpToBottomSoon();

    final isCd = trimmed == 'cd' || trimmed.startsWith('cd ');
    final serverCommand = isCd ? '$trimmed && pwd' : trimmed;

    try {
      final res = await ref.read(sshServiceProvider).exec(
            widget.profile,
            serverCommand,
            timeout: const Duration(minutes: 10),
          );

      var stdout = res.stdout.trim();
      var displayOutput = [stdout, res.stderr.trim()].where((s) => s.isNotEmpty).join('\n');
      var newCwd = tab.cwd;

      if (isCd && res.exitCode == 0 && stdout.isNotEmpty) {
        final lines = stdout.split('\n');
        final resolved = lines.last.trim();
        if (resolved.startsWith('/') || resolved.startsWith('~')) {
          newCwd = resolved;
          displayOutput = lines.take(lines.length - 1).join('\n').trim();
        }
      }

      if (!mounted) return;
      setState(() {
        tab.cwd = newCwd;
        _appendEntry(
          tab,
          TerminalEntry(
            id: _nextEntryId(),
            command: trimmed,
            output: displayOutput,
            exitCode: res.exitCode,
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        tab.busy = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _appendEntry(
          tab,
          TerminalEntry(
            id: _nextEntryId(),
            command: trimmed,
            output: e.toString().replaceFirst('Exception: ', ''),
            exitCode: 1,
            timestamp: DateTime.now().millisecondsSinceEpoch,
          ),
        );
        tab.busy = false;
      });
    }
  }

  void _handleCtrlKey(String key) {
    final tab = _activeTab;
    if (tab == null) return;
    switch (key) {
      case 'ESC':
        _inputController.clear();
        _inputFocus.unfocus();
        break;
      case 'TAB':
        _inputController.text += '  ';
        break;
      case 'HIST_UP':
        final idx = tab.historyIndex + 1;
        if (idx < tab.commandHistory.length) {
          setState(() => tab.historyIndex = idx);
          _inputController.text = tab.commandHistory[idx];
        }
        break;
      case 'HIST_DOWN':
        final idx = tab.historyIndex - 1;
        setState(() => tab.historyIndex = idx);
        _inputController.text = idx >= 0 ? (tab.commandHistory[idx]) : '';
        break;
      case 'CTRL_C':
        setState(() {
          _appendEntry(
            tab,
            TerminalEntry(
              id: _nextEntryId(),
              command: '^C',
              output: '',
              exitCode: 130,
              timestamp: DateTime.now().millisecondsSinceEpoch,
            ),
          );
        });
        break;
      case 'CLEAR':
        setState(() => tab.history.clear());
        break;
    }
  }

  Future<void> _copyEntry(TerminalEntry entry) async {
    final text = entry.output.isEmpty ? entry.command : '${entry.command}\n${entry.output}';
    await Clipboard.setData(ClipboardData(text: text));
    if (!mounted) return;
    setState(() => _copiedIds.add(entry.id));
    HapticFeedback.selectionClick();
    Future.delayed(const Duration(milliseconds: 1600), () {
      if (mounted) setState(() => _copiedIds.remove(entry.id));
    });
  }

  // ── Build ──────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final tab = _activeTab;
    final bg = AppColors.bgOf(context);

    return Column(
      children: [
        if (_connectionError != null) _buildErrorBanner(),
        Expanded(
          child: tab == null
              ? (_connecting
                  ? const Center(child: CircularProgressIndicator(color: AppColors.primary))
                  : _buildEmptyState())
              : Container(color: bg, child: _buildLog(tab)),
        ),
        if (tab != null) ...[
          _buildTabBar(),
          if (_showCtrl) _buildCtrlBar(),
          if (_showSym) _buildSymBar(),
          _buildToggleRow(),
          _buildInputBar(tab),
        ],
      ],
    );
  }

  Widget _buildErrorBanner() {
    return Container(
      width: double.infinity,
      margin: const EdgeInsets.fromLTRB(12, 8, 12, 0),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.danger.withValues(alpha: 0.12),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.danger.withValues(alpha: 0.3)),
      ),
      child: Row(
        children: [
          const Icon(LucideIcons.alertTriangle, size: 16, color: AppColors.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              'SSH failed: $_connectionError',
              style: const TextStyle(fontSize: 12, color: AppColors.textSecondary),
            ),
          ),
          TextButton(
            onPressed: () {
              setState(() => _connectionError = null);
              _ensureTab();
            },
            child: const Text('Retry'),
          ),
        ],
      ),
    );
  }

  Widget _buildEmptyState() {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          const Icon(LucideIcons.terminalSquare, size: 40, color: AppColors.textSecondary),
          const SizedBox(height: 12),
          Text(
            _connecting ? 'Connecting…' : 'Terminal Ready',
            style: const TextStyle(fontSize: 14, color: AppColors.textSecondary),
          ),
          const SizedBox(height: 16),
          FilledButton.icon(
            onPressed: _ensureTab,
            icon: const Icon(LucideIcons.refreshCw, size: 15),
            label: const Text('Connect'),
          ),
        ],
      ),
    );
  }

  Widget _buildLog(TerminalTabState tab) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final codeBg = isDark ? const Color(0xFF0D1522) : const Color(0xFFF8FAFC);
    final codeFg = isDark ? const Color(0xFFE2E8F0) : const Color(0xFF1E293B);
    final codeBorder = isDark ? const Color(0x14FFFFFF) : const Color(0x0F000000);

    return Stack(
      children: [
        RawScrollbar(
          controller: _logScroll,
          thumbVisibility: false,
          thickness: 5,
          radius: const Radius.circular(3),
          thumbColor: AppColors.primary.withValues(alpha: 0.6),
          child: ListView.builder(
            key: _logKey,
            controller: _logScroll,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            itemCount: tab.history.length,
            physics: const ClampingScrollPhysics(), // Native touch scroll — always works
            itemBuilder: (context, i) {
              final entry = tab.history[i];
              final lines = entry.output.isEmpty ? <String>[] : entry.output.split('\n');
              final isVeryLong = lines.length > 250;
              final isExpanded = _expandedIds.contains(entry.id);
              final display = isVeryLong && !isExpanded
                  ? lines.sublist(lines.length - 250).join('\n')
                  : entry.output;

              return Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text('\$',
                            style: TextStyle(
                                fontSize: 13,
                                color: AppColors.primary,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'JetBrainsMono')),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            entry.command,
                            style: TextStyle(
                                fontSize: 13,
                                color: AppColors.textPrimaryOf(context),
                                fontWeight: FontWeight.w500,
                                fontFamily: 'JetBrainsMono'),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                          decoration: BoxDecoration(
                            color: entry.exitCode == 0
                                ? AppColors.success.withValues(alpha: 0.12)
                                : AppColors.danger.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: Text(
                            '${entry.exitCode}',
                            style: TextStyle(
                                fontSize: 9.5,
                                color: entry.exitCode == 0
                                    ? AppColors.success
                                    : AppColors.danger,
                                fontWeight: FontWeight.w700,
                                fontFamily: 'JetBrainsMono'),
                          ),
                        ),
                        const SizedBox(width: 4),
                        InkWell(
                          onTap: () => _copyEntry(entry),
                          borderRadius: BorderRadius.circular(999),
                          child: Container(
                            padding: const EdgeInsets.all(5),
                            decoration: BoxDecoration(
                              color: isDark
                                  ? const Color(0xFF1E293B)
                                  : const Color(0xFFE2E8F0),
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              _copiedIds.contains(entry.id)
                                  ? LucideIcons.check
                                  : LucideIcons.copy,
                              size: 12,
                              color: _copiedIds.contains(entry.id)
                                  ? AppColors.success
                                  : AppColors.textSecondaryOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (entry.output.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: codeBg,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: codeBorder),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SingleChildScrollView(
                              scrollDirection: Axis.horizontal,
                              reverse: true,
                              child: Text(
                                display,
                                style: TextStyle(
                                    fontSize: 12,
                                    height: 1.4,
                                    color: codeFg,
                                    fontFamily: 'JetBrainsMono'),
                              ),
                            ),
                            if (isVeryLong) ...[
                              const SizedBox(height: 6),
                              InkWell(
                                onTap: () => setState(() {
                                  isExpanded
                                      ? _expandedIds.remove(entry.id)
                                      : _expandedIds.add(entry.id);
                                }),
                                child: Container(
                                  width: double.infinity,
                                  padding: const EdgeInsets.symmetric(vertical: 6),
                                  decoration: BoxDecoration(
                                    color: isDark
                                        ? const Color(0xFF1E293B)
                                        : const Color(0xFFE2E8F0),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    isExpanded
                                        ? '▲ Collapse output'
                                        : '▼ Output truncated (${lines.length} lines) — tap to show all',
                                    textAlign: TextAlign.center,
                                    style: const TextStyle(
                                        fontSize: 11,
                                        color: AppColors.primary,
                                        fontWeight: FontWeight.w600),
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
        if (!_nearBottom)
          Positioned(
            right: 16,
            bottom: 16,
            child: Material(
              color: Colors.transparent,
              elevation: 6,
              borderRadius: BorderRadius.circular(20),
              child: InkWell(
                onTap: () {
                  setState(() => _nearBottom = true);
                  _jumpToBottomSoon();
                },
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
                      Text('Bottom',
                          style: TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                              fontWeight: FontWeight.w700)),
                    ],
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }

  Widget _buildTabBar() {
    if (_data.tabs.length <= 1) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        border: Border(
          bottom: BorderSide(color: AppColors.borderOf(context), width: 0.8),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        height: 34,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          itemCount: _data.tabs.length,
          separatorBuilder: (_, _) => const SizedBox(width: 6),
          itemBuilder: (context, i) {
            final t = _data.tabs[i];
            final isActive = i == _activeTabIndex;
            return GestureDetector(
              onTap: () => _selectTab(i),
              onLongPress: () => _renameTab(t),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                decoration: BoxDecoration(
                  color: isActive
                      ? AppColors.primary.withValues(alpha: 0.10)
                      : AppColors.cardElevatedOf(context),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isActive ? AppColors.primary : AppColors.borderOf(context),
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      t.title,
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: isActive ? FontWeight.w700 : FontWeight.w500,
                        color: isActive
                            ? AppColors.primary
                            : AppColors.textSecondaryOf(context),
                        fontFamily: 'JetBrainsMono',
                      ),
                    ),
                    const SizedBox(width: 6),
                    GestureDetector(
                      onTap: () => _closeTab(i),
                      child: Icon(
                        LucideIcons.x,
                        size: 12,
                        color: isActive
                            ? AppColors.primary
                            : AppColors.textSecondaryOf(context),
                      ),
                    ),
                  ],
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Future<void> _renameTab(TerminalTabState tab) async {
    final controller = TextEditingController(text: tab.title);
    final newName = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Rename Tab'),
        content: TextField(controller: controller, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, controller.text.trim()),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (newName != null && newName.isNotEmpty && mounted) {
      setState(() => tab.title = newName);
    }
  }

  Widget _buildCtrlBar() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        border: Border(
          top: BorderSide(color: AppColors.borderOf(context), width: 0.8),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: SizedBox(
        height: 32,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          itemCount: _controlKeys.length,
          separatorBuilder: (_, _) => const SizedBox(width: 4),
          itemBuilder: (context, i) {
            final ck = _controlKeys[i];
            final isDanger = ck['danger'] == '1';
            return InkWell(
              onTap: () => _handleCtrlKey(ck['key']!),
              borderRadius: BorderRadius.circular(999),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                decoration: BoxDecoration(
                  color: AppColors.cardElevatedOf(context),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: isDanger
                        ? AppColors.danger.withValues(alpha: 0.25)
                        : AppColors.borderOf(context),
                  ),
                ),
                child: Text(
                  ck['label']!,
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                    color: isDanger
                        ? AppColors.danger
                        : AppColors.textSecondaryOf(context),
                    fontFamily: 'JetBrainsMono',
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _buildSymBar() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        border: Border(
          top: BorderSide(color: AppColors.borderOf(context), width: 0.8),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Column(
        children: _symbolRows.map((row) {
          return SizedBox(
            height: 28,
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 6),
              itemCount: row.length,
              separatorBuilder: (_, _) => const SizedBox(width: 3),
              itemBuilder: (context, i) {
                final s = row[i];
                return InkWell(
                  onTap: () => _inputController.text += s,
                  borderRadius: BorderRadius.circular(999),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                    decoration: BoxDecoration(
                      color: AppColors.cardElevatedOf(context),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      s,
                      style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: AppColors.textPrimaryOf(context),
                          fontFamily: 'JetBrainsMono'),
                    ),
                  ),
                );
              },
            ),
          );
        }).toList(),
      ),
    );
  }

  Widget _buildToggleRow() {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        border: Border(
          top: BorderSide(color: AppColors.borderOf(context), width: 0.8),
        ),
      ),
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          _pillToggle('CTRL', _showCtrl, () => setState(() => _showCtrl = !_showCtrl)),
          const SizedBox(width: 12),
          _pillToggle('SYM', _showSym, () => setState(() => _showSym = !_showSym)),
        ],
      ),
    );
  }

  Widget _pillToggle(String label, bool active, VoidCallback onTap) {
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(999),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
        decoration: BoxDecoration(
          color: active
              ? AppColors.primary.withValues(alpha: 0.10)
              : AppColors.cardElevatedOf(context),
          borderRadius: BorderRadius.circular(999),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w700,
            color: active ? AppColors.primary : AppColors.textSecondaryOf(context),
          ),
        ),
      ),
    );
  }

  Widget _buildInputBar(TerminalTabState tab) {
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 6, 12, 10),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context),
        border: Border(
          top: BorderSide(color: AppColors.borderOf(context), width: 0.8),
        ),
      ),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: AppColors.primary.withValues(alpha: 0.10),
              borderRadius: BorderRadius.circular(999),
            ),
            child: Text(
              tab.cwd,
              style: const TextStyle(
                fontSize: 10.5,
                color: AppColors.primary,
                fontFamily: 'JetBrainsMono',
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: TextField(
              controller: _inputController,
              focusNode: _inputFocus,
              style: const TextStyle(
                  fontSize: 13,
                  color: AppColors.textPrimary,
                  fontFamily: 'JetBrainsMono'),
              decoration: InputDecoration(
                isDense: true,
                hintText: 'Enter command…',
                hintStyle: TextStyle(
                    fontSize: 13,
                    color: AppColors.textSecondaryOf(context),
                    fontFamily: 'JetBrainsMono'),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.borderOf(context)),
                ),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: BorderSide(color: AppColors.borderOf(context)),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: AppColors.primary),
                ),
              ),
              autocorrect: false,
              enableSuggestions: false,
              textInputAction: TextInputAction.send,
              onSubmitted: _exec,
            ),
          ),
          const SizedBox(width: 8),
          InkWell(
            onTap: tab.busy ? null : () => _exec(_inputController.text),
            borderRadius: BorderRadius.circular(16),
            child: Container(
              width: 36,
              height: 36,
              decoration: BoxDecoration(
                color: tab.busy ? AppColors.textSecondary : AppColors.primary,
                shape: BoxShape.circle,
              ),
              child: Center(
                child: tab.busy
                    ? const SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white),
                      )
                    : const Icon(LucideIcons.cornerDownLeft,
                        size: 16, color: Colors.white),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
