/// Platform-split download sink.
///
/// - IO: streams to `<Download>/<name>.part` then renames on completion
///   (never buffers big files in RAM).
/// - Web: buffers in memory and triggers a browser download on [complete]
///   (browsers have no filesystem access).

library;
export 'app_download_stub.dart'
    if (dart.library.html) 'app_download_web.dart'
    if (dart.library.io) 'app_download_io.dart';
