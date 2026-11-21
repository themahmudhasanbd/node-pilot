// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:html' as html;
import 'dart:typed_data';

// Web download sink: buffers in memory, then triggers a browser download.
class DownloadSink {
  DownloadSink._(this._fileName);

  final String _fileName;
  final _builder = BytesBuilder(copy: false);
  int bytes = 0;

  static Future<DownloadSink> create(String fileName) async {
    return DownloadSink._(fileName);
  }

  void add(List<int> chunk) {
    _builder.add(chunk);
    bytes += chunk.length;
  }

  /// Finalizes the download by handing the bytes to the browser's downloader.
  Future<String> complete() async {
    final data = _builder.takeBytes();
    final blob = html.Blob([data]);
    final url = html.Url.createObjectUrlFromBlob(blob);
    html.AnchorElement(href: url)
      ..download = _fileName
      ..click();
    html.Url.revokeObjectUrl(url);
    return _fileName;
  }

  /// Nothing to clean up in memory-buffer mode.
  Future<void> abort() async {}
}
