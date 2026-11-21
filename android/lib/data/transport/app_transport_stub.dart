import 'dart:async';

import 'package:dartssh2/dartssh2.dart';

/// Fallback for exotic platforms: no transport.
Future<SSHSocket> connectTcp(String host, int port, Duration timeout) async {
  throw UnsupportedError('No TCP transport available on this platform.');
}

bool get supportsLocalTunnel => false;
