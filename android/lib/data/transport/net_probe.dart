/// Platform-split TCP probe used by the dashboard's ping/port-scan tools.
///
/// - IO: native `Socket.connect`.
/// - Web: a short-lived WebSocket bridge connection (the bridge reports
///   {"ok":true} only when the TCP connection succeeded).

library;
export 'net_probe_stub.dart'
    if (dart.library.html) 'net_probe_web.dart'
    if (dart.library.io) 'net_probe_io.dart';
