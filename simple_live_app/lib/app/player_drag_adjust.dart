import 'dart:io';
import 'dart:ui' show Offset, Size;

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:screen_brightness/screen_brightness.dart';
import 'package:simple_live_app/app/custom_throttle.dart';
import 'package:simple_live_app/app/log.dart';

/// 竖向滑动调的是什么
enum PlayerDragTarget { brightness, volume }

/// 播放画面上竖向滑动调亮度和音量的公共部分
class PlayerDragAdjust {
  static bool get _mobile =>
      debugMobile ?? (Platform.isAndroid || Platform.isIOS);

  /// 测试里当成手机（true）或电脑（false），null 时看真的平台
  @visibleForTesting
  static bool? debugMobile;

  /// 手机平板都算；电脑上只有手指和触控笔算，鼠标拖动不调
  static bool accepts(PointerDeviceKind? kind) =>
      _mobile ||
      kind == PointerDeviceKind.touch ||
      kind == PointerDeviceKind.stylus;

  /// 手机调系统音量；电脑调播放器音量，和滚轮、音量条一致
  static bool get usesSystemVolume => _mobile;

  /// 从 [position] 开始的竖向滑动调什么；[position]、[size] 都按播放画面算（竖屏时画面只占
  /// 屏幕上面一块）。只认中间一半的高度，避开系统从屏幕边缘滑出的手势；左半边调亮度，
  /// 右半边调音量。不算数时返回 null
  static PlayerDragTarget? targetAt(Offset position, Size size) {
    if (size.isEmpty ||
        position.dy < size.height * 0.25 ||
        position.dy > size.height * 0.75) {
      return null;
    }
    return position.dx < size.width / 2
        ? PlayerDragTarget.brightness
        : PlayerDragTarget.volume;
  }

  /// 往上滑变大，滑过 [range] 变化 1（0-1，音量增强时到 [max]）
  static double dragValue({
    required double start,
    required double startY,
    required double y,
    required double range,
    double max = 1.0,
  }) =>
      (start + (startY - y) / range).clamp(0.0, max).toDouble();

  /// 音量每档 5%
  static int volumePercent(double value) => (value * 20).round() * 5;

  static bool _changed = false;
  static bool _useWmi = false;
  static double? _wmiOriginal;
  static bool _animationOff = false;

  /// 测试用：当成还没关过渐变
  @visibleForTesting
  static void debugReset() {
    _animationOff = false;
  }

  /// 手机上关掉插件的亮度渐变（只关一次）。iOS 上插件默认把每次调亮度做成约 1 秒的渐变，
  /// 滑动时每动一下都重新开始，亮度跟不上手指，慢慢滑时几乎不动
  static Future<void> _turnOffAnimation() async {
    if (_animationOff || !_mobile) {
      return;
    }
    _animationOff = true;
    try {
      await ScreenBrightness.instance.setAnimate(false);
    } catch (e) {
      Log.logPrint(e);
    }
  }

  /// 当前亮度（0-1），这台设备调不了时返回 null。滑动开始时先调用它，再调亮度。
  /// Windows 上的插件只能调外接显示器，笔记本内屏要走 WMI
  static Future<double?> readBrightness() async {
    await _turnOffAnimation();
    try {
      var value = await ScreenBrightness.instance.application;
      _useWmi = false;
      return value;
    } catch (e) {
      Log.logPrint(e);
    }
    if (!Platform.isWindows) {
      return null;
    }
    var value = await _wmiRead();
    _useWmi = value != null;
    if (value != null && !_changed) {
      _wmiOriginal = value;
    }
    return value;
  }

  static Future<void> setBrightness(double value) async {
    _changed = true;
    if (_useWmi) {
      await _wmiWrite(value);
      return;
    }
    try {
      await ScreenBrightness.instance.setApplicationScreenBrightness(value);
    } catch (e) {
      Log.logPrint(e);
    }
  }

  /// 手机马上生效；电脑上调亮度比较慢，节流
  static void applyBrightness(double value, DelayedThrottle? throttle) {
    if (_mobile) {
      setBrightness(value);
    } else {
      throttle?.invoke(() => setBrightness(value));
    }
  }

  /// 离开播放页时恢复；没有调过就什么都不做
  static Future<void> resetBrightness() async {
    if (!_changed) {
      return;
    }
    _changed = false;
    try {
      if (_useWmi) {
        var original = _wmiOriginal;
        if (original != null) {
          await _wmiWrite(original);
        }
      } else {
        await ScreenBrightness.instance.resetApplicationScreenBrightness();
      }
    } catch (e) {
      Log.logPrint(e);
    }
  }

  static Future<String?> _powershell(String script) async {
    try {
      var result = await Process.run(
        "powershell.exe",
        ["-NoProfile", "-NonInteractive", "-Command", script],
      );
      if (result.exitCode != 0) {
        return null;
      }
      return result.stdout.toString().trim();
    } catch (e) {
      Log.logPrint(e);
      return null;
    }
  }

  static Future<double?> _wmiRead() async {
    var output = await _powershell(
      "(Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightness"
      " -ErrorAction Stop | Select-Object -First 1).CurrentBrightness",
    );
    var value = int.tryParse(output ?? "");
    return value == null ? null : value / 100;
  }

  static Future<void> _wmiWrite(double value) async {
    var percent = (value * 100).round();
    await _powershell(
      "Get-CimInstance -Namespace root/WMI -ClassName WmiMonitorBrightnessMethods"
      " -ErrorAction Stop | Invoke-CimMethod -MethodName WmiSetBrightness"
      " -Arguments @{Timeout=[uint32]1;Brightness=[byte]$percent} | Out-Null",
    );
  }
}
