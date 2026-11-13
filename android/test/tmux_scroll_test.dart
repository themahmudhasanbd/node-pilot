// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';

/// End-to-end verification of the tmux scrollback + keyboard fix.
///
/// The app always runs the shell inside tmux, and tmux OWNS the real
/// scrollback. Scrolling therefore has to be done by tmux itself, and the
/// only reliable way is to inject the terminal's SGR mouse-wheel sequence
/// into the SSH PTY:
///
///   wheel up   -> ESC [ < 64 ; x ; y M
///   wheel down -> ESC [ < 65 ; x ; y M
///
/// tmux (with `mouse on`, which the app sets) parses that and runs its own
/// bindings: `WheelUpPane -> copy-mode -e` and, once in copy-mode,
/// `WheelUpPane -> send-keys -X -N 5 scroll-up`. The `-e` flag makes tmux
/// leave copy-mode again when the bottom of the history is reached.
///
/// This test drives a real tmux server exactly like the app does and asserts
/// the whole sequence: the history scrolls, copy-mode is dropped at the
/// bottom, and typing still reaches the shell afterwards.
///
/// The earlier approach (prefix+[ followed by `send-keys -X` over a separate
/// SSH exec) was racy and left the pane stuck in copy-mode, where every
/// keystroke was swallowed — the keyboard looked completely dead.
void main() {
  test('tmux wheel scroll shows history AND the keyboard keeps working', () {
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

    // The harness is a raw Dart string: the shell code is full of `$`.
    final driver = File('/tmp/rvps_tmux_driver.py');
    driver.writeAsStringSync(r'''
import os, pty, time, select, subprocess
session = "__SESSION__"

def tmux(*a):
    return subprocess.run(["tmux"] + list(a), capture_output=True, text=True, timeout=10).stdout.strip()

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
            try:
                b += os.read(fd, 65536)
            except OSError:
                break
    return b

drain(1.5)

def mode():
    return tmux("display", "-p", "-t", session + ".0", "#{pane_in_mode}")

def pos():
    return tmux("display", "-p", "-t", session + ".0", "#{scroll_position}")

print("START_MODE=" + mode())
print("START_POS=" + pos())

# --- wheel up: the app writes ESC [ < 64 ; x ; y M per notch ---
for _ in range(3):
    os.write(fd, b"\x1b[<64;10;10M")
    drain(0.8)
print("AFTER_UP_MODE=" + mode())
print("AFTER_UP_POS=" + pos())

# --- wheel down past the bottom: copy-mode must be dropped again ---
for _ in range(8):
    os.write(fd, b"\x1b[<65;10;10M")
    drain(0.6)
print("AFTER_DOWN_MODE=" + mode())

# --- the shell must receive keystrokes again ---
os.write(fd, b"echo KBDOK123\r")
time.sleep(1.5)
drain(1.0)
pane = tmux("capture-pane", "-p", "-t", session + ".0")
print("TYPED_OK=" + ("1" if "KBDOK123" in pane else "0"))

os.kill(pid, 9)
'''.replaceAll('__SESSION__', session));

    String out = '';
    try {
      out = Process.runSync('/bin/sh', ['-c', 'python3 /tmp/rvps_tmux_driver.py'])
          .stdout
          .toString();
    } catch (_) {}
    print(out.trim());

    String field(String name) {
      final m = RegExp('$name=(\\S*)').firstMatch(out);
      return m?.group(1) ?? '';
    }

    // 0. starts at the live prompt
    expect(field('START_MODE'), '0', reason: 'must start outside copy-mode');
    expect(int.tryParse(field('START_POS')) ?? 0, 0,
        reason: 'must start at the bottom of the history');

    // 1. wheel up enters copy-mode and really scrolls the history
    expect(field('AFTER_UP_MODE'), '1',
        reason: 'wheel-up must enter tmux copy-mode so the history is readable');
    expect(int.tryParse(field('AFTER_UP_POS')) ?? 0, greaterThan(0),
        reason: 'the tmux scrollback must have moved (the bug was that it never did)');

    // 2. wheel down to the bottom leaves copy-mode again (tmux's `-e`)
    expect(field('AFTER_DOWN_MODE'), '0',
        reason: 'copy-mode must be dropped when the bottom of the history is '
            'reached, otherwise the pane never returns to the live prompt');

    // 3. the keyboard works again
    expect(field('TYPED_OK'), '1',
        reason: 'typed text must reach the shell after scrolling');

    driver.deleteSync();
    sh('tmux kill-session -t $session 2>/dev/null');
    f.deleteSync();
  }, timeout: const Timeout(Duration(seconds: 120)));
}
