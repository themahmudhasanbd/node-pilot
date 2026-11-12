import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

void main() {
  testWidgets('REPRO: does xterm double-write Enter (onOutput + onKeyEvent)?', (tester) async {
    final writes = <String>[];
    final terminal = Terminal(
      maxLines: 5000,
      onOutput: (data) { writes.add('OUT:$data'); },
    );
    final ctrl = TerminalController();
    final fn = FocusNode();

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
      width: 390, height: 600,
      child: TerminalView(
        terminal, controller: ctrl, focusNode: fn,
        // EXACT app's onKeyEvent:
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent) {
            if (event.logicalKey == LogicalKeyboardKey.enter) {
              writes.add('KEY:enter');
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.backspace) {
              writes.add('KEY:bksp');
              return KeyEventResult.handled;
            }
          }
          return KeyEventResult.ignored;
        },
        textStyle: const TerminalStyle(fontSize: 13, fontFamily: 'monospace', height: 1.25),
      )),
    )));
    await tester.pump();

    fn.requestFocus();
    await tester.pump();

    // simulate hardware Enter keypress
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    debugPrint('AFTER ENTER: $writes');

    // simulate hardware 'a'
    writes.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    debugPrint('AFTER A: $writes');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
