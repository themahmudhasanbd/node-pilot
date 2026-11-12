// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end verification of the tmux scrollback fix.
///
/// The app always runs the shell inside tmux, and tmux OWNS the real
/// scrollback. Two tmux 3.2 quirks were found by live reproduction:
///
///   1. `tmux copy-mode` (the COMMAND) never initialises the scroll region,
///      so `scroll-up` does nothing — `scroll_position` stays 0.
///   2. `send-keys -X scroll-up` WITHOUT the `-N` repeat count also does
///      nothing. tmux's own `WheelUpPane` binding uses
///      `send-keys -X -N 5 scroll-up` — with `-N` it works.
///
/// This test drives a real tmux server exactly like the app does and asserts
/// the scroll position really moves.
void main() {
  test('tmux scroll-up -N really scrolls the remote history', () {
    const session = 'rvps_tmux_scroll_test';

    void sh(String cmd) {
      Process.runSync('/bin/sh', ['-c', cmd]);
    }

    sh('tmux kill-session -t $session 2>/dev/null');
    sh('tmux new-session -d -s $session -x 80 -y 24');
    sh('tmux set -g mouse on');

    // Produce a known scrollback.
    final f = File('/tmp/rvps_tmux_scroll_history.txt');
    f.writeAsStringSync(List.generate(80, (i) => 'SCROLLLINE$i').join('\n'));
    sh("tmux send-keys -t $session 'cat /tmp/rvps_tmux_scroll_history.txt' Enter");
    sleep(const Duration(seconds: 2));

    int scrollPosition() {
      final r = Process.runSync(
        '/bin/sh',
        ['-c', "tmux display -p -t $session.0 '#{scroll_position}'"],
      );
      return int.tryParse(r.stdout.toString().trim()) ?? 0;
    }

    expect(scrollPosition(), 0, reason: 'must start at the live prompt');

    // EXACT sequence the app performs:
    //  1. write the prefix+[ key to the SSH PTY  -> enters copy-mode
    //  2. run  tmux send-keys -X -N <n> scroll-up  over SSH
    //
    // Step 1 needs a REAL attached client (the app's SSH PTY is the tmux
    // client), so drive it through a python PTY harness.
    final driver = File('/tmp/rvps_tmux_driver.py');
    driver.writeAsStringSync('''
import os, pty, time, select
session = "$session"
pid, fd = pty.fork()
if pid == 0:
    os.environ["TERM"] = "xterm-256color"
    os.execvp("tmux", ["tmux", "attach", "-t", session])
time.sleep(2.5)
os.set_blocking(fd, False)
def drain(d=0.6):
    b = b""
    t0 = time.time()
    while time.time() - t0 < d:
        r, _, _ = select.select([fd], [], [], 0.2)
        if r:
            try: b += os.read(fd, 65536)
            except OSError: break
    return b
drain(1.5)
os.write(fd, b"\x02[")          # prefix + [  -> copy-mode
drain(1.0)
os.system(f"tmux send-keys -t {session}.0 -X -N 5 scroll-up 2>/dev/null")
drain(1.0)
print("UP=" + os.popen(f"tmux display -p -t {session}.0 \'#{{scroll_position}}\'").read().strip())
os.write(fd, b"\x1b")
time.sleep(0.3)
os.kill(pid, 9)
''');

    final out = Process.runSync('/bin/sh', ['-c', 'python3 /tmp/rvps_tmux_driver.py']);
    final lines = out.stdout.toString();
    print(lines.trim());

    final upMatch = RegExp(r'UP=(\d+)').firstMatch(lines);
    expect(upMatch, isNotNull, reason: 'driver must report the scroll position');
    final up = int.parse(upMatch!.group(1)!);
    expect(up, greaterThan(0),
        reason: 'the tmux scrollback must have moved (the bug was that it never did)');

    driver.deleteSync();
    sh('tmux kill-session -t $session 2>/dev/null');
    f.deleteSync();
  }, timeout: const Timeout(Duration(seconds: 90)));
}
