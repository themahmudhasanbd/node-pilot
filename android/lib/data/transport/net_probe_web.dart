// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:html' as html;

import 'bridge_config.dart';

/// DNS resolution happens on the bridge host; the web client never resolves.
Future<String?> lookupHost(String host) async => null;

/// Web: probe via a short-lived WebSocket bridge connection. The bridge
/// replies {"ok":true} only when the underlying TCP connect succeeded.
Future<int?> probeTcp(String host, int port, Duration timeout) async {
  if (BridgeConfig.token.isEmpty || BridgeConfig.wsUrl.isEmpty) {
    return null;
  }
  final sw = Stopwatch()..start();
  final completer = Completer<bool>();

  void finish(bool ok) {
    if (!completer.isCompleted) completer.complete(ok);
  }

  final ws = html.WebSocket(BridgeConfig.wsUrl);
  ws.binaryType = 'arraybuffer';

  final timer = Timer(timeout, () => finish(false));

  ws.onOpen.listen((_) {
    ws.send(jsonEncode({'token': BridgeConfig.token, 'host': host, 'port': port}));
  });
  ws.onMessage.listen((event) {
    if (event.data is String) {
      try {
        final json = jsonDecode(event.data as String) as Map<String, dynamic>;
        finish(json['ok'] == true);
      } catch (_) {
        finish(false);
      }
    }
  });
  ws.onError.listen((_) => finish(false));
  ws.onClose.listen((_) => finish(false));

  try {
    final ok = await completer.future;
    timer.cancel();
    if (!ok) return null;
    return sw.elapsedMilliseconds;
  } catch (_) {
    return null;
  } finally {
    try {
      ws.close();
    } catch (_) {}
  }
}
