// 电视版调试日志：脱敏（同手机版）、内存里的日志、开关、导出到手机（口令、zip）。
// 不联网：导出的接口直接调用 handler。
//   flutter test --no-pub test/debug_log_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:logger/logger.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/log_mask.dart';
import 'package:simple_live_tv_app/modules/settings/debug_log/debug_log_settings.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/log_export.dart';

void main() {
  group("日志脱敏（同手机版）", () {
    test("请求头里的 Cookie 和授权", () {
      var text = LogMask.scrub(
        "Request Headers：{cookie: SESSDATA=abc123; bili_jct=def456, "
        "user-agent: Mozilla/5.0, authorization: Bearer tok789}",
      );
      expect(text, isNot(contains("abc123")));
      expect(text, isNot(contains("def456")));
      expect(text, isNot(contains("tok789")));
      expect(text, contains("user-agent: Mozilla/5.0"));
      expect(text, contains("[已隐藏 "));
    });

    test("JSON、地址参数、表单、地址里的账号密码、单独一行的 Cookie", () {
      var json = LogMask.scrub('{"cookie":"SESSDATA=abc","name":"主播"}');
      expect(json, isNot(contains("abc")));
      expect(json, contains('"name":"主播"'));
      var url = LogMask.scrub(
          "https://api.example.com/x?access_token=tok123&room_id=5");
      expect(url, isNot(contains("tok123")));
      expect(url, contains("room_id=5"));
      var dav = LogMask.scrub("https://user:pass123@dav.example.com/dav/");
      expect(dav, isNot(contains("pass123")));
      var line = LogMask.scrub("GET /x\r\nCookie: a=1; b=2\r\nHost: h");
      expect(line, isNot(contains("a=1")));
      expect(line, contains("Host: h"));
    });

    test("同样的值校验码相同；普通内容不变；隐藏过的不再改", () {
      expect(LogMask.hide("value"), LogMask.hide("value"));
      expect(LogMask.hide("value"), isNot(LogMask.hide("value2")));
      var plain = "Request URL：https://api.live.bilibili.com/room?id=5";
      expect(LogMask.scrub(plain), plain);
      var masked = LogMask.scrub("{token: abc}");
      expect(LogMask.scrub(masked), masked);
      // 电视端本地存储、HTTP 日志自己隐藏过的写法原样留着
      expect(LogMask.scrub("{Cookie: （已隐藏）}"), "{Cookie: （已隐藏）}");
      expect(LogMask.hide("（已隐藏，12 个字符）"), "（已隐藏，12 个字符）");
    });
  });

  group("内存里的日志", () {
    test("只留最近的几条；太长的截断", () {
      var buffer = LogBuffer(capacity: 3, maxLength: 10);
      for (var i = 0; i < 5; i++) {
        buffer.add(Level.info, "第 $i 条");
      }
      expect(buffer.items.map((e) => e.content), ["第 2 条", "第 3 条", "第 4 条"]);
      var before = buffer.version;
      buffer.add(Level.error, "x" * 25);
      expect(buffer.version, before + 1);
      expect(buffer.items.last.content, startsWith("xxxxxxxxxx…"));
      expect(buffer.items.last.content, contains("25"));
      expect(buffer.toText().split("\r\n"), hasLength(3));
      buffer.clear();
      expect(buffer.length, 0);
    });

    test("写进内存的日志已经脱敏", () {
      Log.buffer.clear();
      Log.i("Request Headers：{cookie: SESSDATA=top-secret}");
      Log.w("普通的一行");
      var text = Log.buffer.toText();
      expect(text, isNot(contains("top-secret")));
      expect(text, contains("[WARNING]"));
      expect(text, contains("普通的一行"));
      Log.buffer.clear();
    });
  });

  group("开关和导出", () {
    late Directory temp;
    late bool coreLog;

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      Get.testMode = true;
      coreLog = CoreLog.enableLog;
      temp = await Directory.systemTemp.createTemp("tv_debug_log");
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel("plugins.flutter.io/path_provider"),
        (call) async => temp.path,
      );
      Hive.init(temp.path);
      await Get.put(LocalStorageService()).init();
    });

    tearDown(() async {
      await Log.disposeWriter();
      LogExport.close();
      CoreLog.enableLog = coreLog;
      Get.reset();
      await Hive.close();
      try {
        await temp.delete(recursive: true);
      } catch (_) {}
    });

    test("核心库的日志：正式版跟着开关，调试版一直开着", () {
      expect(DebugLogSettings.coreLogOn(false, release: true), isFalse);
      expect(DebugLogSettings.coreLogOn(true, release: true), isTrue);
      expect(DebugLogSettings.coreLogOn(false, release: false), isTrue);
    });

    test("打开调试日志：存下设置（键和手机版相同），开始写文件；关掉后停止", () async {
      var settings = DebugLogSettings.instance;
      settings.setEnabled(true);
      expect(LocalStorageService.instance.getValue("LogEnable", false), isTrue);
      expect(Log.logFileWriter, isNotNull);
      settings.setEnabled(false);
      await pumpEventQueue();
      expect(Log.logFileWriter, isNull);
      expect(LocalStorageService.instance.getValue("LogEnable", true), isFalse);
    });

    test("口令：新开的作废旧的；关掉或过期后不认", () {
      var now = DateTime(2026, 12, 26, 20);
      var first = LogExport.open(now: now);
      expect(first, hasLength(32));
      expect(LogExport.accepts(first, now: now), isTrue);
      var second = LogExport.open(now: now);
      expect(second, isNot(first));
      expect(LogExport.accepts(first, now: now), isFalse);
      expect(LogExport.accepts(null, now: now), isFalse);
      expect(
          LogExport.accepts(second,
              now: now.add(LogExport.ttl + const Duration(seconds: 1))),
          isFalse);
      // 过期后口令已作废
      expect(LogExport.accepts(second, now: now), isFalse);
      var third = LogExport.open(now: now);
      LogExport.close();
      expect(LogExport.accepts(third, now: now), isFalse);
      expect(LogExport.url("192.168.1.5", 23234, "abc"),
          "http://192.168.1.5:23234/log?token=abc");
    });

    test("手机打开 /log：口令不对 403；对的下载 zip，里面是日志文件", () async {
      var dir = Directory("${temp.path}${Platform.pathSeparator}log");
      await dir.create(recursive: true);
      File("${dir.path}${Platform.pathSeparator}2026-12-26 20-00-00.log")
          .writeAsStringSync("第一份");
      Log.buffer.clear();
      Log.i("内存里的一条");

      Future<shelf.Response> get(String token) => LogExport.handle(
            shelf.Request(
              "GET",
              Uri.parse("http://192.168.1.5:23234/log?token=$token"),
            ),
          );

      var denied = await get("wrong");
      expect(denied.statusCode, 403);
      expect(denied.headers["content-type"], contains("utf-8"));

      var token = LogExport.open();
      var ok = await get(token);
      expect(ok.statusCode, 200);
      expect(ok.headers["content-type"], "application/zip");
      expect(ok.headers["content-disposition"], contains(".zip"));
      var bytes = await ok.read().expand((e) => e).toList();
      var archive = ZipDecoder().decodeBytes(bytes);
      var names = archive.files.map((e) => e.name).toSet();
      // 没在写文件（调试日志关着）：加上内存里的
      expect(names, {"2026-12-26 20-00-00.log", "memory.log"});
      var first =
          archive.files.firstWhere((e) => e.name.startsWith("2026-12-26"));
      expect(utf8.decode(first.content as List<int>), "第一份");

      // 清空：删掉以前的文件
      expect(await LogExport.cleanFiles(), 1);
      Log.buffer.clear();
    });
  });
}
