import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';
import 'package:file_picker/file_picker.dart';
import 'package:path_provider/path_provider.dart';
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

  // Search/Filter
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _showSearch = false;

  @override
  bool get wantKeepAlive => true;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _load() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final entries = await ref.read(sftpServiceProvider).list(widget.profile, _cwd);
      if (!mounted) return;
      setState(() {
        _entries = entries;
        _loading = false;
      });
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
    setState(() {
      _cwd = e.fullPath;
      _searchQuery = '';
      _searchController.clear();
      _showSearch = false;
    });
    _load();
  }

  void _goUp() {
    if (_cwd == '/') return;
    _history.add(_cwd);
    final parts = _cwd.split('/')..removeLast();
    setState(() {
      _cwd = parts.isEmpty ? '/' : parts.join('/');
      _searchQuery = '';
      _searchController.clear();
      _showSearch = false;
    });
    _load();
  }

  void _goBack() {
    if (_history.isEmpty) return;
    setState(() {
      _cwd = _history.removeLast();
      _searchQuery = '';
      _searchController.clear();
      _showSearch = false;
    });
    _load();
  }

  // ── File Viewer & Editor ──
  Future<void> _openFileEditor(RemoteEntry e) async {
    if (e.isDir) return;

    // Check size limit (2MB)
    if ((e.size ?? 0) > 2 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${e.name} is larger than 2MB. Use download to inspect.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    setState(() {
      _busy = true;
      _busyLabel = 'Opening ${e.name}…';
    });

    try {
      final bytes = await ref.read(sftpServiceProvider).readFile(widget.profile, e.fullPath);
      final content = utf8.decode(bytes, allowMalformed: true);

      if (!mounted) return;
      setState(() {
        _busy = false;
        _busyLabel = null;
      });

      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _FileEditorSheet(
          profile: widget.profile,
          entry: e,
          initialContent: content,
          onSaved: () {
            _load();
          },
        ),
      );
    } catch (err) {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Cannot read file: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  // ── Actions ──
  Future<void> _createFolder() async {
    final nameCtl = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('New Directory',
            style: TextStyle(
                color: AppColors.textPrimaryOf(context),
                fontWeight: FontWeight.bold)),
        content: TextField(
          controller: nameCtl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'e.g. nginx-logs',
            prefixIcon: Icon(LucideIcons.folderPlus, size: 18),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Create'),
          ),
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
          SnackBar(
            content: Text('Created folder: $name'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed: $e'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _deleteEntry(RemoteEntry e) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Delete ${e.name}?',
            style: TextStyle(
                color: AppColors.textPrimaryOf(context),
                fontWeight: FontWeight.bold)),
        content: Text(
          e.isDir
              ? 'Directory will be removed (must be empty). This cannot be undone.'
              : 'File will be permanently deleted. This cannot be undone.',
          style: TextStyle(color: AppColors.textSecondaryOf(context)),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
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
          SnackBar(
            content: Text('Deleted ${e.name}'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _renameEntry(RemoteEntry e) async {
    final nameCtl = TextEditingController(text: e.name);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text('Rename',
            style: TextStyle(
                color: AppColors.textPrimaryOf(context),
                fontWeight: FontWeight.bold)),
        content: TextField(
          controller: nameCtl,
          autofocus: true,
          decoration: const InputDecoration(
            prefixIcon: Icon(LucideIcons.pencil, size: 18),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Rename'),
          ),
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
          SnackBar(
            content: Text('Renamed to $newName'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (err) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  Future<void> _uploadFile() async {
    final files = await FilePicker.pickFiles(
      type: FileType.any,
    );
    if (files.isEmpty) return;
    final file = files.first;
    final remotePath = _cwd == '/' ? '/${file.name}' : '$_cwd/${file.name}';
    final transferId = remotePath.hashCode;
    final notif = ref.read(notificationServiceProvider);

    setState(() {
      _busy = true;
      _busyLabel = 'Uploading ${file.name}...';
    });

    // Ongoing Foreground Notification for background resilience
    await notif.showTransferNotification(
      id: transferId,
      title: '📤 Uploading ${file.name}',
      message: 'Uploading to ${widget.profile.name}:$_cwd (Background Safe)',
    );

    try {
      final byteStream = file.readAsByteStream();
      await ref.read(sftpServiceProvider).writeFile(widget.profile, remotePath, byteStream);
      await _load();

      await notif.showTransferCompleteNotification(
        id: transferId,
        title: '✅ Upload Complete • ${file.name}',
        message: 'Saved to ${widget.profile.name}:$_cwd',
      );

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Uploaded ${file.name} successfully'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (err) {
      await notif.cancelNotification(transferId);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Upload failed: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
      }
    }
  }

  Future<void> _downloadFile(RemoteEntry e) async {
    final transferId = e.fullPath.hashCode;
    final notif = ref.read(notificationServiceProvider);

    setState(() {
      _busy = true;
      _busyLabel = 'Downloading ${e.name}…';
    });

    // Ongoing Foreground Notification for background download resilience
    await notif.showTransferNotification(
      id: transferId,
      title: '📥 Downloading ${e.name}',
      message: 'Saving from ${widget.profile.name} to Android Downloads…',
    );

    try {
      final bytes = await ref.read(sftpServiceProvider).readFile(widget.profile, e.fullPath);

      // Save directly to the phone's public Download directory so user can open from Files app
      Directory? targetDir;
      try {
        final extDir = Directory('/storage/emulated/0/Download');
        if (await extDir.exists()) {
          targetDir = extDir;
        }
      } catch (_) {}

      targetDir ??= await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();

      final localFile = File('${targetDir.path}/${e.name}');
      await localFile.writeAsBytes(bytes);

      await notif.showTransferCompleteNotification(
        id: transferId,
        title: '✅ Download Complete • ${e.name}',
        message: 'Saved to ${targetDir.path} (${_formatSize(bytes.length)})',
      );

      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to Downloads (${_formatSize(bytes.length)}): ${localFile.path}'),
            backgroundColor: AppColors.success,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (err) {
      await notif.cancelNotification(transferId);
      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Download failed: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  void _showEntryMenu(RemoteEntry e) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Container(
        decoration: BoxDecoration(
          color: AppColors.surfaceOf(context),
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          boxShadow: AppColors.shadowOf(context, elevation: 2.0),
        ),
        child: SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 8),
                child: Row(
                  children: [
                    Icon(
                      e.isDir ? LucideIcons.folder : LucideIcons.file,
                      size: 20,
                      color: e.isDir ? AppColors.primary : AppColors.accent,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            e.name,
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: AppColors.textPrimaryOf(context),
                            ),
                          ),
                          Text(
                            e.fullPath,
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
              if (!e.isDir) ...[
                ListTile(
                  leading: const Icon(LucideIcons.fileCode, size: 20, color: AppColors.primary),
                  title: const Text('View / Edit File'),
                  subtitle: const Text('Open in built-in code & text editor'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _openFileEditor(e);
                  },
                ),
                ListTile(
                  leading: const Icon(LucideIcons.download, size: 20, color: AppColors.accent),
                  title: const Text('Download / Copy Content'),
                  onTap: () {
                    Navigator.pop(ctx);
                    _downloadFile(e);
                  },
                ),
              ],
              ListTile(
                leading: Icon(LucideIcons.copy, size: 20, color: AppColors.textSecondaryOf(context)),
                title: const Text('Copy Full Path'),
                onTap: () {
                  Navigator.pop(ctx);
                  Clipboard.setData(ClipboardData(text: e.fullPath));
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Path copied to clipboard')),
                  );
                },
              ),
              ListTile(
                leading: const Icon(LucideIcons.pencil, size: 20),
                title: const Text('Rename'),
                onTap: () {
                  Navigator.pop(ctx);
                  _renameEntry(e);
                },
              ),
              ListTile(
                leading: const Icon(LucideIcons.trash2, size: 20, color: AppColors.danger),
                title: const Text('Delete', style: TextStyle(color: AppColors.danger)),
                onTap: () {
                  Navigator.pop(ctx);
                  _deleteEntry(e);
                },
              ),
              const SizedBox(height: 8),
            ],
          ),
        ),
      ),
    );
  }

  String _formatSize(int? bytes) {
    if (bytes == null) return '';
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    if (bytes < 1024 * 1024 * 1024) return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final bg = AppColors.bgOf(context);
    final surface = AppColors.surfaceOf(context);
    final border = AppColors.borderOf(context);

    return Scaffold(
      backgroundColor: bg,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight(_showSearch ? 98 : 52),
        child: SafeArea(
          child: Container(
            color: surface,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Path & Action Row
                Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(LucideIcons.arrowLeft, size: 18),
                        onPressed: _history.isEmpty ? null : _goBack,
                        tooltip: 'Back',
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.arrowUp, size: 18),
                        onPressed: _cwd == '/' ? null : _goUp,
                        tooltip: 'Parent Directory',
                      ),
                      Expanded(
                        child: Text(
                          _cwd,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            color: AppColors.textPrimaryOf(context),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _showSearch ? LucideIcons.searchX : LucideIcons.search,
                          size: 18,
                        ),
                        onPressed: () {
                          setState(() {
                            _showSearch = !_showSearch;
                            if (!_showSearch) {
                              _searchQuery = '';
                              _searchController.clear();
                            }
                          });
                        },
                        tooltip: 'Filter Files',
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.folderPlus, size: 18),
                        onPressed: _createFolder,
                        tooltip: 'New Folder',
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.upload, size: 18),
                        onPressed: _busy ? null : _uploadFile,
                        tooltip: 'Upload File',
                      ),
                      IconButton(
                        icon: const Icon(LucideIcons.refreshCw, size: 16),
                        onPressed: _load,
                        tooltip: 'Refresh',
                      ),
                    ],
                  ),
                ),

                // Search Filter Input
                if (_showSearch)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                    child: SizedBox(
                      height: 38,
                      child: TextField(
                        controller: _searchController,
                        autofocus: true,
                        decoration: InputDecoration(
                          hintText: 'Filter files in this directory…',
                          hintStyle: TextStyle(
                            fontSize: 12,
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
                Divider(height: 1, color: border),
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
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: surface,
                  borderRadius: BorderRadius.circular(16),
                  boxShadow: AppColors.shadowOf(context, elevation: 1.5),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const CircularProgressIndicator(color: AppColors.primary),
                    const SizedBox(height: 14),
                    Text(
                      _busyLabel ?? 'Working…',
                      style: TextStyle(
                        color: AppColors.textPrimaryOf(context),
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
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
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 13),
              ),
              const SizedBox(height: 16),
              FilledButton.icon(
                onPressed: _load,
                icon: const Icon(LucideIcons.refreshCw, size: 16),
                label: const Text('Retry'),
              ),
            ],
          ),
        ),
      );
    }

    final rawEntries = _entries ?? [];
    final entries = _searchQuery.isEmpty
        ? rawEntries
        : rawEntries.where((e) => e.name.toLowerCase().contains(_searchQuery)).toList();

    if (entries.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(LucideIcons.folderOpen, size: 44, color: AppColors.textMutedOf(context)),
            const SizedBox(height: 14),
            Text(
              _searchQuery.isNotEmpty ? 'No matches found' : 'Empty directory',
              style: TextStyle(color: AppColors.textSecondaryOf(context), fontSize: 14),
            ),
            const SizedBox(height: 16),
            if (_searchQuery.isEmpty)
              FilledButton.icon(
                onPressed: _uploadFile,
                icon: const Icon(LucideIcons.upload, size: 16),
                label: const Text('Upload File'),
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
            onTap: () => e.isDir ? _enter(e) : _openFileEditor(e),
            onLongPress: () => _showEntryMenu(e),
          );
        },
      ),
    );
  }
}

