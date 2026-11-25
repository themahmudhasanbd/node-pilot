import 'package:flutter_test/flutter_test.dart';

import 'package:node_pailot/features/vps/scroll_cache.dart';

/// Unit tests for the client-side fullscreen scrollback cache (v0.4.0).
/// Screens are simulated as small row lists; a chat TUI is modelled as a
/// content region plus a static 2-line chrome (input box + status bar).
void main() {
  group('ScrollCache stitching', () {
    test('first screen is held until a second frame identifies chrome', () {
      final c = ScrollCache();
      c.ingest(['a', 'b', 'c']);
      // Nothing committed yet: with one frame there is no way to know
      // which bottom lines are static chrome.
      expect(c.lines, isEmpty);
      c.ingest(['a', 'b', 'c', 'd']);
      expect(c.lines, ['a', 'b', 'c', 'd']);
      expect(c.hasHistory, isFalse);
    });

    test('streaming growth stitches by overlap, no duplicates', () {
      final c = ScrollCache();
      c.ingest(['m1', 'm2', 'm3', 'INPUT', 'STATUS']);
      // conversation grows by one line; chrome identical at the bottom
      c.ingest(['m2', 'm3', 'm4', 'INPUT', 'STATUS']);
      c.ingest(['m3', 'm4', 'm5', 'INPUT', 'STATUS']);
      expect(c.lines, ['m1', 'm2', 'm3', 'm4', 'm5']);
      expect(c.hasHistory, isTrue);
    });

    test('growth within one screen appends only the new lines', () {
      final c = ScrollCache();
      c.ingest(['a', 'b', 'INPUT', 'STATUS']);
      c.ingest(['a', 'b', 'c', 'INPUT', 'STATUS']);
      expect(c.lines, ['a', 'b', 'c']);
    });

    test('unchanged frame is ignored', () {
      final c = ScrollCache();
      c.ingest(['a', 'b', 'INPUT', 'STATUS']);
      c.ingest(['a', 'b', 'INPUT', 'STATUS']);
      c.ingest(['a', 'b', 'INPUT', 'STATUS']);
      // A fully static screen gives no chrome evidence, so nothing is
      // committed yet (v0.4.1: the first frame is held until a differing
      // frame identifies the chrome — v0.4.0 committed it whole and
      // polluted the transcript with the chrome lines).
      expect(c.lines, isEmpty);
      expect(c.hasHistory, isFalse);
      c.ingest(['a', 'b', 'c', 'INPUT', 'STATUS']);
      expect(c.lines, ['a', 'b', 'c']);
      expect(c.hasHistory, isFalse);
    });

    test('in-place repaint replaces the visible tail', () {
      final c = ScrollCache();
      c.ingest(['a', 'working.', 'z', 'INPUT', 'STATUS']);
      // a repaint that changes more than the region's last line is a
      // genuine in-place redraw, not a volatile status line
      c.ingest(['a', 'working..', 'y', 'INPUT', 'STATUS']);
      expect(c.lines, ['a', 'working..', 'y']);
    });

    test('chrome never enters the transcript while streaming', () {
      final c = ScrollCache();
      for (var i = 0; i < 6; i++) {
        c.ingest(['m$i', 'm${i + 1}', 'm${i + 2}', '> type here', 'ctrl+p commands']);
      }
      expect(c.lines, ['m0', 'm1', 'm2', 'm3', 'm4', 'm5', 'm6', 'm7']);
      expect(c.lines.any((l) => l.contains('type here')), isFalse);
      expect(c.lines.any((l) => l.contains('ctrl+p')), isFalse);
    });

    test('blank-only overlap does not fake a scroll', () {
      final c = ScrollCache();
      c.ingest(['a', '', '', 'INPUT', 'STATUS']);
      // repaint where only blank padding moved — must replace, not append
      c.ingest(['x', '', '', 'INPUT', 'STATUS']);
      expect(c.lines, ['x', '', '']);
    });

    test('cap drops the oldest lines but keeps the current screen', () {
      final c = ScrollCache(maxLines: 6);
      c.ingest(['m1', 'm2', 'm3', 'INPUT', 'STATUS']);
      c.ingest(['m2', 'm3', 'm4', 'INPUT', 'STATUS']);
      c.ingest(['m3', 'm4', 'm5', 'INPUT', 'STATUS']);
      c.ingest(['m4', 'm5', 'm6', 'INPUT', 'STATUS']);
      c.ingest(['m5', 'm6', 'm7', 'INPUT', 'STATUS']);
      expect(c.length, 6);
      expect(c.lines.last, 'm7');
      expect(c.lines.contains('m1'), isFalse);
    });

    test('clear resets everything', () {
      final c = ScrollCache();
      c.ingest(['a', 'b', 'INPUT', 'STATUS']);
      c.ingest(['b', 'c', 'INPUT', 'STATUS']);
      c.clear();
      expect(c.length, 0);
      expect(c.hasHistory, isFalse);
      c.ingest(['z', 'INPUT', 'STATUS']);
      c.ingest(['z', 'w', 'INPUT', 'STATUS']);
      expect(c.lines, ['z', 'w']);
    });

    test('trailing blank rows of the raw screen are ignored', () {
      final c = ScrollCache();
      c.ingest(['a', 'b', '', '', '']);
      c.ingest(['a', 'b', 'c', '', '']);
      expect(c.lines, ['a', 'b', 'c']);
    });
  });

  // OpenCode's real screen shape (v0.4.0 field failure, 2026-11-25):
  // above the static input chrome sits a LIVE status line ("Thinking...
  // 7.0s") that changes every second. It is not static, so the chrome
  // crop keeps it as the content region's last line — and in v0.4.0 its
  // constant mutation broke the exact-match overlap stitch on every
  // scroll, so the transcript never grew and touch scroll stayed dead.
  group('ScrollCache with a volatile status line (OpenCode shape)', () {
    List<String> frame(List<String> content, String timer) => [
          ...content,
          timer,
          'INPUT',
          'HINT',
        ];

    test('scrolling stitches even while the status line ticks', () {
      final c = ScrollCache();
      c.ingest(frame(['C1', 'C2', 'C3', 'C4', 'C5'], 'Thinking 1s'));
      c.ingest(frame(['C1', 'C2', 'C3', 'C4', 'C5'], 'Thinking 2s'));
      c.ingest(frame(['C2', 'C3', 'C4', 'C5', 'C6'], 'Thinking 3s'));
      c.ingest(frame(['C3', 'C4', 'C5', 'C6', 'C7'], 'Thinking 4s'));
      expect(c.lines, ['C1', 'C2', 'C3', 'C4', 'C5', 'C6', 'C7']);
      expect(c.hasHistory, isTrue);
    });

    test('the volatile status line never enters the transcript', () {
      final c = ScrollCache();
      c.ingest(frame(['C1', 'C2', 'C3'], 'Thinking 1s'));
      c.ingest(frame(['C1', 'C2', 'C3'], 'Thinking 2s'));
      c.ingest(frame(['C2', 'C3', 'C4'], 'Thinking 3s'));
      expect(c.lines, ['C1', 'C2', 'C3', 'C4']);
      expect(c.lines.any((l) => l.startsWith('Thinking')), isFalse);
    });

    test('a line captured mid-typing is completed by a later frame', () {
      final c = ScrollCache();
      c.ingest(['m1', 'm2', 'Hello wor', 'INPUT', 'STATUS']);
      c.ingest(['m1', 'm2', 'Hello wor', 'INPUT', 'STATUS']);
      // the view scrolls: the partial line moves up, completed
      c.ingest(['m2', 'Hello world', 'm3', 'INPUT', 'STATUS']);
      expect(c.lines, ['m1', 'm2', 'Hello world', 'm3']);
    });

    test('multi-line scroll bursts stitch without losing lines', () {
      final c = ScrollCache();
      c.ingest(frame(['C1', 'C2', 'C3', 'C4', 'C5'], 'Thinking 1s'));
      c.ingest(frame(['C1', 'C2', 'C3', 'C4', 'C5'], 'Thinking 2s'));
      c.ingest(frame(['C4', 'C5', 'C6', 'C7', 'C8'], 'Thinking 5s'));
      expect(c.lines, ['C1', 'C2', 'C3', 'C4', 'C5', 'C6', 'C7', 'C8']);
    });
  });

  // v0.5.0: on open, the transcript is seeded from the server's tmux
  // scrollback (capture-pane) so the full history is on the phone from
  // the first second; snapshot stitching continues on top of the seed.
  group('ScrollCache seeding (v0.5.0)', () {
    test('seed loads the captured history immediately', () {
      final c = ScrollCache();
      c.seed(['boot', 'cmd1', 'out1', 'cmd2', 'out2', 'PROMPT']);
      expect(c.lines, ['boot', 'cmd1', 'out1', 'cmd2', 'out2', 'PROMPT']);
      expect(c.hasHistory, isTrue);
    });

    test('seed trims trailing blank lines and respects the cap', () {
      final c = ScrollCache(maxLines: 3);
      c.seed(['a', 'b', 'c', 'd', '', '']);
      expect(c.lines, ['b', 'c', 'd']);
    });

    test('re-snapshotting the seeded screen does not duplicate it', () {
      final c = ScrollCache();
      c.seed(['boot', 'cmd output', 'PROMPT']);
      // the same screen is recorded twice (identical frames are held),
      // then the view grows by one line
      c.ingest(['boot', 'cmd output', 'PROMPT']);
      c.ingest(['boot', 'cmd output', 'PROMPT']);
      c.ingest(['cmd output', 'PROMPT', 'new line']);
      expect(c.lines, ['boot', 'cmd output', 'PROMPT', 'new line']);
    });

    test('a fullscreen app screen appends on top of the shell seed', () {
      final c = ScrollCache();
      c.seed(['shell cmd', 'shell out', 'PROMPT']);
      c.ingest(['app line 1', 'app line 2', 'INPUT', 'STATUS']);
      c.ingest(['app line 1', 'app line 2', 'app line 3', 'INPUT', 'STATUS']);
      expect(c.lines, [
        'shell cmd',
        'shell out',
        'PROMPT',
        'app line 1',
        'app line 2',
        'app line 3',
      ]);
    });
  });
}
