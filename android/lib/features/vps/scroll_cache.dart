/// Client-side scrollback cache for fullscreen (alternate-buffer) apps.
///
/// WHY: a fullscreen app (OpenCode, vim, less, htop) owns its scrollback —
/// the transcript exists only in that app's memory on the server. tmux
/// keeps ZERO history for alternate-screen panes, and whether the app
/// reacts to wheel events or PageUp/PageDown keys is different for every
/// app, so every server-signal approach eventually fails on some app
/// (v0.3.10 copy-mode "[0/0]" freeze, v0.3.11 page-keys ignored by
/// OpenCode).
///
/// This cache removes the server from the scrolling equation entirely:
/// while the user watches the terminal, every screen the app paints is
/// snapshotted locally and consecutive snapshots are stitched into one
/// continuous transcript (like frames of a film). Scrolling then replays
/// the LOCAL transcript with native flick scrolling — identical behaviour
/// for every app, no server round-trip, works even while the network is
/// down.
///
/// v0.4.1 — the OpenCode field failure: OpenCode paints a LIVE status
/// line ("Thinking... 7.0s") directly above its input box. It is not
/// static, so the chrome crop keeps it as the content region's last
/// line, and it changes every second. Two consequences, both fixed here:
///  1. The line is PINNED — when the content above scrolls, it stays on
///     the region's last row, so an exact suffix/prefix overlap between
///     consecutive screens never matches (the pinned line pairs with a
///     content line) and v0.4.0 fell back to replace-tail forever: the
///     transcript never grew and touch scroll stayed dead. The cache now
///     LEARNS the volatile bottom line (two regions identical except
///     their last line) and excludes it from stitching entirely.
///  2. The overlap search tolerates a single mismatch on its LAST
///     compared pair — that pair always involves the screen's bottom
///     line, which is exactly the line a streaming app is still writing.
///     If the newer version of that line extends the older one (a line
///     captured mid-typing, now complete), the transcript tail is
///     repaired in place instead of keeping the truncated copy.
///
/// v0.5.0 — seeding: the transcript no longer starts empty. On open,
/// the tab seeds the cache from the server's tmux scrollback
/// (`capture-pane -p -J -S -5000`, which returns the full shell history
/// even while a fullscreen app is running — verified on tmux 3.2a), so
/// the phone holds the terminal's whole history from the first second.
/// Snapshot stitching then appends fullscreen-app screens on top of the
/// seed, and capture refreshes keep the shell portion in sync.
///
/// Limits (inherent to the technique): a fullscreen app's own transcript
/// only exists for the time it was displayed while the cache was
/// recording; the view is read-only (typing returns to the live screen).
class ScrollCache {
  ScrollCache({this.maxLines = 5000});

  /// Hard cap on retained transcript lines (oldest are dropped).
  final int maxLines;

  final List<String> _lines = <String>[];

  /// Last ingested content region (chrome cropped, volatile line dropped).
  List<String> _screen = <String>[];

  /// Last raw screen (before cropping), for chrome detection.
  List<String> _rawScreen = <String>[];

  /// The very first frame is held back uncommitted: chrome (input box /
  /// status bar) can only be identified by comparing TWO frames — the
  /// bottom lines that stay identical while content above them changes.
  /// Identical frames carry no such evidence, so the hold continues
  /// until a differing frame arrives.
  List<String>? _pendingRaw;

  /// True once a volatile bottom line has been identified (see class
  /// doc): the region's last line changes while everything above it is
  /// identical, i.e. it is a pinned status line, not content.
  bool _volatileBottom = false;

  /// The stitched transcript, oldest first.
  List<String> get lines => List<String>.unmodifiable(_lines);

  int get length => _lines.length;

  /// True once the transcript holds more than the currently visible
  /// screen — i.e. there is something to scroll back to.
  bool get hasHistory => _lines.length > _screen.length;

  void clear() {
    _lines.clear();
    _screen = <String>[];
    _rawScreen = <String>[];
    _pendingRaw = null;
    _volatileBottom = false;
  }

  /// Replace the transcript with history captured from the server
  /// (tmux capture-pane), v0.5.0. Stitch state resets: the next
  /// snapshotted region is stitched against the seed's tail (see
  /// _ingestRegion), so the screen that was visible at capture time is
  /// not duplicated when recording continues.
  void seed(List<String> captured) {
    clear();
    final lines = List<String>.of(captured);
    while (lines.isNotEmpty && lines.last.trim().isEmpty) {
      lines.removeLast();
    }
    _lines.addAll(lines);
    _cap();
  }

