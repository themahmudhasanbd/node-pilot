/// Fallback for exotic platforms: no download capability.
class DownloadSink {
  DownloadSink._();
  int bytes = 0;

  static Future<DownloadSink> create(String fileName) async {
    throw UnsupportedError('Downloads are not available on this platform.');
  }

  void add(List<int> chunk) {}
  Future<String> complete() async => '';
  Future<void> abort() async {}
}
