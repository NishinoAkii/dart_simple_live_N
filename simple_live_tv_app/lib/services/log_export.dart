import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:archive/archive.dart';
import 'package:intl/intl.dart';
import 'package:path/path.dart' as p;
import 'package:shelf/shelf.dart' as shelf;
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';

/// 把日志导出到手机：电视上显示一个带随机口令的地址（二维码），
/// 手机浏览器打开后下载 zip（日志文件夹里的全部日志；没写文件时是内存里的日志）。
///
/// 口令在导出对话框打开时生成，关掉对话框或过了 [ttl] 就失效。
/// 局域网同步的 HTTP 服务（端口 23234）挂上 GET /log（见 sync_service.dart）
class LogExport {
  LogExport._();

  /// 口令最长有效多久
  static const Duration ttl = Duration(minutes: 10);

  static String? _token;
  static DateTime? _expireAt;

  /// 生成新的口令（之前的作废）
  static String open({DateTime? now}) {
    var random = Random.secure();
    _token = List.generate(
      16,
      (_) => random.nextInt(256).toRadixString(16).padLeft(2, "0"),
    ).join();
    _expireAt = (now ?? DateTime.now()).add(ttl);
    return _token!;
  }

  /// 口令作废（导出对话框关掉时）
  static void close() {
    _token = null;
    _expireAt = null;
  }

  /// [token] 是现在有效的口令
  static bool accepts(String? token, {DateTime? now}) {
    var current = _token;
    var expireAt = _expireAt;
    if (current == null || expireAt == null || token == null) {
      return false;
    }
    if ((now ?? DateTime.now()).isAfter(expireAt)) {
      close();
      return false;
    }
    return _sameText(token, current);
  }

  /// 逐个字比较完再给结果，不因为前几个字对不上就提前返回
  static bool _sameText(String a, String b) {
    if (a.length != b.length) {
      return false;
    }
    var diff = 0;
    for (var i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }

  /// 手机上打开的地址
  static String url(String ip, int port, String token) =>
      "http://$ip:$port/log?token=$token";

  /// GET /log?token=…
  static Future<shelf.Response> handle(shelf.Request request) async {
    if (!accepts(request.url.queryParameters["token"])) {
      return shelf.Response.forbidden(
        "链接已失效，请在电视上重新打开“导出日志”".t,
        headers: {"content-type": "text/plain; charset=utf-8"},
      );
    }
    try {
      var bytes = await buildExport();
      var time = DateFormat("yyyyMMdd-HHmmss").format(DateTime.now());
      return shelf.Response.ok(
        bytes,
        headers: {
          "content-type": "application/zip",
          "content-disposition":
              'attachment; filename="SimpleLive-TV-log-$time.zip"',
          "cache-control": "no-store",
        },
      );
    } catch (e) {
      Log.w("导出日志失败：$e");
      return shelf.Response.internalServerError(
        body: "导出失败：{e}".tf({"e": e}),
        headers: {"content-type": "text/plain; charset=utf-8"},
      );
    }
  }

  /// 要导出的 zip：日志文件夹里的全部文件；没在写文件（调试版没开调试日志）时
  /// 加上内存里的日志 memory.log
  static Future<List<int>> buildExport() async {
    await Log.flush();
    var files = <String, List<int>>{};
    var dir = await Log.logDir();
    if (await dir.exists()) {
      await for (var entry in dir.list(followLinks: false)) {
        if (entry is File) {
          files[p.basename(entry.path)] = await entry.readAsBytes();
        }
      }
    }
    if (Log.logFileWriter == null || files.isEmpty) {
      var memory = Log.buffer.toText();
      if (memory.isNotEmpty) {
        files["memory.log"] = utf8.encode(memory);
      }
    }
    return buildLogZip(files);
  }

  /// 文件名 → 内容，打成 zip（同手机版）
  static List<int> buildLogZip(Map<String, List<int>> files) {
    var archive = Archive();
    for (var entry in files.entries) {
      archive.addFile(ArchiveFile(entry.key, entry.value.length, entry.value));
    }
    return ZipEncoder().encode(archive);
  }

  /// 删掉日志文件夹里的文件（正在写的那个留着）
  static Future<int> cleanFiles() async {
    var dir = await Log.logDir();
    if (!await dir.exists()) {
      return 0;
    }
    var current = Log.logFileWriter?.fileName;
    var count = 0;
    await for (var entry in dir.list(followLinks: false)) {
      if (entry is File && p.basename(entry.path) != current) {
        try {
          await entry.delete();
          count++;
        } catch (_) {}
      }
    }
    return count;
  }
}
