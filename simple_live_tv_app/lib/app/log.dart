import 'dart:collection';
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:logger/logger.dart';
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_tv_app/app/log_mask.dart';
import 'package:simple_live_tv_app/app/utils.dart';

/// 日志（同手机版 app/log.dart）：调试版一直记；正式版打开“调试日志”后记，
/// 写进文件（数据目录的 log 文件夹）和内存（日志页显示、导出到手机）。
/// 账号、密码、Cookie、令牌在写之前换成校验码（LogMask）
class Log {
  static LogFileWriter? logFileWriter;

  /// 开始写日志文件（打开“调试日志”时）
  static void initWriter() {
    logFileWriter ??= LogFileWriter();
  }

  /// 停止写日志文件（关掉“调试日志”时）
  static Future<void> disposeWriter() async {
    var writer = logFileWriter;
    logFileWriter = null;
    await writer?.close();
  }

  /// 把还在缓冲区里的日志写到文件里（导出前用）
  static Future<void> flush() async {
    try {
      await logFileWriter?.fileWriter?.flush();
    } catch (_) {}
  }

  static void writeLog(content, [Level level = Level.info]) {
    if (logFileWriter == null) {
      return;
    }
    _writeFile(LogMask.scrub("$content"), level);
  }

  /// 正式版没开日志时什么都不记，也就不用脱敏
  static bool get active => !kReleaseMode || logFileWriter != null;

  /// 内存里最近的日志，日志页显示
  static final LogBuffer buffer = LogBuffer();

  static void _writeFile(String content, Level level) {
    logFileWriter
        ?.write("[${level.name.toUpperCase()}] ${_currentTime()}：$content");
  }

  static Logger logger = Logger(
    printer: PrettyPrinter(
      methodCount: 0,
      errorMethodCount: 8,
      lineLength: 120,
      colors: true,
      printEmojis: true,
      dateTimeFormat: DateTimeFormat.none,
    ),
  );

  static void d(String message, [bool writeFile = true]) {
    if (!active) {
      return;
    }
    message = LogMask.scrub(message);
    buffer.add(Level.debug, message);
    logger.d("${DateTime.now().toString()}\n$message");
    if (writeFile) {
      _writeFile(message, Level.debug);
    }
  }

  static void i(String message, [bool writeFile = true]) {
    if (!active) {
      return;
    }
    message = LogMask.scrub(message);
    buffer.add(Level.info, message);
    logger.i("${DateTime.now().toString()}\n$message");
    if (writeFile) {
      _writeFile(message, Level.info);
    }
  }

  static void e(String message, StackTrace stackTrace,
      [bool writeFile = true]) {
    if (!active) {
      return;
    }
    message = LogMask.scrub(message);
    buffer.add(Level.error, "$message\n$stackTrace");
    logger.e("${DateTime.now().toString()}\n$message", stackTrace: stackTrace);
    if (writeFile) {
      _writeFile("$message\n$stackTrace", Level.error);
    }
  }

  static void w(String message, [bool writeFile = true]) {
    if (!active) {
      return;
    }
    message = LogMask.scrub(message);
    buffer.add(Level.warning, message);
    logger.w("${DateTime.now().toString()}\n$message");
    if (writeFile) {
      _writeFile(message, Level.warning);
    }
  }

  static void logPrint(dynamic obj, [bool writeFile = true]) {
    if (!active) {
      return;
    }
    var text = LogMask.scrub(obj.toString());
    buffer.add(Level.error, text);
    if (writeFile) {
      _writeFile(text, Level.info);
    }
    if (kDebugMode) {
      print(text);
    }
  }

  static final DateFormat _timeFormat = DateFormat("yyyy-MM-dd HH:mm:ss");

  static String _currentTime() => _timeFormat.format(DateTime.now());

  /// 日志文件夹（数据目录下的 log）
  static Future<Directory> logDir() async {
    var supportDir = await getApplicationSupportDirectory();
    return Directory("${supportDir.path}${Platform.pathSeparator}log");
  }
}

/// 内存里的一条日志
class DebugLogModel {
  final String content;
  final DateTime datetime;
  final Level level;
  DebugLogModel(this.datetime, this.content, {this.level = Level.info});

  /// 日志页上的颜色
  Color get color => switch (level) {
        Level.error || Level.fatal => Colors.redAccent,
        Level.warning => Colors.orangeAccent,
        Level.debug || Level.trace => Colors.white70,
        _ => Colors.lightBlueAccent,
      };

  /// 导出时的一段文字
  String toText() =>
      "[${level.name.toUpperCase()}] ${DateFormat("yyyy-MM-dd HH:mm:ss").format(datetime)}：$content";
}

/// 内存里最近 [capacity] 条日志（旧的在前）。电视盒子内存小，只留一部分；
/// 每条最长 [maxLength] 个字，长的（大段的 HTTP 返回）截断。
/// 有新日志时 [version] 加一，日志页据此刷新
class LogBuffer {
  LogBuffer({this.capacity = 1500, this.maxLength = 4000});

  final int capacity;
  final int maxLength;
  final ListQueue<DebugLogModel> _items = ListQueue();

  int version = 0;

  /// 全部日志，旧的在前
  List<DebugLogModel> get items => _items.toList();

  int get length => _items.length;

  void add(Level level, String content, {DateTime? time}) {
    var text = content.length > maxLength
        ? "${content.substring(0, maxLength)}…（共 ${content.length} 个字）"
        : content;
    _items.addLast(DebugLogModel(time ?? DateTime.now(), text, level: level));
    while (_items.length > capacity) {
      _items.removeFirst();
    }
    version++;
  }

  void clear() {
    _items.clear();
    version++;
  }

  /// 导出用的整段文字，旧的在前
  String toText() => _items.map((e) => e.toText()).join("\r\n");
}

class LogFileWriter {
  late String fileName;
  LogFileWriter() {
    var dt = DateFormat("yyyy-MM-dd HH-mm-ss").format(DateTime.now());
    fileName = "$dt.log";
    initFile();
  }
  IOSink? fileWriter;

  /// 文件还没打开就关掉了（刚打开调试日志马上又关掉）
  bool _closed = false;

  void initFile() async {
    try {
      var logDir = await Log.logDir();
      if (!await logDir.exists()) {
        await logDir.create(recursive: true);
      }
      if (_closed) {
        return;
      }
      var logFile = File("${logDir.path}${Platform.pathSeparator}$fileName");
      fileWriter = logFile.openWrite(mode: FileMode.append);
      writeSystemInfo();
    } catch (e) {
      if (kDebugMode) {
        print("日志文件打不开：$e");
      }
    }
  }

  void write(String content) {
    fileWriter?.write(content);
    fileWriter?.write("\r\n");
  }

  Future close() async {
    _closed = true;
    var writer = fileWriter;
    fileWriter = null;
    await writer?.close();
  }

  void writeSystemInfo() async {
    write("System Info:");
    write("Current Time: ${DateTime.now()}");
    write("Platform: ${Platform.operatingSystem}");
    write("Version: ${Platform.operatingSystemVersion}");
    write("Local: ${Platform.localeName}");
    try {
      write("App Version: ${Utils.packageInfo.version}"
          "（${Utils.packageInfo.buildNumber}）");
    } catch (_) {}
    try {
      if (Platform.isAndroid) {
        write((await DeviceInfoPlugin().androidInfo).data.toString());
      }
    } catch (_) {}
    write("End System Info");
  }
}
