import 'dart:io';
import 'dart:ui';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/app/player_drag_adjust.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('按播放画面算：中间一半高度，左半边亮度，右半边音量', () {
    // 手机竖屏的小画面（390 × 219）和横屏全屏（844 × 390）
    const portrait = Size(390, 219);
    expect(
      PlayerDragAdjust.targetAt(const Offset(100, 110), portrait),
      PlayerDragTarget.brightness,
    );
    expect(
      PlayerDragAdjust.targetAt(const Offset(300, 110), portrait),
      PlayerDragTarget.volume,
    );
    // 画面上下各四分之一不算（系统从边缘滑出的手势）
    expect(PlayerDragAdjust.targetAt(const Offset(100, 20), portrait), isNull);
    expect(PlayerDragAdjust.targetAt(const Offset(300, 200), portrait), isNull);
    const full = Size(844, 390);
    expect(
      PlayerDragAdjust.targetAt(const Offset(600, 195), full),
      PlayerDragTarget.volume,
    );
    expect(
      PlayerDragAdjust.targetAt(const Offset(200, 195), full),
      PlayerDragTarget.brightness,
    );
    expect(PlayerDragAdjust.targetAt(const Offset(1, 1), Size.zero), isNull);
  });

  test('手机上开始调亮度前关掉插件的渐变，只关一次', () async {
    const channel = MethodChannel('github.com/aaassseee/screen_brightness');
    var calls = <String>[];
    var messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add("${call.method} ${call.arguments ?? ""}".trim());
      return call.method == "getApplicationScreenBrightness" ? 0.4 : null;
    });
    PlayerDragAdjust.debugMobile = true;
    PlayerDragAdjust.debugReset();
    addTearDown(() {
      messenger.setMockMethodCallHandler(channel, null);
      PlayerDragAdjust.debugMobile = null;
      PlayerDragAdjust.debugReset();
    });

    expect(await PlayerDragAdjust.readBrightness(), 0.4);
    await PlayerDragAdjust.setBrightness(0.7);
    expect(await PlayerDragAdjust.readBrightness(), 0.4);
    expect(calls, [
      "setAnimate {isAnimate: false}",
      "getApplicationScreenBrightness",
      "setApplicationScreenBrightness {brightness: 0.7}",
      "getApplicationScreenBrightness",
    ]);
  });

  test('电脑上只有手指和触控笔能触发，鼠标不行', () {
    expect(PlayerDragAdjust.accepts(PointerDeviceKind.touch), isTrue);
    expect(PlayerDragAdjust.accepts(PointerDeviceKind.stylus), isTrue);
    var mobile = Platform.isAndroid || Platform.isIOS;
    expect(PlayerDragAdjust.accepts(PointerDeviceKind.mouse), mobile);
    expect(PlayerDragAdjust.accepts(PointerDeviceKind.trackpad), mobile);
    expect(PlayerDragAdjust.accepts(null), mobile);
  });

  test('往上滑变大，往下滑变小，到头就停', () {
    double value(double y) => PlayerDragAdjust.dragValue(
          start: 0.5,
          startY: 100,
          y: y,
          range: 100,
        );
    expect(value(100), 0.5);
    expect(value(50), 1.0);
    expect(value(75), 0.75);
    expect(value(150), 0.0);
    expect(value(-500), 1.0);
    expect(value(900), 0.0);
  });

  test('音量每档 5%', () {
    expect(PlayerDragAdjust.volumePercent(0), 0);
    expect(PlayerDragAdjust.volumePercent(0.52), 50);
    expect(PlayerDragAdjust.volumePercent(0.53), 55);
    expect(PlayerDragAdjust.volumePercent(1), 100);
  });
}
