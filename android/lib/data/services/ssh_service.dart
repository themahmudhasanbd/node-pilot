import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:dartssh2/dartssh2.dart';
import '../models/server_profile.dart';
import 'credential_vault.dart';

class SshResult {
  final int exitCode;
  final String stdout;
  final String stderr;
  SshResult({required this.exitCode, required this.stdout, required this.stderr});
  bool get ok => exitCode == 0;
}

class VncTunnelSession {
  final ServerSocket localServer;
  final int localPort;
  final List<Socket> clientSockets = [];
  final List<SSHForwardChannel> channels = [];

  VncTunnelSession({required this.localServer, required this.localPort});

  Future<void> close() async {
    for (final s in clientSockets) {
      try {
        s.destroy();
      } catch (_) {}
    }
    for (final c in channels) {
      try {
        c.destroy();
      } catch (_) {}
    }
    try {
      await localServer.close();
    } catch (_) {}
  }
}

/// Manages one live SSHClient per server, kept open for the lifetime of the app.
/// Real terminals (PTY) share this single authenticated connection.
class SshConnectionManager {
  final _clients = <String, _LiveConn>{};

  /// Returns a live authenticated SSHClient for the given profile.
  /// Reuses if already connected; reconnects if closed.
  Future<SSHClient> acquire(ServerProfile profile) async {
    final existing = _clients[profile.id];
    if (existing != null && !existing.client.isClosed) {
      return existing.client;
    }
    // Drop dead entry
    _clients.remove(profile.id);

    final client = await _openClient(profile);
    _clients[profile.id] = _LiveConn(profile.id, client);
    return client;
  }

  /// Returns a live shell session for the given profile
  /// (per-screen instance — one per Terminal view).
  Future<SSHSession> openShell(
    ServerProfile profile, {
    int rows = 24,
    int cols = 80,
  }) async {
    final client = await acquire(profile);
    final session = await client.shell(
      pty: SSHPtyConfig(
        type: 'xterm-256color',
        width: cols,
        height: rows,
      ),
    );
    return session;
  }

  /// Opens an encrypted local SSH tunnel to the VPS VNC server on remotePort (default 5901).
  Future<VncTunnelSession> openVncTunnel(
    ServerProfile profile, {
    int remotePort = 5901,
  }) async {
    final client = await acquire(profile);
    final serverSocket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final session = VncTunnelSession(
      localServer: serverSocket,
      localPort: serverSocket.port,
    );

    serverSocket.listen((clientSocket) async {
      session.clientSockets.add(clientSocket);
      try {
        final forwardChannel = await client.forwardLocal('127.0.0.1', remotePort);
        session.channels.add(forwardChannel);

        clientSocket.listen(
          (data) => forwardChannel.sink.add(data),
          onDone: () {
            forwardChannel.close();
            clientSocket.close();
          },
          onError: (_) {
            forwardChannel.close();
            clientSocket.close();
          },
        );

        forwardChannel.stream.listen(
          (data) => clientSocket.add(data),
          onDone: () {
            clientSocket.close();
            forwardChannel.close();
          },
          onError: (_) {
            clientSocket.close();
            forwardChannel.close();
          },
        );
      } catch (e) {
        clientSocket.close();
      }
    });

    return session;
  }

  /// Invalidate and close cached connection so the next acquire establishes a fresh socket
  void invalidate(String profileId) {
    final conn = _clients.remove(profileId);
    try {
      conn?.client.close();
    } catch (_) {}
  }

  /// Explicit disconnect (only called on user logout / remove server / app dispose)
  void disconnect(String profileId) {
    invalidate(profileId);
  }

  void disconnectAll() {
    for (final c in _clients.values) {
      c.client.close();
    }
    _clients.clear();
  }

