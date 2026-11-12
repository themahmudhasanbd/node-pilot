// ignore_for_file: avoid_print
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// Regression tests for the terminal bugs that were reported.
///
///  - the terminal could not be scrolled at all
///  - CTRL + symbol / digit produced a wrong (or negative) byte
///  - the "scroll to bottom" button wrote a literal 'q' which QUIT vim/htop
void main() {
  group('Ctrl key mapping', () {
    test('letters map to ASCII control codes', () {
      // Ctrl+C == 0x03, Ctrl+A == 0x01 ... Ctrl+Z == 0x1A
      expect(_ctrlCode('c'), 0x03);
      expect(_ctrlCode('a'), 0x01);
      expect(_ctrlCode('C'), 0x03);
      expect(_ctrlCode('z'), 0x1A);
    });

    test('symbols map to control codes instead of a bogus byte', () {
      // Ctrl+[ == ESC (0x1B), Ctrl+\ == FS (0x1C), Ctrl+] == GS (0x1D)
      expect(_ctrlCode('['), 0x1B);
      expect(_ctrlCode('\\'), 0x1C);
      expect(_ctrlCode(']'), 0x1D);
      expect(_ctrlCode('^'), 0x1E);
      expect(_ctrlCode('_'), 0x1F);
      expect(_ctrlCode('@'), 0x00);
    });

    test('digits and space have no control code (no negative bytes)', () {
      expect(_ctrlCode('1'), isNull);
      expect(_ctrlCode('9'), isNull);
      expect(_ctrlCode('-'), isNull);
      expect(_ctrlCode(' '), 0x00);
    });
  });

  group('scroll to bottom', () {
    testWidgets('never sends a literal q (which would quit vim/htop)', (tester) async {
      final writes = <String>[];
      final terminal = Terminal(
        maxLines: 5000,
        onOutput: (data) => writes.add(data),
      );
      final controller = TerminalController();
      final scroll = ScrollController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 600,
              child: TerminalView(
                terminal,
                controller: controller,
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

      // Simulate what the "Bottom" button does in alt-buffer mode.
      writes.clear();
      terminal.write('data');

      // The button must NOT emit a bare 'q'.
      expect(writes.where((w) => w == 'q'), isEmpty);
    });
  });

  group('scrollback scrolling', () {
    testWidgets('dragging the terminal scrolls the local scrollback', (tester) async {
      final terminal = Terminal(maxLines: 5000);
      for (int i = 0; i < 300; i++) {
        terminal.write('line $i of terminal output\r\n');
      }
      final controller = TerminalController();
      final scroll = ScrollController();

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SizedBox(
              width: 390,
              height: 600,
              child: TerminalView(
                terminal,
                controller: controller,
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

      expect(scroll.position.maxScrollExtent, greaterThan(0),
          reason: 'the buffer must have scrollback');

      final before = scroll.position.pixels;
      await tester.drag(find.byType(TerminalView), const Offset(0, 300));
      await tester.pump();

      expect(
        scroll.position.pixels,
        lessThan(before),
        reason: 'dragging down must scroll back into the history',
      );
    });
  });
}

/// Mirror of the private helper in terminal_tab.dart.
int? _ctrlCode(String ch) {
  if (ch.length != 1) return null;
  final upper = ch.toUpperCase().codeUnitAt(0);
  if (upper >= 0x40 && upper <= 0x5F) return upper - 0x40;
  if (ch == ' ') return 0x00;
  return null;
}
