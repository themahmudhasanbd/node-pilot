import 'dart:async';
import 'dart:io';

import 'package:dartssh2/dartssh2.dart';
import '../../data/services/ssh_service.dart';

/// IO: bind a loopback listener and relay every accepted connection through
/// an SSH forwarded channel to the remote VNC port.
Future<VncTunnelSession> openVncTunnelImpl(
  SSHClient client,
  int remotePort,
) async {
  final serverSocket =
      await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
  final session = VncTunnelSession(
    localServer: serverSocket,
    localPort: serverSocket.port,
  );

  serverSocket.listen((clientSocket) async {
    session.clientSockets.add(clientSocket);
    try {
      final forwardChannel =
          await client.forwardLocal('127.0.0.1', remotePort);
      session.channels.add(forwardChannel);

      // Prune closed sockets/channels from the session lists — otherwise
      // the lists grow without bound during long VNC sessions (memory leak).
      clientSocket.listen(
        (data) {
          try {
            forwardChannel.sink.add(data);
          } catch (_) {}
        },
        onDone: () {
          session.clientSockets.remove(clientSocket);
          try { forwardChannel.close(); } catch (_) {}
          try { clientSocket.close(); } catch (_) {}
        },
        onError: (_) {
          session.clientSockets.remove(clientSocket);
          try { forwardChannel.close(); } catch (_) {}
          try { clientSocket.close(); } catch (_) {}
        },
      );

      forwardChannel.stream.listen(
        (data) {
          try {
            clientSocket.add(data);
          } catch (_) {}
        },
        onDone: () {
          session.channels.remove(forwardChannel);
          try { clientSocket.close(); } catch (_) {}
          try { forwardChannel.close(); } catch (_) {}
        },
        onError: (_) {
          session.channels.remove(forwardChannel);
          try { clientSocket.close(); } catch (_) {}
          try { forwardChannel.close(); } catch (_) {}
        },
      );
    } catch (e) {
      session.clientSockets.remove(clientSocket);
      clientSocket.close();
    }
  });

  return session;
}
