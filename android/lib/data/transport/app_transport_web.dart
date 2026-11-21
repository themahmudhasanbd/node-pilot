// ignore_for_file: deprecated_member_use, avoid_web_libraries_in_flutter
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'dart:html' as html;

import 'bridge_config.dart';

/// Web: tunnel raw SSH bytes over a WebSocket ⇄ TCP bridge.
///
/// Protocol (see bridge/ws-tcp-bridge.js on the VPS):
///   1. client sends one TEXT frame {"token":"…","host":"…","port":22}
///   2. bridge replies {"ok":true} and then relays binary ⇄ binary
class _WebSocketSshSocket implements SSHSocket {
  _WebSocketSshSocket._(this._ws, this._controller) {
    _done = Completer<void>();
  }

  final html.WebSocket _ws;
  final StreamController<Uint8List> _controller;
  late Completer<void> _done;

  @override
  Stream<Uint8List> get stream => _controller.stream;

  @override
  StreamSink<List<int>> get sink => _StreamSinkAdapter(_ws);

  @override
  Future<void> get done => _done.future;

  @override
  Future<void> close() async {
    _finish();
    try {
      _ws.close();
    } catch (_) {}
  }

  @override
  void destroy() {
    _finish();
    try {
      _ws.close();
    } catch (_) {}
  }

  @override
  Future<void> flush() async {}

  void _finish() {
    if (!_done.isCompleted) _done.complete();
    if (!_controller.isClosed) _controller.close();
  }
}

class _StreamSinkAdapter implements StreamSink<List<int>> {
  _StreamSinkAdapter(this._ws);

  final html.WebSocket _ws;
  final _done = Completer<void>();

  @override
  void add(List<int> data) {
    // dart:html WebSocket accepts TypedData for binary frames.
    if (data is Uint8List) {
      _ws.send(data);
    } else {
      _ws.send(Uint8List.fromList(data));
    }
  }

  @override
  void addError(Object error, [StackTrace? stackTrace]) {
    _done.completeError(error, stackTrace);
  }

  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await for (final chunk in stream) {
      add(chunk);
    }
  }

  @override
  Future<void> close() {
    if (!_done.isCompleted) _done.complete();
    return Future.value();
  }

  @override
  Future<void> get done => _done.future;
}

Future<SSHSocket> connectTcp(String host, int port, Duration timeout) async {
  final url = BridgeConfig.wsUrl;
  if (url.isEmpty) {
    throw Exception('WebSocket bridge URL is not configured for the web build.');
  }
  if (BridgeConfig.token.isEmpty) {
    throw Exception('WebSocket bridge token is missing in this web build.');
  }

  final controller = StreamController<Uint8List>();
  final completer = Completer<SSHSocket>();

  final ws = html.WebSocket(url);
  ws.binaryType = 'arraybuffer';

  final socket = _WebSocketSshSocket._(ws, controller);
  final timer = Timer(timeout, () {
    if (!completer.isCompleted) {
      completer.completeError(Exception(
          'Timed out connecting to $host:$port through the WebSocket bridge.'));
      try {
        ws.close();
      } catch (_) {}
    }
  });

  ws.onOpen.listen((_) {
    ws.send(jsonEncode({'token': BridgeConfig.token, 'host': host, 'port': port}));
  });

  ws.onMessage.listen((event) {
    final data = event.data;
    if (data is ByteBuffer) {
      // Binary tunnel data (only arrives after a successful setup).
      if (completer.isCompleted) {
        controller.add(Uint8List.view(data));
      }
      return;
    }
    if (data is String) {
      // Text frame: the bridge's control messages.
      try {
        final json = jsonDecode(data) as Map<String, dynamic>;
        if (json['ok'] == true) {
          if (!completer.isCompleted) completer.complete(socket);
        } else {
          final error = json['error'] ?? 'bridge-refused';
          if (!completer.isCompleted) {
            completer.completeError(
                Exception('Bridge refused $host:$port ($error)'));
          }
          try {
            ws.close();
          } catch (_) {}
        }
      } on FormatException {
        // Unknown text frame — ignore.
      }
    }
  });

  ws.onError.listen((_) {
    timer.cancel();
    if (!completer.isCompleted) {
      completer.completeError(Exception(
          'Cannot reach $host:$port - WebSocket bridge connection failed. '
          'Check the host/port and make sure the port is open.'));
    }
  });

  ws.onClose.listen((_) {
    timer.cancel();
    socket._finish();
    if (!completer.isCompleted) {
      completer.completeError(
          Exception('Cannot reach $host:$port - bridge closed the connection.'));
    }
  });

  final result = await completer.future;
  timer.cancel();
  return result;
}

bool get supportsLocalTunnel => false;
