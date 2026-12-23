import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:simple_live_app/app/multi_window/window_args.dart';
import 'package:simple_live_app/app/multi_window/window_server.dart';
import 'package:simple_live_app/app/open_link.dart';

/// 主窗口的转交服务在哪里：进程号、端口、口令，写在应用数据目录的 [fileName] 里
class LinkForwardInfo {
  const LinkForwardInfo({
    required this.pid,
    required this.port,
    required this.token,
  });

  static const fileName = "open_link.json";

  final int pid;
  final int port;
  final String token;

  Map<String, Object> toJson() => {"pid": pid, "port": port, "token": token};

  /// 内容不对时为 null
  static LinkForwardInfo? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    var pid = json["pid"];
    var port = json["port"];
    var token = json["token"];
    if (pid is! int ||
        pid <= 0 ||
        port is! int ||
        port < 1 ||
        port > 65535 ||
        token is! String ||
        !WindowToken.isWellFormed(token)) {
      return null;
    }
    return LinkForwardInfo(pid: pid, port: port, token: token);
  }

  /// 读不到、内容不对时为 null
  static Future<LinkForwardInfo?> read(String dir) async {
    try {
      var text = await File(p.join(dir, fileName)).readAsString();
      if (text.length > 1024) {
        return null;
      }
      return fromJson(json.decode(text));
    } catch (_) {
      return null;
    }
  }
}

/// Windows：主窗口收别的进程转交的链接。
///
/// 带着链接启动的进程发现主窗口开着时，把链接交给主窗口后自己退出，不再开第二个主窗口
/// （两个主窗口同时用一份数据不安全）。规则和多开的 [WindowServer] 一样：
/// - 只听 127.0.0.1，端口由系统给；
/// - 口令随机生成（[WindowToken]），和端口、进程号一起写在应用数据目录的
///   [LinkForwardInfo.fileName] 里，放在请求头 [WindowServer.tokenHeader]，按固定时间比较；
/// - 浏览器发来的请求（带 Origin）一律不收；
/// - 只有 `POST /open`，内容是 `{"text": 链接或分享文字}`，收下后交给 [onOpen]；
///   和 `POST /show`（没带链接又打开了一次程序），交给 [onShow]，回复里的 shown
///   说窗口原来是不是藏着（一键静音）、这时显示出来了。
class LinkForwardServer {
  LinkForwardServer(this.onOpen,
      {this.onShow, this.maxBody = 32 * 1024, int? processId})
      : processId = processId ?? pid;

  final void Function(String text) onOpen;

  /// 窗口被一键静音藏起来时显示出来，返回 true；没藏着时返回 false
  final bool Function()? onShow;
  final int maxBody;

  /// 写进文件、回复里带着的进程号（默认是这个进程的）
  final int processId;

  HttpServer? _server;
  String? _token;
  File? _file;

  bool get running => _server != null;
  int get port => _server?.port ?? 0;

  /// 开服务，把位置写进 [dir] 里的文件
  Future<void> start(String dir) async {
    if (_server != null) {
      return;
    }
    var server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.idleTimeout = const Duration(seconds: 10);
    var token = WindowToken.generate();
    _server = server;
    _token = token;
    server.listen((request) => unawaited(_handle(request)));
    var info = LinkForwardInfo(pid: processId, port: server.port, token: token);
    var file = File(p.join(dir, LinkForwardInfo.fileName));
    try {
      // 先写临时文件再改名：转交的进程读不到写了一半的内容
      var temp = File("${file.path}.tmp");
      await temp.writeAsString(json.encode(info.toJson()), flush: true);
      await temp.rename(file.path);
    } catch (_) {
      await close();
      rethrow;
    }
    _file = file;
  }

  /// 关掉服务。文件里还是自己的口令时删掉文件（之后启动的进程不用再试）
  Future<void> close() async {
    var server = _server;
    var token = _token;
    var file = _file;
    _server = null;
    _token = null;
    _file = null;
    if (file != null && token != null) {
      var info = await LinkForwardInfo.read(file.parent.path);
      if (info?.token == token) {
        try {
          await file.delete();
        } catch (_) {}
      }
    }
    await server?.close(force: true);
  }

