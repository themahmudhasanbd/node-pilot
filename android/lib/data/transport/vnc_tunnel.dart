/// VNC local-tunnel creation (IO only — web cannot bind local listeners).

library;
export 'vnc_tunnel_stub.dart'
    if (dart.library.io) 'vnc_tunnel_io.dart';
