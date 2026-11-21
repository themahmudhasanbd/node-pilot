import 'package:dartssh2/dartssh2.dart';
import '../../data/services/ssh_service.dart';

/// Web stub: browsers cannot bind local listening sockets, so an SSH-local
/// VNC tunnel is impossible. The VNC desktop tab is hidden on web.
Future<VncTunnelSession> openVncTunnelImpl(
  SSHClient client,
  int remotePort,
) async {
  throw UnsupportedError(
      'The VNC desktop viewer is not available in the web build.');
}
