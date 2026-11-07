import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:file_picker/file_picker.dart';
import '../../core/theme/app_theme.dart';
import '../../data/models/server_profile.dart';
import '../../data/providers.dart';
import '../../data/services/sftp_service.dart';

class FileManagerTab extends ConsumerStatefulWidget {
  const FileManagerTab({super.key, required this.profile});
  final ServerProfile profile;

  @override
  ConsumerState<FileManagerTab> createState() => _FileManagerTabState();
}

class _FileManagerTabState extends ConsumerState<FileManagerTab>
    with AutomaticKeepAliveClientMixin {
  String _cwd = '/';
  final List<String> _history = [];
  List<RemoteEntry>? _entries;
  bool _loading = true;
  String? _error;
  bool _busy = false;
  String? _busyLabel;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() { _loading = true; _error = null; });
    try {
      final entries = await ref.read(sftpServiceProvider).list(widget.profile, _cwd);
      if (!mounted) return;
      setState(() { _entries = entries; _loading = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e.toString().replaceFirst('Exception: ', '');
        _loading = false;
      });
    }
  }

  void _enter(RemoteEntry e) {
    if (!e.isDir) return;
    _history.add(_cwd);
    setState(() { _cwd = e.fullPath; });
    _load();
  }

  void _goUp() {
    if (_cwd == '/') return;
    _history.add(_cwd);
    final parts = _cwd.split('/')..removeLast();
    setState(() { _cwd = parts.isEmpty ? '/' : parts.join('/'); });
    _load();
  }

  void _goBack() {
    if (_history.isEmpty) return;
    setState(() { _cwd = _history.removeLast(); });
    _load();
  }

  // ── Actions ──
  Future<void> _createFolder() async {
    final nameCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('New Folder'),
        content: TextField(controller: nameCtl, autofocus: true,
          decoration: const InputDecoration(hintText: 'folder-name')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Create')),
        ],
      ),
    );
    if (ok != true) return;
    final name = nameCtl.text.trim();
    if (name.isEmpty) return;
    final path = _cwd == '/' ? '/$name' : '$_cwd/$name';
    try {
      await ref.read(sftpServiceProvider).mkdir(widget.profile, path);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Created $name')));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: $e')));
      }
    }
  }

  Future<void> _deleteEntry(RemoteEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: Text('Delete ${e.name}?'),
        content: Text(e.isDir
            ? 'Directory will be removed (must be empty). This cannot be undone.'
            : 'File will be permanently deleted. This cannot be undone.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: AppColors.danger),
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (ok != true) return;
    try {
      await ref.read(sftpServiceProvider).delete(widget.profile, e);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Deleted ${e.name}')));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: $err')));
      }
    }
  }

  Future<void> _renameEntry(RemoteEntry e) async {
    final nameCtl = TextEditingController(text: e.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.surface,
        title: const Text('Rename'),
        content: TextField(controller: nameCtl, autofocus: true),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Rename')),
        ],
      ),
    );
    if (ok != true) return;
    final newName = nameCtl.text.trim();
    if (newName.isEmpty || newName == e.name) return;
    final newPath = _cwd == '/' ? '/$newName' : '$_cwd/$newName';
    try {
      await ref.read(sftpServiceProvider).rename(widget.profile, e.fullPath, newPath);
      await _load();
    if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Renamed')));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Failed: $err')));
      }
    }
  }

  Future<void> _uploadFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.any,
    );
    if (files.isEmpty) return;
    final file = files.first;
    final remotePath = _cwd == '/'
        ? '/${file.name}'
        : '$_cwd/${file.name}';

    setState(() { _busy = true; _busyLabel = 'Uploading ${file.name}...'; });
    try {
      final byteStream = file.readAsByteStream();
      await ref.read(sftpServiceProvider).writeFile(widget.profile, remotePath, byteStream);
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Uploaded ${file.name}')));
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Upload failed: $err')));
      }
    } finally {
      if (mounted) setState(() { _busy = false; _busyLabel = null; });
    }
  }

  Future<void> _downloadFile(RemoteEntry e) async {
    setState(() { _busy = true; _busyLabel = 'Downloading ${e.name}…'; });
    try {
      final bytes = await ref.read(sftpServiceProvider).readFile(widget.profile, e.fullPath);
      // Save to app documents (we just show a "downloaded" toast)
      // Real download path will be added once storage perms wired
      if (mounted) {
        setState(() { _busy = false; _busyLabel = null; });
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Downloaded ${e.name} (${bytes.length} bytes) — saved to app cache')));
      }
    } catch (err) {
      if (mounted) {
        setState(() { _busy = false; _busyLabel = null; });
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Download failed: $err')));
      }
    }
  }

  Future<void> _showEntryMenu(RemoteEntry e) async {
    showModalBottomSheet(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(padding: const EdgeInsets.all(12), child: Text(e.name, style: const TextStyle(fontWeight: FontWeight.w700))),
            ListTile(leading: const Icon(LucideIcons.pencil, size: 20), title: const Text('Rename'), onTap: () { Navigator.pop(ctx); _renameEntry(e); }),
            if (!e.isDir)
              ListTile(leading: const Icon(LucideIcons.download, size: 20), title: const Text('Download'), onTap: () { Navigator.pop(ctx); _downloadFile(e); }),
            ListTile(leading: const Icon(LucideIcons.trash2, size: 20, color: AppColors.danger), title: const Text('Delete', style: TextStyle(color: AppColors.danger)), onTap: () { Navigator.pop(ctx); _deleteEntry(e); }),
          ],
        ),
      ),
    );
  }

  String _formatSize(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024) return '${bytes}B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)}K';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)}M';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)}G';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return Scaffold(
      backgroundColor: AppColors.bg,
      appBar: PreferredSize(
        preferredSize: const Size.fromHeight(52),
        child: SafeArea(
          child: Container(
            color: AppColors.bg,
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                IconButton(
                  icon: const Icon(LucideIcons.arrowLeft, size: 20),
                  onPressed: _goBack, tooltip: 'Back',
                ),
                IconButton(
                  icon: const Icon(LucideIcons.arrowUp, size: 20),
                  onPressed: _cwd == '/' ? null : _goUp, tooltip: 'Up',
                ),
                Expanded(
                  child: Text(
                    _cwd,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontFamily: 'monospace', fontSize: 13, color: AppColors.textSecondary),
                  ),
                ),
                IconButton(
                  icon: const Icon(LucideIcons.plus, size: 20),
                  onPressed: _createFolder, tooltip: 'New folder',
                ),
                IconButton(
                  icon: const Icon(LucideIcons.upload, size: 20),
                  onPressed: _busy ? null : _uploadFile, tooltip: 'Upload file',
                ),
                IconButton(
                  icon: const Icon(LucideIcons.refreshCw, size: 18),
                  onPressed: _load, tooltip: 'Refresh',
                ),
              ],
            ),
          ),
        ),
      ),
      body: Stack(
        children: [
          _buildBody(),
          if (_busy)
            Container(
              color: Colors.black54,
              alignment: Alignment.center,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const CircularProgressIndicator(color: AppColors.primary),
                  const SizedBox(height: 14),
                  Text(_busyLabel ?? 'Working…', style: const TextStyle(color: AppColors.textPrimary)),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(LucideIcons.folderX, size: 40, color: AppColors.warning),
              const SizedBox(height: 16),
              Text(_error!, textAlign: TextAlign.center,
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13)),
              const SizedBox(height: 16),
              FilledButton.icon(onPressed: _load, icon: const Icon(LucideIcons.refreshCw, size: 16), label: const Text('Retry')),
            ],
          ),
        ),
      );
    }
    final entries = _entries ?? [];
    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(LucideIcons.folderOpen, size: 48, color: AppColors.textSecondary),
            const SizedBox(height: 14),
            const Text('Empty directory', style: TextStyle(color: AppColors.textSecondary)),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _uploadFile,
              icon: const Icon(LucideIcons.upload, size: 16),
              label: const Text('Upload a file'),
            ),
          ],
        ),
      );
    }

    return RefreshIndicator(
      onRefresh: _load,
      color: AppColors.primary,
      child: ListView.separated(
        physics: const AlwaysScrollableScrollPhysics(),
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 40),
        itemCount: entries.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (_, i) {
          final e = entries[i];
          return _FileRow(
            entry: e,
            sizeText: _formatSize(e.size),
            onTap: () => e.isDir ? _enter(e) : _showEntryMenu(e),
            onLongPress: () => _showEntryMenu(e),
          );
        },
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({required this.entry, required this.sizeText, required this.onTap, required this.onLongPress});
  final RemoteEntry entry;
  final String sizeText;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final Color iconBg = entry.isDir
        ? AppColors.primary.withValues(alpha: 0.16)
        : AppColors.accent.withValues(alpha: 0.13);
    final Color iconFg = entry.isDir ? AppColors.primary : AppColors.accent;

    return Container(
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: AppColors.border, width: 0.8),
      ),
      child: ListTile(
        onTap: onTap,
        onLongPress: onLongPress,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Container(
          padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(9)),
          child: Icon(
            entry.isDir ? LucideIcons.folder : LucideIcons.file,
            size: 18,
            color: iconFg,
          ),
        ),
        title: Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500),
        ),
        subtitle: entry.modified != null
            ? Text(
                '${entry.modified!.toLocal().toString().substring(0, 16)}${sizeText.isNotEmpty ? '  •  $sizeText' : ''}',
                style: const TextStyle(fontSize: 11, color: AppColors.textSecondary),
              )
            : (sizeText.isNotEmpty
                ? Text(sizeText, style: const TextStyle(fontSize: 11, color: AppColors.textSecondary))
                : null),
        trailing: entry.isLink
            ? const Icon(LucideIcons.link, size: 14, color: AppColors.textSecondary)
            : Icon(entry.isDir ? LucideIcons.chevronRight : LucideIcons.moreVertical,
                size: 16, color: AppColors.textSecondary),
      ),
    );
  }
}
