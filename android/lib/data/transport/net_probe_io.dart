import 'dart:async';
import 'dart:io';

/// Resolves a hostname to its first IP, or null on failure.
Future<String?> lookupHost(String host) async {
  try {
    final lookup = await InternetAddress.lookup(host)
        .timeout(const Duration(seconds: 4));
    return lookup.isNotEmpty ? lookup.first.address : null;
  } catch (_) {
    return null;
  }
}

/// Returns the connect latency in milliseconds, or null when the port is
/// closed/unreachable.
Future<int?> probeTcp(String host, int port, Duration timeout) async {
  final sw = Stopwatch()..start();
  try {
    final sock = await Socket.connect(host, port, timeout: timeout);
    await sock.close();
    return sw.elapsedMilliseconds;
  } catch (_) {
    return null;
  }
}
