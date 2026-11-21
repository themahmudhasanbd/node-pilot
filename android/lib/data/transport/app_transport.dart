/// Platform-split TCP transport for the SSH client.
///
/// - IO (Android/desktop): real TCP via dartssh2's SSHSocket.connect.
/// - Web: raw SSH bytes tunnelled over a WebSocket to a token-protected
///   WebSocket⇄TCP bridge on the VPS (browsers cannot open raw TCP sockets).

library;
export 'app_transport_stub.dart'
    if (dart.library.html) 'app_transport_web.dart'
    if (dart.library.io) 'app_transport_io.dart';