  Future<SSHClient> _openClient(ServerProfile profile) async {
    const timeout = Duration(seconds: 20);

    SSHSocket socket;
    try {
      socket = await SSHSocket.connect(profile.host, profile.port, timeout: timeout);
    } on SocketException catch (e) {
      throw Exception(
          'Cannot reach ${profile.host}:${profile.port} - ${e.message}.\n'
          'Check the host/port and make sure port 22 is open.');
    } on TimeoutException {
      throw Exception(
          'Timed out connecting to ${profile.host}:${profile.port}. '
          'Server may be down or port blocked.');
    }

    final identities = <SSHKeyPair>[];
    String? password;

    if (profile.authType == AuthType.privateKey) {
      final pem = await _vault.getPrivateKey(profile.id) ?? '';
      if (pem.isEmpty) throw Exception('No private key saved for this server.');
      final passphrase = await _vault.getPassphrase(profile.id);
      try {
        identities.addAll(SSHKeyPair.fromPem(pem, passphrase));
      } catch (_) {
        throw Exception('Could not parse private key - wrong passphrase or invalid PEM format.');
      }
    } else {
      password = await _vault.getPassword(profile.id) ?? '';
      if (password.isEmpty) throw Exception('No password saved for this server.');
    }

    final client = SSHClient(
      socket,
      username: profile.username,
      identities: identities,
      onPasswordRequest: () => Future.value(password),
      onVerifyHostKey: (type, fp) => Future.value(true),
      keepAliveInterval: const Duration(seconds: 15),
    );

    try {
      await client.authenticated.timeout(
        timeout,
        onTimeout: () => throw Exception('SSH auth timed out - correct password/key?'),
      );
    } on SSHAuthFailError {
      client.close();
      throw Exception(
          'Authentication failed - wrong password or key for user "${profile.username}".');
    } catch (e) {
      client.close();
      if (e is Exception) rethrow;
      throw Exception('SSH error: $e');
    }

    return client;
  }

  final CredentialVault _vault;
  SshConnectionManager(this._vault);
}

class _LiveConn {
  final String profileId;
  final SSHClient client;
  _LiveConn(this.profileId, this.client);
}

/// Legacy one-shot exec, kept for stats fetching, quick commands, etc.
class SshService {
  SshService(this._manager);
  final SshConnectionManager _manager;

  Future<SshResult> exec(ServerProfile profile, String command,
      {Duration timeout = const Duration(seconds: 30)}) async {
    final client = await _manager.acquire(profile);
    try {
      final session = await client.execute(command).timeout(
        timeout,
        onTimeout: () => throw Exception('Command timed out after ${timeout.inSeconds}s'),
      );
      final stdoutBuf = StringBuffer();
      final stderrBuf = StringBuffer();
      await for (final data in session.stdout) {
        stdoutBuf.write(utf8.decode(data, allowMalformed: true));
      }
      await for (final data in session.stderr) {
        stderrBuf.write(utf8.decode(data, allowMalformed: true));
      }
      await session.done;
      return SshResult(
        exitCode: session.exitCode ?? 0,
        stdout: stdoutBuf.toString(),
        stderr: stderrBuf.toString(),
      );
    } catch (e) {
      // On failure kill the connection so next attempt reconnects fresh
      _manager.disconnect(profile.id);
      rethrow;
    }
  }

  Future<ServerStats> fetchStats(ServerProfile profile) async {
    const cmd =
        'echo "===UPTIME==="; uptime; '
        'echo "===LOAD==="; cat /proc/loadavg; '
        'echo "===MEM==="; free -m; '
        'echo "===DISK==="; df -h / 2>/dev/null | tail -1; '
        'echo "===CPU==="; grep "^cpu " /proc/stat';
    final res = await exec(profile, cmd, timeout: const Duration(seconds: 30));
    return ServerStats.fromRaw(res.stdout);
  }

  Future<WorkspaceStatus> checkWorkspaceStatus(ServerProfile profile) async {
    try {
      final res = await exec(
        profile,
        'echo "TMUX:\$(command -v tmux >/dev/null 2>&1 && echo 1 || echo 0)"; '
        'echo "VNC_PORTS:\$(ss -tulpn 2>/dev/null | grep -iE "vnc|Xvnc|Xtigervnc" | awk "{print \\\$5}" | grep -oE "[0-9]+\$" | sort -u | tr "\\\n" "," | sed "s/,\$//")"',
        timeout: const Duration(seconds: 15),
      );
      final tmux = res.stdout.contains('TMUX:1');
      
      final ports = <int>[];
      final match = RegExp(r'VNC_PORTS:([0-9,]+)').firstMatch(res.stdout);
      if (match != null) {
        final portStr = match.group(1) ?? '';
        for (final p in portStr.split(',')) {
          final val = int.tryParse(p.trim());
          if (val != null && !ports.contains(val)) ports.add(val);
        }
      }

      final vncRunning = ports.isNotEmpty;
      final activePort = ports.isNotEmpty ? ports.first : 5901;

      return WorkspaceStatus(
        tmuxInstalled: tmux,
        vncRunning: vncRunning,
        detectedVncPorts: ports,
        activeVncPort: activePort,
      );
    } catch (_) {
      return const WorkspaceStatus(tmuxInstalled: false, vncRunning: false);
    }
  }

