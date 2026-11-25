import 'package:flutter_test/flutter_test.dart';
import 'package:xterm/xterm.dart';

/// Guards the exact buffer-read path _scheduleSnapshot uses in
/// terminal_tab.dart (v0.4.0): if xterm's alt-buffer getText ever
/// returned something else, the ScrollCache would starve and touch
/// scroll would look dead even with perfect stitching.
void main() {
  test('alt-buffer screen text extraction matches _scheduleSnapshot', () {
    final terminal = Terminal(maxLines: 100);
    terminal.resize(20, 5);
    terminal.write('main shell\r\n');
    terminal.write('\x1b[?1049h'); // enter alternate buffer
    terminal.write('L1\r\nL2\r\nL3\r\nINPUT\r\nHINT');

    expect(terminal.isUsingAltBuffer, isTrue);

    // — verbatim copy of the extraction in _scheduleSnapshot —
    final buffer = terminal.buffer;
    final rows = buffer.lines.length;
    final width = terminal.viewWidth;
    expect(rows, 5);
    expect(width, 20);
    final text = buffer.getText(
      BufferRangeLine(
        const CellOffset(0, 0),
        CellOffset(width - 1, rows - 1),
      ),
    );
    final lines = text.split('\n').map((l) => l.trimRight()).toList();
    // — end verbatim copy —

    expect(lines, ['L1', 'L2', 'L3', 'INPUT', 'HINT']);
  });
}
