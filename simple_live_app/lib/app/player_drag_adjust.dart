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

  /// 插件调不了，改为直接调系统的（Windows 的 WMI、Linux 的背光）；[_wmiOriginal] 是调之前的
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
  /// Windows 上的插件只能调外接显示器，笔记本内屏要走 WMI；Linux 没有插件，
  /// 调内屏背光（[_linuxRead]）
  static Future<double?> readBrightness() async {
    await _turnOffAnimation();
    try {
      var value = await ScreenBrightness.instance.application;
      _useWmi = false;
      return value;
    } catch (e) {
      Log.logPrint(e);
    }
    double? value;
    if (Platform.isWindows) {
      value = await _wmiRead();
    } else if (Platform.isLinux) {
      value = await _linuxRead();
    } else {
      return null;
    }
    _useWmi = value != null;
    if (value != null && !_changed) {
      _wmiOriginal = value;
    }
    return value;
  }

  /// 不经插件、直接调系统的亮度：Windows 的 WMI 或 Linux 的背光
  static Future<void> _systemWrite(double value) =>
      Platform.isLinux ? _linuxWrite(value) : _wmiWrite(value);

  static Future<void> setBrightness(double value) async {
    _changed = true;
    if (_useWmi) {
      await _systemWrite(value);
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
          await _systemWrite(original);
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

  /// Linux 的内屏背光：/sys/class/backlight 里的设备名和最大值
  static String? _backlight;
  static int _backlightMax = 0;

  /// 背光设备按内核建议的顺序选：firmware、platform、raw，同类取最大值大的
  @visibleForTesting
  static String? pickBacklight(Map<String, (String type, int max)> devices) {
    const rank = {"firmware": 3, "platform": 2, "raw": 1};
    String? best;
    var bestKey = (-1, -1);
    devices.forEach((name, info) {
      var key = (rank[info.$1] ?? 0, info.$2);
      if (info.$2 > 0 &&
          (key.$1 > bestKey.$1 ||
              (key.$1 == bestKey.$1 && key.$2 > bestKey.$2))) {
        best = name;
        bestKey = key;
      }
    });
    return best;
  }

  static Future<String> _readText(String path) async =>
      (await File(path).readAsString()).trim();

  static Future<double?> _linuxRead() async {
    try {
      var root = Directory("/sys/class/backlight");
      if (!await root.exists()) {
        return null;
      }
      var devices = <String, (String, int)>{};
      await for (var entry in root.list()) {
        var name = entry.path.split("/").last;
        try {
          devices[name] = (
            await _readText("${entry.path}/type"),
            int.tryParse(await _readText("${entry.path}/max_brightness")) ?? 0,
          );
        } catch (_) {}
      }
      var name = pickBacklight(devices);
      if (name == null) {
        return null;
      }
      var now = int.tryParse(
          await _readText("/sys/class/backlight/$name/brightness"));
      var max = devices[name]!.$2;
      if (now == null) {
        return null;
      }
      _backlight = name;
      _backlightMax = max;
      return (now / max).clamp(0.0, 1.0).toDouble();
    } catch (e) {
      Log.logPrint(e);
      return null;
    }
  }

  /// 写背光要 root，交给 logind（systemd 243 起，当前登录的用户可以调），最暗留 1 档不关屏
  static Future<void> _linuxWrite(double value) async {
    var name = _backlight;
    var max = _backlightMax;
    if (name == null || max <= 0) {
      return;
    }
    var level = (value * max).round().clamp(1, max);
    try {
      await Process.run("busctl", [
        "call",
        "org.freedesktop.login1",
        "/org/freedesktop/login1/session/auto",
        "org.freedesktop.login1.Session",
        "SetBrightness",
        "ssu",
        "backlight",
        name,
        "$level",
      ]);
    } catch (e) {
      Log.logPrint(e);
    }
  }
}