  Stream<String> runProvisioningScript(ServerProfile profile, {required String vncPassword}) async* {
    final client = await _manager.acquire(profile);
    const script = r'''
export DEBIAN_FRONTEND=noninteractive
VNC_PASS="$1"

echo "==> [1/4] Checking existing environment & preserving active VNCs..."
EXISTING_PORTS=$(ss -tulpn 2>/dev/null | grep -iE 'vnc|Xvnc|Xtigervnc' | awk '{print $5}' | grep -oE '[0-9]+$' | sort -u | tr '\n' ',' | sed 's/,$//')
if [ -n "$EXISTING_PORTS" ]; then
    echo "==> Note: Detected existing VNC port(s): $EXISTING_PORTS (will preserve them)"
fi

if command -v apt-get >/dev/null 2>&1; then
    NEED_INSTALL=""
    command -v tmux >/dev/null 2>&1 || NEED_INSTALL="$NEED_INSTALL tmux"
    command -v vncserver >/dev/null 2>&1 || NEED_INSTALL="$NEED_INSTALL tigervnc-standalone-server tigervnc-common"
    command -v xfce4-session >/dev/null 2>&1 || command -v openbox >/dev/null 2>&1 || NEED_INSTALL="$NEED_INSTALL xfce4"

    if [ -n "$NEED_INSTALL" ]; then
        echo "==> [2/4] Installing missing dependencies:$NEED_INSTALL..."
        apt-get update -y -qq
        apt-get install -y -qq $NEED_INSTALL curl dbus-x11 || apt-get install -y -qq tmux tigervnc-standalone-server openbox xterm
    else
        echo "==> [2/4] Dependencies already installed."
    fi
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q tmux tigervnc-server xfce4-session || true
fi

echo "==> [3/4] Setting up persistent tmux..."
cat << 'EOF' > ~/.tmux.conf
set -g mouse on
set -g history-limit 20000
set -s escape-time 10
set -g default-terminal "screen-256color"
set -g status-style bg='#0b132b',fg='#64d2ff'
set -g status-left '[RemoteVPS] '
EOF

echo "==> [4/4] Allocating safe isolated VNC display..."
DISP=10
while [ -e "/tmp/.X11-unix/X$DISP" ] || ss -tuln 2>/dev/null | grep -q ":$((5900 + DISP)) "; do
    DISP=$((DISP + 1))
done
PORT=$((5900 + DISP))
echo "==> Allocated isolated display :$DISP on port $PORT"

mkdir -p ~/.remotevps/vnc
chmod 700 ~/.remotevps/vnc
echo "$VNC_PASS" | vncpasswd -f > ~/.remotevps/vnc/passwd
chmod 600 ~/.remotevps/vnc/passwd

if [ ! -f ~/.vnc/passwd ]; then
    mkdir -p ~/.vnc
    cp ~/.remotevps/vnc/passwd ~/.vnc/passwd
    chmod 600 ~/.vnc/passwd
fi

if [ ! -f ~/.vnc/xstartup ]; then
    cat << 'EOF' > ~/.vnc/xstartup
#!/bin/bash
unset SESSION_MANAGER
unset DBUS_SESSION_BUS_ADDRESS
export XKL_XMODMAP_DISABLE=1
if [ -x /usr/bin/startxfce4 ]; then
    startxfce4 &
elif [ -x /usr/bin/openbox-session ]; then
    openbox-session &
else
    xterm &
fi
EOF
    chmod +x ~/.vnc/xstartup
fi

vncserver :$DISP -localhost yes -rfbport $PORT -geometry 1280x720 -depth 24
echo "==> SETUP_FINISHED_SUCCESSFULLY:PORT=$PORT:DISP=$DISP"
''';

    final session = await client.execute("bash -s -- '$vncPassword'");
    session.stdin.add(utf8.encode(script));
    await session.stdin.close();

    final controller = StreamController<String>();
    void handleData(List<int> data) {
      final text = utf8.decode(data, allowMalformed: true);
      for (final line in text.split('\n')) {
        if (line.trim().isNotEmpty) {
          controller.add(line.trim());
        }
      }
    }

    session.stdout.listen(handleData);
    session.stderr.listen(handleData);
    session.done.then((_) {
      controller.close();
    });

    yield* controller.stream;
  }
}

