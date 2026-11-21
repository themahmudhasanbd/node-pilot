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

enum FileSortBy { name, size, date }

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

  // Search, Filter & Sort
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  bool _showSearch = false;
  FileSortBy _sortBy = FileSortBy.name;
  bool _sortAscending = true;
  bool _showHiddenFiles = false;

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

  void _navigateTo(String path) {
    if (path == _cwd) return;
    _history.add(_cwd);
    setState(() {
      _cwd = path;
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

  Future<void> _showDirectPathDialog() async {
    final ctl = TextEditingController(text: _cwd);
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: AppColors.cardOf(context),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: Text(
          'Go to Directory',
          style: TextStyle(
            color: AppColors.textPrimaryOf(context),
            fontWeight: FontWeight.bold,
          ),
        ),
        content: TextField(
          controller: ctl,
          autofocus: true,
          style: const TextStyle(fontFamily: 'monospace', fontSize: 13),
          decoration: const InputDecoration(
            hintText: '/var/www or /etc/nginx',
            prefixIcon: Icon(LucideIcons.folder, size: 18),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Go'),
          ),
        ],
      ),
    );
    if (ok == true && ctl.text.trim().isNotEmpty) {
      final target = ctl.text.trim();
      _navigateTo(target.startsWith('/') ? target : '/$target');
    }
  }

  bool _isImageFile(String name) {
    final lower = name.toLowerCase();
    return lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.ico');
  }

  // ── File Viewer & Editor ──
  Future<void> _openFileEditor(RemoteEntry e) async {
    if (e.isDir) return;

    if (_isImageFile(e.name)) {
      await _openImageViewer(e);
      return;
    }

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

  Future<void> _openImageViewer(RemoteEntry e) async {
    if ((e.size ?? 0) > 15 * 1024 * 1024) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('${e.name} is larger than 15MB. Please download directly.'),
          backgroundColor: AppColors.warning,
        ),
      );
      return;
    }

    setState(() {
      _busy = true;
      _busyLabel = 'Loading image ${e.name}…';
    });

    try {
      final bytes = await ref.read(sftpServiceProvider).readFile(widget.profile, e.fullPath);
      if (!mounted) return;
      setState(() {
        _busy = false;
        _busyLabel = null;
      });

      await showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (ctx) => _ImageViewerSheet(
          profile: widget.profile,
          entry: e,
          bytes: bytes,
          onDownload: () => _downloadFile(e),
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
            content: Text('Cannot load image: $err'),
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

    File? partFile;
    try {
      // Save directly to the phone's public Download directory so user can open from Files app
      Directory? targetDir;
      try {
        final extDir = Directory('/storage/emulated/0/Download');
        if (await extDir.exists()) {
          targetDir = extDir;
        }
      } catch (_) {}

      targetDir ??= await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();

      // Stream to a .part file and rename on success: the file is never held
      // in RAM (large downloads would OOM) and a failed transfer never leaves
      // a corrupt file that looks complete.
      final localFile = File('${targetDir.path}/${e.name}');
      partFile = File('${localFile.path}.part');

      final bytes = await ref
          .read(sftpServiceProvider)
          .downloadToFile(widget.profile, e.fullPath, partFile);

      await partFile.rename(localFile.path);
      partFile = null;

      await notif.showTransferCompleteNotification(
        id: transferId,
        title: '✅ Download Complete • ${e.name}',
        message: 'Saved to ${targetDir.path} (${_formatSize(bytes)})',
      );

      if (mounted) {
        setState(() {
          _busy = false;
          _busyLabel = null;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Saved to Downloads (${_formatSize(bytes)}): ${localFile.path}'),
            backgroundColor: AppColors.success,
            duration: const Duration(seconds: 4),
          ),
        );
      }
    } catch (err) {
      // Clean up the partial file so no corrupt artifact stays behind.
      try {
        await partFile?.delete();
      } catch (_) {}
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
                  leading: Icon(
                    _isImageFile(e.name) ? LucideIcons.image : LucideIcons.fileCode,
                    size: 20,
                    color: AppColors.primary,
                  ),
                  title: Text(_isImageFile(e.name) ? 'Preview Image' : 'View / Edit File'),
                  subtitle: Text(_isImageFile(e.name)
                      ? 'Open in built-in image previewer'
                      : 'Open in built-in code & text editor'),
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

  Widget _buildBreadcrumbs(BuildContext context) {
    final border = AppColors.borderOf(context);
    final segments = _cwd.split('/').where((s) => s.isNotEmpty).toList();

    return Container(
      height: 38,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: AppColors.cardOf(context).withValues(alpha: 0.6),
        border: Border(bottom: BorderSide(color: border, width: 1)),
      ),
      child: Row(
        children: [
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: segments.length + 1,
              separatorBuilder: (_, _) => Padding(
                padding: const EdgeInsets.symmetric(horizontal: 2),
                child: Icon(
                  LucideIcons.chevronRight,
                  size: 13,
                  color: AppColors.textMutedOf(context),
                ),
              ),
              itemBuilder: (ctx, idx) {
                if (idx == 0) {
                  final isCurrent = segments.isEmpty;
                  return InkWell(
                    borderRadius: BorderRadius.circular(6),
                    onTap: isCurrent ? null : () => _navigateTo('/'),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            LucideIcons.hardDrive,
                            size: 14,
                            color: isCurrent ? AppColors.primary : AppColors.textSecondaryOf(context),
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'root',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                              color: isCurrent ? AppColors.primary : AppColors.textSecondaryOf(context),
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final segIndex = idx - 1;
                final segName = segments[segIndex];
                final segPath = '/${segments.sublist(0, segIndex + 1).join('/')}';
                final isCurrent = segIndex == segments.length - 1;

                return InkWell(
                  borderRadius: BorderRadius.circular(6),
                  onTap: isCurrent ? null : () => _navigateTo(segPath),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                    child: Center(
                      child: Text(
                        segName,
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500,
                          color: isCurrent ? AppColors.primary : AppColors.textSecondaryOf(context),
                          fontFamily: 'monospace',
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          IconButton(
            icon: const Icon(LucideIcons.terminal, size: 14),
            tooltip: 'Go to path',
            onPressed: _showDirectPathDialog,
            visualDensity: VisualDensity.compact,
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final bg = AppColors.bgOf(context);
    final surface = AppColors.surfaceOf(context);

    return Scaffold(
      backgroundColor: bg,
      appBar: PreferredSize(
        preferredSize: Size.fromHeight((_showSearch ? 98 : 52) + 38),
        child: SafeArea(
          child: Container(
            color: surface,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // Path & Action Row
                Container(
                  height: 52,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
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
                          _cwd == '/' ? '/' : _cwd.split('/').last,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontFamily: 'monospace',
                            fontSize: 13,
                            fontWeight: FontWeight.w700,
                            color: AppColors.textPrimaryOf(context),
                          ),
                        ),
                      ),
                      IconButton(
                        icon: Icon(
                          _showSearch ? LucideIcons.searchX : LucideIcons.search,
                          size: 18,
                          color: _showSearch ? AppColors.primary : null,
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
                      // Sorting & Options Menu
                      PopupMenuButton<String>(
                        icon: Icon(
                          LucideIcons.arrowUpDown,
                          size: 18,
                          color: (_showHiddenFiles || _sortBy != FileSortBy.name || !_sortAscending)
                              ? AppColors.primary
                              : null,
                        ),
                        tooltip: 'Sort & Filter',
                        onSelected: (val) {
                          setState(() {
                            if (val == 'toggle_hidden') {
                              _showHiddenFiles = !_showHiddenFiles;
                            } else if (val == 'sort_name') {
                              if (_sortBy == FileSortBy.name) {
                                _sortAscending = !_sortAscending;
                              } else {
                                _sortBy = FileSortBy.name;
                                _sortAscending = true;
                              }
                            } else if (val == 'sort_size') {
                              if (_sortBy == FileSortBy.size) {
                                _sortAscending = !_sortAscending;
                              } else {
                                _sortBy = FileSortBy.size;
                                _sortAscending = true;
                              }
                            } else if (val == 'sort_date') {
                              if (_sortBy == FileSortBy.date) {
                                _sortAscending = !_sortAscending;
                              } else {
                                _sortBy = FileSortBy.date;
                                _sortAscending = false;
                              }
                            }
                          });
                        },
                        itemBuilder: (ctx) => [
                          PopupMenuItem(
                            value: 'toggle_hidden',
                            child: Row(
                              children: [
                                Icon(
                                  _showHiddenFiles ? LucideIcons.eyeOff : LucideIcons.eye,
                                  size: 16,
                                  color: _showHiddenFiles ? AppColors.primary : null,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  _showHiddenFiles ? 'Hide Dotfiles' : 'Show Hidden Files',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: _showHiddenFiles ? FontWeight.w600 : FontWeight.normal,
                                    color: _showHiddenFiles ? AppColors.primary : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const PopupMenuDivider(),
                          PopupMenuItem(
                            value: 'sort_name',
                            child: Row(
                              children: [
                                Icon(
                                  _sortBy == FileSortBy.name
                                      ? (_sortAscending ? LucideIcons.arrowDownAZ : LucideIcons.arrowUpZA)
                                      : LucideIcons.type,
                                  size: 16,
                                  color: _sortBy == FileSortBy.name ? AppColors.primary : null,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  'Name ${_sortBy == FileSortBy.name ? (_sortAscending ? '(A-Z)' : '(Z-A)') : ''}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: _sortBy == FileSortBy.name ? FontWeight.w600 : FontWeight.normal,
                                    color: _sortBy == FileSortBy.name ? AppColors.primary : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'sort_size',
                            child: Row(
                              children: [
                                Icon(
                                  _sortBy == FileSortBy.size
                                      ? (_sortAscending ? LucideIcons.arrowDown01 : LucideIcons.arrowUp10)
                                      : LucideIcons.database,
                                  size: 16,
                                  color: _sortBy == FileSortBy.size ? AppColors.primary : null,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  'Size ${_sortBy == FileSortBy.size ? (_sortAscending ? '(Smallest)' : '(Largest)') : ''}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: _sortBy == FileSortBy.size ? FontWeight.w600 : FontWeight.normal,
                                    color: _sortBy == FileSortBy.size ? AppColors.primary : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          PopupMenuItem(
                            value: 'sort_date',
                            child: Row(
                              children: [
                                Icon(
                                  LucideIcons.calendar,
                                  size: 16,
                                  color: _sortBy == FileSortBy.date ? AppColors.primary : null,
                                ),
                                const SizedBox(width: 10),
                                Text(
                                  'Date ${_sortBy == FileSortBy.date ? (_sortAscending ? '(Oldest)' : '(Newest)') : ''}',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: _sortBy == FileSortBy.date ? FontWeight.w600 : FontWeight.normal,
                                    color: _sortBy == FileSortBy.date ? AppColors.primary : null,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ],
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

                // Breadcrumbs Bar
                _buildBreadcrumbs(context),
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
    var filtered = rawEntries;
    if (!_showHiddenFiles) {
      filtered = filtered.where((e) => !e.name.startsWith('.')).toList();
    }
    if (_searchQuery.isNotEmpty) {
      filtered = filtered.where((e) => e.name.toLowerCase().contains(_searchQuery)).toList();
    }

    // Sort entries: directories always pinned first
    filtered.sort((a, b) {
      if (a.isDir && !b.isDir) return -1;
      if (!a.isDir && b.isDir) return 1;

      int cmp;
      switch (_sortBy) {
        case FileSortBy.name:
          cmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
          break;
        case FileSortBy.size:
          final sa = a.size ?? 0;
          final sb = b.size ?? 0;
          cmp = sa.compareTo(sb);
          break;
        case FileSortBy.date:
          final da = a.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
          final db = b.modified ?? DateTime.fromMillisecondsSinceEpoch(0);
          cmp = da.compareTo(db);
          break;
      }
      return _sortAscending ? cmp : -cmp;
    });

    if (filtered.isEmpty) {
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
        itemCount: filtered.length,
        separatorBuilder: (_, _) => const SizedBox(height: 6),
        itemBuilder: (_, i) {
          final e = filtered[i];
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

  IconData _getFileIcon(String name, bool isDir) {
    if (isDir) return LucideIcons.folder;
    final lower = name.toLowerCase();
    if (lower.endsWith('.png') ||
        lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.gif') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.bmp') ||
        lower.endsWith('.ico')) {
      return LucideIcons.image;
    }
    if (lower.endsWith('.dart') ||
        lower.endsWith('.js') ||
        lower.endsWith('.ts') ||
        lower.endsWith('.html') ||
        lower.endsWith('.css') ||
        lower.endsWith('.php') ||
        lower.endsWith('.py') ||
        lower.endsWith('.json') ||
        lower.endsWith('.yaml') ||
        lower.endsWith('.yml') ||
        lower.endsWith('.sh') ||
        lower.endsWith('.sql') ||
        lower.endsWith('.md') ||
        lower.endsWith('.env')) {
      return LucideIcons.fileCode;
    }
    if (lower.endsWith('.zip') ||
        lower.endsWith('.tar') ||
        lower.endsWith('.gz') ||
        lower.endsWith('.7z') ||
        lower.endsWith('.rar')) {
      return LucideIcons.fileArchive;
    }
    return LucideIcons.fileText;
  }

  @override
  Widget build(BuildContext context) {
    final cardColor = AppColors.cardOf(context);

    final iconData = _getFileIcon(entry.name, entry.isDir);
    final Color iconBg = entry.isDir
        ? AppColors.primary.withValues(alpha: 0.12)
        : (iconData == LucideIcons.image
            ? AppColors.success.withValues(alpha: 0.12)
            : AppColors.accent.withValues(alpha: 0.12));
    final Color iconFg = entry.isDir
        ? AppColors.primary
        : (iconData == LucideIcons.image ? AppColors.success : AppColors.accent);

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
            iconData,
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
                entry.isDir
                    ? LucideIcons.chevronRight
                    : (iconData == LucideIcons.image ? LucideIcons.eye : LucideIcons.pencil),
                size: 15,
                color: AppColors.textMutedOf(context),
              ),
      ),
    );
  }
}

// ── Built-in Remote Image Previewer Sheet ──
class _ImageViewerSheet extends StatelessWidget {
  const _ImageViewerSheet({
    required this.profile,
    required this.entry,
    required this.bytes,
    required this.onDownload,
  });

  final ServerProfile profile;
  final RemoteEntry entry;
  final Uint8List bytes;
  final VoidCallback onDownload;

  String _formatSize(int bytes) {
    if (bytes < 1024) return '$bytes B';
    if (bytes < 1024 * 1024) return '${(bytes / 1024).toStringAsFixed(1)} KB';
    return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  }

  @override
  Widget build(BuildContext context) {
    final surface = AppColors.surfaceOf(context);
    final border = AppColors.borderOf(context);

    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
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
                  const Icon(LucideIcons.image, size: 20, color: AppColors.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          entry.name,
                          style: TextStyle(
                            fontWeight: FontWeight.w700,
                            fontSize: 15,
                            color: AppColors.textPrimaryOf(context),
                          ),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        Text(
                          '${entry.fullPath} • ${_formatSize(bytes.length)}',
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
                    icon: const Icon(LucideIcons.download, size: 18),
                    tooltip: 'Save to device',
                    onPressed: () {
                      Navigator.pop(context);
                      onDownload();
                    },
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 18),
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // Image Preview Canvas with InteractiveViewer
            Expanded(
              child: Container(
                width: double.infinity,
                color: const Color(0xFF0F172A),
                alignment: Alignment.center,
                child: InteractiveViewer(
                  minScale: 0.5,
                  maxScale: 6.0,
                  clipBehavior: Clip.none,
                  child: Center(
                    child: Image.memory(
                      bytes,
                      fit: BoxFit.contain,
                      errorBuilder: (ctx, err, stack) => Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            const Icon(LucideIcons.imageOff, size: 40, color: AppColors.warning),
                            const SizedBox(height: 12),
                            Text(
                              'Unable to preview image ($err)',
                              style: const TextStyle(color: Colors.white70, fontSize: 13),
                              textAlign: TextAlign.center,
                            ),
                          ],
                        ),
                      ),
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
  final ScrollController _editorScroll = ScrollController();
  final ScrollController _gutterScroll = ScrollController();
  final TextEditingController _searchInEditorController = TextEditingController();

  bool _isSaving = false;
  bool _isDirty = false;
  bool _wordWrap = true;
  double _fontSize = 12.5;
  bool _showSearch = false;
  final List<int> _searchMatches = [];
  int _currentMatchIndex = -1;
  int _lineCount = 1;

  @override
  void initState() {
    super.initState();
    _codeController = TextEditingController(text: widget.initialContent);
    _lineCount = _countLines(widget.initialContent);

    _codeController.addListener(() {
      final text = _codeController.text;
      final newLines = _countLines(text);
      if (newLines != _lineCount) {
        setState(() => _lineCount = newLines);
      }
      if (!_isDirty && text != widget.initialContent) {
        setState(() => _isDirty = true);
      }
    });

    _editorScroll.addListener(() {
      if (_gutterScroll.hasClients && _gutterScroll.offset != _editorScroll.offset) {
        _gutterScroll.jumpTo(_editorScroll.offset);
      }
    });
  }

  int _countLines(String text) {
    if (text.isEmpty) return 1;
    int count = 1;
    for (int i = 0; i < text.length; i++) {
      if (text.codeUnitAt(i) == 10) count++;
    }
    return count;
  }

  @override
  void dispose() {
    _codeController.dispose();
    _editorScroll.dispose();
    _gutterScroll.dispose();
    _searchInEditorController.dispose();
    super.dispose();
  }

  void _performSearch(String query) {
    _searchMatches.clear();
    _currentMatchIndex = -1;
    if (query.isEmpty) {
      setState(() {});
      return;
    }
    final text = _codeController.text.toLowerCase();
    final q = query.toLowerCase();
    int start = 0;
    while (true) {
      final idx = text.indexOf(q, start);
      if (idx == -1) break;
      _searchMatches.add(idx);
      start = idx + q.length;
    }
    if (_searchMatches.isNotEmpty) {
      _currentMatchIndex = 0;
      _selectMatch(0);
    }
    setState(() {});
  }

  void _nextMatch() {
    if (_searchMatches.isEmpty) return;
    _currentMatchIndex = (_currentMatchIndex + 1) % _searchMatches.length;
    _selectMatch(_currentMatchIndex);
    setState(() {});
  }

  void _prevMatch() {
    if (_searchMatches.isEmpty) return;
    _currentMatchIndex = (_currentMatchIndex - 1 + _searchMatches.length) % _searchMatches.length;
    _selectMatch(_currentMatchIndex);
    setState(() {});
  }

  void _selectMatch(int matchIdx) {
    if (matchIdx < 0 || matchIdx >= _searchMatches.length) return;
    final start = _searchMatches[matchIdx];
    final end = start + _searchInEditorController.text.length;
    _codeController.selection = TextSelection(baseOffset: start, extentOffset: end);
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

  Widget _buildEditorField() {
    final gutterWidth = (_lineCount.toString().length * 9.0 + 16).clamp(38.0, 68.0);
    final isDark = Theme.of(context).brightness == Brightness.dark;

    final lineNumbersWidget = Container(
      width: gutterWidth,
      color: isDark ? const Color(0xFF0B101B) : const Color(0xFFE2E8F0),
      padding: const EdgeInsets.only(top: 12, right: 8, bottom: 12),
      child: SingleChildScrollView(
        controller: _gutterScroll,
        physics: const NeverScrollableScrollPhysics(),
        child: Text(
          List.generate(_lineCount, (i) => '${i + 1}').join('\n'),
          textAlign: TextAlign.right,
          style: TextStyle(
            fontFamily: 'monospace',
            fontSize: _fontSize,
            height: 1.45,
            color: AppColors.textMutedOf(context),
          ),
        ),
      ),
    );

    Widget textField = TextField(
      controller: _codeController,
      scrollController: _editorScroll,
      maxLines: null,
      expands: true,
      style: TextStyle(
        fontFamily: 'monospace',
        fontSize: _fontSize,
        height: 1.45,
      ),
      decoration: const InputDecoration(
        border: InputBorder.none,
        enabledBorder: InputBorder.none,
        focusedBorder: InputBorder.none,
        filled: false,
        contentPadding: EdgeInsets.all(12),
      ),
    );

    if (!_wordWrap) {
      textField = SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: 1600,
          child: textField,
        ),
      );
    }

    return Row(
      children: [
        lineNumbersWidget,
        Expanded(child: textField),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final surface = AppColors.surfaceOf(context);
    final border = AppColors.borderOf(context);

    return Container(
      height: MediaQuery.of(context).size.height * 0.92,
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
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: border, width: 1)),
              ),
              child: Row(
                children: [
                  const Icon(LucideIcons.fileCode, size: 20, color: AppColors.primary),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Flexible(
                              child: Text(
                                widget.entry.name,
                                style: TextStyle(
                                  fontWeight: FontWeight.w700,
                                  fontSize: 14.5,
                                  color: AppColors.textPrimaryOf(context),
                                ),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            if (_isDirty) ...[
                              const SizedBox(width: 6),
                              Container(
                                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                                decoration: BoxDecoration(
                                  color: AppColors.warning.withValues(alpha: 0.15),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: const Text(
                                  'MODIFIED',
                                  style: TextStyle(
                                    fontSize: 9,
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
                            fontSize: 10.5,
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
                    icon: Icon(
                      _showSearch ? LucideIcons.searchX : LucideIcons.search,
                      size: 17,
                      color: _showSearch ? AppColors.primary : null,
                    ),
                    tooltip: 'Find in file',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      setState(() {
                        _showSearch = !_showSearch;
                        if (!_showSearch) {
                          _searchInEditorController.clear();
                          _searchMatches.clear();
                          _currentMatchIndex = -1;
                        }
                      });
                    },
                  ),
                  IconButton(
                    icon: Icon(
                      _wordWrap ? LucideIcons.wrapText : LucideIcons.alignLeft,
                      size: 17,
                      color: _wordWrap ? AppColors.primary : null,
                    ),
                    tooltip: _wordWrap ? 'Word Wrap: ON' : 'Word Wrap: OFF',
                    visualDensity: VisualDensity.compact,
                    onPressed: () => setState(() => _wordWrap = !_wordWrap),
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.minus, size: 15),
                    tooltip: 'Zoom out text',
                    visualDensity: VisualDensity.compact,
                    onPressed: _fontSize > 9.0 ? () => setState(() => _fontSize -= 1.0) : null,
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.plus, size: 15),
                    tooltip: 'Zoom in text',
                    visualDensity: VisualDensity.compact,
                    onPressed: _fontSize < 24.0 ? () => setState(() => _fontSize += 1.0) : null,
                  ),
                  IconButton(
                    icon: const Icon(LucideIcons.copy, size: 17),
                    tooltip: 'Copy all',
                    visualDensity: VisualDensity.compact,
                    onPressed: () {
                      Clipboard.setData(ClipboardData(text: _codeController.text));
                      HapticFeedback.lightImpact();
                      ScaffoldMessenger.of(context).showSnackBar(
                        const SnackBar(content: Text('File content copied to clipboard')),
                      );
                    },
                  ),
                  const SizedBox(width: 4),
                  FilledButton.icon(
                    onPressed: _isSaving ? null : _saveFile,
                    icon: _isSaving
                        ? const SizedBox(
                            width: 14,
                            height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
                          )
                        : const Icon(LucideIcons.save, size: 15),
                    label: const Text('Save'),
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      minimumSize: const Size(54, 34),
                    ),
                  ),
                  const SizedBox(width: 4),
                  IconButton(
                    icon: const Icon(LucideIcons.x, size: 18),
                    visualDensity: VisualDensity.compact,
                    onPressed: () => Navigator.pop(context),
                  ),
                ],
              ),
            ),

            // In-Editor Search Toolbar
            if (_showSearch)
              Container(
                height: 42,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: AppColors.cardOf(context),
                  border: Border(bottom: BorderSide(color: border, width: 1)),
                ),
                child: Row(
                  children: [
                    const Icon(LucideIcons.search, size: 15, color: AppColors.primary),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        controller: _searchInEditorController,
                        autofocus: true,
                        style: const TextStyle(fontSize: 12.5),
                        decoration: const InputDecoration(
                          hintText: 'Search in file…',
                          isDense: true,
                          border: InputBorder.none,
                          contentPadding: EdgeInsets.zero,
                        ),
                        onChanged: _performSearch,
                      ),
                    ),
                    if (_searchMatches.isNotEmpty)
                      Text(
                        '${_currentMatchIndex + 1}/${_searchMatches.length}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textSecondaryOf(context),
                        ),
                      ),
                    IconButton(
                      icon: const Icon(LucideIcons.chevronUp, size: 16),
                      tooltip: 'Previous match',
                      visualDensity: VisualDensity.compact,
                      onPressed: _prevMatch,
                    ),
                    IconButton(
                      icon: const Icon(LucideIcons.chevronDown, size: 16),
                      tooltip: 'Next match',
                      visualDensity: VisualDensity.compact,
                      onPressed: _nextMatch,
                    ),
                  ],
                ),
              ),

            // Editor Canvas
            Expanded(
              child: Container(
                color: Theme.of(context).brightness == Brightness.dark
                    ? const Color(0xFF070B12)
                    : const Color(0xFFF8FAFC),
                child: _buildEditorField(),
              ),
            ),

            // Bottom Status Bar
            Container(
              height: 28,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                color: AppColors.cardOf(context),
                border: Border(top: BorderSide(color: border, width: 1)),
              ),
              child: Row(
                children: [
                  Text(
                    'Lines: $_lineCount',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.textSecondaryOf(context),
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(width: 14),
                  Text(
                    'Chars: ${_codeController.text.length}',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.textSecondaryOf(context),
                      fontFamily: 'monospace',
                    ),
                  ),
                  const Spacer(),
                  Text(
                    'Wrap: ${_wordWrap ? "ON" : "OFF"}  •  ${_fontSize.toInt()}pt',
                    style: TextStyle(
                      fontSize: 11,
                      color: AppColors.textMutedOf(context),
                      fontFamily: 'monospace',
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
