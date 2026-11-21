import 'dart:io';
import 'dart:typed_data';
import 'package:dartssh2/dartssh2.dart';
import '../models/server_profile.dart';
import 'ssh_service.dart';

class RemoteEntry {
  final String name;
  final String fullPath;
  final bool isDir;
  final bool isLink;
  final int? size;
  final DateTime? modified;
  const RemoteEntry({
    required this.name,
    required this.fullPath,
    required this.isDir,
    required this.isLink,
    this.size,
    this.modified,
  });
}

/// SFTP operations on top of the persistent SSH connection.
class SftpService {
  final SshConnectionManager _connections;
  SftpService(this._connections);

  Future<SftpClient> _sftp(ServerProfile profile) async {
    final client = await _connections.acquire(profile);
    return client.sftp();
  }

  Future<List<RemoteEntry>> list(ServerProfile profile, String path) async {
    final sftp = await _sftp(profile);
    try {
      final items = await sftp.listdir(path);
      final entries = <RemoteEntry>[];
      for (final item in items) {
        if (item.filename == '.' || item.filename == '..') continue;
        entries.add(RemoteEntry(
          name: item.filename,
          fullPath: path == '/'
              ? '/${item.filename}'
              : '$path/${item.filename}',
          isDir: item.attr.isDirectory,
          isLink: item.attr.isSymbolicLink,
          size: item.attr.size,
          modified: item.attr.modifyTime != null
              ? DateTime.fromMillisecondsSinceEpoch(item.attr.modifyTime! * 1000)
              : null,
        ));
      }
      // dirs first, then files, both alpha
      entries.sort((a, b) {
        if (a.isDir != b.isDir) return a.isDir ? -1 : 1;
        return a.name.toLowerCase().compareTo(b.name.toLowerCase());
      });
      return entries;
    } finally {
      sftp.close();
    }
  }

  Future<void> mkdir(ServerProfile profile, String path) async {
    final sftp = await _sftp(profile);
    try {
      await sftp.mkdir(path);
    } finally {
      sftp.close();
    }
  }

  Future<void> delete(ServerProfile profile, RemoteEntry entry) async {
    final sftp = await _sftp(profile);
    try {
      if (entry.isDir) {
        await sftp.rmdir(entry.fullPath);
      } else {
        await sftp.remove(entry.fullPath);
      }
    } finally {
      sftp.close();
    }
  }

  Future<void> rename(ServerProfile profile, String oldPath, String newPath) async {
    final sftp = await _sftp(profile);
    try {
      await sftp.rename(oldPath, newPath);
    } finally {
      sftp.close();
    }
  }

  /// Downloads remote file and returns raw bytes (small files).
  /// For huge files use [downloadToFile] with progress.
  Future<Uint8List> readFile(ServerProfile profile, String remotePath,
      {void Function(int bytes)? onProgress}) async {
    final sftp = await _sftp(profile);
    try {
      final file = await sftp.open(remotePath);
      try {
        final chunks = <int>[];
        await for (final chunk in file.read(onProgress: onProgress)) {
          chunks.addAll(chunk);
        }
        return Uint8List.fromList(chunks);
      } finally {
        await file.close();
      }
    } finally {
      sftp.close();
    }
  }

  /// Streams a remote file to a local [File] in fixed-size chunks.
  ///
  /// Never buffers the whole file in memory, so multi-hundred-MB downloads
  /// no longer crash the app with OOM (the old download path used [readFile]
  /// which accumulates every byte in a RAM list).
  Future<int> downloadToFile(ServerProfile profile, String remotePath,
      File localFile,
      {void Function(int bytes)? onProgress}) async {
    final sftp = await _sftp(profile);
    try {
      final remote = await sftp.open(remotePath);
      try {
        final sink = localFile.openWrite();
        var total = 0;
        try {
          await for (final chunk in remote.read(onProgress: onProgress)) {
            sink.add(chunk);
            total += chunk.length;
          }
          await sink.flush();
        } finally {
          await sink.close();
        }
        return total;
      } finally {
        await remote.close();
      }
    } finally {
      sftp.close();
    }
  }

  /// Uploads local bytes to a remote path.
  Future<void> writeFile(ServerProfile profile, String remotePath,
      Stream<Uint8List> localStream,
      {void Function(int bytes)? onProgress}) async {
    final sftp = await _sftp(profile);
    try {
      final file = await sftp.open(
        remotePath,
        mode: SftpFileOpenMode.write |
            SftpFileOpenMode.create |
            SftpFileOpenMode.truncate,
      );
      try {
        final writer = file.write(localStream, onProgress: onProgress);
        await writer.done;
      } finally {
        await file.close();
      }
    } finally {
      sftp.close();
    }
  }

  /// Convenience — upload bytes read from a local file already in memory
  Future<void> uploadBytes(ServerProfile profile, String remotePath,
      Uint8List bytes,
      {void Function(int bytes)? onProgress}) async {
    await writeFile(profile, remotePath, Stream.value(bytes), onProgress: onProgress);
  }
}
