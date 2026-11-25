// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

import 'package:node_pailot/features/vps/scroll_routing.dart';

/// REGRESSION: the terminal could not be scrolled at all on touch devices.
///
/// Root cause: the old routing gate treated the local buffer as scrollable
/// whenever `scrollController.position.maxScrollExtent > 0`. xterm 4.0's
/// TerminalView is an InfiniteScrollView whose ScrollPosition is created with
/// `applyContentDimensions(double.negativeInfinity, double.infinity)` — so
/// maxScrollExtent is ALWAYS +infinity, the gate was always true and the
/// remote tmux scroll path could never be reached from a touch drag.
void main() {
  group('terminalScrollRoute', () {
    test('tmux main-buffer drag → remote tmux history', () {
      expect(
        terminalScrollRoute(
            isAltBuffer: false, tmuxAvailable: true, wheelEncodable: true),
        TerminalScrollRoute.tmuxHistory,
      );
    });

    test('alt-buffer app with mouse reporting → wheel forward', () {
      expect(
        terminalScrollRoute(
            isAltBuffer: true, tmuxAvailable: true, wheelEncodable: true),
        TerminalScrollRoute.wheelForward,
      );
    });

    test('alt-buffer app WITHOUT mouse reporting → page keys (not tmux history)', () {
      // CORRECTED (v0.3.11): the old expectation (tmuxHistory) was the
      // OpenCode "[0/0]" freeze. While a fullscreen app runs, keystrokes go
      // to THAT app — the shell behind it is suspended, so PgUp cannot land
      // in a shell readline. And tmux keeps ZERO history for
      // alternate-screen panes (proven live on tmux 3.2a: copy-mode on an
      // alt pane reports history_size=0, scroll_position=0), so tmux
      // history scrolling can never work there. PageUp/PageDown keys are
      // the only signal the app itself understands.
      expect(
        terminalScrollRoute(
            isAltBuffer: true, tmuxAvailable: true, wheelEncodable: false),
        TerminalScrollRoute.pageKeys,
      );
      // Even without tmux, a fullscreen app scrolls by page keys.
      expect(
        terminalScrollRoute(
            isAltBuffer: true, tmuxAvailable: false, wheelEncodable: false),
        TerminalScrollRoute.pageKeys,
      );
    });

    test('no tmux on server → xterm native local scroll', () {
      expect(
        terminalScrollRoute(
            isAltBuffer: false, tmuxAvailable: false, wheelEncodable: false),
        TerminalScrollRoute.localNative,
      );
      expect(
        terminalScrollRoute(
            isAltBuffer: false, tmuxAvailable: false, wheelEncodable: true),
        TerminalScrollRoute.localNative,
      );
    });
  });

  testWidgets('xterm scroll extents make `maxScrollExtent > 0` an UNRELIABLE routing gate',
      (tester) async {
    // The old broken gate used `maxScrollExtent > 0` to decide local vs
    // remote. These assertions pin what the extents actually are, so nobody
    // re-introduces that gate thinking it is a reliable signal:
    //  - main buffer: finite extent, ZERO until the buffer holds history
    //    (a fresh tmux pane therefore looks "unscrollable" locally even
    //    though tmux owns a huge remote scrollback);
    //  - alt buffer (tmux itself): extent 0.
    final terminal = Terminal(maxLines: 5000);
    final scroll = ScrollController();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 600,
            child: TerminalView(
              terminal,
              scrollController: scroll,
              textStyle: const TerminalStyle(
                fontSize: 13,
                fontFamily: 'monospace',
                height: 1.25,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(scroll.hasClients, isTrue);
    // Fresh terminal: no local history → extent 0 → the old gate said
    // "remote owns it" — correct by luck, but meaningless as a signal.
    expect(scroll.position.maxScrollExtent, 0.0);

    // Fill the main buffer: extent grows, but this says NOTHING about tmux.
    terminal.write(List.generate(60, (i) => 'LINE$i\n').join());
    await tester.pump();
    expect(scroll.position.maxScrollExtent, greaterThan(0));
  });

  testWidgets('xterm 4.0 itself emits SGR button 68 for wheelUp (the ROOT CAUSE bug)',
      (tester) async {
    // DOCUMENTATION TEST — do NOT "fix" this by expecting 64.
    // xterm 4.0's TerminalMouseButton.wheelUp has id `64 + 4 = 68`. SGR 68 =
    // 64(wheel) | 4(SHIFT modifier), so tmux sees SHIFT+wheel-up and its
    // default WheelUpPane binding never matches → touch scrolling was dead.
    // The app must emit buttons 64/65 ITSELF (see terminal_tab.dart
    // _forwardWheelRemote) instead of going through terminal.mouseInput.
    final writes = <String>[];
    final terminal = Terminal(maxLines: 5000, onOutput: writes.add);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 600,
            child: TerminalView(terminal),
          ),
        ),
      ),
    );
    await tester.pump();
    terminal.write('\x1b[?1000h\x1b[?1006h'); // what tmux sends with mouse on
    await tester.pump();
    expect(terminal.mouseMode, MouseMode.upDownScroll);
    expect(terminal.mouseReportMode, MouseReportMode.sgr);

    writes.clear();
    terminal.mouseInput(
      TerminalMouseButton.wheelUp,
      TerminalMouseButtonState.down,
      const CellOffset(5, 10),
    );

    expect(writes.join(), contains('\x1b[<68;6;11M'),
        reason: 'xterm 4.0 encodes wheelUp as button 68 = shift+wheel for tmux');
  });

  testWidgets('with mouse reporting OFF the wheel is NOT encoded (fallback must kick in)',
      (tester) async {
    final writes = <String>[];
    final terminal = Terminal(maxLines: 5000, onOutput: writes.add);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 390,
            height: 600,
            child: TerminalView(terminal),
          ),
        ),
      ),
    );
    await tester.pump();

    writes.clear();
    final handled = terminal.mouseInput(
      TerminalMouseButton.wheelUp,
      TerminalMouseButtonState.down,
      const CellOffset(0, 0),
    );

    expect(handled, isFalse);
    expect(writes, isEmpty,
        reason: 'nothing may be emitted when the remote does not report mouse');
  });
}
