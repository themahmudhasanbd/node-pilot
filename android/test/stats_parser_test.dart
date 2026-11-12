// ignore_for_file: avoid_print
import 'package:flutter_test/flutter_test.dart';
import 'package:node_pailot/data/services/ssh_service.dart';
import 'dart:io';

void main() {
  test('ServerStats parses real uptime output', () async {
    // Run the same commands the app would run on the VPS, on this machine
    final result = await Process.run('bash', ['-c', '''
echo "===UPTIME==="; uptime;
echo "===LOAD==="; cat /proc/loadavg;
echo "===MEM==="; free -m;
echo "===DISK==="; df -h / 2>/dev/null | tail -1;
echo "===CPU==="; grep "^cpu " /proc/stat
''']);
    final stats = ServerStats.fromRaw(result.stdout as String);

    print('Uptime:      ${stats.uptime}');
    print('CPU:         ${stats.cpuPercent.toStringAsFixed(1)}%');
    print('RAM:         ${stats.memUsedMb} / ${stats.memTotalMb} MB (${stats.memPercent.toStringAsFixed(1)}%)');
    print('Disk /:      ${stats.diskUsed} / ${stats.diskTotal} (${stats.diskUsedPercent}%)');
    print('Load 1/5/15: ${stats.load1} / ${stats.load5} / ${stats.load15}');

    expect(stats.uptime, isNotEmpty);
    expect(stats.memTotalMb, greaterThan(0));
    expect(stats.diskUsedPercent, greaterThan(0));
    expect(stats.diskUsedPercent, lessThanOrEqualTo(100));
    expect(stats.cpuPercent, inExclusiveRange(0, 100));
    expect(stats.load1, isNonNegative);
  });
}
