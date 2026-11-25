/// How a terminal scroll gesture must be applied.
enum TerminalScrollRoute {
  /// Forward a mouse-wheel event to the remote application
  /// (vim / htop / tmux with mouse reporting enabled).
  wheelForward,

  /// Scroll the remote tmux history over a dedicated SSH exec
  /// (`tmux copy-mode` + `send-keys -X -N scroll-up/down`).
  tmuxHistory,

  /// Send PageUp/PageDown KEYS to the remote fullscreen application so it
  /// scrolls its own view (OpenCode / less / vim without mouse, ...).
  pageKeys,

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
    // A fullscreen app owns the viewport AND its scrollback — the
    // transcript lives only in that app's memory on the server. tmux keeps
    // NO history for alternate-screen panes (proven live on tmux 3.2a:
    // entering copy-mode on an alt-screen pane gives pane_in_mode=1 with
    // history_size=0 and scroll_position=0 — the "[0/0]" dead end users
    // hit when scrolling inside OpenCode: screen frozen, keyboard
    // swallowed by copy-mode, only a "Bottom" pill to escape).
    //
    // So for alt-buffer the ONLY working scroll signals are ones the app
    // itself understands: a mouse wheel when it enabled SGR mouse
    // reporting, otherwise PageUp/PageDown keys. Keys sent while a
    // fullscreen app runs go to THAT app (the shell behind it is
    // suspended) — they cannot land in a shell readline.
    return wheelEncodable
        ? TerminalScrollRoute.wheelForward
        : TerminalScrollRoute.pageKeys;
  }
  return tmuxAvailable ? TerminalScrollRoute.tmuxHistory : TerminalScrollRoute.localNative;
}
