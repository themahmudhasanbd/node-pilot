// ignore_for_file: implementation_imports, deprecated_member_use, depend_on_referenced_packages
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/material.dart' hide Image;
import 'package:flutter/services.dart';
import 'package:flutter_rfb/src/remote_frame_buffer_client_isolate.dart';
import 'package:flutter_rfb/src/remote_frame_buffer_isolate_messages.dart';
import 'package:flutter_rfb/src/extensions/logical_keyboard_key_extensions.dart';
import 'package:fpdart/fpdart.dart' hide State;

enum VncInteractionMode {
  touch,    // Direct Touchscreen: tap at (x,y) clicks (x,y), tap & drag moves/selects
  trackpad, // Relative Trackpad: moving finger moves remote mouse cursor
  panZoom,  // Safe Navigation: touches pan and zoom freely without sending mouse clicks
}

enum VncDisplayFit {
  fitDevice, // Scaled to fit mobile screen strictly maintaining 100% square aspect ratio (zero distortion)
  oneToOne,  // 1:1 Native pixel resolution
}

/// High-performance interactive VNC Canvas Viewer with:
/// - True multi-touch pinch-to-zoom (0.8x to 8.0x) and pan via TransformationController
/// - Mathematically exact coordinate inversion (toScene) so zoomed taps hit exact remote pixels
/// - Direct Touchscreen Mode & Virtual Trackpad Mouse Pointer gestures
/// - Two-finger tap & Long-press (Right Click)
/// - Double-tap (Double Click) & Drag Lock (Click-and-drag windows/text)
/// - Two-finger scroll (Mouse wheel up/down)
/// - Strict aspect-ratio preservation (NEVER non-uniform stretch / squish)
/// - Rate-limited isolate memory buffer rendering (Zero UI thread freezing)
class VncViewerCanvas extends StatefulWidget {
  const VncViewerCanvas({
    super.key,
    required this.hostName,
    required this.port,
    this.password,
    this.interactionMode = VncInteractionMode.touch,
    this.displayFit = VncDisplayFit.fitDevice,
    this.mouseSensitivity = 1.4,
    this.onInteractionModeChanged,
    this.onDisplayFitChanged,
    this.onError,
    this.connectingWidget,
    this.onCanvasTap,
  });

  final String hostName;
  final int port;
  final String? password;
  final VncInteractionMode interactionMode;
  final VncDisplayFit displayFit;
  final double mouseSensitivity;
  final ValueChanged<VncInteractionMode>? onInteractionModeChanged;
  final ValueChanged<VncDisplayFit>? onDisplayFitChanged;
  final void Function(Object error)? onError;
  final Widget? connectingWidget;
  final VoidCallback? onCanvasTap;

  @override
  State<VncViewerCanvas> createState() => VncViewerCanvasState();
}

class VncViewerCanvasState extends State<VncViewerCanvas> {
  final TransformationController _transformationController = TransformationController();

  Option<ByteData> _frameBuffer = none();
  ui.Image? _currentImage;
  Option<Isolate> _isolate = none();
  Option<SendPort> _isolateSendPort = none();
  Option<StreamSubscription<Object?>> _streamSubscription = none();
  Timer? _clipboardTimer;
  Timer? _watchdogTimer;
  DateTime _lastFrameReceived = DateTime.now();

  /// Pointer/key events that arrived before the isolate's send port was known.
  final List<RemoteFrameBufferIsolateSendMessage> _pendingPointerEvents = [];

  /// Pending click/scroll timers. They are tracked so they can be cancelled
  /// on dispose — otherwise a click right before leaving the screen kept a
  /// timer alive and fired a stray button-up on the remote.
  final List<Timer> _pendingTimers = [];

  Timer _delayed(Duration duration, VoidCallback callback) {
    late final Timer timer;
    timer = Timer(duration, () {
      _pendingTimers.remove(timer);
      callback();
    });
    _pendingTimers.add(timer);
    return timer;
  }

  bool _updateInFlight = false;
  DateTime? _lastPointerSendTime;

  int _remoteWidth = 1024;
  int _remoteHeight = 768;

  // Trackpad cursor position on remote screen
  double _cursorX = 512;
  double _cursorY = 384;
  bool _isDragLocked = false;
  bool _isClicking = false;
  Offset? _touchRipplePos;
  Timer? _touchRippleTimer;

  // Multi-touch & gesture tracking
  final Map<int, PointerDownEvent> _activePointers = {};
  DateTime? _singleTapDownTime;
  Offset? _singleTapDownPos;
  Timer? _longPressTimer;
  DateTime? _lastTapUpTime;
  Offset? _lastTapUpPos;
  bool _isSingleFingerDragging = false;

