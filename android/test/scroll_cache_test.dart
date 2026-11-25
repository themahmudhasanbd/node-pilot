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
      // A fully static screen gives no chrome evidence, so the first
      // frame is committed whole (documented v1 wart) — but duplicates
      // never accumulate and there is no scrollable history.
      expect(c.lines, ['a', 'b', 'INPUT', 'STATUS']);
      expect(c.hasHistory, isFalse);
    });

    test('in-place repaint replaces the visible tail (spinner case)', () {
      final c = ScrollCache();
      c.ingest(['a', 'b', 'working.', 'INPUT', 'STATUS']);
      c.ingest(['a', 'b', 'working..', 'INPUT', 'STATUS']);
      expect(c.lines, ['a', 'b', 'working..']);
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
}
