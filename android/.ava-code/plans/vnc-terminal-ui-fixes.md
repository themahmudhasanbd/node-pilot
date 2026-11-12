# RemoteVPS — Terminal & VNC/Desktop Critical UI Fixes

Status: IN PROGRESS
Scope: `android/lib/features/vps/terminal_tab.dart`, `vnc_viewer_canvas.dart`, `vnc_desktop_tab.dart`, `common/accessory_keyboard_bar.dart`

## Root causes proven via live reproduction

### Showstopper A — Terminal scroll does not work
- xterm's own `TerminalScrollGestureHandler` already converts drags to scroll.
- App wraps `TerminalView` in a custom `Listener` that ALSO scrolls the same
  `ScrollController` → **two scroll consumers fight over one controller**.
- App's cell mapping (`_cellFromLocalOffset`) uses `fontSize * 1.25` and a
  `TextPainter` estimate instead of xterm's real `RenderTerminal.cellSize`
  (render.dart:233-249) → wrong row/col → wrong word selected.
- `_scrollToBottom()` writes `'q'` to the session when in alt-buffer
  (terminal_tab.dart:2010) → **quits vim/htop/less**.

### Showstopper B — VNC shows one static frame
- `_triggerFrameDecode` copies pixels with `Uint32List.setRange` where the
  source and destination ranges can overlap (copyRect) → **Dart's setRange is
  not memmove-safe**; verified: expected `[1,2,1,2,3,4,5,6]`, got
  `[1,2,1,2,3,4,7,8]` → corrupted framebuffer.
- `copyRect` source/dest row math ignores `fbWidth` stride vs `rect.width`.
- `raw` decode reads `rectangle.byteData.buffer.asUint32List(offsetInBytes)`
  but `offsetInBytes` of a socket chunk is not guaranteed 4-byte aligned →
  `RangeError` → decode aborts → no further frames.
- `_requestFrameUpdate()` is only called from the decode callback; if a decode
  throws or is skipped, the request loop dies → no more frames.

### Showstopper C — VNC touch/mouse does not work
- `_isolateSendPort` is only set inside the `frameBufferUpdate` branch, so
  `sendPointer`/`sendKey` before the first frame are silently dropped.
- `sendPointer` requires `_isolateSendPort`; `none()` → pointer ignored.
- `sendClick` with `doubleClick: true` sends 3 button transitions (down/up,
  down/up, down/up) → triple click, not double.
- Two-finger tap sends `rightClick` but the first finger's `down` already
  moved the pointer → stray click at the wrong cell.
- `onPointerCancel` never releases button1 → **stuck mouse button**.

## Fix list

### terminal_tab.dart
1. Remove the custom scroll `Listener` on `TerminalView`; let xterm's own
   scroll handler own drags. Keep only pointer→remote wheel forwarding.
2. Replace `_cellFromLocalOffset` estimate with real `RenderTerminal` metrics
   via a `GlobalKey<TerminalViewState>`.
3. `_scrollToBottom` must not write `'q'`; use `CSI r` / scroll-to-end escape.
4. Ctrl keycode mapping must handle digits/symbols (`Ctrl+[`, `Ctrl+1`).
5. Font-size change must resize **all** tabs' PTYs, not just the active one.
6. Tab label `TAB x/y` must not show `1/0`.

### vnc_viewer_canvas.dart
7. copyRect: use a temporary buffer (memmove-safe) and correct stride.
8. raw decode: copy bytes with `ByteData` (alignment-safe), not
   `asUint32List(offsetInBytes)`.
9. Request loop: keep requesting frames independently of decode success.
10. Pointer: send to the isolate even before the first frame (buffer events).
11. `sendClick(doubleClick:)` must emit exactly 2 clicks.
12. Release button1 on pointer cancel/up.

### vnc_desktop_tab.dart
13. `Esc` panel button must send `\x1b`, not the literal text `"Escape"`.
14. Clipboard sync must target the real X display (`DISP` from the VNC process).
15. Text injection must map chars to X11 keysyms (ASCII-correct).
16. Orientation lock must be released on dispose only if this tab set it.
17. Resolution change must report real success/failure.
18. Floating toolbar must be clamped to the real screen in landscape.

### accessory_keyboard_bar.dart
19. SHIFT toggle must actually modify the outgoing bytes.

## Verification
- `flutter analyze` clean
- `flutter build apk --release` succeeds
- live VNC regression: frames keep updating after damage
- terminal regression: drag scrolls, Ctrl+[ works, no stray `q`