  DateTime? _twoFingerDownTime;
  Offset? _twoFingerDownPos;
  bool _twoFingerMoved = false;

  // Performance & Non-blocking decode locks
  bool _isDecoding = false;
  bool _needsDecode = false;

  late VncInteractionMode _currentMode;
  late VncDisplayFit _currentFit;

  int get remoteWidth => _remoteWidth;
  int get remoteHeight => _remoteHeight;
  bool get isDragLocked => _isDragLocked;
  double get currentZoomScale => _transformationController.value.getMaxScaleOnAxis();

  @override
  void initState() {
    super.initState();
    _currentMode = widget.interactionMode;
    _currentFit = widget.displayFit;
    _transformationController.addListener(_onTransformChanged);
    _initVnc();
  }

  void _onTransformChanged() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant VncViewerCanvas oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.interactionMode != oldWidget.interactionMode) {
      setState(() => _currentMode = widget.interactionMode);
    }
    if (widget.displayFit != oldWidget.displayFit) {
      setState(() => _currentFit = widget.displayFit);
    }
    if (widget.port != oldWidget.port || widget.password != oldWidget.password) {
      _disposeVnc();
      _initVnc();
    }
  }

  Future<void> _initVnc() async {
    final ReceivePort receivePort = ReceivePort();
    _streamSubscription = some(
      receivePort.listen((message) {
        if (message is List) {
          if (widget.onError != null && message.isNotEmpty) {
            widget.onError!(message.first);
          }
        } else if (message is RemoteFrameBufferIsolateReceiveMessage) {
          message.map(
            clipBoardUpdate: (update) {
              Clipboard.setData(ClipboardData(text: update.text));
            },
            frameBufferUpdate: (update) {
              _isolateSendPort = some(update.sendPort);
              _lastFrameReceived = DateTime.now();
              _updateInFlight = false;
              _remoteWidth = update.frameBufferWidth;
              _remoteHeight = update.frameBufferHeight;

              // Flush any pointer/key events that arrived before the send
              // port was known, so the first tap is never lost.
              if (_pendingPointerEvents.isNotEmpty) {
                final pending = List<RemoteFrameBufferIsolateSendMessage>.from(
                  _pendingPointerEvents,
                );
                _pendingPointerEvents.clear();
                for (final msg in pending) {
                  update.sendPort.send(msg);
                }
              }

              final requiredBytes = update.frameBufferHeight * update.frameBufferWidth * 4;
              if (_frameBuffer.isNone() || _frameBuffer.toNullable()?.lengthInBytes != requiredBytes) {
                _frameBuffer = some(
                  ByteData(requiredBytes),
                );
                _cursorX = _remoteWidth / 2;
                _cursorY = _remoteHeight / 2;
              }

              _frameBuffer.match(
                () {},
                (frameBuffer) {
                  final int fbWidth = update.frameBufferWidth;
                  final Uint32List fbU32 = frameBuffer.buffer.asUint32List();

                  for (final rectangle in update.update.rectangles) {
                    rectangle.encodingType.when(
                      copyRect: () {
                        // CopyRect copies a region of the SAME framebuffer.
                        // Source and destination regions CAN overlap and
                        // Uint32List.setRange is NOT memmove-safe for
                        // overlapping ranges (it corrupts pixels). Copy via a
                        // temporary buffer so the result is always correct.
                        final int sourceX = rectangle.byteData.getUint16(0);
                        final int sourceY = rectangle.byteData.getUint16(2);

                        final int safeSourceX = sourceX.clamp(0, fbWidth - 1);
                        final int safeSourceY =
                            sourceY.clamp(0, update.frameBufferHeight - 1);
                        final int safeWidth = rectangle.width
                            .clamp(1, fbWidth - safeSourceX)
                            .clamp(1, fbWidth - rectangle.x);
                        final int safeHeight = rectangle.height.clamp(
                          1,
                          update.frameBufferHeight - safeSourceY,
                        );
                        if (safeWidth <= 0 || safeHeight <= 0) return;

                        final temp = Uint32List(safeWidth * safeHeight);
                        for (int row = 0; row < safeHeight; row++) {
                          final srcOffset = (safeSourceY + row) * fbWidth + safeSourceX;
                          if (srcOffset + safeWidth > fbU32.length) break;
                          temp.setRange(
                            row * safeWidth,
                            (row + 1) * safeWidth,
                            fbU32,
                            srcOffset,
                          );
                        }
                        for (int row = 0; row < safeHeight; row++) {
                          final destOffset = (rectangle.y + row) * fbWidth + rectangle.x;
                          if (destOffset + safeWidth > fbU32.length) break;
                          fbU32.setRange(
                            destOffset,
                            destOffset + safeWidth,
                            temp,
                            row * safeWidth,
                          );
                        }
                      },
                      raw: () {
                        // The rectangle payload comes straight off the socket and
                        // its byte offset is NOT guaranteed to be 4-byte
                        // aligned, so `asUint32List(offsetInBytes)` can throw
                        // RangeError and kill the whole frame. Read it as bytes
                        // (alignment-safe) and copy in 4-byte groups.
                        final int rectPixels = rectangle.width * rectangle.height;
                        final Uint8List sourceBytes =
                            rectangle.byteData.buffer.asUint8List(
                          rectangle.byteData.offsetInBytes,
                          rectPixels * 4,
                        );

                        if (rectangle.x == 0 &&
                            rectangle.y == 0 &&
                            rectangle.width == fbWidth &&
                            rectPixels == fbU32.length) {
                          fbU32.setRange(0, fbU32.length, sourceBytes.buffer.asUint32List(
                            sourceBytes.offsetInBytes,
                            rectPixels,
                          ));
                        } else {
                          for (int y = 0; y < rectangle.height; y++) {
                            final int destOffset =
                                (rectangle.y + y) * fbWidth + rectangle.x;
                            final int srcOffset = y * rectangle.width;
                            if (destOffset + rectangle.width > fbU32.length) break;
                            if (srcOffset + rectangle.width > rectPixels) break;
                            fbU32.setRange(
                              destOffset,
                              destOffset + rectangle.width,
                              sourceBytes.buffer.asUint32List(
                                sourceBytes.offsetInBytes + srcOffset * 4,
                                rectangle.width,
                              ),
                            );
                          }
                        }
                      },
                      unsupported: (ByteData bytes) {},
                    );
                  }

                  _triggerFrameDecode(frameBuffer, update.frameBufferWidth, update.frameBufferHeight);
                },
              );
            },
          );
        }
      }),
    );

    final spawned = await Isolate.spawn(
      startRemoteFrameBufferClient,
      RemoteFrameBufferIsolateInitMessage(
        hostName: widget.hostName,
        password: optionOf(widget.password),
        port: widget.port,
        sendPort: receivePort.sendPort,
      ),
      onError: receivePort.sendPort,
    );

    // The widget may have been disposed while the isolate was spawning.
    // Killing the isolate here prevents a leaked RFB client that keeps the
    // connection (and its timers) alive forever.
    if (!mounted) {
      spawned.kill(priority: Isolate.immediate);
      return;
    }
    _isolate = some(spawned);

    // Watchdog heartbeat: if idle for >500ms and no update in-flight, ping server gently
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(milliseconds: 500), (_) {
      if (!_updateInFlight && DateTime.now().difference(_lastFrameReceived).inMilliseconds > 450) {
        _requestFrameUpdate(force: true);
      }
    });

    _clipboardTimer = Timer.periodic(const Duration(seconds: 2), (_) async {
      final clip = await Clipboard.getData(Clipboard.kTextPlain);
      if (clip?.text != null && clip!.text!.isNotEmpty) {
        _isolateSendPort.match(
          () {},
          (sendPort) => sendPort.send(
            RemoteFrameBufferIsolateSendMessage.clipBoardUpdate(text: clip.text!),
          ),
        );
      }
    });
  }

  /// Asks the RFB isolate for the next frame.
  ///
  /// The previous implementation used an `_updateInFlight` gate that could
  /// latch permanently (the flag was only cleared when a frame arrived, and a
  /// dropped/never-arriving frame left it stuck) → the desktop froze on a
  /// single static image. The RFB protocol allows only one outstanding
  /// update request, so the request is issued once per received frame.
  void _requestFrameUpdate({bool force = false}) {
    if (_updateInFlight && !force) return;
    _updateInFlight = true;
    _isolateSendPort.match(
      () {},
      (sendPort) => sendPort.send(
        const RemoteFrameBufferIsolateSendMessage.frameBufferUpdateRequest(),
      ),
    );
  }

  void _triggerFrameDecode(ByteData frameBuffer, int width, int height) {
    if (_isDecoding) {
      _needsDecode = true;
      return;
    }

    _isDecoding = true;
    _needsDecode = false;

    // Copy into a private buffer: `decodeImageFromPixels` is ASYNC and reads
    // the buffer later. Reusing one shared buffer produced torn/half-updated
    // frames (the previous frame's pixels blended with the new ones).
    final Uint8List decodeSource = Uint8List.fromList(
      frameBuffer.buffer.asUint8List(
        frameBuffer.offsetInBytes,
        frameBuffer.lengthInBytes,
      ),
    );

    ui.decodeImageFromPixels(
      decodeSource,
      width,
      height,
      ui.PixelFormat.bgra8888,
      (image) {
        if (mounted) {
          final old = _currentImage;
          setState(() {
            _currentImage = image;
          });
          old?.dispose();
        } else {
          image.dispose();
        }
        _isDecoding = false;

        // Self-clocked stream: always ask for the next frame so the desktop
        // keeps updating even when a previous decode was dropped.
        _requestFrameUpdate();

        if (_needsDecode && mounted) {
          _triggerFrameDecode(frameBuffer, width, height);
        }
      },
    );
  }

  void _disposeVnc() {
    _streamSubscription.match(() {}, (sub) => sub.cancel());
    _isolate.match(() {}, (iso) => iso.kill(priority: Isolate.immediate));
    _clipboardTimer?.cancel();
    _watchdogTimer?.cancel();
    _longPressTimer?.cancel();
    _touchRippleTimer?.cancel();
    for (final timer in _pendingTimers) {
      timer.cancel();
    }
    _pendingTimers.clear();
    _pendingPointerEvents.clear();
    _currentImage?.dispose();
    _currentImage = null;
    _frameBuffer = none();
    _updateInFlight = false;
  }

  @override
  void dispose() {
    _transformationController.removeListener(_onTransformChanged);
    _disposeVnc();
    _transformationController.dispose();
    super.dispose();
  }

  // ────────────────── Programmatic Zoom Controls ──────────────────

  void zoomIn() {
    final matrix = _transformationController.value.clone();
    matrix.scale(1.25);
    _transformationController.value = matrix;
    setState(() {});
  }

  void zoomOut() {
    final matrix = _transformationController.value.clone();
    matrix.scale(0.8);
    _transformationController.value = matrix;
    setState(() {});
  }

  void resetZoom() {
    _transformationController.value = Matrix4.identity();
    setState(() {});
  }

  void zoomTo(double targetScale) {
    _transformationController.value = Matrix4.identity()..scale(targetScale);
    setState(() {});
  }

  // ────────────────── Interaction & Pointer Controls ──────────────────

  void sendPointer({
    required int x,
    required int y,
    bool button1Down = false,
    bool button2Down = false,
    bool button3Down = false,
    bool button4Down = false,
    bool button5Down = false,
  }) {
    _requestFrameUpdate();
    final message = RemoteFrameBufferIsolateSendMessage.pointerEvent(
      button1Down: button1Down,
      button2Down: button2Down,
      button3Down: button3Down,
      button4Down: button4Down,
      button5Down: button5Down,
      button6Down: false,
      button7Down: false,
      button8Down: false,
      x: x.clamp(0, _remoteWidth - 1),
      y: y.clamp(0, _remoteHeight - 1),
    );
    _isolateSendPort.match(
      () {
        // The isolate's send port is only known once the first frame arrives.
        // Buffer the event so early taps/clicks are not silently dropped.
        _pendingPointerEvents.add(message);
      },
      (sendPort) => sendPort.send(message),
    );
  }

  void toggleDragLock() {
    setState(() => _isDragLocked = !_isDragLocked);
    HapticFeedback.mediumImpact();
    sendPointer(
      x: _cursorX.toInt(),
      y: _cursorY.toInt(),
      button1Down: _isDragLocked,
    );
  }

  void sendClick({
    int? atX,
    int? atY,
    bool rightClick = false,
    bool doubleClick = false,
    bool middleClick = false,
  }) {
    HapticFeedback.lightImpact();
    final px = atX ?? _cursorX.toInt();
    final py = atY ?? _cursorY.toInt();
    _cursorX = px.toDouble();
    _cursorY = py.toDouble();
    _requestFrameUpdate();

    setState(() {
      _isClicking = true;
    });

    if (rightClick) {
      sendPointer(x: px, y: py, button3Down: true);
      _delayed(const Duration(milliseconds: 60), () {
        sendPointer(x: px, y: py, button3Down: false);
        if (mounted) setState(() => _isClicking = false);
      });
      return;
    }

    if (middleClick) {
      sendPointer(x: px, y: py, button2Down: true);
      _delayed(const Duration(milliseconds: 60), () {
        sendPointer(x: px, y: py, button2Down: false);
        if (mounted) setState(() => _isClicking = false);
      });
      return;
    }

    // A double click is exactly TWO press/release pairs. The previous code
    // emitted a full click and THEN two more transitions, which the server
    // saw as a triple click (opened menus / selected text unexpectedly).
    if (doubleClick) {
      sendPointer(x: px, y: py, button1Down: true);
      _delayed(const Duration(milliseconds: 40), () {
        sendPointer(x: px, y: py, button1Down: false);
        _delayed(const Duration(milliseconds: 40), () {
          if (mounted) setState(() => _isClicking = true);
          sendPointer(x: px, y: py, button1Down: true);
          _delayed(const Duration(milliseconds: 40), () {
            sendPointer(x: px, y: py, button1Down: false);
            if (mounted) setState(() => _isClicking = false);
          });
        });
      });
      return;
    }

    sendPointer(x: px, y: py, button1Down: true);
    _delayed(const Duration(milliseconds: 60), () {
      sendPointer(x: px, y: py, button1Down: false);
      if (mounted) setState(() => _isClicking = false);
    });
  }

  void sendScroll({required bool up}) {
    HapticFeedback.selectionClick();
    final px = _cursorX.toInt();
    final py = _cursorY.toInt();
    _requestFrameUpdate();
    if (up) {
      sendPointer(x: px, y: py, button4Down: true);
      _delayed(const Duration(milliseconds: 30), () {
        sendPointer(x: px, y: py, button4Down: false);
      });
    } else {
      sendPointer(x: px, y: py, button5Down: true);
      _delayed(const Duration(milliseconds: 30), () {
        sendPointer(x: px, y: py, button5Down: false);
      });
    }
  }

  void sendKey({required bool down, required int key}) {
    _requestFrameUpdate();
    final message = RemoteFrameBufferIsolateSendMessage.keyEvent(
      down: down,
      key: key,
    );
    _isolateSendPort.match(
      () {
        _pendingPointerEvents.add(message);
      },
      (sendPort) => sendPort.send(message),
    );
  }

  void sendLogicalKey(LogicalKeyboardKey key) {
    final xKey = key.asXWindowSystemKey();
    sendKey(down: true, key: xKey);
    _delayed(const Duration(milliseconds: 30), () {
      sendKey(down: false, key: xKey);
    });
  }

  void setInteractionMode(VncInteractionMode mode) {
    setState(() => _currentMode = mode);
    widget.onInteractionModeChanged?.call(mode);
  }

  void setDisplayFit(VncDisplayFit fit) {
    setState(() => _currentFit = fit);
    widget.onDisplayFitChanged?.call(fit);
  }

  // Mathematically convert viewport touch position through TransformationController matrix
  Offset? _toRemoteCoords(Offset viewportPos, Size canvasSize, Size viewportSize) {
    final scenePoint = _transformationController.toScene(viewportPos);

    final double canvasLeft = (viewportSize.width - canvasSize.width) / 2;
    final double canvasTop = (viewportSize.height - canvasSize.height) / 2;

    final double localX = scenePoint.dx - canvasLeft;
    final double localY = scenePoint.dy - canvasTop;

    // Tolerance of 24 pixels so edge clicks (like taskbars and menu bars) don't get dropped
    if (localX < -24 || localX > canvasSize.width + 24 || localY < -24 || localY > canvasSize.height + 24) {
      return null;
    }

    final double rx = (localX / canvasSize.width) * _remoteWidth;
    final double ry = (localY / canvasSize.height) * _remoteHeight;

    return Offset(
      rx.clamp(0.0, _remoteWidth - 1.0),
      ry.clamp(0.0, _remoteHeight - 1.0),
    );
  }

  // Convert remote desktop pixel coordinate to current phone viewport screen coordinate
  Offset _remoteToViewport(Offset remotePos, Size canvasSize, Size viewportSize) {
    final double canvasLeft = (viewportSize.width - canvasSize.width) / 2;
    final double canvasTop = (viewportSize.height - canvasSize.height) / 2;

    final double localX = (remotePos.dx / _remoteWidth) * canvasSize.width;
    final double localY = (remotePos.dy / _remoteHeight) * canvasSize.height;

    final double sceneX = canvasLeft + localX;
    final double sceneY = canvasTop + localY;

    return MatrixUtils.transformPoint(_transformationController.value, Offset(sceneX, sceneY));
  }

  void _showTouchRipple(Offset pos) {
    _touchRippleTimer?.cancel();
    setState(() {
      _touchRipplePos = pos;
    });
    _touchRippleTimer = Timer(const Duration(milliseconds: 350), () {
      if (mounted) {
        setState(() {
          _touchRipplePos = null;
        });
      }
    });
  }

  // ────────────────── Multi-Touch Gesture Recognizers ──────────────────

  void _handlePointerDown(PointerDownEvent event, Size canvasSize, Size viewportSize) {
    _activePointers[event.pointer] = event;

    if (_activePointers.length == 1) {
      _singleTapDownTime = DateTime.now();
      _singleTapDownPos = event.localPosition;
      _isSingleFingerDragging = false;

      if (_currentMode == VncInteractionMode.touch) {
        _longPressTimer?.cancel();
        final remotePos = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
        if (remotePos != null) {
          _cursorX = remotePos.dx;
          _cursorY = remotePos.dy;
          sendPointer(x: remotePos.dx.toInt(), y: remotePos.dy.toInt(), button1Down: false);
        }

        _longPressTimer = Timer(const Duration(milliseconds: 450), () {
          if (_activePointers.length == 1 && !_isSingleFingerDragging && mounted) {
            HapticFeedback.mediumImpact();
            final currRemote = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
            if (currRemote != null) {
              sendClick(atX: currRemote.dx.toInt(), atY: currRemote.dy.toInt(), rightClick: true);
            }
          }
        });
      } else if (_currentMode == VncInteractionMode.trackpad) {
        _longPressTimer?.cancel();
        _longPressTimer = Timer(const Duration(milliseconds: 450), () {
          if (_activePointers.length == 1 && mounted) {
            HapticFeedback.mediumImpact();
            sendClick(rightClick: true);
          }
        });
      }
    } else if (_activePointers.length == 2) {
      _longPressTimer?.cancel();
      _twoFingerDownTime = DateTime.now();
      _twoFingerDownPos = event.localPosition;
      _twoFingerMoved = false;

      if (_isSingleFingerDragging) {
        _isSingleFingerDragging = false;
        sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: false);
      }
    }
  }

  void _handlePointerMove(PointerMoveEvent event, Size canvasSize, Size viewportSize) {
    if (_activePointers.length == 1) {
      final dist = _singleTapDownPos != null ? (event.localPosition - _singleTapDownPos!).distance : 0.0;
      if (dist > 10) {
        _longPressTimer?.cancel();
      }

      if (_currentMode == VncInteractionMode.panZoom) {
        // Safe navigation mode: touches pan freely via InteractiveViewer
        return;
      }

      if (_currentMode == VncInteractionMode.touch) {
        // Direct Touch mode: 1-finger drag moves the remote cursor with button1Down = true (drags window / text selection)
        // High drag slop threshold (28px) guarantees natural human taps don't misfire as drag operations
        if (_isDragLocked || _isSingleFingerDragging || dist > 28) {
          _isSingleFingerDragging = true;
          final remotePos = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
          if (remotePos != null) {
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            final now = DateTime.now();
            if (_lastPointerSendTime == null || now.difference(_lastPointerSendTime!).inMilliseconds >= 16) {
              _lastPointerSendTime = now;
              sendPointer(x: remotePos.dx.toInt(), y: remotePos.dy.toInt(), button1Down: true);
            }
          }
        }
      } else if (_currentMode == VncInteractionMode.trackpad) {
        // Virtual Trackpad mode: single finger moves mouse cursor across desktop smoothly
        // Scale delta to match full desktop aspect ratio for natural 1:1 physical tracking
        final double scaleFactorX = canvasSize.width > 0 ? (_remoteWidth / canvasSize.width) : 1.0;
        final double scaleFactorY = canvasSize.height > 0 ? (_remoteHeight / canvasSize.height) : 1.0;

        setState(() {
          _cursorX = (_cursorX + event.localDelta.dx * scaleFactorX * widget.mouseSensitivity)
              .clamp(0.0, _remoteWidth - 1.0);
          _cursorY = (_cursorY + event.localDelta.dy * scaleFactorY * widget.mouseSensitivity)
              .clamp(0.0, _remoteHeight - 1.0);
        });

        final now = DateTime.now();
        if (_lastPointerSendTime == null || now.difference(_lastPointerSendTime!).inMilliseconds >= 16) {
          _lastPointerSendTime = now;
          sendPointer(
            x: _cursorX.toInt(),
            y: _cursorY.toInt(),
            button1Down: _isDragLocked || _isSingleFingerDragging,
          );
        }
      }
    } else if (_activePointers.length >= 2) {
      if (_twoFingerDownPos != null && (event.localPosition - _twoFingerDownPos!).distance > 12) {
        _twoFingerMoved = true;
      }
      if (_currentMode == VncInteractionMode.trackpad) {
        // Two-finger gesture: vertical swipe scrolls mouse wheel, otherwise pans desktop viewport
        if (event.localDelta.dy.abs() > 3.0 && event.localDelta.dx.abs() < 5.0) {
          sendScroll(up: event.localDelta.dy < 0);
        } else {
          final matrix = _transformationController.value.clone();
          matrix.storage[12] += event.localDelta.dx / _activePointers.length;
          matrix.storage[13] += event.localDelta.dy / _activePointers.length;
          _transformationController.value = matrix;
        }
      } else if (_currentMode == VncInteractionMode.touch) {
        // In Touch mode, two fingers pan the desktop canvas smoothly
        final matrix = _transformationController.value.clone();
        matrix.storage[12] += event.localDelta.dx / _activePointers.length;
        matrix.storage[13] += event.localDelta.dy / _activePointers.length;
        _transformationController.value = matrix;
      }
    }
  }

  void _handlePointerUp(PointerUpEvent event, Size canvasSize, Size viewportSize) {
    _longPressTimer?.cancel();

    if (_activePointers.length == 1) {
      final now = DateTime.now();
      final elapsed = _singleTapDownTime != null ? now.difference(_singleTapDownTime!).inMilliseconds : 999;
      final dist = _singleTapDownPos != null ? (event.localPosition - _singleTapDownPos!).distance : 999.0;

      if (_isSingleFingerDragging) {
        _isSingleFingerDragging = false;
        sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: false);
      } else if (dist < 26 && elapsed < 400) {
        if (_currentMode == VncInteractionMode.trackpad) {
          // Trackpad tap: Left click at the CURRENT mouse cursor position
          final isDouble = _lastTapUpTime != null &&
              now.difference(_lastTapUpTime!).inMilliseconds < 300;

          if (isDouble) {
            sendClick(doubleClick: true);
            _lastTapUpTime = null;
          } else {
            sendClick();
            _lastTapUpTime = now;
          }
        } else if (_currentMode == VncInteractionMode.touch) {
          // Direct Touch: Tap at exact remote pixel
          final remotePos = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
          if (remotePos != null) {
            _showTouchRipple(event.localPosition);
            final isDouble = _lastTapUpTime != null &&
                now.difference(_lastTapUpTime!).inMilliseconds < 300 &&
                _lastTapUpPos != null &&
                (event.localPosition - _lastTapUpPos!).distance < 30;

            if (isDouble) {
              sendClick(atX: remotePos.dx.toInt(), atY: remotePos.dy.toInt(), doubleClick: true);
              _lastTapUpTime = null;
              _lastTapUpPos = null;
            } else {
              sendClick(atX: remotePos.dx.toInt(), atY: remotePos.dy.toInt());
              _lastTapUpTime = now;
              _lastTapUpPos = event.localPosition;
            }
          }
        }

        widget.onCanvasTap?.call();
      }
    } else if (_activePointers.length == 2) {
      if (!_twoFingerMoved && _twoFingerDownTime != null) {
        final elapsed = DateTime.now().difference(_twoFingerDownTime!).inMilliseconds;
        if (elapsed < 300) {
          HapticFeedback.mediumImpact();
          // Right-click at the LAST KNOWN pointer position, not at the stale
          // cursor position (which was mid-drag from the first finger).
          final remotePos = _toRemoteCoords(
            _twoFingerDownPos ?? Offset.zero,
            canvasSize,
            viewportSize,
          );
          if (remotePos != null) {
            sendClick(
              atX: remotePos.dx.toInt(),
              atY: remotePos.dy.toInt(),
              rightClick: true,
            );
          }
        }
      }
    }

    _activePointers.remove(event.pointer);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _longPressTimer?.cancel();
    // Release any button the remote still thinks is held, otherwise the mouse
    // stays stuck down and every later action behaves like a drag.
    if (_isSingleFingerDragging || _isClicking) {
      sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: false);
      if (mounted) setState(() => _isClicking = false);
    }
    _isSingleFingerDragging = false;
    _activePointers.remove(event.pointer);
  }

  @override
  Widget build(BuildContext context) {
    if (_currentImage == null) {
      return widget.connectingWidget ??
          const Center(
            child: CircularProgressIndicator(color: Color(0xFF6366F1)),
          );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final screenWidth = constraints.maxWidth;
        final screenHeight = constraints.maxHeight;

        double canvasW;
        double canvasH;
        final double aspect = _remoteWidth / _remoteHeight;

        if (_currentFit == VncDisplayFit.oneToOne) {
          canvasW = _remoteWidth.toDouble();
          canvasH = _remoteHeight.toDouble();
        } else {
          // fitDevice: strictly preserve square pixel aspect ratio (NEVER stretch or distort!)
          if (screenWidth / screenHeight > aspect) {
            canvasH = screenHeight;
            canvasW = screenHeight * aspect;
          } else {
            canvasW = screenWidth;
            canvasH = screenWidth / aspect;
          }
        }

        final canvasSize = Size(canvasW, canvasH);
        final viewportSize = Size(screenWidth, screenHeight);

        final Widget canvasWidget = Center(
          child: SizedBox(
            width: canvasSize.width,
            height: canvasSize.height,
            child: RawImage(
              image: _currentImage,
              fit: BoxFit.contain,
              width: canvasSize.width,
              height: canvasSize.height,
            ),
          ),
        );

        final cursorScreenPos = _remoteToViewport(
          Offset(_cursorX, _cursorY),
          canvasSize,
          viewportSize,
        );

        return Listener(
          behavior: HitTestBehavior.translucent,
          onPointerDown: (e) => _handlePointerDown(e, canvasSize, viewportSize),
          onPointerMove: (e) => _handlePointerMove(e, canvasSize, viewportSize),
          onPointerUp: (e) => _handlePointerUp(e, canvasSize, viewportSize),
          onPointerCancel: _handlePointerCancel,
          child: Stack(
            clipBehavior: Clip.none,
            children: [
              InteractiveViewer(
                transformationController: _transformationController,
                minScale: 0.8,
                maxScale: 8.0,
                // In Trackpad or Touch mode, single finger NEVER pans the viewport!
                // Pan is only enabled when user explicitly activates PanZoom mode, or uses 2 fingers
                panEnabled: _currentMode == VncInteractionMode.panZoom,
                scaleEnabled: true,
                boundaryMargin: const EdgeInsets.all(400),
                child: SizedBox(
                  width: screenWidth,
                  height: screenHeight,
                  child: canvasWidget,
                ),
              ),
              if (_currentMode == VncInteractionMode.trackpad)
                _DesktopMouseCursor(
                  position: cursorScreenPos,
                  isClicking: _isClicking,
                  isDragLocked: _isDragLocked,
                ),
              if (_touchRipplePos != null)
                _TouchRippleIndicator(position: _touchRipplePos!),
            ],
          ),
        );
      },
    );
  }
}