  /// Ingest one raw snapshot of the alternate buffer: one string per
  /// terminal row, top first (trailing spaces already trimmed by caller
  /// is fine but not required).
  void ingest(List<String> rawRows) {
    final screen = List<String>.of(rawRows);
    while (screen.isNotEmpty && screen.last.trim().isEmpty) {
      screen.removeLast();
    }
    if (screen.isEmpty) return;

    // First frames: hold until a DIFFERING frame makes chrome (and a
    // possible volatile status line) identifiable.
    if (_pendingRaw != null) {
      final first = _pendingRaw!;
      if (_listEquals(first, screen)) {
        _pendingRaw = screen; // still no evidence — keep holding
        return;
      }
      _pendingRaw = null;
      final shared = _commonSuffix(first, screen);
      _rawScreen = screen;
      var firstRegion = shared > 0
          ? first.sublist(0, first.length - shared)
          : List<String>.of(first);
      var region = shared > 0
          ? screen.sublist(0, screen.length - shared)
          : List<String>.of(screen);
      if (_isVolatilePair(firstRegion, region)) {
        _volatileBottom = true;
        firstRegion = firstRegion.sublist(0, firstRegion.length - 1);
        region = region.sublist(0, region.length - 1);
      }
      if (firstRegion.isNotEmpty) _ingestRegion(firstRegion);
      if (region.isNotEmpty) _ingestRegion(region);
      return;
    }
    if (_screen.isEmpty && _rawScreen.isEmpty) {
      _pendingRaw = screen;
      return;
    }

    // Chrome crop: the longest common suffix with the previous raw
    // screen is the app's static bottom chrome (input box, status bar)
    // — it does not move when the content above it scrolls, so it must
    // not enter the transcript (it would repeat on every frame).
    var crop = 0;
    if (_rawScreen.isNotEmpty) {
      crop = _commonSuffix(_rawScreen, screen);
      if (_listEquals(_rawScreen, screen)) crop = 0;
    }
    _rawScreen = screen;

    var region =
        crop > 0 ? screen.sublist(0, screen.length - crop) : List<String>.of(screen);
    if (region.isEmpty) return;

    // Volatile bottom line: learn it the first time the region changes
    // ONLY in its last line, then exclude that line from stitching (it
    // is pinned — pairing it against scrolled content corrupts every
    // overlap). If the line already reached the transcript tail (it was
    // committed before the pattern was seen), remove that one copy.
    if (!_volatileBottom && _isVolatilePair(_screen, region)) {
      _volatileBottom = true;
      if (_lines.isNotEmpty &&
          _screen.isNotEmpty &&
          _lines.last == _screen.last) {
        _lines.removeLast();
      }
      if (_screen.isNotEmpty) {
        _screen = _screen.sublist(0, _screen.length - 1);
      }
    }
    if (_volatileBottom) {
      region = region.sublist(0, region.length - 1);
      if (region.isEmpty) return;
    }
    _ingestRegion(region);
  }

