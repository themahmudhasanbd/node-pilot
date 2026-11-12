import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

void main() {
  testWidgets('REPRO 2: soft-keyboard insert path (onOutput only?)', (tester) async {
    final writes = <String>[];
    final terminal = Terminal(maxLines: 5000, onOutput: (d) => writes.add('OUT:${d.codeUnits}'));
    final ctrl = TerminalController();
    final fn = FocusNode();

    await tester.pumpWidget(MaterialApp(home: Scaffold(body: SizedBox(
      width: 390, height: 600,
      child: TerminalView(terminal, controller: ctrl, focusNode: fn,
        textStyle: const TerminalStyle(fontSize: 13, fontFamily: 'monospace', height: 1.25)),
    ))));
    await tester.pump();
    fn.requestFocus();
    await tester.pump();

    // hardware key WITHOUT app's onKeyEvent override:
    await tester.sendKeyEvent(LogicalKeyboardKey.keyA);
    await tester.pump();
    debugPrint('HW-KEY-A (no override): $writes');

    writes.clear();
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    debugPrint('HW-ENTER (no override): $writes');

    // Now simulate SOFT keyboard text insertion via the hidden TextEdit
    writes.clear();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    debugPrint('SOFT-ENTER: $writes');
  }, timeout: const Timeout(Duration(seconds: 60)));
}
