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
/// Limits (inherent to the technique): only content that was actually
/// displayed while the cache was recording exists; the view is read-only
/// (typing returns to the live screen).
class ScrollCache {
  ScrollCache({this.maxLines = 5000});

  /// Hard cap on retained transcript lines (oldest are dropped).
  final int maxLines;

  final List<String> _lines = <String>[];

  /// Last ingested content region (chrome already cropped).
  List<String> _screen = <String>[];

  /// Last raw screen (before cropping), for chrome detection.
  List<String> _rawScreen = <String>[];

  /// The very first frame is held back uncommitted: chrome (input box /
  /// status bar) can only be identified by comparing TWO frames — the
  /// bottom lines that stay identical while content above them changes.
  List<String>? _pendingRaw;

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

    // First frame ever: hold it as pending until a second frame makes
    // chrome detection possible (see _pendingRaw).
    if (_pendingRaw != null) {
      final first = _pendingRaw!;
      _pendingRaw = null;
      final shared = _commonSuffix(first, screen);
      // Identical frames carry no chrome evidence — commit uncropped.
      final firstCrop = _listEquals(first, screen) ? 0 : shared;
      _rawScreen = first;
      _ingestRegion(
          firstCrop > 0 ? first.sublist(0, first.length - firstCrop) : first);
      // fall through: the current frame is processed against _rawScreen
    } else if (_screen.isEmpty && _rawScreen.isEmpty) {
      _pendingRaw = screen;
      return;
    }

    // Chrome crop: the longest common suffix with the previous raw
    // screen is the app's static bottom chrome (input box, status bar)
    // — it does not move when the content above it scrolls, so it must
    // not enter the transcript (it would repeat on every frame).
    // Never crop more than half the screen.
    var crop = 0;
    if (_rawScreen.isNotEmpty) {
      crop = _commonSuffix(_rawScreen, screen);
      if (_listEquals(_rawScreen, screen)) crop = 0;
    }
    _rawScreen = screen;

    final region =
        crop > 0 ? screen.sublist(0, screen.length - crop) : List<String>.of(screen);
    if (region.isEmpty) return;
    _ingestRegion(region);
  }

  void _ingestRegion(List<String> region) {
    if (_screen.isEmpty) {
      _lines.addAll(region);
      _screen = region;
      _cap();
      return;
    }
    if (_listEquals(region, _screen)) return; // unchanged frame

    // Scroll case: the new region's head overlaps the old screen's tail
    // (the view moved forward by region.length - k lines).
    final maxK = _screen.length < region.length ? _screen.length : region.length;
    var k = 0;
    for (var cand = maxK; cand >= 1; cand--) {
      if (!_suffixPrefixEquals(_screen, region, cand)) continue;
      // A full overlap means identical content (handled above) or a
      // one-line shift; smaller overlaps must contain a non-blank line,
      // otherwise blank rows would fake a scroll and duplicate content.
      if (cand == maxK || _hasNonBlank(region, 0, cand)) {
        k = cand;
        break;
      }
    }

    if (k > 0) {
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

  /// True when the last [k] lines of [a] equal the first [k] of [b].
  static bool _suffixPrefixEquals(List<String> a, List<String> b, int k) {
    final aStart = a.length - k;
    for (var i = 0; i < k; i++) {
      if (a[aStart + i] != b[i]) return false;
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
