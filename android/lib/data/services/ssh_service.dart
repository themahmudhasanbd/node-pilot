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
  /// Reuses if already connected; reconnects if closed or forceFresh is requested.
  Future<SSHClient> acquire(ServerProfile profile, {bool forceFresh = false}) async {
    final existing = _clients[profile.id];
    if (!forceFresh && existing != null && !existing.client.isClosed) {
      return existing.client;
    }
    // Drop dead or stale entry
    if (existing != null) {
      _clients.remove(profile.id);
      try {
        existing.client.close();
      } catch (_) {}
    }

    final client = await _openClient(profile);
    _clients[profile.id] = _LiveConn(profile.id, client);
    return client;
  }

  /// Returns a live shell session for the given profile
  /// (per-screen instance — one per Terminal view).
  /// Automatically detects dead cached connections and retries with a fresh client.
  Future<SSHSession> openShell(
    ServerProfile profile, {
    int rows = 24,
    int cols = 80,
  }) async {
    SSHClient client = await acquire(profile);
    try {
      final session = await client.shell(
        pty: SSHPtyConfig(
          type: 'xterm-256color',
          width: cols,
          height: rows,
        ),
      );
      return session;
    } catch (_) {
      // If channel open failed on cached client, socket may have dropped.
      // Force acquire a fresh client and retry!
      client = await acquire(profile, forceFresh: true);
      final session = await client.shell(
        pty: SSHPtyConfig(
          type: 'xterm-256color',
          width: cols,
          height: rows,
        ),
      );
      return session;
    }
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

    String? hostKeyError;

    final client = SSHClient(
      socket,
      username: profile.username,
      identities: identities,
      onPasswordRequest: () => Future.value(password),
      // Trust-on-first-use host key pinning: the first key of a new type is
      // recorded per server; a CHANGED key of a known type is rejected, which
      // blocks silent man-in-the-middle attacks (the old code accepted
      // everything blindly).
      onVerifyHostKey: (type, fp) async {
        // dartssh2 passes the OpenSSH-style fingerprint as UTF-8 bytes of
        // "SHA256:<base64>".
        final fpStr = utf8.decode(fp);
        final entry = '$type:$fpStr';
        final stored = await _vault.getHostFingerprints(profile.id);
        final known = (stored ?? '').split(',').where((s) => s.isNotEmpty).toList();
        for (final k in known) {
          final idx = k.indexOf(':');
          if (idx <= 0) continue;
          if (k.substring(0, idx) == type) {
            if (k.substring(idx + 1) == fpStr) return true;
            hostKeyError =
                'HOST KEY MISMATCH for ${profile.host}:${profile.port}. The '
                'server key of type "$type" (fingerprint $fpStr) differs from '
                'the one pinned on a previous connection. This can indicate a '
                'man-in-the-middle attack. If you know the server was '
                'rekeyed, remove and re-add the server in Node Pailot.';
            return false;
          }
        }
        known.add(entry);
        await _vault.setHostFingerprints(profile.id, known.join(','));
        return true;
      },
      keepAliveInterval: const Duration(seconds: 10),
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
      if (hostKeyError != null) throw Exception(hostKeyError);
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

/// POSIX single-quote shell escaping for values interpolated into commands
/// (process names, unit names, user-typed paths) so they can never break out
/// of quoting and inject extra shell statements.
String _shq(String value) {
  if (value.isEmpty) return "''";
  // Safe unquoted charset (incl. '-' and '/' for paths/names).
  if (RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$').hasMatch(value)) return value;
  return "'${value.replaceAll("'", "'\\''")}'";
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
      // Drain stdout and stderr CONCURRENTLY — reading them sequentially can
      // deadlock when a command fills the stderr pipe buffer before stdout
      // reaches EOF.
      await Future.wait([
        () async {
          await for (final data in session.stdout) {
            stdoutBuf.write(utf8.decode(data, allowMalformed: true));
          }
        }(),
        () async {
          await for (final data in session.stderr) {
            stderrBuf.write(utf8.decode(data, allowMalformed: true));
          }
        }(),
      ]);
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
        'echo "===CPU==="; grep "^cpu " /proc/stat; '
        'echo "===CORES==="; nproc 2>/dev/null || grep -c ^processor /proc/cpuinfo; '
        'echo "===PROC_COUNT==="; ps -e --no-headers 2>/dev/null | wc -l || ps aux | wc -l; '
        'echo "===SYSINFO==="; uname -srm; grep -E "^(PRETTY_NAME)=" /etc/os-release 2>/dev/null || true';
    final res = await exec(profile, cmd, timeout: const Duration(seconds: 30));
    return ServerStats.fromRaw(res.stdout);
  }

  Future<List<Pm2Process>> fetchPm2Processes(ServerProfile profile) async {
    try {
      const pm2Cmd = r'''
export PATH=$PATH:/usr/local/bin:/usr/bin:~/.nvm/versions/node/$(ls ~/.nvm/versions/node 2>/dev/null | tail -n 1)/bin:~/.bun/bin:~/.fnm/current/bin:~/.nvm/current/bin;
pm2 jlist 2>/dev/null || which pm2 >/dev/null 2>&1 && pm2 jlist || npx --no-install pm2 jlist 2>/dev/null
''';
      final res = await exec(
        profile,
        pm2Cmd,
        timeout: const Duration(seconds: 15),
      );
      final raw = res.stdout.trim();
      final start = raw.indexOf('[');
      final end = raw.lastIndexOf(']');
      if (start == -1 || end == -1 || end <= start) return [];
      final jsonStr = raw.substring(start, end + 1);
      final decoded = jsonDecode(jsonStr);
      if (decoded is! List) return [];
      return decoded.map((e) => Pm2Process.fromJson(e as Map<String, dynamic>)).toList();
    } catch (_) {
      return [];
    }
  }

  Future<SshResult> pm2Action(ServerProfile profile, String action, String target) async {
    const allowedActions = {'restart', 'stop', 'start', 'delete', 'reload', 'flush'};
    if (!allowedActions.contains(action)) {
      throw Exception('Unsupported PM2 action: $action');
    }
    const prefix = r'export PATH=$PATH:/usr/local/bin:/usr/bin:~/.nvm/versions/node/$(ls ~/.nvm/versions/node 2>/dev/null | tail -n 1)/bin:~/.bun/bin; ';
    return exec(profile, '$prefix pm2 $action ${_shq(target)} 2>&1',
        timeout: const Duration(seconds: 25));
  }

  Future<String> fetchPm2Logs(ServerProfile profile, String target, {int lines = 50}) async {
    try {
      const prefix = r'export PATH=$PATH:/usr/local/bin:/usr/bin:~/.nvm/versions/node/$(ls ~/.nvm/versions/node 2>/dev/null | tail -n 1)/bin:~/.bun/bin; ';
      final safeLines = lines.clamp(1, 500);
      final res = await exec(
        profile,
        '$prefix pm2 logs ${_shq(target)} --lines $safeLines --nostream 2>&1',
        timeout: const Duration(seconds: 15),
      );
      return res.stdout.trim().isEmpty ? res.stderr.trim() : res.stdout.trim();
    } catch (e) {
      return 'Error fetching logs: $e';
    }
  }

  Future<List<SystemdService>> fetchSystemdServices(ServerProfile profile) async {
    try {
      final res = await exec(
        profile,
        'systemctl list-units --type=service --all --no-legend --no-pager --plain 2>/dev/null',
        timeout: const Duration(seconds: 20),
      );
      final services = <SystemdService>[];
      for (final line in res.stdout.split('\n')) {
        final t = line.trim();
        if (t.contains('.service')) {
          services.add(SystemdService.fromLine(t));
        }
      }
      return services;
    } catch (_) {
      return [];
    }
  }

  Future<SshResult> systemdAction(ServerProfile profile, String action, String unit) async {
    const allowedActions = {'start', 'stop', 'restart', 'reload', 'enable', 'disable'};
    if (!allowedActions.contains(action)) {
      throw Exception('Unsupported systemctl action: $action');
    }
    final quoted = _shq(unit);
    return exec(
      profile,
      'sudo systemctl $action $quoted 2>&1 || systemctl $action $quoted 2>&1',
      timeout: const Duration(seconds: 25),
    );
  }

  Future<String> fetchSystemdStatus(ServerProfile profile, String unit) async {
    try {
      final res = await exec(
        profile,
        'systemctl status ${_shq(unit)} --no-pager -n 40 2>&1',
        timeout: const Duration(seconds: 15),
      );
      return res.stdout.trim().isEmpty ? res.stderr.trim() : res.stdout.trim();
    } catch (e) {
      return 'Error fetching service status: $e';
    }
  }

  Future<SshResult> dropCaches(ServerProfile profile) async {
    return exec(
      profile,
      'sudo sync && echo 3 | sudo tee /proc/sys/vm/drop_caches 2>&1 || (sync; echo 3 > /proc/sys/vm/drop_caches 2>&1)',
      timeout: const Duration(seconds: 15),
    );
  }

  Future<SshResult> cleanAptAndLogs(ServerProfile profile) async {
    return exec(
      profile,
      'sudo journalctl --vacuum-size=100M 2>&1; sudo apt-get clean 2>&1',
      timeout: const Duration(seconds: 25),
    );
  }

  Future<SshResult> nginxTestAndReload(ServerProfile profile) async {
    return exec(
      profile,
      'sudo nginx -t 2>&1 && sudo systemctl reload nginx 2>&1',
      timeout: const Duration(seconds: 15),
    );
  }

  Future<SshResult> restartAllPm2(ServerProfile profile) async {
    return exec(profile, 'pm2 restart all 2>&1', timeout: const Duration(seconds: 25));
  }

  Future<SshResult> rebootServer(ServerProfile profile) async {
    return exec(profile, 'sudo reboot 2>&1 || reboot 2>&1', timeout: const Duration(seconds: 10));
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
# Password arrives as the FIRST LINE OF STDIN (before the script body) so it
# can never break out of the shell command line as a quoted argument.
read -r VNC_PASS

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
        # < /dev/null: apt/dnf must never consume the script itself, which is
        # piped in on stdin ahead of them.
        apt-get update -y -qq < /dev/null
        apt-get install -y -qq $NEED_INSTALL curl dbus-x11 < /dev/null || apt-get install -y -qq tmux tigervnc-standalone-server openbox xterm < /dev/null
    else
        echo "==> [2/4] Dependencies already installed."
    fi
elif command -v dnf >/dev/null 2>&1; then
    dnf install -y -q tmux tigervnc-server xfce4-session < /dev/null || true
fi

echo "==> [3/4] Setting up persistent tmux..."
cat << 'EOF' > ~/.tmux.conf
set -g mouse on
set -g history-limit 20000
set -s escape-time 10
set -g default-terminal "screen-256color"
set -g status-style bg='#0b132b',fg='#64d2ff'
set -g status-left '[Node Pailot] '
EOF

echo "==> [4/4] Allocating safe isolated VNC display..."
DISP=10
while [ -e "/tmp/.X11-unix/X$DISP" ] || ss -tuln 2>/dev/null | grep -q ":$((5900 + DISP)) "; do
    DISP=$((DISP + 1))
done
PORT=$((5900 + DISP))
echo "==> Allocated isolated display :$DISP on port $PORT"

mkdir -p ~/.remotevps/vnc ~/.nodepailot/vnc
chmod 700 ~/.remotevps/vnc ~/.nodepailot/vnc
echo "$VNC_PASS" | vncpasswd -f > ~/.remotevps/vnc/passwd; cp ~/.remotevps/vnc/passwd ~/.nodepailot/vnc/passwd 2>/dev/null
chmod 600 ~/.remotevps/vnc/passwd ~/.nodepailot/vnc/passwd 2>/dev/null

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

    // `bash -s` reads the script from stdin; the script does `read -r
    // VNC_PASS` as its first statement, so we prepend the password line.
    // The password never appears on the command line (no quoting bugs, no
    // `ps`-visible plaintext, no injection).
    final session = await client.execute('bash -s');
    session.stdin.add(utf8.encode('$vncPassword\n$script'));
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
  final int swapTotalMb;
  final int swapUsedMb;
  final double diskUsedPercent;
  final String diskTotal;
  final String diskUsed;
  final String uptime;
  final double load1;
  final double load5;
  final double load15;
  final int cpuCores;
  final int processCount;
  final String osName;
  final String kernel;

  const ServerStats({
    required this.cpuPercent,
    required this.memTotalMb,
    required this.memUsedMb,
    this.swapTotalMb = 0,
    this.swapUsedMb = 0,
    required this.diskUsedPercent,
    required this.diskTotal,
    required this.diskUsed,
    required this.uptime,
    required this.load1,
    required this.load5,
    required this.load15,
    this.cpuCores = 1,
    this.processCount = 0,
    this.osName = 'Linux',
    this.kernel = '',
  });

  double get memPercent => memTotalMb > 0 ? (memUsedMb * 100 / memTotalMb) : 0;
  int get memFreeMb => memTotalMb - memUsedMb;
  double get swapPercent => swapTotalMb > 0 ? (swapUsedMb * 100 / swapTotalMb) : 0;

  String get loadStatus {
    if (cpuCores > 0 && load1 > cpuCores * 1.5) return 'Critical';
    if (cpuCores > 0 && load1 > cpuCores) return 'High';
    if (cpuCores > 0 && load1 > cpuCores * 0.7) return 'Moderate';
    return 'Normal';
  }

  String get loadTrend {
    if (load1 > load15 * 1.15) return 'Rising';
    if (load1 < load15 * 0.85) return 'Falling';
    return 'Stable';
  }

  factory ServerStats.fromRaw(String raw) {
    final sections = _parseSections(raw);

    final loadLine = (sections['LOAD'] ?? '').trim();
    final loadParts = loadLine.split(RegExp(r'\s+'));
    final load1 = double.tryParse(loadParts.isNotEmpty ? loadParts[0] : '') ?? 0.0;
    final load5 = double.tryParse(loadParts.length > 1 ? loadParts[1] : '') ?? 0.0;
    final load15 = double.tryParse(loadParts.length > 2 ? loadParts[2] : '') ?? 0.0;

    final coresLine = (sections['CORES'] ?? '').trim();
    final cpuCores = int.tryParse(coresLine.split(RegExp(r'\s+')).first) ?? 1;

    final procLine = (sections['PROC_COUNT'] ?? '').trim();
    final processCount = int.tryParse(procLine.split(RegExp(r'\s+')).first) ?? 0;

    var memTotalMb = 0;
    var memUsedMb = 0;
    var swapTotalMb = 0;
    var swapUsedMb = 0;
    for (final line in (sections['MEM'] ?? '').split('\n')) {
      final t = line.trim();
      if (t.startsWith('Mem:')) {
        final parts = t.split(RegExp(r'\s+'));
        if (parts.length > 1) memTotalMb = int.tryParse(parts[1]) ?? 0;
        if (parts.length > 2) memUsedMb = int.tryParse(parts[2]) ?? 0;
      } else if (t.startsWith('Swap:')) {
        final parts = t.split(RegExp(r'\s+'));
        if (parts.length > 1) swapTotalMb = int.tryParse(parts[1]) ?? 0;
        if (parts.length > 2) swapUsedMb = int.tryParse(parts[2]) ?? 0;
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

    var kernel = '';
    var osName = '';
    final sysLines = (sections['SYSINFO'] ?? '').split('\n');
    for (final line in sysLines) {
      final t = line.trim();
      if (t.startsWith('PRETTY_NAME=')) {
        osName = t.replaceFirst('PRETTY_NAME=', '').replaceAll('"', '').trim();
      } else if (kernel.isEmpty && t.isNotEmpty) {
        kernel = t;
      }
    }

    return ServerStats(
      cpuPercent: cpuPercent.clamp(0, 100),
      memTotalMb: memTotalMb,
      memUsedMb: memUsedMb,
      swapTotalMb: swapTotalMb,
      swapUsedMb: swapUsedMb,
      diskUsedPercent: diskPercent.clamp(0, 100),
      diskTotal: diskTotal,
      diskUsed: diskUsed,
      uptime: uptime.isEmpty ? 'unknown' : uptime,
      load1: load1,
      load5: load5,
      load15: load15,
      cpuCores: cpuCores > 0 ? cpuCores : 1,
      processCount: processCount,
      osName: osName.isEmpty ? 'Linux' : osName,
      kernel: kernel,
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

// ──────────────────────── PM2 Process Model ────────────────────────

class Pm2Process {
  final int pmId;
  final String name;
  final String status; // 'online', 'stopped', 'errored', 'launching'
  final double cpu;
  final int memoryBytes;
  final int uptimeMs;
  final int restarts;
  final String execMode;
  final int? pid;

  const Pm2Process({
    required this.pmId,
    required this.name,
    required this.status,
    required this.cpu,
    required this.memoryBytes,
    required this.uptimeMs,
    required this.restarts,
    required this.execMode,
    this.pid,
  });

  bool get isOnline => status == 'online';
  bool get isErrored => status == 'errored';
  bool get isStopped => status == 'stopped';
  int get memoryMb => (memoryBytes / (1024 * 1024)).round();

  String get formattedUptime {
    if (uptimeMs <= 0 || !isOnline) return '-';
    // pm2 reports `pm_uptime` as an ABSOLUTE epoch in MILLISECONDS
    // (e.g. 1794229082264), not as a duration. The old code treated it as
    // a duration, so the computed uptime was a huge negative number and
    // every process showed "-" instead of its real uptime.
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final startedMs = uptimeMs;
    // Guard against a bogus/zero value.
    if (startedMs > nowMs + 1000) return '-';
    final duration = Duration(milliseconds: nowMs - startedMs);
    if (duration.inDays > 0) {
      return '${duration.inDays}d ${duration.inHours % 24}h';
    }
    if (duration.inHours > 0) {
      return '${duration.inHours}h ${duration.inMinutes % 60}m';
    }
    if (duration.inMinutes > 0) {
      return '${duration.inMinutes}m';
    }
    return '${duration.inSeconds}s';
  }

  factory Pm2Process.fromJson(Map<String, dynamic> json) {
    final env = json['pm2_env'] as Map<String, dynamic>? ?? {};
    final monit = json['monit'] as Map<String, dynamic>? ?? {};

    // pm2 nests the process id under `pm2_env.pm_id` as well as at the top
    // level; read both so the id is always correct.
    final pmId = (json['pm_id'] as num?)?.toInt() ??
        (env['pm_id'] as num?)?.toInt() ??
        0;

    // `exec_mode` is reported as "fork_mode" / "cluster_mode", not "fork".
    final rawExecMode = env['exec_mode'] as String? ?? 'fork_mode';
    final execMode = rawExecMode.replaceAll('_mode', '');

    return Pm2Process(
      pmId: pmId,
      name: json['name'] as String? ?? env['name'] as String? ?? 'app',
      status: env['status'] as String? ?? 'unknown',
      cpu: (monit['cpu'] as num?)?.toDouble() ?? 0.0,
      memoryBytes: (monit['memory'] as num?)?.toInt() ?? 0,
      uptimeMs: (env['pm_uptime'] as num?)?.toInt() ?? 0,
      restarts: (env['restart_time'] as num?)?.toInt() ?? 0,
      execMode: execMode,
      pid: (json['pid'] as num?)?.toInt(),
    );
  }
}

// ──────────────────────── Systemd Service Model ────────────────────────

class SystemdService {
  final String unit;
  final String loadState;
  final String activeState;
  final String subState;
  final String description;

  const SystemdService({
    required this.unit,
    required this.loadState,
    required this.activeState,
    required this.subState,
    required this.description,
  });

  String get cleanName => unit.replaceAll('.service', '');
  bool get isRunning => activeState == 'active' && subState == 'running';
  bool get isFailed => activeState == 'failed' || subState == 'failed';
  bool get isInactive => activeState == 'inactive';

  bool get isCoreService {
    final l = cleanName.toLowerCase();
    return l.contains('nginx') ||
        l.contains('docker') ||
        l.contains('mysql') ||
        l.contains('mariadb') ||
        l.contains('postgres') ||
        l.contains('redis') ||
        l.contains('ssh') ||
        l.contains('cron') ||
        l.contains('ufw') ||
        l.contains('fail2ban') ||
        l.contains('php') ||
        l.contains('apache') ||
        l.contains('caddy') ||
        l.contains('vnc') ||
        l.contains('cloudflared');
  }

  factory SystemdService.fromLine(String line) {
    final match = RegExp(r'^(\S+\.service)\s+(\S+)\s+(\S+)\s+(\S+)\s*(.*)$').firstMatch(line.trim());
    if (match != null) {
      return SystemdService(
        unit: match.group(1)!,
        loadState: match.group(2)!,
        activeState: match.group(3)!,
        subState: match.group(4)!,
        description: match.group(5) ?? '',
      );
    }
    final parts = line.trim().split(RegExp(r'\s+'));
    return SystemdService(
      unit: parts.isNotEmpty ? parts[0] : line,
      loadState: parts.length > 1 ? parts[1] : '',
      activeState: parts.length > 2 ? parts[2] : '',
      subState: parts.length > 3 ? parts[3] : '',
      description: parts.length > 4 ? parts.sublist(4).join(' ') : '',
    );
  }
}
