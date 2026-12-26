import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_app/app/log.dart';

/// macOS 开着沙盒：自己选的文件夹只在选的这次打开时能写，重新打开程序后就没有权限了
/// （截图、录屏、弹幕记录会改存到别处）。选的时候存一份安全书签（security-scoped bookmark），
/// 之后用这个文件夹前先按书签重新拿到权限（MainFlutterWindow.swift 的 FolderBookmarks）。
///
/// 书签只存在这台电脑的数据目录里（[_fileName]），不进设置，不会同步到别的设备。
/// 别的系统什么都不做
class FolderAccess {
  FolderAccess._();

  static const _channel = MethodChannel("simple_live/bookmarks");
  static const _fileName = "folder_bookmarks.json";

  /// 最多记几个文件夹
  static const maxEntries = 8;

  /// 这次打开时已经拿到权限的
  static final Set<String> _opened = {};

  static bool get needed => Platform.isMacOS;

  /// 刚选的文件夹：存书签
  static Future<void> remember(String path) async {
    if (!needed || path.isEmpty) {
      return;
    }
    try {
      var data = await _channel.invokeMethod<String>("create", {"path": path});
      if (data == null) {
        Log.w("文件夹书签没建成：$path");
        return;
      }
      _opened.add(path);
      var all = await _read();
      all.remove(path);
      all[path] = data;
      while (all.length > maxEntries) {
        all.remove(all.keys.first);
      }
      await _write(all);
    } catch (e) {
      Log.w("文件夹书签没存上：$e");
    }
  }

  /// 用 [path] 之前调用：按书签重新拿到权限（一次打开只做一次）
  static Future<void> open(String path) async {
    if (!needed || path.isEmpty || _opened.contains(path)) {
      return;
    }
    _opened.add(path);
    try {
      var all = await _read();
      var data = all[path];
      if (data == null) {
        return;
      }
      var result = await _channel
          .invokeMapMethod<String, dynamic>("open", {"bookmark": data});
      if (result?["ok"] != true) {
        Log.w("文件夹书签打不开：$path");
      }
      // 书签旧了（文件夹挪过等）：换成系统给的新书签
      var fresh = result?["bookmark"];
      if (fresh is String && fresh.isNotEmpty && fresh != data) {
        all[path] = fresh;
        await _write(all);
      }
    } catch (e) {
      Log.w("文件夹书签读取失败：$e");
    }
  }

  static Future<File> _file() async =>
      File(p.join((await getApplicationSupportDirectory()).path, _fileName));

  static Future<Map<String, String>> _read() async {
    try {
      var file = await _file();
      if (!await file.exists()) {
        return {};
      }
      var data = json.decode(await file.readAsString());
      if (data is! Map) {
        return {};
      }
      return {
        for (var e in data.entries)
          if (e.key is String && e.value is String)
            e.key as String: e.value as String,
      };
    } catch (_) {
      return {};
    }
  }

  static Future<void> _write(Map<String, String> all) async {
    var file = await _file();
    var temp = File("${file.path}.tmp");
    await temp.writeAsString(json.encode(all), flush: true);
    await temp.rename(file.path);
  }
}
