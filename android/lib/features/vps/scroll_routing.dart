/// How a terminal scroll gesture must be applied.
enum TerminalScrollRoute {
  /// Forward a mouse-wheel event to the remote application
  /// (vim / htop / tmux with mouse reporting enabled).
  wheelForward,

  /// Scroll the remote tmux history over a dedicated SSH exec
  /// (`tmux copy-mode` + `send-keys -X -N scroll-up/down`).
  tmuxHistory,

  /// Let xterm's native touch-drag scroll handle the finite LOCAL buffer
  /// (plain shell without tmux).
  localNative,
}

/// Pure decision function for [TerminalScrollRoute].
///
/// WHY this exists: the previous gate (`maxScrollExtent > 0` decides local vs
/// remote) was broken — xterm 4.0 wraps the terminal in an InfiniteScrollView
/// whose scroll position reports `maxScrollExtent == double.infinity`, so the
/// gate was ALWAYS true and touch drags never reached the remote tmux path.
/// Scrollback looked completely dead. Routing must NOT depend on
/// `maxScrollExtent`.
TerminalScrollRoute terminalScrollRoute({
  required bool isAltBuffer,
  required bool tmuxAvailable,
  required bool wheelEncodable,
}) {
  if (isAltBuffer) {
    // The remote app owns the viewport. When it listens for mouse wheels we
    // forward one; otherwise drive tmux's history directly (a raw PgUp/PgDn
    // would land in the remote shell's readline instead).
    return wheelEncodable ? TerminalScrollRoute.wheelForward : TerminalScrollRoute.tmuxHistory;
  }
  return tmuxAvailable ? TerminalScrollRoute.tmuxHistory : TerminalScrollRoute.localNative;
}