class _FileRow extends StatelessWidget {
  const _FileRow({
    required this.entry,
    required this.sizeText,
    required this.onTap,
    required this.onLongPress,
  });

  final RemoteEntry entry;
  final String sizeText;
  final VoidCallback onTap;
  final VoidCallback onLongPress;

  @override
  Widget build(BuildContext context) {
    final cardColor = AppColors.cardOf(context);

    final Color iconBg = entry.isDir
        ? AppColors.primary.withValues(alpha: 0.12)
        : AppColors.accent.withValues(alpha: 0.12);
    final Color iconFg = entry.isDir ? AppColors.primary : AppColors.accent;

    return Container(
      decoration: BoxDecoration(
        color: cardColor,
        borderRadius: BorderRadius.circular(12),
        boxShadow: AppColors.shadowOf(context, elevation: 0.8),
      ),
      child: ListTile(
        onTap: onTap,
        onLongPress: onLongPress,
        dense: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 2),
        leading: Container(
          padding: const EdgeInsets.all(7),
          decoration: BoxDecoration(color: iconBg, borderRadius: BorderRadius.circular(8)),
          child: Icon(
            entry.isDir ? LucideIcons.folder : LucideIcons.fileText,
            size: 18,
            color: iconFg,
          ),
        ),
        title: Text(
          entry.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w600,
            color: AppColors.textPrimaryOf(context),
          ),
        ),
        subtitle: entry.modified != null
            ? Text(
                '${entry.modified!.toLocal().toString().substring(0, 16)}${sizeText.isNotEmpty ? '  •  $sizeText' : ''}',
                style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)),
              )
            : (sizeText.isNotEmpty
                ? Text(sizeText, style: TextStyle(fontSize: 11, color: AppColors.textSecondaryOf(context)))
                : null),
        trailing: entry.isLink
            ? Icon(LucideIcons.link, size: 14, color: AppColors.textMutedOf(context))
            : Icon(
                entry.isDir ? LucideIcons.chevronRight : LucideIcons.pencil,
                size: 15,
                color: AppColors.textMutedOf(context),
              ),
      ),
    );
  }
}

