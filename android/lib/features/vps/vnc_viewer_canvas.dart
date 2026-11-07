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
  touch, // Direct Touchscreen: tap at (x,y) clicks (x,y)
  trackpad, // Relative Trackpad: moving finger moves remote mouse cursor
  panZoom, // Pan & Zoom canvas
}

enum VncDisplayFit {
  fitDevice, // Scaled to fit mobile screen maintaining aspect ratio
  stretch, // Stretched to fill mobile screen
  oneToOne, // 1:1 Native pixel resolution
  customScale, // Custom zoom factor
}

/// High-performance interactive VNC Canvas Viewer with:
/// - Instant native memory block copying (no CPU freezing / hang)
/// - Framerate governor to protect main UI thread from decoding floods
/// - Direct Touchscreen Mode & Virtual Trackpad Mouse Pointer gestures
/// - Two-finger scroll (Mouse wheel up/down)
/// - Two-finger tap / Long-press (Right Click)
/// - Display size controls (Device Fit, Stretch, 1:1, Custom Zoom)
/// - Full keyboard shortcut synchronization (Enter, Backspace, Tab, Esc)
class VncViewerCanvas extends StatefulWidget {
  const VncViewerCanvas({
    super.key,
    required this.hostName,
    required this.port,
    this.password,
    this.interactionMode = VncInteractionMode.trackpad,
    this.displayFit = VncDisplayFit.fitDevice,
    this.customScale = 1.0,
    this.mouseSensitivity = 1.4,
    this.onInteractionModeChanged,
    this.onDisplayFitChanged,
    this.onScaleChanged,
    this.onError,
    this.connectingWidget,
  });

  final String hostName;
  final int port;
  final String? password;
  final VncInteractionMode interactionMode;
  final VncDisplayFit displayFit;
  final double customScale;
  final double mouseSensitivity;
  final ValueChanged<VncInteractionMode>? onInteractionModeChanged;
  final ValueChanged<VncDisplayFit>? onDisplayFitChanged;
  final ValueChanged<double>? onScaleChanged;
  final void Function(Object error)? onError;
  final Widget? connectingWidget;

  @override
  State<VncViewerCanvas> createState() => VncViewerCanvasState();
}

class VncViewerCanvasState extends State<VncViewerCanvas> {
  Option<ByteData> _frameBuffer = none();
  ui.Image? _currentImage;
  Option<Isolate> _isolate = none();
  Option<SendPort> _isolateSendPort = none();
  Option<StreamSubscription<Object?>> _streamSubscription = none();
  Timer? _clipboardTimer;
  Timer? _frameRequestDebounce;

  int _remoteWidth = 1024;
  int _remoteHeight = 768;

  // Trackpad cursor position on remote screen
  double _cursorX = 512;
  double _cursorY = 384;
  bool _isDragging = false;
  int _pointerDownCount = 0;
  Offset _lastTwoFingerOffset = Offset.zero;

  // Performance & Non-blocking decode locks
  bool _isDecoding = false;
  bool _needsDecode = false;
  DateTime _lastFrameRequest = DateTime.now();

  late VncInteractionMode _currentMode;
  late VncDisplayFit _currentFit;
  late double _currentScale;

