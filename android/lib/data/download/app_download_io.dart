import 'dart:async';
import 'dart:io';

import 'package:path_provider/path_provider.dart';

/// Streaming download sink writing to the public Download directory.
class DownloadSink {
  DownloadSink._(this._finalPath, this._partFile);

  final String _finalPath;
  final File _partFile;
  IOSink? _sink;
  int bytes = 0;

  /// Preferred target directory (public Downloads on Android).
  static Future<String> preferredDir() async {
    final extDir = Directory('/storage/emulated/0/Download');
    if (await extDir.exists()) return extDir.path;
    try {
      return (await getDownloadsDirectory())?.path ??
          (await getApplicationDocumentsDirectory()).path;
    } catch (_) {
      return extDir.path;
    }
  }

  static Future<DownloadSink> create(String fileName) async {
    final dir = await preferredDir();
    final finalPath = '$dir/$fileName';
    return DownloadSink._(finalPath, File('$finalPath.part'));
  }

  void add(List<int> chunk) {
    _sink ??= _partFile.openWrite();
    _sink!.add(chunk);
    bytes += chunk.length;
  }

  /// Finalizes the download (renames the .part file into place).
  Future<String> complete() async {
    await _sink?.flush();
    await _sink?.close();
    _sink = null;
    await _partFile.rename(_finalPath);
    return _finalPath;
  }

  /// Discards the partial file after a failure.
  Future<void> abort() async {
    try {
      await _sink?.close();
    } catch (_) {}
    _sink = null;
    try {
      await _partFile.delete();
    } catch (_) {}
  }
}