class WorkspaceStatus {
  final bool tmuxInstalled;
  final bool vncRunning;
  final List<int> detectedVncPorts;
  final int activeVncPort;

  const WorkspaceStatus({
    required this.tmuxInstalled,
    required this.vncRunning,
    this.detectedVncPorts = const [],
    this.activeVncPort = 5901,
  });

  bool get isFullyConfigured => tmuxInstalled && vncRunning;
}

// ──────────────────────── ServerStats ────────────────────────

class ServerStats {
  final double cpuPercent;
  final int memTotalMb;
  final int memUsedMb;
  final double diskUsedPercent;
  final String diskTotal;
  final String diskUsed;
  final String uptime;
  final double load1;
  final double load5;
  final double load15;

  const ServerStats({
    required this.cpuPercent,
    required this.memTotalMb,
    required this.memUsedMb,
    required this.diskUsedPercent,
    required this.diskTotal,
    required this.diskUsed,
    required this.uptime,
    required this.load1,
    required this.load5,
    required this.load15,
  });

  double get memPercent => memTotalMb > 0 ? memUsedMb * 100 / memTotalMb : 0;
  int get memFreeMb => memTotalMb - memUsedMb;

  factory ServerStats.fromRaw(String raw) {
    final sections = _parseSections(raw);

    final loadLine = (sections['LOAD'] ?? '').trim();
    final loadParts = loadLine.split(RegExp(r'\s+'));
    final load1 = double.tryParse(loadParts.isNotEmpty ? loadParts[0] : '') ?? 0.0;
    final load5 = double.tryParse(loadParts.length > 1 ? loadParts[1] : '') ?? 0.0;
    final load15 = double.tryParse(loadParts.length > 2 ? loadParts[2] : '') ?? 0.0;

    var memTotalMb = 0;
    var memUsedMb = 0;
    for (final line in (sections['MEM'] ?? '').split('\n')) {
      if (line.startsWith('Mem:')) {
        final parts = line.trim().split(RegExp(r'\s+'));
        if (parts.length > 1) memTotalMb = int.tryParse(parts[1]) ?? 0;
        if (parts.length > 2) memUsedMb = int.tryParse(parts[2]) ?? 0;
        break;
      }
    }

    var diskPercent = 0.0;
    var diskTotal = '';
    var diskUsed = '';
    final diskLine = (sections['DISK'] ?? '')
        .split('\n')
        .lastWhere((l) => l.trim().isNotEmpty, orElse: () => '');
    if (diskLine.isNotEmpty) {
      final parts = diskLine.trim().split(RegExp(r'\s+'));
      if (parts.length >= 5) {
        diskUsed = parts[2];
        diskTotal = parts[1];
        diskPercent = double.tryParse(parts[4].replaceAll('%', '')) ?? 0.0;
      }
    }

    var cpuPercent = 0.0;
    final cpuLine = (sections['CPU'] ?? '').trim();
    if (cpuLine.startsWith('cpu')) {
      final parts = cpuLine.split(RegExp(r'\s+')).skip(1).toList();
      final total = parts.fold<double>(0, (s, v) => s + (double.tryParse(v) ?? 0));
      final idle = parts.length > 3 ? (double.tryParse(parts[3]) ?? 0) : 0;
      cpuPercent = total > 0 ? ((1 - idle / total) * 100) : 0.0;
    }

    final uptimeLine = (sections['UPTIME'] ?? '').trim();
    String uptime = uptimeLine;
    final upMatch = RegExp(r'up\s+(.+?),\s+\d+\s+user').firstMatch(uptimeLine);
    if (upMatch != null) uptime = 'up ${upMatch.group(1)!.trim()}';

    return ServerStats(
      cpuPercent: cpuPercent.clamp(0, 100),
      memTotalMb: memTotalMb,
      memUsedMb: memUsedMb,
      diskUsedPercent: diskPercent.clamp(0, 100),
      diskTotal: diskTotal,
      diskUsed: diskUsed,
      uptime: uptime.isEmpty ? 'unknown' : uptime,
      load1: load1,
      load5: load5,
      load15: load15,
    );
  }

  static Map<String, String> _parseSections(String raw) {
    final map = <String, String>{};
    var current = '';
    for (final line in raw.split('\n')) {
      if (line.startsWith('===') && line.endsWith('===')) {
        current = line.replaceAll('=', '').trim();
        map[current] = '';
      } else if (current.isNotEmpty) {
        map[current] = '${map[current] ?? ''}$line\n';
      }
    }
    return map;
  }
}