  @override
  void initState() {
    super.initState();
    _currentMode = widget.interactionMode;
    _currentFit = widget.displayFit;
    _currentScale = widget.customScale;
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
    if (widget.customScale != oldWidget.customScale) {
      setState(() => _currentScale = widget.customScale);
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
              _remoteWidth = update.frameBufferWidth;
              _remoteHeight = update.frameBufferHeight;

              if (_frameBuffer.isNone()) {
                _frameBuffer = some(
                  ByteData(update.frameBufferHeight * update.frameBufferWidth * 4),
                );
                // Center cursor on initial frame
                _cursorX = _remoteWidth / 2;
                _cursorY = _remoteHeight / 2;
              }

              _frameBuffer.match(
                () {},
                (frameBuffer) {
                  final int fbWidth = update.frameBufferWidth;
                  final Uint32List fbU32 = frameBuffer.buffer.asUint32List();

                  // High-speed native memory copy (takes ~0.05ms)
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

                  // Non-blocking frame decode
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

    // Clipboard sync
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

  void _triggerFrameDecode(ByteData frameBuffer, int width, int height) {
    if (_isDecoding) {
      _needsDecode = true;
      return;
    }

    _isDecoding = true;
    _needsDecode = false;

    // Use immutable copy to prevent race condition during render
    final pixels = Uint8List.fromList(frameBuffer.buffer.asUint8List());

    ui.decodeImageFromPixels(
      pixels,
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

        // Rate-limit frameBufferUpdateRequest to max ~30-40 fps to prevent Android binder / memory saturation
        final now = DateTime.now();
        final elapsed = now.difference(_lastFrameRequest).inMilliseconds;
        final delayMs = elapsed < 28 ? (28 - elapsed) : 0;

        _frameRequestDebounce?.cancel();
        _frameRequestDebounce = Timer(Duration(milliseconds: delayMs), () {
          _lastFrameRequest = DateTime.now();
          _isolateSendPort.match(
            () {},
            (sendPort) => sendPort.send(
              const RemoteFrameBufferIsolateSendMessage.frameBufferUpdateRequest(),
            ),
          );

          if (_needsDecode && mounted) {
            _triggerFrameDecode(frameBuffer, width, height);
          }
        });
      },
    );
  }

  void _disposeVnc() {
    _streamSubscription.match(() {}, (sub) => sub.cancel());
    _isolate.match(() {}, (iso) => iso.kill(priority: Isolate.immediate));
    _clipboardTimer?.cancel();
    _frameRequestDebounce?.cancel();
    _currentImage?.dispose();
    _currentImage = null;
    _frameBuffer = none();
  }

  @override
  void dispose() {
    _disposeVnc();
    super.dispose();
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

  void sendClick({bool rightClick = false, bool doubleClick = false}) {
    HapticFeedback.lightImpact();
    final px = _cursorX.toInt();
    final py = _cursorY.toInt();

    if (rightClick) {
      sendPointer(x: px, y: py, button3Down: true);
      Future.delayed(const Duration(milliseconds: 50), () {
        sendPointer(x: px, y: py, button3Down: false);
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

  void setCustomScale(double scale) {
    setState(() => _currentScale = scale);
    widget.onScaleChanged?.call(scale);
  }

  // Calculate coordinates on the remote desktop based on local viewport touch
  Offset _toRemoteCoords(Offset localPos, Size targetSize) {
    final double scaleX = _remoteWidth / targetSize.width;
    final double scaleY = _remoteHeight / targetSize.height;
    return Offset(
      (localPos.dx * scaleX).clamp(0.0, _remoteWidth - 1.0),
      (localPos.dy * scaleY).clamp(0.0, _remoteHeight - 1.0),
    );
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

        double targetW = screenWidth;
        double targetH = screenHeight;
        BoxFit fit = BoxFit.contain;

        switch (_currentFit) {
          case VncDisplayFit.fitDevice:
            fit = BoxFit.contain;
            final double aspect = _remoteWidth / _remoteHeight;
            if (screenWidth / screenHeight > aspect) {
              targetW = screenHeight * aspect;
              targetH = screenHeight;
            } else {
              targetW = screenWidth;
              targetH = screenWidth / aspect;
            }
            break;
          case VncDisplayFit.stretch:
            fit = BoxFit.fill;
            targetW = screenWidth;
            targetH = screenHeight;
            break;
          case VncDisplayFit.oneToOne:
            fit = BoxFit.none;
            targetW = _remoteWidth.toDouble();
            targetH = _remoteHeight.toDouble();
            break;
          case VncDisplayFit.customScale:
            fit = BoxFit.contain;
            targetW = screenWidth * _currentScale;
            targetH = screenHeight * _currentScale;
            break;
        }

        final targetSize = Size(targetW, targetH);
        final scaleRatio = _remoteWidth / targetSize.width;

        Widget canvasWidget = RawImage(
          image: _currentImage,
          fit: fit,
          width: targetSize.width,
          height: targetSize.height,
        );

        // Virtual Mouse Cursor Overlay for Trackpad Mode
        if (_currentMode == VncInteractionMode.trackpad) {
          final cursorLocalX = (_cursorX / _remoteWidth) * targetSize.width;
          final cursorLocalY = (_cursorY / _remoteHeight) * targetSize.height;

          canvasWidget = Stack(
            clipBehavior: Clip.none,
            children: [
              canvasWidget,
              Positioned(
                left: cursorLocalX,
                top: cursorLocalY,
                child: IgnorePointer(
                  child: CustomPaint(
                    size: const Size(18, 18),
                    painter: _MouseCursorPainter(isDragging: _isDragging),
                  ),
                ),
              ),
            ],
          );
        }

        // Wrap with Gesture Listeners
        final interactiveCanvas = _buildGestureSurface(canvasWidget, targetSize, scaleRatio);

        if (_currentFit == VncDisplayFit.oneToOne || _currentFit == VncDisplayFit.customScale) {
          return InteractiveViewer(
            panEnabled: _currentMode == VncInteractionMode.panZoom,
            scaleEnabled: _currentMode == VncInteractionMode.panZoom,
            minScale: 0.5,
            maxScale: 4.0,
            child: Center(child: interactiveCanvas),
          );
        }

        return Center(child: interactiveCanvas);
      },
    );
  }

  Widget _buildGestureSurface(Widget child, Size targetSize, double scaleRatio) {
    return Listener(
      onPointerDown: (event) {
        _pointerDownCount++;
        if (_pointerDownCount == 2) {
          _lastTwoFingerOffset = event.position;
        }
      },
      onPointerMove: (event) {
        if (_pointerDownCount == 2) {
          final dy = event.position.dy - _lastTwoFingerOffset.dy;
          if (dy.abs() > 12) {
            sendScroll(up: dy > 0);
            _lastTwoFingerOffset = event.position;
          }
        }
      },
      onPointerUp: (event) {
        _pointerDownCount = (_pointerDownCount - 1).clamp(0, 10);
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) {
          if (_currentMode == VncInteractionMode.touch) {
            final remotePos = _toRemoteCoords(details.localPosition, targetSize);
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: true);
          }
        },
        onTapUp: (details) {
          if (_currentMode == VncInteractionMode.touch) {
            final remotePos = _toRemoteCoords(details.localPosition, targetSize);
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: false);
          } else if (_currentMode == VncInteractionMode.trackpad) {
            sendClick();
          }
        },
        onDoubleTap: () {
          sendClick(doubleClick: true);
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          if (_currentMode == VncInteractionMode.trackpad) {
            setState(() => _isDragging = !_isDragging);
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: _isDragging,
            );
          } else {
            sendClick(rightClick: true);
          }
        },
        onSecondaryTap: () {
          HapticFeedback.selectionClick();
          sendClick(rightClick: true);
        },
        onPanStart: (details) {
          if (_currentMode == VncInteractionMode.touch) {
            final remotePos = _toRemoteCoords(details.localPosition, targetSize);
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: true);
          }
        },
        onPanUpdate: (details) {
          if (_pointerDownCount >= 2) return; // Handled by 2-finger scroll in Listener

          if (_currentMode == VncInteractionMode.touch) {
            final remotePos = _toRemoteCoords(details.localPosition, targetSize);
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: true);
            setState(() {});
          } else if (_currentMode == VncInteractionMode.trackpad) {
            final dx = details.delta.dx * scaleRatio * widget.mouseSensitivity;
            final dy = details.delta.dy * scaleRatio * widget.mouseSensitivity;
            setState(() {
              _cursorX = (_cursorX + dx).clamp(0.0, _remoteWidth - 1.0);
              _cursorY = (_cursorY + dy).clamp(0.0, _remoteHeight - 1.0);
            });
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: _isDragging,
            );
          }
        },
        onPanEnd: (details) {
          if (_currentMode == VncInteractionMode.touch) {
            sendPointer(x: _cursorX.toInt(), y: _cursorY.toInt(), button1Down: false);
          }
        },
        child: child,
      ),
    );
  }
}

/// Custom painter that draws a crisp, high-visibility mouse cursor with drop shadow
class _MouseCursorPainter extends CustomPainter {
  _MouseCursorPainter({required this.isDragging});
  final bool isDragging;

  @override
  void paint(Canvas canvas, Size size) {
    final shadowPaint = Paint()
      ..color = Colors.black.withValues(alpha: 0.6)
      ..style = PaintingStyle.fill;

    final bodyPaint = Paint()
      ..color = isDragging ? const Color(0xFF10B981) : Colors.white
      ..style = PaintingStyle.fill;

    final borderPaint = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.4;

    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(0, 15)
      ..lineTo(4, 11)
      ..lineTo(7.5, 17)
      ..lineTo(9.5, 16)
      ..lineTo(6, 10)
      ..lineTo(11, 10)
      ..close();

    // Draw shadow
    canvas.save();
    canvas.translate(1.5, 1.5);
    canvas.drawPath(path, shadowPaint);
    canvas.restore();

    // Draw body & border
    canvas.drawPath(path, bodyPaint);
    canvas.drawPath(path, borderPaint);
  }

  @override
  bool shouldRepaint(covariant _MouseCursorPainter oldDelegate) =>
      oldDelegate.isDragging != isDragging;
}
