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

  /// Explicit disconnect (only called on user logout / remove server / app dispose)
  void disconnect(String profileId) {
    final conn = _clients.remove(profileId);
    conn?.client.close();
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