  Future<void> _handle(HttpRequest request) async {
    var response = request.response;
    try {
      if (request.headers.value("origin") != null) {
        return await _reply(response, HttpStatus.forbidden);
      }
      var token = _token;
      var given = request.headers.value(WindowServer.tokenHeader);
      if (token == null ||
          !WindowToken.isWellFormed(given) ||
          !WindowToken.equals(given!, token)) {
        return await _reply(response, HttpStatus.unauthorized);
      }
      if (request.method == "POST" && request.uri.path == "/show") {
        await request.drain<void>();
        var shown = onShow?.call() ?? false;
        return await _reply(response, HttpStatus.ok,
            {"ok": true, "pid": processId, "shown": shown});
      }
      if (request.method != "POST" || request.uri.path != "/open") {
        return await _reply(response, HttpStatus.notFound);
      }
      var bytes = <int>[];
      var tooLarge = false;
      await for (var chunk in request) {
        if (tooLarge) {
          continue;
        }
        bytes.addAll(chunk);
        if (bytes.length > maxBody) {
          tooLarge = true;
          bytes = const [];
        }
      }
      if (tooLarge) {
        return await _reply(response, HttpStatus.requestEntityTooLarge);
      }
      String? text;
      try {
        var body = json.decode(utf8.decode(bytes));
        if (body is Map && body["text"] is String) {
          text = (body["text"] as String).trim();
        }
      } on FormatException {
        text = null;
      }
      if (text == null || text.isEmpty || text.length > OpenLink.maxText) {
        return await _reply(response, HttpStatus.badRequest);
      }
      onOpen(text);
      await _reply(response, HttpStatus.ok, {"ok": true, "pid": processId});
    } catch (_) {
      try {
        await _reply(response, HttpStatus.internalServerError);
      } catch (_) {}
    }
  }

  Future<void> _reply(HttpResponse response, int status,
      [Map<String, Object?>? body]) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(json.encode(body ?? {"ok": false}));
    await response.close();
  }
}

/// 新启动的进程这边：把链接交给开着的主窗口，或者让它显示一键静音藏起来的窗口
class LinkForwardClient {
  LinkForwardClient._();

  /// 读 [dir] 里的位置，把 [text] 交给主窗口。主窗口收下时返回 true；
  /// 没有主窗口、口令不对、回复不对时返回 false（照常启动）。
  /// 发送前先调用 [beforeSend]（参数是主窗口的进程号），让它的窗口能到最前面
  static Future<bool> forward(
    String dir,
    String text, {
    void Function(int pid)? beforeSend,
    Duration timeout = const Duration(seconds: 3),
  }) async =>
      await _send(dir, "/open", {"text": text},
          beforeSend: beforeSend, timeout: timeout) !=
      null;

  /// 没带链接又打开了一次程序：主窗口的窗口被一键静音藏起来时，让它都显示出来。
  /// 显示了返回 true（这个进程退出）；没有主窗口、窗口没藏着、回复不对时返回 false（照常启动）
  static Future<bool> show(
    String dir, {
    void Function(int pid)? beforeSend,
    Duration timeout = const Duration(seconds: 3),
  }) async {
    var reply = await _send(dir, "/show", const <String, Object>{},
        beforeSend: beforeSend, timeout: timeout);
    return reply?["shown"] == true;
  }

  /// 发给主窗口。回复对得上时返回回复的内容，否则为 null
  static Future<Map?> _send(
    String dir,
    String path,
    Map<String, Object> body, {
    void Function(int pid)? beforeSend,
    required Duration timeout,
  }) async {
    var info = await LinkForwardInfo.read(dir);
    if (info == null) {
      return null;
    }
    var client = HttpClient()..connectionTimeout = const Duration(seconds: 1);
    try {
      beforeSend?.call(info.pid);
      var request = await client
          .post(InternetAddress.loopbackIPv4.address, info.port, path)
          .timeout(timeout);
      request.headers.set(WindowServer.tokenHeader, info.token);
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(json.encode(body)));
      var response = await request.close().timeout(timeout);
      var text = await utf8.decodeStream(response).timeout(timeout);
      if (response.statusCode != HttpStatus.ok || text.length > 1024) {
        return null;
      }
      var reply = json.decode(text);
      // 端口可能已经换给了别的程序：回复要对得上
      return reply is Map && reply["ok"] == true && reply["pid"] == info.pid
          ? reply
          : null;
    } catch (_) {
      return null;
    } finally {
      client.close(force: true);
    }
  }
}