// ── Built-in Remote File Editor & Viewer Sheet ──
class _FileEditorSheet extends ConsumerStatefulWidget {
  const _FileEditorSheet({
    required this.profile,
    required this.entry,
    required this.initialContent,
    required this.onSaved,
  });

  final ServerProfile profile;
  final RemoteEntry entry;
  final String initialContent;
  final VoidCallback onSaved;

  @override
  ConsumerState<_FileEditorSheet> createState() => _FileEditorSheetState();
}

class _FileEditorSheetState extends ConsumerState<_FileEditorSheet> {
  late TextEditingController _codeController;
  bool _isSaving = false;
  bool _isDirty = false;

  @override
  void initState() {
    super.initState();
    _codeController = TextEditingController(text: widget.initialContent);
    _codeController.addListener(() {
      if (!_isDirty && _codeController.text != widget.initialContent) {
        setState(() => _isDirty = true);
      }
    });
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _saveFile() async {
    setState(() => _isSaving = true);
    try {
      final bytes = Uint8List.fromList(utf8.encode(_codeController.text));
      await ref.read(sftpServiceProvider).uploadBytes(widget.profile, widget.entry.fullPath, bytes);

      if (mounted) {
        setState(() {
          _isSaving = false;
          _isDirty = false;
        });
        widget.onSaved();
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved ${widget.entry.name} (${bytes.length} bytes)'),
            backgroundColor: AppColors.success,
          ),
        );
      }
    } catch (err) {
      if (mounted) {
        setState(() => _isSaving = false);
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Save failed: $err'),
            backgroundColor: AppColors.danger,
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final surface = AppColors.surfaceOf(context);
    final border = AppColors.borderOf(context);

    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: BoxDecoration(
        color: surface,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
        boxShadow: AppColors.shadowOf(context, elevation: 2.0),
      ),
      child: SafeArea(
        child: Column(
          children: [
            // Header Bar
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: border, width: 1)),
              ),
              child: Row(
                children: [
                  const Icon(LucideIcons.fileCode, size: 20, color: AppColors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Text(
                              widget.entry.name,
                              style: TextStyle(
                                fontWeight: FontWeight.w700,
                                fontSize: 15,
                                color: AppColors.textPrimaryOf(context),
                              ),
                            ),
                            if (_isDirty) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                                decoration: BoxDecoration(
                                  color: AppColors.warning.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'MODIFIED',
                                  style: TextStyle(
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w800,
                                    color: AppColors.warning,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        Text(
                          widget.entry.fullPath,
                          style: TextStyle(
                            fontSize: 11,
                            color: AppColors.textSecondaryOf(context),
                            fontFamily: 'monospace',
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.copy, size: 18),
                    tooltip: 'Copy all',
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _codeController.text));
                      HapticFeedback.lightImpact();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('File content copied to clipboard')),
                      );
                    },
                  ),
                  const SizedBox(width: 6),
                  FilledButton.icon(
                    onPressed: _isSaving ? null : _saveFile,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : const Icon(LucideIcons.save, size: 15),
                    label: const Text('Save'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                      minimumSize: const Size(60, 36),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Editor Text Area
            Expanded(
              child: Container(
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF070B12)
                    : const Color(0xFFF1F5F9),
                padding: const EdgeInsets.all(12),
                child: TextField(
                  controller: _codeController,
                  maxLines: null,
                  expands: true,
                  style: const TextStyle(
                    fontFamily: 'monospace',
                    fontSize: 12.5,
                    height: 1.45,
                  ),
                  decoration: const InputDecoration(
                    border: InputBorder.none,
                    enabledBorder: InputBorder.none,
                    focusedBorder: InputBorder.none,
                    filled: false,
                    contentPadding: EdgeInsets.zero,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