  void _ingestRegion(List<String> region) {
    if (_screen.isEmpty) {
      if (_lines.isEmpty) {
        _lines.addAll(region);
      } else {
        // Seeded transcript (v0.5.0): stitch the region against the
        // seed's tail. The capture's tail is the screen that was
        // visible at capture time, so an overlapping region appends
        // only what is genuinely new; a region with no overlap (the
        // first screen of a fullscreen app, whose transcript the
        // capture cannot contain) is appended whole.
        final window = _lines.length > region.length
            ? _lines.sublist(_lines.length - region.length)
            : List<String>.of(_lines);
        final maxCand =
            window.length < region.length ? window.length : region.length;
        var k = 0;
        for (var cand = maxCand; cand >= 1; cand--) {
          if (_overlapVerdict(window, region, cand) != 0) {
            k = cand;
            break;
          }
        }
        _lines.addAll(region.sublist(k));
      }
      _screen = region;
      _cap();
      return;
    }
    if (_listEquals(region, _screen)) return; // unchanged frame

    // Scroll case: the new region's head overlaps the old screen's tail
    // (the view moved forward by region.length - k lines). Accept the
    // largest overlap that matches exactly — or, failing that, one whose
    // ONLY mismatch is the last compared pair. That pair always involves
    // the old screen's bottom line, the line a streaming app is still
    // writing (or a status line that ticked between snapshots); every
    // other line must match exactly.
    final maxK = _screen.length < region.length ? _screen.length : region.length;
    var k = 0;
    var fuzzyLast = false;
    for (var cand = maxK; cand >= 1; cand--) {
      final verdict = _overlapVerdict(_screen, region, cand);
      if (verdict == 0) continue;
      // A full overlap means identical content (handled above) or a
      // one-line shift; smaller overlaps must contain a non-blank line,
      // otherwise blank rows would fake a scroll and duplicate content.
      if (cand < maxK && !_hasNonBlank(region, 0, cand)) continue;
      k = cand;
      fuzzyLast = verdict == 2;
      break;
    }

    if (k > 0) {
      if (fuzzyLast) {
        // The mismatching pair is (_screen.last, region[k - 1]). If the
        // region's version EXTENDS the screen's, the transcript holds a
        // line that was captured mid-typing — repair it with the
        // completed text instead of keeping the truncated copy.
        final oldLine = _screen[_screen.length - 1];
        final newLine = region[k - 1];
        if (_lines.isNotEmpty &&
            _lines.last == oldLine &&
            newLine.length > oldLine.length &&
            newLine.startsWith(oldLine)) {
          _lines[_lines.length - 1] = newLine;
        }
      }
      _lines.addAll(region.sublist(k));
    } else {
      // Repaint / jump: the visible screen changed in place (spinner,
      // progress redraw, page switch). Replace the transcript tail that
      // represented the old screen with the new one.
      final removeCount =
          _screen.length <= _lines.length ? _screen.length : _lines.length;
      _lines.removeRange(_lines.length - removeCount, _lines.length);
      _lines.addAll(region);
    }
    _screen = region;
    _cap();
  }

  void _cap() {
    final excess = _lines.length - maxLines;
    if (excess > 0) {
      _lines.removeRange(0, excess);
    }
  }

  /// Compares the last [k] lines of [a] with the first [k] lines of [b].
  /// Returns 0 = no match, 1 = exact match, 2 = match except the LAST
  /// compared pair (both lines non-blank). The last-pair tolerance is
  /// what lets stitching survive a bottom line that mutated between
  /// snapshots; mismatches anywhere else reject the overlap.
  static int _overlapVerdict(List<String> a, List<String> b, int k) {
    final aStart = a.length - k;
    var mismatches = 0;
    var mismatchAtLast = false;
    for (var i = 0; i < k; i++) {
      if (a[aStart + i] != b[i]) {
        mismatches++;
        mismatchAtLast = i == k - 1;
        if (mismatches > 1) return 0;
      }
    }
    if (mismatches == 0) return 1;
    if (k >= 2 &&
        mismatchAtLast &&
        a[a.length - 1].trim().isNotEmpty &&
        b[k - 1].trim().isNotEmpty) {
      return 2;
    }
    return 0;
  }

  /// True when [a] and [b] are identical except for their last lines,
  /// which differ and are both non-blank: the signature of a pinned,
  /// live status line (timer, spinner, clock) sitting at the bottom of
  /// the content region.
  static bool _isVolatilePair(List<String> a, List<String> b) {
    if (a.isEmpty || a.length != b.length || a.length < 2) return false;
    if (a.last == b.last) return false;
    if (a.last.trim().isEmpty || b.last.trim().isEmpty) return false;
    for (var i = 0; i < a.length - 1; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  /// Length of the static bottom chrome shared by two screens: the run
  /// of identical NON-BLANK lines at the bottom (input box, status
  /// bar). Blank matches do not count — blank rows are content padding,
  /// not chrome (counting them once cropped real content on short
  /// screens). The run is capped so a mostly-static screen is never
  /// cropped away: at most half the screen, but always allow up to 4
  /// lines — real chrome is a handful of lines even on short viewports.
  static int _commonSuffix(List<String> a, List<String> b) {
    final shorter = a.length < b.length ? a.length : b.length;
    if (shorter <= 1) return 0;
    var cap = shorter ~/ 2;
    final allowance = shorter - 1 < 4 ? shorter - 1 : 4;
    if (allowance > cap) cap = allowance;
    var c = 0;
    while (c < cap &&
        a[a.length - 1 - c] == b[b.length - 1 - c] &&
        a[a.length - 1 - c].trim().isNotEmpty) {
      c++;
    }
    return c;
  }

  static bool _listEquals(List<String> a, List<String> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  static bool _hasNonBlank(List<String> lines, int from, int to) {
    for (var i = from; i < to; i++) {
      if (lines[i].trim().isNotEmpty) return true;
    }
    return false;
  }
}
