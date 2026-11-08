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
  Timer? _frameRequestDebounce;
  Timer? _liveUpdateTimer;
  Timer? _watchdogTimer;
  DateTime _lastFrameReceived = DateTime.now();
  Uint8List? _decodeBuffer;

  int _remoteWidth = 1024;
  int _remoteHeight = 768;

  // Trackpad cursor position on remote screen
  double _cursorX = 512;
  double _cursorY = 384;
  bool _isDragLocked = false;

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
    _initVnc();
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
              _remoteWidth = update.frameBufferWidth;
              _remoteHeight = update.frameBufferHeight;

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
                        final int sourceX = rectangle.byteData.getUint16(0);
                        final int sourceY = rectangle.byteData.getUint16(2);
                        for (int y = 0; y < rectangle.height; y++) {
                          final int destOffset = (rectangle.y + y) * fbWidth + rectangle.x;
                          final int srcOffset = (sourceY + y) * fbWidth + sourceX;
                          if (destOffset + rectangle.width <= fbU32.length &&
                              srcOffset + rectangle.width <= fbU32.length) {
                            fbU32.setRange(destOffset, destOffset + rectangle.width, fbU32, srcOffset);
                          }
                        }
                      },
                      raw: () {
                        final Uint32List rectU32 = rectangle.byteData.buffer.asUint32List(
                          rectangle.byteData.offsetInBytes,
                          rectangle.width * rectangle.height,
                        );
                        for (int y = 0; y < rectangle.height; y++) {
                          final int destOffset = (rectangle.y + y) * fbWidth + rectangle.x;
                          final int srcOffset = y * rectangle.width;
                          if (destOffset + rectangle.width <= fbU32.length &&
                              srcOffset + rectangle.width <= rectU32.length) {
                            fbU32.setRange(destOffset, destOffset + rectangle.width, rectU32, srcOffset);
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

    _isolate = some(
      await Isolate.spawn(
        startRemoteFrameBufferClient,
        RemoteFrameBufferIsolateInitMessage(
          hostName: widget.hostName,
          password: optionOf(widget.password),
          port: widget.port,
          sendPort: receivePort.sendPort,
        ),
        onError: receivePort.sendPort,
      ),
    );

    // Continuous 50ms live stream polling loop (~20 FPS)
    _liveUpdateTimer?.cancel();
    _liveUpdateTimer = Timer.periodic(const Duration(milliseconds: 50), (_) {
      _requestFrameUpdate();
    });

    // Watchdog heartbeat: if connection is idle for >200ms, keep stream alive
    _watchdogTimer?.cancel();
    _watchdogTimer = Timer.periodic(const Duration(milliseconds: 200), (_) {
      if (DateTime.now().difference(_lastFrameReceived).inMilliseconds > 180) {
        _requestFrameUpdate();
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

  void _requestFrameUpdate() {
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

    // Reuse pre-allocated decode buffer to avoid 8MB GC allocation per frame
    if (_decodeBuffer == null || _decodeBuffer!.lengthInBytes != frameBuffer.lengthInBytes) {
      _decodeBuffer = Uint8List(frameBuffer.lengthInBytes);
    }
    _decodeBuffer!.setRange(0, frameBuffer.lengthInBytes, frameBuffer.buffer.asUint8List());

    ui.decodeImageFromPixels(
      _decodeBuffer!,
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

        // Promptly request the next frame for continuous real-time rendering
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
    _liveUpdateTimer?.cancel();
    _watchdogTimer?.cancel();
    _frameRequestDebounce?.cancel();
    _longPressTimer?.cancel();
    _currentImage?.dispose();
    _currentImage = null;
    _frameBuffer = none();
  }

  @override
  void dispose() {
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
    _isolateSendPort.match(
      () {},
      (sendPort) => sendPort.send(
        RemoteFrameBufferIsolateSendMessage.pointerEvent(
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
        ),
      ),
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

  void sendClick({bool rightClick = false, bool doubleClick = false, bool middleClick = false}) {
    HapticFeedback.lightImpact();
    final px = _cursorX.toInt();
    final py = _cursorY.toInt();
    _requestFrameUpdate();

    if (rightClick) {
      sendPointer(x: px, y: py, button3Down: true);
      Future.delayed(const Duration(milliseconds: 50), () {
        sendPointer(x: px, y: py, button3Down: false);
      });
      return;
    }

    if (middleClick) {
      sendPointer(x: px, y: py, button2Down: true);
      Future.delayed(const Duration(milliseconds: 50), () {
        sendPointer(x: px, y: py, button2Down: false);
      });
      return;
    }

    sendPointer(x: px, y: py, button1Down: true);
    Future.delayed(const Duration(milliseconds: 50), () {
      sendPointer(x: px, y: py, button1Down: false);
      if (doubleClick) {
        Future.delayed(const Duration(milliseconds: 60), () {
          sendPointer(x: px, y: py, button1Down: true);
          Future.delayed(const Duration(milliseconds: 50), () {
            sendPointer(x: px, y: py, button1Down: false);
          });
        });
      }
    });
  }

  void sendScroll({required bool up}) {
    HapticFeedback.selectionClick();
    final px = _cursorX.toInt();
    final py = _cursorY.toInt();
    _requestFrameUpdate();
    if (up) {
      sendPointer(x: px, y: py, button4Down: true);
      Future.delayed(const Duration(milliseconds: 30), () {
        sendPointer(x: px, y: py, button4Down: false);
      });
    } else {
      sendPointer(x: px, y: py, button5Down: true);
      Future.delayed(const Duration(milliseconds: 30), () {
        sendPointer(x: px, y: py, button5Down: false);
      });
    }
  }

  void sendKey({required bool down, required int key}) {
    _requestFrameUpdate();
    _isolateSendPort.match(
      () {},
      (sendPort) => sendPort.send(
        RemoteFrameBufferIsolateSendMessage.keyEvent(
          down: down,
          key: key,
        ),
      ),
    );
  }

  void sendLogicalKey(LogicalKeyboardKey key) {
    final xKey = key.asXWindowSystemKey();
    sendKey(down: true, key: xKey);
    Future.delayed(const Duration(milliseconds: 30), () {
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

    final double offsetX = (viewportSize.width > canvasSize.width) ? (viewportSize.width - canvasSize.width) / 2 : 0.0;
    final double offsetY = (viewportSize.height > canvasSize.height) ? (viewportSize.height - canvasSize.height) / 2 : 0.0;

    final double localX = scenePoint.dx - offsetX;
    final double localY = scenePoint.dy - offsetY;

    if (localX < 0 || localX > canvasSize.width || localY < 0 || localY > canvasSize.height) {
      return null;
    }

    final double rx = (localX / canvasSize.width) * _remoteWidth;
    final double ry = (localY / canvasSize.height) * _remoteHeight;

    return Offset(
      rx.clamp(0.0, _remoteWidth - 1.0),
      ry.clamp(0.0, _remoteHeight - 1.0),
    );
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
        _longPressTimer = Timer(const Duration(milliseconds: 450), () {
          if (_activePointers.length == 1 && !_isSingleFingerDragging && mounted) {
            HapticFeedback.mediumImpact();
            final remotePos = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
            if (remotePos != null) {
              _cursorX = remotePos.dx;
              _cursorY = remotePos.dy;
              sendClick(rightClick: true);
            }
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
      if (dist > 14) {
        _longPressTimer?.cancel();
      }

      if (_currentMode == VncInteractionMode.panZoom) {
        // Safe navigation mode: touches pan freely via InteractiveViewer
        return;
      }

      if (_currentMode == VncInteractionMode.touch) {
        // Direct Touch mode: single finger taps / drags remote elements directly (never pans screen)
        if (_isDragLocked || _isSingleFingerDragging || dist > 18) {
          _isSingleFingerDragging = true;
          final remotePos = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
          if (remotePos != null) {
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: true);
          }
        }
      } else if (_currentMode == VncInteractionMode.trackpad) {
        // Virtual Trackpad mode: single finger moves mouse cursor across desktop smoothly
        // Screen frame stays COMPLETELY fixed in place!
        _cursorX = (_cursorX + event.localDelta.dx * widget.mouseSensitivity).clamp(0.0, _remoteWidth - 1.0);
        _cursorY = (_cursorY + event.localDelta.dy * widget.mouseSensitivity).clamp(0.0, _remoteHeight - 1.0);
        sendPointer(
          x: _cursorX.toInt(),
          y: _cursorY.toInt(),
          button1Down: _isDragLocked || _isSingleFingerDragging,
        );
        setState(() {}); // Synchronous local mouse pointer rendering
      }
    } else if (_activePointers.length >= 2) {
      if (_twoFingerDownPos != null && (event.localPosition - _twoFingerDownPos!).distance > 16) {
        _twoFingerMoved = true;
      }
      if (_currentMode == VncInteractionMode.trackpad) {
        // Two-finger gesture: vertical swipe scrolls mouse wheel, otherwise pans desktop viewport
        if (event.localDelta.dy.abs() > 3.5 && event.localDelta.dx.abs() < 5.0) {
          sendScroll(up: event.localDelta.dy < 0);
        } else {
          final matrix = _transformationController.value.clone();
          matrix.translate(event.localDelta.dx, event.localDelta.dy);
          _transformationController.value = matrix;
        }
      } else if (_currentMode == VncInteractionMode.touch) {
        // In Touch mode, two fingers pan the desktop canvas
        final matrix = _transformationController.value.clone();
        matrix.translate(event.localDelta.dx, event.localDelta.dy);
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
      } else if (dist < 18 && elapsed < 380) {
        if (_currentMode == VncInteractionMode.trackpad) {
          // Trackpad tap: Left click at the CURRENT mouse cursor position!
          // NEVER jump the cursor to where the finger tapped!
          final isDouble = _lastTapUpTime != null &&
              now.difference(_lastTapUpTime!).inMilliseconds < 320;

          if (isDouble) {
            HapticFeedback.lightImpact();
            sendClick(doubleClick: true);
            _lastTapUpTime = null;
          } else {
            HapticFeedback.selectionClick();
            sendClick();
            _lastTapUpTime = now;
          }
        } else if (_currentMode == VncInteractionMode.touch) {
          // Direct Touch: Tap at exact remote pixel
          final remotePos = _toRemoteCoords(event.localPosition, canvasSize, viewportSize);
          if (remotePos != null) {
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;

            final isDouble = _lastTapUpTime != null &&
                now.difference(_lastTapUpTime!).inMilliseconds < 320 &&
                _lastTapUpPos != null &&
                (event.localPosition - _lastTapUpPos!).distance < 30;

            if (isDouble) {
              HapticFeedback.lightImpact();
              sendClick(doubleClick: true);
              _lastTapUpTime = null;
              _lastTapUpPos = null;
            } else {
              HapticFeedback.selectionClick();
              sendClick();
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
        if (elapsed < 350) {
          HapticFeedback.mediumImpact();
          sendClick(rightClick: true);
        }
      }
    }

    _activePointers.remove(event.pointer);
  }

  void _handlePointerCancel(PointerCancelEvent event) {
    _longPressTimer?.cancel();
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
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                RawImage(
                  image: _currentImage,
                  fit: BoxFit.contain,
                  width: canvasSize.width,
                  height: canvasSize.height,
                ),
                // Crisp hardware-style mouse cursor overlay in Trackpad mode
                if (_currentMode == VncInteractionMode.trackpad)
                  Positioned(
                    left: (_cursorX / _remoteWidth) * canvasSize.width,
                    top: (_cursorY / _remoteHeight) * canvasSize.height,
                    child: IgnorePointer(
                      child: _VirtualMousePointer(
                        isDragLocked: _isDragLocked,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        );

        return Stack(
          children: [
            Listener(
              behavior: HitTestBehavior.translucent,
              onPointerDown: (e) => _handlePointerDown(e, canvasSize, viewportSize),
              onPointerMove: (e) => _handlePointerMove(e, canvasSize, viewportSize),
              onPointerUp: (e) => _handlePointerUp(e, canvasSize, viewportSize),
              onPointerCancel: _handlePointerCancel,
              child: InteractiveViewer(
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
            ),

            // ── Right-Side Manual Touch Scrollbar ──
            Positioned(
              right: 0,
              top: 80,
              bottom: 120,
              width: 30,
              child: GestureDetector(
                behavior: HitTestBehavior.translucent,
                onVerticalDragUpdate: (details) {
                  if (details.delta.dy.abs() < 1.0) return;
                  final up = details.delta.dy < 0;
                  sendScroll(up: up);
                },
                child: Container(
                  margin: const EdgeInsets.symmetric(vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFF0F172A).withValues(alpha: 0.85),
                    borderRadius: const BorderRadius.horizontal(left: Radius.circular(10)),
                    border: Border.all(color: const Color(0xFF6366F1).withValues(alpha: 0.4), width: 0.8),
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      const Padding(
                        padding: EdgeInsets.only(top: 6),
                        child: Icon(Icons.arrow_drop_up, size: 18, color: Color(0xFF94A3B8)),
                      ),
                      Container(
                        width: 4,
                        height: 48,
                        decoration: BoxDecoration(
                          color: const Color(0xFF6366F1),
                          borderRadius: BorderRadius.circular(4),
                        ),
                      ),
                      const Padding(
                        padding: EdgeInsets.only(bottom: 6),
                        child: Icon(Icons.arrow_drop_down, size: 18, color: Color(0xFF94A3B8)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _VirtualMousePointer extends StatelessWidget {
  const _VirtualMousePointer({required this.isDragLocked});

  final bool isDragLocked;

  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      size: const Size(20, 24),
      painter: _MousePointerPainter(isDragLocked: isDragLocked),
    );
  }
}

class _MousePointerPainter extends CustomPainter {
  _MousePointerPainter({required this.isDragLocked});

  final bool isDragLocked;

  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 18)
      ..lineTo(4.5, 14.5)
      ..lineTo(8, 22)
      ..lineTo(11, 20.5)
      ..lineTo(7.5, 13)
      ..lineTo(14, 13)
      ..close();

    // Drop shadow for visibility on dark/light desktops
    canvas.drawPath(
      path.shift(const Offset(1.2, 1.8)),
      Paint()
        ..color = Colors.black.withValues(alpha: 0.55)
        ..style = PaintingStyle.fill
        ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 2),
    );

    // Thick crisp black border
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.black
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeJoin = StrokeJoin.round,
    );

    // White fill or vibrant cyan when drag locked
    canvas.drawPath(
      path,
      Paint()
        ..color = isDragLocked ? const Color(0xFF38BDF8) : Colors.white
        ..style = PaintingStyle.fill,
    );

    // Drag lock circular badge
    if (isDragLocked) {
      final badgeCenter = const Offset(16, 7);
      canvas.drawCircle(badgeCenter, 6, Paint()..color = const Color(0xFF0284C7));
      canvas.drawCircle(badgeCenter, 4, Paint()..color = Colors.white);
      canvas.drawCircle(badgeCenter, 2, Paint()..color = const Color(0xFF0284C7));
    }
  }

  @override
  bool shouldRepaint(covariant _MousePointerPainter oldDelegate) =>
      oldDelegate.isDragLocked != isDragLocked;
}
