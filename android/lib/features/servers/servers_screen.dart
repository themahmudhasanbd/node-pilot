import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:uuid/uuid.dart' show Uuid;
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import 'servers_providers.dart';
import '../vps/vps_detail_screen.dart';

class ServersScreen extends ConsumerWidget {
  const ServersScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final serversAsync = ref.watch(serversProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('RemoteVPS')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => _openAddSheet(context),
        icon: const Icon(LucideIcons.plus),
        label: const Text('Add Server'),
      ),
      body: serversAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (e, _) => Center(child: Text('Error loading servers: $e')),
        data: (servers) {
          if (servers.isEmpty) {
            return _EmptyState(onAdd: () => _openAddSheet(context));
          }
          return RefreshIndicator(
            onRefresh: () async => ref.read(serversProvider.notifier).refresh(),
            child: ListView.separated(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 100),
              itemCount: servers.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (_, i) => _ServerCard(profile: servers[i]),
            ),
          );
        },
      ),
    );
  }

  void _openAddSheet(BuildContext context) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      builder: (_) => const AddServerSheet(),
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
                color: AppColors.card,
                shape: BoxShape.circle,
                border: Border.all(color: AppColors.border),
              ),
              child: const Icon(LucideIcons.server, size: 48, color: AppColors.primary),
            ),
            const SizedBox(height: 24),
            Text('No servers yet', style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 8),
            const Text(
              'Add your first VPS to start monitoring,\nrunning commands, and managing services.',
              textAlign: TextAlign.center,
              style: TextStyle(color: AppColors.textSecondary, height: 1.5),
            ),
            const SizedBox(height: 24),
            FilledButton.icon(
              onPressed: onAdd,
              icon: const Icon(LucideIcons.plus),
              label: const Text('Add your first server'),
            ),
          ],
        ),
      ),
    );
  }
}

class _ServerCard extends StatelessWidget {
  const _ServerCard({required this.profile});
  final ServerProfile profile;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () {
          Navigator.push(
            context,
            MaterialPageRoute(
              builder: (_) => VpsDetailScreen(profile: profile),
            ),
          );
        },
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: AppColors.primary.withValues(alpha: 0.15),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: const Icon(LucideIcons.server, color: AppColors.primary, size: 24),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(profile.name,
                        style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
                    const SizedBox(height: 4),
                    Text('${profile.username}@${profile.host}:${profile.port}',
                        style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
                  ],
                ),
              ),
              Container(
                width: 10, height: 10,
                decoration: const BoxDecoration(
                  color: AppColors.textSecondary,
                  shape: BoxShape.circle,
                ),
              ),
              const SizedBox(width: 8),
              const Icon(LucideIcons.chevronRight, size: 18, color: AppColors.textSecondary),
            ],
          ),
        ),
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
    try {
      final profile = ServerProfile(
        id: const Uuid().v4(),
        name: _nameCtl.text.trim(),
        host: _hostCtl.text.trim(),
        port: int.tryParse(_portCtl.text) ?? 22,
        username: _userCtl.text.trim(),
        authType: _authType,
      );
      await ref.read(serversProvider.notifier).add(
            profile,
            password: _authType == AuthType.password ? _secretCtl.text : null,
            privateKey: _authType == AuthType.privateKey ? _secretCtl.text : null,
          );
      if (mounted) {
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('${profile.name} added')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Failed to save: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(
        left: 24, right: 24, top: 24,
        bottom: MediaQuery.of(context).viewInsets.bottom + 24,
      ),
      child: Form(
        key: _formKey,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('Add Server', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
              const SizedBox(height: 20),
              TextFormField(
                controller: _nameCtl,
                decoration: const InputDecoration(
                  labelText: 'Display name', hintText: 'My Production VPS',
                  prefixIcon: Icon(LucideIcons.tag, size: 20),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Name is required' : null,
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _hostCtl,
                decoration: const InputDecoration(
                  labelText: 'Host or IP', hintText: '203.0.113.10',
                  prefixIcon: Icon(LucideIcons.globe, size: 20),
                ),
                validator: (v) => (v == null || v.trim().isEmpty) ? 'Host is required' : null,
              ),
              const SizedBox(height: 14),
              Row(children: [
                Expanded(
                  flex: 1,
                  child: TextFormField(
                    controller: _portCtl,
                    keyboardType: TextInputType.number,
                    decoration: const InputDecoration(
                      labelText: 'Port', prefixIcon: Icon(LucideIcons.network, size: 20),
                    ),
                    validator: (v) {
                      final p = int.tryParse(v ?? '');
                      if (p == null) return 'Port required';
                      if (p < 1 || p > 65535) return 'Invalid range 1-65535';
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
                      labelText: 'Username', prefixIcon: Icon(LucideIcons.user, size: 20),
                    ),
                    validator: (v) => (v == null || v.trim().isEmpty) ? 'Username required' : null,
                  ),
                ),
              ]),
              const SizedBox(height: 14),
              SegmentedButton<AuthType>(
                segments: const [
                  ButtonSegment(value: AuthType.password, label: Text('Password'), icon: Icon(LucideIcons.keyRound, size: 18)),
                  ButtonSegment(value: AuthType.privateKey, label: Text('Private key'), icon: Icon(LucideIcons.fileKey, size: 18)),
                ],
                selected: {_authType},
                onSelectionChanged: (s) => setState(() => _authType = s.first),
              ),
              const SizedBox(height: 14),
              TextFormField(
                controller: _secretCtl,
                obscureText: _authType == AuthType.password && _obscure,
                maxLines: _authType == AuthType.privateKey ? 4 : 1,
                keyboardType: _authType == AuthType.privateKey ? TextInputType.multiline : TextInputType.text,
                decoration: InputDecoration(
                  labelText: _authType == AuthType.password ? 'Password' : 'Private key (paste PEM)',
                  prefixIcon: const Icon(LucideIcons.lock, size: 20),
                  suffixIcon: _authType == AuthType.password
                      ? IconButton(
                          icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff, size: 20),
                          onPressed: () => setState(() => _obscure = !_obscure),
                        )
                      : null,
                ),
                validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
              ),
              const SizedBox(height: 20),
              Row(
                children: [
                  Expanded(
                    child: OutlinedButton(onPressed: _saving ? null : () => Navigator.pop(context), child: const Text('Cancel')),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: FilledButton(
                      onPressed: _saving ? null : _save,
                      child: _saving
                          ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                          : const Text('Save'),
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
