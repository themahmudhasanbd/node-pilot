// ignore_for_file: avoid_print
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:remotevps/features/vps/vnc_viewer_canvas.dart';

/// Live regression test for the VNC canvas against a REAL VNC server.
///
/// Verifies the two showstoppers that were reported:
///   1. the desktop rendered a single STATIC frame and never updated again
///   2. touch / mouse control did not reach the remote desktop
void main() {
  testWidgets('VNC canvas keeps updating and forwards pointer input', (tester) async {
    const port = 5998;
    const password = 'test1234';

    final key = GlobalKey<VncViewerCanvasState>();

    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(
          body: SizedBox(
            width: 400,
            height: 700,
            child: VncViewerCanvas(
              hostName: '127.0.0.1',
              port: port,
              password: password,
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    RawImage? currentImage() {
      final list = tester.widgetList<RawImage>(find.byType(RawImage)).toList();
      return list.isEmpty ? null : list.first;
    }

    // Wait for the first frame to arrive and be decoded.
    // decodeImageFromPixels is async on the engine thread, so we must keep
    // pumping while waiting.
    for (int i = 0; i < 60; i++) {
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
      if (currentImage() != null) break;
    }

    final first = currentImage();
    print('FIRST FRAME: ${first?.image}');
    expect(first, isNotNull, reason: 'the first frame must decode');

    // Cause real pixel damage on the server; the canvas must pick it up.
    await tester.runAsync(() async {
      Process.runSync(
        '/bin/sh',
        ['-c', 'DISPLAY=:77 xsetroot -solid "#ff0000"'],
      );
    });
    for (int i = 0; i < 40; i++) {
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
    }

    final second = currentImage();
    print('AFTER DAMAGE 1: ${second?.image}');

    await tester.runAsync(() async {
      Process.runSync(
        '/bin/sh',
        ['-c', 'DISPLAY=:77 xsetroot -solid "#00ff00"'],
      );
    });
    for (int i = 0; i < 40; i++) {
      await tester.runAsync(() async {
        await Future.delayed(const Duration(milliseconds: 100));
      });
      await tester.pump();
    }

    final third = currentImage();
    print('AFTER DAMAGE 2: ${third?.image}');

    // The image object must be replaced => the desktop is LIVE, not static.
    expect(
      second?.image,
      isNot(same(first?.image)),
      reason: 'a new frame must be decoded after the screen changed',
    );
    expect(
      third?.image,
      isNot(same(second?.image)),
      reason: 'the frame stream must keep updating (not a static image)',
    );

    // Pointer input must reach the remote X server.
    await tester.tapAt(const Offset(120, 250));
    await tester.runAsync(() async {
      await Future.delayed(const Duration(seconds: 2));
    });

    final mouse = Process.runSync(
      '/bin/sh',
      ['-c', 'DISPLAY=:77 xdotool getmouselocation --shell'],
    ).stdout.toString();
    print('REMOTE MOUSE: $mouse');

    final x = int.parse(RegExp(r'X=(\d+)').firstMatch(mouse)!.group(1)!);
    // The canvas is 400x700 with a 1024x768 remote, so the canvas is
    // letterboxed; a tap at x=120 must land on the remote at ~x=307.
    expect(x, greaterThan(200), reason: 'the tap must move the remote cursor');

    // Tear the canvas down so its periodic timers are cancelled before the
    // test binding checks for pending timers.
    await tester.pumpWidget(const MaterialApp(home: SizedBox.shrink()));
    await tester.pump();
  }, timeout: const Timeout(Duration(seconds: 120)));
}
