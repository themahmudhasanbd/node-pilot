// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:node_pailot/data/services/ssh_service.dart';

/// Regression test for the PM2 process list.
///
/// The parser read `pm_uptime` as a DURATION, but pm2 reports it as an
/// ABSOLUTE epoch in milliseconds — so every process showed "-" instead of
/// its real uptime and the list looked broken.
void main() {
  group('Pm2Process parsing', () {
    test('reads pm_uptime as an absolute epoch (not a duration)', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final startedMs = nowMs - 3 * 24 * 3600 * 1000; // 3 days ago

      final proc = Pm2Process.fromJson({
        'pid': 7070,
        'name': 'thunder-shield-web',
        'pm2_env': {
          'name': 'thunder-shield-web',
          'status': 'online',
          'pm_uptime': startedMs,
          'restart_time': 3,
          'exec_mode': 'fork_mode',
          'pm_id': 0,
        },
        'monit': {'cpu': 0.2, 'memory': 10596352},
      });

      expect(proc.name, 'thunder-shield-web');
      expect(proc.status, 'online');
      expect(proc.isOnline, isTrue);
      expect(proc.pid, 7070);
      expect(proc.pmId, 0);
      expect(proc.restarts, 3);
      expect(proc.execMode, 'fork', reason: 'pm2 reports "fork_mode"');
      expect(proc.memoryMb, greaterThan(0));

      // The uptime must be a real duration, not a negative number.
      expect(proc.formattedUptime, isNot('-'));
      expect(proc.formattedUptime, contains('d'));
    });

    test('a process started just now shows seconds, not "-"', () {
      final nowMs = DateTime.now().millisecondsSinceEpoch;
      final proc = Pm2Process.fromJson({
        'pid': 1,
        'name': 'fresh',
        'pm2_env': {
          'status': 'online',
          'pm_uptime': nowMs - 5000,
          'exec_mode': 'fork_mode',
        },
        'monit': {'cpu': 0, 'memory': 1024},
      });
      expect(proc.formattedUptime, isNot('-'));
      expect(proc.formattedUptime, endsWith('s'));
    });

    test('cluster mode is detected', () {
      final proc = Pm2Process.fromJson({
        'name': 'cluster-app',
        'pm2_env': {'status': 'online', 'exec_mode': 'cluster_mode'},
      });
      expect(proc.execMode, 'cluster');
    });

    test('stopped / errored states are detected', () {
      final stopped = Pm2Process.fromJson({
        'name': 'x',
        'pm2_env': {'status': 'stopped', 'exec_mode': 'fork_mode'},
      });
      expect(stopped.isStopped, isTrue);
      expect(stopped.isOnline, isFalse);

      final errored = Pm2Process.fromJson({
        'name': 'y',
        'pm2_env': {'status': 'errored', 'exec_mode': 'fork_mode'},
      });
      expect(errored.isErrored, isTrue);
    });
  });
}
