import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path/path.dart' as p;
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/open_link.dart';

/// Linux：应用菜单里的入口、程序图标和本 App 链接（[OpenLink.scheme]）的关联。
///
/// 和 Windows 每次启动写注册表一样（windows/runner/open_link.cpp），每次启动时按程序
/// 现在的位置写 `~/.local/share/applications/<应用 ID>.desktop`：
/// - Exec 带 `%u`，点了本 App 的链接时交给程序（已经开着时转交给主窗口，见 OpenLinkService）；
/// - Icon 用程序目录里的图标（data/flutter_assets/assets/images/logo.png）；
/// - 文件名和窗口的应用 ID（linux/CMakeLists.txt 的 APPLICATION_ID）相同，
///   任务栏、程序坞上显示这个图标。
///
/// 内容没变时不写；写了以后让 xdg-mime 把链接交给这个入口。命令没装时不影响别的
class LinuxDesktopEntry {
  LinuxDesktopEntry._();

  /// 和 linux/CMakeLists.txt 的 APPLICATION_ID 一致
  static const appId = "com.xycz.simple_live_N_app";

  static const displayName = "Simple Live N";

  /// 程序目录里的图标
  static String iconOf(String exeDir) => p.join(
      exeDir, "data", "flutter_assets", "assets", "images", "logo.png");

  /// Exec 里的路径：按桌面入口规范，有空格、引号等字符时加双引号并转义。
  /// 字符串层的反斜杠转义先于引号规则处理，所以 `"`、`` ` ``、`$` 前写两个反斜杠，
  /// 反斜杠本身写四个
  static String quoteExec(String path) {
    if (!RegExp(r'[\s"`$\\]').hasMatch(path)) {
      return path;
    }
    var escaped = path.replaceAllMapped(RegExp(r'["`$\\]'), (m) {
      var c = m.group(0)!;
      return c == r"\" ? r"\\\\" : "\\\\$c";
    });
    return '"$escaped"';
  }

  /// .desktop 文件的内容
  static String content({required String exe, required String icon}) => [
        "[Desktop Entry]",
        "Type=Application",
        "Name=$displayName",
        "Comment=Live streams from several platforms",
        "Comment[zh_CN]=多平台直播",
        "Exec=${quoteExec(exe)} %u",
        "Icon=$icon",
        "Terminal=false",
        "Categories=AudioVideo;Video;Player;",
        "MimeType=x-scheme-handler/${OpenLink.scheme};",
        "StartupWMClass=$appId",
        "StartupNotify=true",
        "",
      ].join("\n");

  /// `~/.local/share/applications`（按 XDG_DATA_HOME）
  static String? applicationsDir(Map<String, String> env) {
    var data = env["XDG_DATA_HOME"];
    if (data == null || data.isEmpty) {
      var home = env["HOME"];
      if (home == null || home.isEmpty) {
        return null;
      }
      data = p.join(home, ".local", "share");
    }
    return p.join(data, "applications");
  }

  /// 写入（内容变了时）。返回是否写了
  static Future<bool> write({
    required String exe,
    required Map<String, String> env,
  }) async {
    var dir = applicationsDir(env);
    if (dir == null) {
      return false;
    }
    var exeDir = p.dirname(exe);
    var icon = iconOf(exeDir);
    var text = content(exe: exe, icon: icon);
    var file = File(p.join(dir, "$appId.desktop"));
    if (await file.exists() && await file.readAsString() == text) {
      return false;
    }
    await Directory(dir).create(recursive: true);
    var temp = File("${file.path}.tmp");
    await temp.writeAsString(text, flush: true);
    await temp.rename(file.path);
    return true;
  }

  /// 主窗口启动后调用（只在正式版：调试版的程序在编译输出里）
  static Future<void> update() async {
    if (!Platform.isLinux || !kReleaseMode) {
      return;
    }
    try {
      var exe = Platform.resolvedExecutable;
      if (!await write(exe: exe, env: Platform.environment)) {
        return;
      }
      Log.i("Linux：已写入应用菜单入口和链接关联");
      var dir = applicationsDir(Platform.environment)!;
      await _run("xdg-mime", [
        "default",
        "$appId.desktop",
        "x-scheme-handler/${OpenLink.scheme}",
      ]);
      await _run("update-desktop-database", [dir]);
    } catch (e) {
      Log.w("Linux：写应用菜单入口失败：$e");
    }
  }

  static Future<void> _run(String command, List<String> args) async {
    try {
      await Process.run(command, args).timeout(const Duration(seconds: 10));
    } catch (e) {
      // 没装这个命令：入口照样能用，只是链接可能要等桌面自己刷新
      Log.i("Linux：$command 没有运行：$e");
    }
  }
}