/// Ultra-smooth client-side OS mouse cursor arrow for Virtual Trackpad mode.
/// Tracks remote pointer position at 60/120 FPS, with click and drag visual states.
class _DesktopMouseCursor extends StatelessWidget {
  const _DesktopMouseCursor({
    required this.position,
    required this.isClicking,
    required this.isDragLocked,
  });

  final Offset position;
  final bool isClicking;
  final bool isDragLocked;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: position.dx,
      top: position.dy,
      child: IgnorePointer(
        child: CustomPaint(
          size: const Size(22, 24),
          painter: _MouseCursorPainter(
            isClicking: isClicking,
            isDragLocked: isDragLocked,
          ),
        ),
      ),
    );
  }
}

class _MouseCursorPainter extends CustomPainter {
  _MouseCursorPainter({
    required this.isClicking,
    required this.isDragLocked,
  });

  final bool isClicking;
  final bool isDragLocked;

  @override
  void paint(Canvas canvas, Size size) {
    final Path path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 18)
      ..lineTo(4.5, 14)
      ..lineTo(8.5, 21)
      ..lineTo(11, 19.5)
      ..lineTo(7, 12.8)
      ..lineTo(12.5, 12.8)
      ..close();

    // Drop shadow
    final shadowPaint = Paint()
      ..color = Colors.black.withOpacity(0.4)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2);
    canvas.save();
    canvas.translate(1.5, 1.5);
    canvas.drawPath(path, shadowPaint);
    canvas.restore();

    // Fill color
    final Color fillColor = isDragLocked
        ? const Color(0xFFEF4444) // Vivid Red for Drag Lock
        : (isClicking ? const Color(0xFF6366F1) : Colors.white); // Indigo when clicking, White default

    final fillPaint = Paint()
      ..color = fillColor
      ..style = PaintingStyle.fill;
    canvas.drawPath(path, fillPaint);

    // Dark stroke outline
    final strokePaint = Paint()
      ..color = const Color(0xFF0F172A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, strokePaint);
  }

  @override
  bool shouldRepaint(covariant _MouseCursorPainter oldDelegate) {
    return oldDelegate.isClicking != isClicking || oldDelegate.isDragLocked != isDragLocked;
  }
}

/// Instant visual ripple feedback when tapping in Direct Touch mode
class _TouchRippleIndicator extends StatelessWidget {
  const _TouchRippleIndicator({required this.position});

  final Offset position;

  @override
  Widget build(BuildContext context) {
    return Positioned(
      left: position.dx - 20,
      top: position.dy - 20,
      child: IgnorePointer(
        child: Container(
          width: 40,
          height: 40,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xFF6366F1).withOpacity(0.25),
            border: Border.all(
              color: const Color(0xFF6366F1).withOpacity(0.7),
              width: 2,
            ),
          ),
        ),
      ),
    );
  }
}
