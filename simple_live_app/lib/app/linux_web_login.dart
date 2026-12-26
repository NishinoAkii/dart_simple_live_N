import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:simple_live_app/app/log.dart';

/// Linux 的网页登录。flutter_inappwebview 没有 Linux 版：交给 runner 用系统的 WebKitGTK
/// 另开一个窗口（linux/runner/web_login.cc，用到时才加载），Cookie 从 WebKit 读，
/// HttpOnly 的也读得到。没装 WebKitGTK（GTK 3 版）时网页登录不显示
class LinuxWebLogin {
  LinuxWebLogin._();

  static const _channel = MethodChannel("simple_live/web_login");

  static bool? _available;

  /// 测试用：当成装了（true）或没装（false）
  @visibleForTesting
  static bool? debugAvailable;

  static const libraryNames = [
    "libwebkit2gtk-4.1.so.0",
    "libwebkit2gtk-4.0.so.37",
  ];

  static const libraryDirs = [
    "/usr/lib/x86_64-linux-gnu",
    "/lib/x86_64-linux-gnu",
    "/usr/lib64",
    "/usr/lib",
    "/usr/local/lib",
  ];

  /// 装了 WebKitGTK（libwebkit2gtk-4.1 或 4.0）。只看文件在不在，不加载
  static bool get available {
    if (debugAvailable != null) {
      return debugAvailable!;
    }
    if (kIsWeb || !Platform.isLinux) {
      return false;
    }
    return _available ??= libraryDirs.any(
        (dir) => libraryNames.any((name) => File("$dir/$name").existsSync()));
  }

  static void Function()? _onClosed;

  /// 打开登录窗口；[onClosed] 是用户自己关掉窗口时调用的。打不开时返回 false
  static Future<bool> open(
    String url, {
    required String userAgent,
    required String title,
    void Function()? onClosed,
  }) async {
    _onClosed = onClosed;
    _channel.setMethodCallHandler(_onCall);
    try {
      return await _channel.invokeMethod<bool>("open", {
            "url": url,
            "userAgent": userAgent,
            "title": title,
          }) ??
          false;
    } catch (e) {
      Log.logPrint(e);
      return false;
    }
  }

  /// 登录窗口里 [url] 的 Cookie（名字、值）；窗口没开时为空
  static Future<List<(String, String)>> cookies(String url) async {
    try {
      var list =
          await _channel.invokeListMethod<Object?>("cookies", {"url": url});
      return [
        for (var e in list ?? const <Object?>[])
          if (e is Map && e["name"] is String)
            (e["name"] as String, "${e["value"] ?? ""}"),
      ];
    } catch (e) {
      Log.logPrint(e);
      return const [];
    }
  }

  /// 关掉登录窗口（登录完成、离开登录页时）
  static Future<void> close() async {
    _onClosed = null;
    try {
      await _channel.invokeMethod<void>("close");
    } catch (e) {
      Log.logPrint(e);
    }
  }

  static Future<Object?> _onCall(MethodCall call) async {
    if (call.method == "closed") {
      var handle = _onClosed;
      _onClosed = null;
      handle?.call();
    }
    return null;
  }
}
