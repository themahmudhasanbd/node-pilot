// ignore_for_file: implementation_imports, deprecated_member_use, depend_on_referenced_packages
import 'dart:async';
import 'dart:isolate';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:dart_rfb/dart_rfb.dart';
import 'package:flutter/material.dart' hide Image;
import 'package:flutter/services.dart';
import 'package:flutter_rfb/src/remote_frame_buffer_client_isolate.dart';
import 'package:flutter_rfb/src/remote_frame_buffer_isolate_messages.dart';
import 'package:flutter_rfb/src/extensions/logical_keyboard_key_extensions.dart';
import 'package:fpdart/fpdart.dart' hide State;
import '../../core/theme/app_theme.dart';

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

/// Advanced interactive VNC Canvas Viewer with:
/// - Direct Touch & Virtual Trackpad Mouse Pointer gestures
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

  int _remoteWidth = 1024;
  int _remoteHeight = 768;

  // Trackpad cursor position on remote screen
  double _cursorX = 512;
  double _cursorY = 384;
  bool _isDragging = false;
  int _pointerDownCount = 0;
  Offset _lastTwoFingerOffset = Offset.zero;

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
                (frameBuffer) async {
                  for (final rectangle in update.update.rectangles) {
                    await rectangle.encodingType.when(
                      copyRect: () async {
                        final int sourceX = rectangle.byteData.getUint16(0);
                        final int sourceY = rectangle.byteData.getUint16(2);
                        final BytesBuilder bytesBuilder = BytesBuilder();
                        for (int row = 0; row < rectangle.height; row++) {
                          for (int column = 0; column < rectangle.width; column++) {
                            bytesBuilder.add(
                              frameBuffer.buffer.asUint8List(
                                ((sourceY + row) * update.frameBufferWidth + sourceX + column) * 4,
                                4,
                              ),
                            );
                          }
                        }
                        _updateFrameBufferDirect(
                          frameBuffer: frameBuffer,
                          frameBufferSize: Size(
                            update.frameBufferWidth.toDouble(),
                            update.frameBufferHeight.toDouble(),
                          ),
                          rectangle: rectangle.copyWith(
                            encodingType: const RemoteFrameBufferEncodingType.raw(),
                            byteData: ByteData.sublistView(bytesBuilder.toBytes()),
                          ),
                        );
                      },
                      raw: () async {
                        _updateFrameBufferDirect(
                          frameBuffer: frameBuffer,
                          frameBufferSize: Size(
                            update.frameBufferWidth.toDouble(),
                            update.frameBufferHeight.toDouble(),
                          ),
                          rectangle: rectangle,
                        );
                      },
                      unsupported: (ByteData bytes) async {},
                    );
                  }

                  ui.decodeImageFromPixels(
                    frameBuffer.buffer.asUint8List(),
                    update.frameBufferWidth,
                    update.frameBufferHeight,
                    ui.PixelFormat.bgra8888,
                    (image) {
                      if (mounted) {
                        setState(() {
                          _currentImage?.dispose();
                          _currentImage = image;
                        });
                        _isolateSendPort.match(
                          () {},
                          (sendPort) => sendPort.send(
                            const RemoteFrameBufferIsolateSendMessage.frameBufferUpdateRequest(),
                          ),
                        );
                      }
                    },
                  );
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

  void _disposeVnc() {
    _clipboardTimer?.cancel();
    _streamSubscription.match(
      () {},
      (sub) => unawaited(sub.cancel()),
    );
    _currentImage?.dispose();
    _currentImage = null;
    _isolate.match(
      () {},
      (iso) => iso.kill(),
    );
    _frameBuffer = none();
  }

  @override
  void dispose() {
    _disposeVnc();
    super.dispose();
  }

  /// Sends raw pointer event to remote RFB session
  void sendPointer({
    required int x,
    required int y,
    bool button1Down = false,
    bool button2Down = false,
    bool button3Down = false,
    bool button4Down = false,
    bool button5Down = false,
  }) {
    final clampedX = x.clamp(0, _remoteWidth - 1);
    final clampedY = y.clamp(0, _remoteHeight - 1);

    _isolateSendPort.match(
      () {},
      (sendPort) => sendPort.send(
        RemoteFrameBufferIsolateSendMessage.pointerEvent(
          button1Down: button1Down,
          button2Down: button2Down,
          button3Down: button3Down,
          button4Down: button4Down, // Wheel Up
          button5Down: button5Down, // Wheel Down
          button6Down: false,
          button7Down: false,
          button8Down: false,
          x: clampedX,
          y: clampedY,
        ),
      ),
    );
  }

  /// Sends X11 keycode to RFB session
  void sendKey({required bool down, required int key}) {
    _isolateSendPort.match(
      () {},
      (sendPort) => sendPort.send(
        RemoteFrameBufferIsolateSendMessage.keyEvent(down: down, key: key),
      ),
    );
  }

  /// Sends logical key press & release
  void sendLogicalKey(LogicalKeyboardKey key) {
    final x11Key = key.asXWindowSystemKey();
    sendKey(down: true, key: x11Key);
    Future.delayed(const Duration(milliseconds: 35), () {
      sendKey(down: false, key: x11Key);
    });
  }

  /// Sends mouse click at current cursor
  void sendClick({bool rightClick = false, bool doubleClick = false}) {
    final x = _cursorX.toInt();
    final y = _cursorY.toInt();

    if (rightClick) {
      sendPointer(x: x, y: y, button3Down: true);
      Future.delayed(const Duration(milliseconds: 50), () {
        sendPointer(x: x, y: y, button3Down: false);
      });
    } else if (doubleClick) {
      sendPointer(x: x, y: y, button1Down: true);
      Future.delayed(const Duration(milliseconds: 40), () {
        sendPointer(x: x, y: y, button1Down: false);
        Future.delayed(const Duration(milliseconds: 60), () {
          sendPointer(x: x, y: y, button1Down: true);
          Future.delayed(const Duration(milliseconds: 40), () {
            sendPointer(x: x, y: y, button1Down: false);
          });
        });
      });
    } else {
      sendPointer(x: x, y: y, button1Down: true);
      Future.delayed(const Duration(milliseconds: 50), () {
        sendPointer(x: x, y: y, button1Down: false);
      });
    }
  }

  /// Sends mouse wheel scroll
  void sendScroll({required bool up}) {
    final x = _cursorX.toInt();
    final y = _cursorY.toInt();
    sendPointer(x: x, y: y, button4Down: up, button5Down: !up);
    Future.delayed(const Duration(milliseconds: 40), () {
      sendPointer(x: x, y: y);
    });
  }

  static void _updateFrameBufferDirect({
    required ByteData frameBuffer,
    required Size frameBufferSize,
    required RemoteFrameBufferClientUpdateRectangle rectangle,
  }) {
    for (int y = 0; y < rectangle.height; y++) {
      for (int x = 0; x < rectangle.width; x++) {
        final int frameBufferX = rectangle.x + x;
        final int frameBufferY = rectangle.y + y;
        final int pixelBytes = rectangle.byteData.getUint32((y * rectangle.width + x) * 4);
        frameBuffer.setUint32(
          ((frameBufferY * frameBufferSize.width + frameBufferX) * 4).toInt(),
          pixelBytes,
        );
      }
    }
  }

  // Translates local widget coordinate to remote desktop coordinate
  Offset _toRemoteCoords(Offset local, Size renderSize) {
    if (renderSize.width <= 0 || renderSize.height <= 0) return Offset.zero;
    final rx = (local.dx / renderSize.width * _remoteWidth).clamp(0.0, _remoteWidth - 1.0);
    final ry = (local.dy / renderSize.height * _remoteHeight).clamp(0.0, _remoteHeight - 1.0);
    return Offset(rx, ry);
  }

  // Translates remote coordinate to local render coordinate
  Offset _toLocalCoords(double rx, double ry, Size renderSize) {
    if (_remoteWidth <= 0 || _remoteHeight <= 0) return Offset.zero;
    final lx = (rx / _remoteWidth * renderSize.width);
    final ly = (ry / _remoteHeight * renderSize.height);
    return Offset(lx, ly);
  }

  @override
  Widget build(BuildContext context) {
    if (_currentImage == null) {
      return widget.connectingWidget ??
          Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const CircularProgressIndicator(color: AppColors.primary),
                const SizedBox(height: 14),
                Text(
                  'Negotiating RFB Framebuffer on Port ${widget.port}…',
                  style: const TextStyle(color: AppColors.textSecondary, fontSize: 13),
                ),
              ],
            ),
          );
    }

    return LayoutBuilder(
      builder: (context, constraints) {
        final availableSize = Size(constraints.maxWidth, constraints.maxHeight);

        // Compute render box size depending on display fit
        Size targetSize;
        switch (_currentFit) {
          case VncDisplayFit.fitDevice:
            final aspect = _remoteWidth / _remoteHeight;
            if (availableSize.width / availableSize.height > aspect) {
              targetSize = Size(availableSize.height * aspect, availableSize.height);
            } else {
              targetSize = Size(availableSize.width, availableSize.width / aspect);
            }
            break;
          case VncDisplayFit.stretch:
            targetSize = availableSize;
            break;
          case VncDisplayFit.oneToOne:
            targetSize = Size(_remoteWidth.toDouble(), _remoteHeight.toDouble());
            break;
          case VncDisplayFit.customScale:
            targetSize = Size(
              _remoteWidth.toDouble() * _currentScale,
              _remoteHeight.toDouble() * _currentScale,
            );
            break;
        }

        Widget canvasWidget = SizedBox(
          width: targetSize.width,
          height: targetSize.height,
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 1. Raw Framebuffer Image
              RawImage(
                image: _currentImage,
                fit: _currentFit == VncDisplayFit.stretch ? BoxFit.fill : BoxFit.contain,
              ),

              // 2. Visible Mouse Cursor overlay (Trackpad Mode)
              if (_currentMode == VncInteractionMode.trackpad)
                Positioned(
                  left: _toLocalCoords(_cursorX, _cursorY, targetSize).dx - 2,
                  top: _toLocalCoords(_cursorX, _cursorY, targetSize).dy - 2,
                  child: IgnorePointer(
                    child: CustomPaint(
                      size: const Size(20, 20),
                      painter: _MouseCursorPainter(isDragging: _isDragging),
                    ),
                  ),
                ),

              // 3. Gesture Interceptor
              Positioned.fill(
                child: _buildGestureLayer(targetSize),
              ),
            ],
          ),
        );

        if (_currentMode == VncInteractionMode.panZoom ||
            _currentFit == VncDisplayFit.oneToOne ||
            _currentFit == VncDisplayFit.customScale) {
          return InteractiveViewer(
            minScale: 0.4,
            maxScale: 4.0,
            constrained: false,
            child: canvasWidget,
          );
        }

        return Center(child: canvasWidget);
      },
    );
  }

  Widget _buildGestureLayer(Size targetSize) {
    if (_currentMode == VncInteractionMode.panZoom) {
      // In Pan & Zoom mode, gestures are handled by InteractiveViewer
      return const SizedBox.shrink();
    }

    return Listener(
      onPointerDown: (event) {
        _pointerDownCount++;
        if (_pointerDownCount == 1) {
          if (_currentMode == VncInteractionMode.touch) {
            // Touchscreen mode: move pointer immediately to touch position
            final remotePos = _toRemoteCoords(event.localPosition, targetSize);
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: true,
            );
            setState(() => _isDragging = true);
          }
        } else if (_pointerDownCount == 2) {
          _lastTwoFingerOffset = event.position;
        }
      },
      onPointerMove: (event) {
        if (_pointerDownCount == 1) {
          if (_currentMode == VncInteractionMode.touch) {
            // Drag on touchscreen
            final remotePos = _toRemoteCoords(event.localPosition, targetSize);
            _cursorX = remotePos.dx;
            _cursorY = remotePos.dy;
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: true,
            );
            setState(() {});
          } else if (_currentMode == VncInteractionMode.trackpad) {
            // Relative mouse movement (like laptop touchpad)
            final dx = event.delta.dx * widget.mouseSensitivity;
            final dy = event.delta.dy * widget.mouseSensitivity;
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
        } else if (_pointerDownCount == 2) {
          // Two-finger scroll gesture
          final dy = event.position.dy - _lastTwoFingerOffset.dy;
          if (dy.abs() > 14) {
            sendScroll(up: dy > 0);
            _lastTwoFingerOffset = event.position;
          }
        }
      },
      onPointerUp: (event) {
        _pointerDownCount = (_pointerDownCount - 1).clamp(0, 10);
        if (_pointerDownCount == 0) {
          if (_currentMode == VncInteractionMode.touch) {
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: false,
            );
            setState(() => _isDragging = false);
          } else if (_isDragging) {
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: false,
            );
            setState(() => _isDragging = false);
          }
        }
      },
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (_currentMode == VncInteractionMode.trackpad) {
            sendClick();
          }
        },
        onDoubleTap: () {
          sendClick(doubleClick: true);
        },
        onLongPress: () {
          HapticFeedback.mediumImpact();
          if (_currentMode == VncInteractionMode.trackpad) {
            // Toggle dragging in trackpad mode
            setState(() => _isDragging = !_isDragging);
            sendPointer(
              x: _cursorX.toInt(),
              y: _cursorY.toInt(),
              button1Down: _isDragging,
            );
          } else {
            // Right click on long press in touch mode
            sendClick(rightClick: true);
          }
        },
        onSecondaryTap: () {
          HapticFeedback.selectionClick();
          sendClick(rightClick: true);
        },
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
