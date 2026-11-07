import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart' show Uuid;
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import 'servers_providers.dart';
import '../vps/vps_detail_screen.dart';

class ServersScreen extends ConsumerStatefulWidget {
  const ServersScreen({super.key});

  @override
  ConsumerState<ServersScreen> createState() => _ServersScreenState();
}

class _ServersScreenState extends ConsumerState<ServersScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _showSearch = false;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final serversAsync = ref.watch(serversProvider);

    return Scaffold(
      backgroundColor: AppColors.bgOf(context),
      appBar: AppBar(
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(7),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.primary.withValues(alpha: 0.3)),
              ),
              child: const Icon(LucideIcons.terminal, color: AppColors.primary, size: 18),
            ),
            const SizedBox(width: 10),
            Text(
              'RemoteVPS',
              style: TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 19,
                letterSpacing: -0.4,
                color: AppColors.textPrimaryOf(context),
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            onPressed: () {
              setState(() {
                _showSearch = !_showSearch;
                if (!_showSearch) {
                  _searchQuery = '';
                  _searchController.clear();
                }
              });
            },
            icon: Icon(
              _showSearch ? LucideIcons.searchX : LucideIcons.search,
              size: 18,
              color: AppColors.textPrimaryOf(context),
            ),
            tooltip: 'Search Fleet',
          ),
          IconButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              _openAddSheet(context);
            },
            icon: Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                color: AppColors.surfaceOf(context),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: AppColors.borderOf(context)),
              ),
              child: Icon(LucideIcons.plus, size: 18, color: AppColors.textPrimaryOf(context)),
            ),
            tooltip: 'Add Server',
          ),
          const SizedBox(width: 8),
        ],
      ),
      body: Column(
        children: [
          if (_showSearch)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: SizedBox(
                height: 40,
                child: TextField(
                  controller: _searchController,
                  autofocus: true,
                  decoration: InputDecoration(
                    hintText: 'Search by server name, host or IP…',
                    hintStyle: TextStyle(
                      fontSize: 12.5,
                      color: AppColors.textMutedOf(context),
                    ),
                    prefixIcon: const Icon(LucideIcons.filter, size: 16),
                    isDense: true,
                    contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  ),
                  onChanged: (val) {
                    setState(() => _searchQuery = val.trim().toLowerCase());
                  },
                ),
              ),
            ),
          Expanded(
            child: serversAsync.when(
              loading: () => const Center(
                child: CircularProgressIndicator(color: AppColors.primary),
              ),
              error: (e, _) => Center(
                child: Text('Error loading servers: $e',
                    style: const TextStyle(color: AppColors.danger)),
              ),
              data: (allServers) {
                if (allServers.isEmpty) {
                  return _EmptyState(onAdd: () => _openAddSheet(context));
                }

                final servers = _searchQuery.isEmpty
                    ? allServers
                    : allServers.where((s) =>
                        s.name.toLowerCase().contains(_searchQuery) ||
                        s.host.toLowerCase().contains(_searchQuery) ||
                        s.username.toLowerCase().contains(_searchQuery)).toList();

                if (servers.isEmpty) {
                  return Center(
                    child: Text(
                      'No servers match "$_searchQuery"',
                      style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13.5),
                    ),
                  );
                }

                return RefreshIndicator(
                  color: AppColors.primary,
                  backgroundColor: AppColors.cardOf(context),
                  onRefresh: () async => ref.read(serversProvider.notifier).refresh(),
                  child: ListView.separated(
                    physics: const AlwaysScrollableScrollPhysics(
                      parent: BouncingScrollPhysics(),
                    ),
                    padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
                    itemCount: servers.length,
                    separatorBuilder: (_, _) => const SizedBox(height: 12),
                    itemBuilder: (_, i) => _ServerCard(
                      profile: servers[i],
                      onEdit: () => _openEditSheet(context, servers[i]),
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _openAddSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const AddServerSheet(),
    );
  }

  void _openEditSheet(BuildContext context, ServerProfile profile) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => EditServerSheet(profile: profile),
    );
  }
}

class _EmptyState extends StatelessWidget {
  const _EmptyState({required this.onAdd});
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(32),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Container(
              padding: const EdgeInsets.all(24),
              decoration: BoxDecoration(
                color: AppColors.primary.withValues(alpha: 0.12),
                shape: BoxShape.circle,
                border: Border.all(
                  color: AppColors.primary.withValues(alpha: 0.25),
                  width: 1.5,
                ),
              ),
              child: const Icon(LucideIcons.server, size: 44, color: AppColors.primary),
            ),
            const SizedBox(height: 20),
            Text(
              'No Servers Added',
              style: TextStyle(
                fontSize: 20,
                fontWeight: FontWeight.w800,
                letterSpacing: -0.4,
                color: AppColors.textPrimaryOf(context),
              ),
            ),
            const SizedBox(height: 8),
            Text(
              'Add your Linux VPS to connect with persistent tmux terminals, cloud desktop, and SFTP file management.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: AppColors.textSecondaryOf(context),
                fontSize: 13,
                height: 1.4,
              ),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(LucideIcons.plus, size: 18),
              label: const Text('Add Server'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerCard extends StatefulWidget {
  const _ServerCard({required this.profile, required this.onEdit});
  final ServerProfile profile;
  final VoidCallback onEdit;

  @override
  State<_ServerCard> createState() => _ServerCardState();
}

class _ServerCardState extends State<_ServerCard> {
  int? _latencyMs;
  bool _probing = false;

  Future<void> _probeLatency() async {
    if (_probing) return;
    setState(() => _probing = true);
    final sw = Stopwatch()..start();
    try {
      final s = await Socket.connect(
        widget.profile.host,
        widget.profile.port,
        timeout: const Duration(seconds: 3),
      );
      sw.stop();
      await s.close();
      if (mounted) {
        setState(() {
          _latencyMs = sw.elapsedMilliseconds;
          _probing = false;
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() {
          _latencyMs = -1; // offline or filtered
          _probing = false;
        });
      }
    }
  }

  void _showContextMenu(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceOf(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
          border: Border.all(color: AppColors.borderOf(context), width: 1),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    const Icon(LucideIcons.server, size: 20, color: AppColors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.profile.name,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: AppColors.textPrimaryOf(context),
                            ),
                          ),
                          Text(
                            '${widget.profile.username}@${widget.profile.host}:${widget.profile.port}',
                            style: TextStyle(
                              fontSize: 11,
                              color: AppColors.textSecondaryOf(context),
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: AppColors.borderOf(context)),
              ListTile(
                leading: const Icon(LucideIcons.terminal, size: 20, color: AppColors.primary),
                title: const Text('Open SSH Terminal'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => VpsDetailScreen(profile: widget.profile, initialIndex: 1),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(LucideIcons.monitor, size: 20, color: AppColors.accent),
                title: const Text('Open Cloud Desktop (VNC)'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => VpsDetailScreen(profile: widget.profile, initialIndex: 2),
                    ),
                  );
                },
              ),
              ListTile(
                leading: const Icon(LucideIcons.folder, size: 20, color: AppColors.success),
                title: const Text('Browse Files (SFTP)'),
                onTap: () {
                  Navigator.pop(ctx);
                  Navigator.push(
                    context,
                    MaterialPageRoute(
                      builder: (_) => VpsDetailScreen(profile: widget.profile, initialIndex: 3),
                    ),
                  );
                },
              ),
              ListTile(
                leading: Icon(LucideIcons.copy, size: 20, color: AppColors.textSecondaryOf(context)),
                title: const Text('Copy SSH Command'),
                subtitle: Text(
                  'ssh ${widget.profile.username}@${widget.profile.host} -p ${widget.profile.port}',
                  style: const TextStyle(fontSize: 11, fontFamily: 'monospace'),
                ),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(
                    text: 'ssh ${widget.profile.username}@${widget.profile.host} -p ${widget.profile.port}',
                  ));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('SSH command copied to clipboard!')),
                  );
                },
              ),
              ListTile(
                leading: const Icon(LucideIcons.pencil, size: 20),
                title: const Text('Edit Configuration'),
                onTap: () {
                  Navigator.pop(ctx);
                  widget.onEdit();
                },
              ),
              Consumer(
                builder: (context, ref, _) => ListTile(
                  leading: const Icon(LucideIcons.trash2, size: 20, color: AppColors.danger),
                  title: const Text('Delete Server', style: TextStyle(color: AppColors.danger)),
                  onTap: () async {
                    Navigator.pop(ctx);
                    final ok = await showDialog<bool>(
                      context: context,
                      builder: (c) => AlertDialog(
                        backgroundColor: AppColors.cardOf(context),
                        title: Text('Delete ${widget.profile.name}?'),
                        content: const Text('This will remove the server profile from your device.'),
                        actions: [
                          TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                          FilledButton(
                            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
                            onPressed: () => Navigator.pop(c, true),
                            child: const Text('Delete'),
                          ),
                        ],
                      ),
                    );
                    if (ok == true) {
                      await ref.read(serversProvider.notifier).delete(widget.profile.id);
                    }
                  },
                ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cardColor = AppColors.cardOf(context);
    final borderColor = AppColors.borderOf(context);

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: borderColor, width: 1),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(14),
          onTap: () {
            HapticFeedback.lightImpact();
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => VpsDetailScreen(profile: widget.profile),
              ),
            );
          },
          onLongPress: () => _showContextMenu(context),
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(10),
                      decoration: BoxDecoration(
                        color: AppColors.primary.withValues(alpha: 0.12),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: AppColors.primary.withValues(alpha: 0.25),
                        ),
                      ),
                      child: const Icon(LucideIcons.server,
                          color: AppColors.primary, size: 20),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.profile.name,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 16,
                              letterSpacing: -0.3,
                              color: AppColors.textPrimaryOf(context),
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '${widget.profile.username}@${widget.profile.host}:${widget.profile.port}',
                            style: TextStyle(
                              fontSize: 12,
                              color: AppColors.textSecondaryOf(context),
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                    // Quick Ping Probe Badge
                    InkWell(
                      onTap: _probeLatency,
                      borderRadius: BorderRadius.circular(6),
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                        decoration: BoxDecoration(
                          color: _latencyMs == null
                              ? AppColors.surfaceOf(context)
                              : (_latencyMs! > 0
                                  ? const Color(0xFF10B981).withValues(alpha: 0.12)
                                  : AppColors.danger.withValues(alpha: 0.12)),
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(
                            color: _latencyMs == null
                                ? borderColor
                                : (_latencyMs! > 0
                                    ? const Color(0xFF10B981).withValues(alpha: 0.3)
                                    : AppColors.danger.withValues(alpha: 0.3)),
                          ),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (_probing)
                              const SizedBox(
                                width: 8,
                                height: 8,
                                child: CircularProgressIndicator(strokeWidth: 1.5),
                              )
                            else
                              CircleAvatar(
                                radius: 3.5,
                                backgroundColor: _latencyMs == null
                                    ? const Color(0xFF10B981)
                                    : (_latencyMs! > 0 ? const Color(0xFF10B981) : AppColors.danger),
                              ),
                            const SizedBox(width: 5),
                            Text(
                              _probing
                                  ? 'PING'
                                  : (_latencyMs == null
                                      ? 'PROBE'
                                      : (_latencyMs! > 0 ? '${_latencyMs}ms' : 'DOWN')),
                              style: TextStyle(
                                fontSize: 10,
                                fontWeight: FontWeight.w800,
                                color: _latencyMs == null
                                    ? AppColors.textSecondaryOf(context)
                                    : (_latencyMs! > 0 ? const Color(0xFF10B981) : AppColors.danger),
                                letterSpacing: 0.4,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      icon: const Icon(LucideIcons.moreVertical, size: 16),
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => _showContextMenu(context),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Divider(height: 1, color: borderColor),
                const SizedBox(height: 12),
                Row(
                  children: [
                    _buildBadge(
                      context,
                      icon: widget.profile.authType == AuthType.password
                          ? LucideIcons.key
                          : LucideIcons.fileKey,
                      label: widget.profile.authType.name.toUpperCase(),
                    ),
                    const SizedBox(width: 8),
                    _buildBadge(
                      context,
                      icon: LucideIcons.cpu,
                      label: 'TMUX READY',
                      color: AppColors.accent,
                    ),
                    const Spacer(),
                    Icon(LucideIcons.chevronRight,
                        size: 18, color: AppColors.textMutedOf(context)),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildBadge(
    BuildContext context, {
    required IconData icon,
    required String label,
    Color color = AppColors.primary,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: color.withValues(alpha: 0.2)),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 11, color: color),
          const SizedBox(width: 4),
          Text(
            label,
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w700,
              color: color,
              letterSpacing: 0.3,
            ),
          ),
        ],
      ),
    );
  }
}

class AddServerSheet extends ConsumerStatefulWidget {
  const AddServerSheet({super.key});

  @override
  ConsumerState<AddServerSheet> createState() => _AddServerSheetState();
}

class _AddServerSheetState extends ConsumerState<AddServerSheet> {
  final _formKey = GlobalKey<FormState>();
  final _nameCtl = TextEditingController();
  final _hostCtl = TextEditingController();
  final _portCtl = TextEditingController(text: '22');
  final _userCtl = TextEditingController(text: 'root');
  final _secretCtl = TextEditingController();

  AuthType _authType = AuthType.password;
  bool _obscure = true;
  bool _saving = false;

  @override
  void dispose() {
    _nameCtl.dispose();
    _hostCtl.dispose();
    _portCtl.dispose();
    _userCtl.dispose();
    _secretCtl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final profile = ServerProfile(
      id: const Uuid().v4(),
      name: _nameCtl.text.trim(),
      host: _hostCtl.text.trim(),
      port: int.parse(_portCtl.text.trim()),
      username: _userCtl.text.trim(),
      authType: _authType,
      vncEnabled: false,
    );

    final secret = _secretCtl.text;
    await ref.read(serversProvider.notifier).add(
          profile,
          password: _authType == AuthType.password ? secret : null,
          privateKey: _authType == AuthType.privateKey ? secret : null,
        );

    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: AppColors.borderOf(context), width: 1),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.textMutedOf(context).withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Add Server',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: AppColors.textPrimaryOf(context),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameCtl,
                decoration: const InputDecoration(
                  labelText: 'Display name',
                  hintText: 'e.g. Thunder Nexus Primary',
                  prefixIcon: Icon(LucideIcons.tag, size: 18),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _hostCtl,
                decoration: const InputDecoration(
                  labelText: 'Host or IP address',
                  hintText: 'e.g. 192.168.1.10 or vps.example.com',
                  prefixIcon: Icon(LucideIcons.globe, size: 18),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Host is required' : null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 1,
                    child: TextFormField(
                      controller: _portCtl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Port',
                        prefixIcon: Icon(LucideIcons.hash, size: 18),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Port required';
                        final p = int.tryParse(v.trim());
                        if (p == null || p < 1 || p > 65535) return 'Invalid';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _userCtl,
                      decoration: const InputDecoration(
                        labelText: 'Username',
                        prefixIcon: Icon(LucideIcons.user, size: 18),
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'User required' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              // Auth Type Segmented Control
              Container(
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderOf(context)),
                ),
                padding: const EdgeInsets.all(3),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildAuthOption(
                        title: 'Password',
                        icon: LucideIcons.key,
                        isSelected: _authType == AuthType.password,
                        onTap: () => setState(() => _authType = AuthType.password),
                      ),
                    ),
                    Expanded(
                      child: _buildAuthOption(
                        title: 'Private Key',
                        icon: LucideIcons.fileKey,
                        isSelected: _authType == AuthType.privateKey,
                        onTap: () => setState(() => _authType = AuthType.privateKey),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _secretCtl,
                obscureText: _authType == AuthType.password && _obscure,
                maxLines: _authType == AuthType.privateKey ? 4 : 1,
                decoration: InputDecoration(
                  labelText: _authType == AuthType.password
                      ? 'SSH Password'
                      : 'OpenSSH Private Key (PEM format)',
                  prefixIcon: Icon(
                    _authType == AuthType.password
                        ? LucideIcons.lock
                        : LucideIcons.fileText,
                    size: 18,
                  ),
                  suffixIcon: _authType == AuthType.password
                      ? IconButton(
                          icon: Icon(
                            _obscure ? LucideIcons.eyeOff : LucideIcons.eye,
                            size: 18,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        )
                      : null,
                ),
                validator: (v) =>
                    (v == null || v.isEmpty) ? 'Authentication secret required' : null,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Save Server'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAuthOption({
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final primary = Theme.of(context).colorScheme.primary;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? Colors.white : AppColors.textSecondaryOf(context),
            ),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : AppColors.textSecondaryOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class EditServerSheet extends ConsumerStatefulWidget {
  const EditServerSheet({super.key, required this.profile});
  final ServerProfile profile;

  @override
  ConsumerState<EditServerSheet> createState() => _EditServerSheetState();
}

class _EditServerSheetState extends ConsumerState<EditServerSheet> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameCtl;
  late final TextEditingController _hostCtl;
  late final TextEditingController _portCtl;
  late final TextEditingController _userCtl;
  final _secretCtl = TextEditingController();

  late AuthType _authType;
  bool _obscure = true;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    _nameCtl = TextEditingController(text: widget.profile.name);
    _hostCtl = TextEditingController(text: widget.profile.host);
    _portCtl = TextEditingController(text: widget.profile.port.toString());
    _userCtl = TextEditingController(text: widget.profile.username);
    _authType = widget.profile.authType;
    _loadExistingSecret();
  }

  Future<void> _loadExistingSecret() async {
    final vault = ref.read(credentialVaultProvider);
    if (_authType == AuthType.password) {
      final p = await vault.getPassword(widget.profile.id);
      if (mounted && p != null) _secretCtl.text = p;
    } else {
      final k = await vault.getPrivateKey(widget.profile.id);
      if (mounted && k != null) _secretCtl.text = k;
    }
  }

  @override
  void dispose() {
    _nameCtl.dispose();
    _hostCtl.dispose();
    _portCtl.dispose();
    _userCtl.dispose();
    _secretCtl.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() => _saving = true);

    final updated = ServerProfile(
      id: widget.profile.id,
      name: _nameCtl.text.trim(),
      host: _hostCtl.text.trim(),
      port: int.parse(_portCtl.text.trim()),
      username: _userCtl.text.trim(),
      authType: _authType,
      vncEnabled: widget.profile.vncEnabled,
    );

    final secret = _secretCtl.text;
    await ref.read(serversProvider.notifier).updateServer(
          updated,
          password: _authType == AuthType.password ? secret : null,
          privateKey: _authType == AuthType.privateKey ? secret : null,
        );

    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: BoxDecoration(
        color: AppColors.surfaceOf(context),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(20)),
        border: Border.all(color: AppColors.borderOf(context), width: 1),
      ),
      padding: EdgeInsets.fromLTRB(
          20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 24),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Center(
                child: Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.textMutedOf(context).withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Text(
                'Edit Server Configuration',
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  letterSpacing: -0.4,
                  color: AppColors.textPrimaryOf(context),
                ),
              ),
              const SizedBox(height: 16),
              TextFormField(
                controller: _nameCtl,
                decoration: const InputDecoration(
                  labelText: 'Display name',
                  prefixIcon: Icon(LucideIcons.tag, size: 18),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 12),
              TextFormField(
                controller: _hostCtl,
                decoration: const InputDecoration(
                  labelText: 'Host or IP address',
                  prefixIcon: Icon(LucideIcons.globe, size: 18),
                ),
                validator: (v) =>
                    (v == null || v.trim().isEmpty) ? 'Host is required' : null,
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  Expanded(
                    flex: 1,
                    child: TextFormField(
                      controller: _portCtl,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(
                        labelText: 'Port',
                        prefixIcon: Icon(LucideIcons.hash, size: 18),
                      ),
                      validator: (v) {
                        if (v == null || v.trim().isEmpty) return 'Port required';
                        final p = int.tryParse(v.trim());
                        if (p == null || p < 1 || p > 65535) return 'Invalid';
                        return null;
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    flex: 2,
                    child: TextFormField(
                      controller: _userCtl,
                      decoration: const InputDecoration(
                        labelText: 'Username',
                        prefixIcon: Icon(LucideIcons.user, size: 18),
                      ),
                      validator: (v) =>
                          (v == null || v.trim().isEmpty) ? 'User required' : null,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 16),
              Container(
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: AppColors.borderOf(context)),
                ),
                padding: const EdgeInsets.all(3),
                child: Row(
                  children: [
                    Expanded(
                      child: _buildAuthOption(
                        title: 'Password',
                        icon: LucideIcons.key,
                        isSelected: _authType == AuthType.password,
                        onTap: () => setState(() => _authType = AuthType.password),
                      ),
                    ),
                    Expanded(
                      child: _buildAuthOption(
                        title: 'Private Key',
                        icon: LucideIcons.fileKey,
                        isSelected: _authType == AuthType.privateKey,
                        onTap: () => setState(() => _authType = AuthType.privateKey),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _secretCtl,
                obscureText: _authType == AuthType.password && _obscure,
                maxLines: _authType == AuthType.privateKey ? 4 : 1,
                decoration: InputDecoration(
                  labelText: _authType == AuthType.password
                      ? 'SSH Password'
                      : 'OpenSSH Private Key (PEM format)',
                  prefixIcon: Icon(
                    _authType == AuthType.password
                        ? LucideIcons.lock
                        : LucideIcons.fileText,
                    size: 18,
                  ),
                  suffixIcon: _authType == AuthType.password
                      ? IconButton(
                          icon: Icon(
                            _obscure ? LucideIcons.eyeOff : LucideIcons.eye,
                            size: 18,
                          ),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        )
                      : null,
                ),
                validator: (v) =>
                    (v == null || v.isEmpty) ? 'Authentication secret required' : null,
              ),
              const SizedBox(height: 20),
              FilledButton(
                onPressed: _saving ? null : _save,
                child: _saving
                    ? const SizedBox(
                        height: 20,
                        width: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Text('Save Changes'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildAuthOption({
    required String title,
    required IconData icon,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final primary = Theme.of(context).colorScheme.primary;

    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(
          color: isSelected ? primary : Colors.transparent,
          borderRadius: BorderRadius.circular(8),
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 15,
              color: isSelected ? Colors.white : AppColors.textSecondaryOf(context),
            ),
            const SizedBox(width: 6),
            Text(
              title,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w500,
                color: isSelected ? Colors.white : AppColors.textSecondaryOf(context),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
