import 'dart:async';

import 'package:dartssh2/dartssh2.dart';

/// IO platforms (Android/desktop): native TCP via dartssh2.
Future<SSHSocket> connectTcp(String host, int port, Duration timeout) {
  return SSHSocket.connect(host, port, timeout: timeout);
}

/// Whether the current platform can open a tunnelled local listener.
/// (Used by the VNC tunnel, which is IO-only.)
bool get supportsLocalTunnel => true;
