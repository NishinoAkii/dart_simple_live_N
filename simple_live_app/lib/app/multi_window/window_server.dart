import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:simple_live_app/app/multi_window/window_args.dart';
import 'package:simple_live_app/app/multi_window/window_changes.dart';
import 'package:simple_live_app/app/multi_window/window_set.dart';

/// 主窗口收到改动后真正保存的地方
abstract class WindowChangeSink {
  Future<void> apply(WindowChange change);
}

class _Peer {
  _Peer(this.token);
  final String token;
  Completer<String>? waiting;
  String? command;

  /// 还没送到的置顶指令（主窗口的置顶变了）
  bool? pin;

  /// 还没送到的最小化、还原（主窗口最小化了、又出来了）
  bool? minimized;

  /// 还没送到的“播放时使用登录账号”的开关
  bool? playLogin;

  /// 还没送到的一键静音的开关
  bool? quickMute;

  /// 还没送到的一键静音藏起、显示所有窗口
  bool? hidden;

  /// 取出要送的指令（quickmute、quickunmute，hideall、showall，minimize、restore，
  /// pin、unpin，playlogin、noplaylogin），没有时为 null
  String? take() {
    // 一键静音先送：声音要马上停
    var quickMute = this.quickMute;
    if (quickMute != null) {
      this.quickMute = null;
      return quickMute ? "quickmute" : "quickunmute";
    }
    var hidden = this.hidden;
    if (hidden != null) {
      this.hidden = null;
      return hidden ? "hideall" : "showall";
    }
    var minimized = this.minimized;
    if (minimized != null) {
      this.minimized = null;
      return minimized ? "minimize" : "restore";
    }
    var pin = this.pin;
    if (pin != null) {
      this.pin = null;
      return pin ? "pin" : "unpin";
    }
    var playLogin = this.playLogin;
    if (playLogin != null) {
      this.playLogin = null;
      return playLogin ? "playlogin" : "noplaylogin";
    }
    return null;
  }
}

/// 主窗口给副窗口开的本机服务。
///
/// - 只听 127.0.0.1，端口由系统随机给；
/// - 每个副窗口一个口令（[WindowToken]），放在请求头 [tokenHeader] 里，
///   按固定时间比较，副窗口关了口令就作废；
/// - 浏览器发来的请求（带 Origin）一律不收；
/// - 只有六个地址：`GET /ping` 看主窗口在不在，`POST /op` 交一条改动
///   （只收 [WindowChange] 列出的几种，内容不对回 400），
///   `POST /state` 报告这个窗口在看的直播间和位置（[WindowReport]，交给 [onReport]），
///   `POST /quickmute` 这个窗口里按了一键静音（交给 [onQuickMute]），
///   `POST /open` 系统把链接或“又打开了程序”交给了这个窗口（macOS 多开时每个窗口是一个实例），
///   转给主窗口（交给 [onOpen]），
///   `GET /wait` 等主窗口的指令（要它关掉时回 close，主窗口置顶变了时回 pin 或 unpin，
///   主窗口最小化、又出来了时回 minimize 或 restore，
///   “播放时使用登录账号”开、关时回 playlogin 或 noplaylogin，
///   一键静音开、关时回 quickmute 或 quickunmute，一键静音藏起、显示所有窗口时回
///   hideall 或 showall，没事时过一会儿回 none）
class WindowServer {
  WindowServer(
    this.sink, {
    this.pollTimeout = const Duration(seconds: 25),
    this.maxBody = 256 * 1024,
    this.onReport,
  });

  static const tokenHeader = "x-sl-token";

  /// 等指令时带着的“播放时使用登录账号”的开关（1、0）
  static const playLoginHeader = "x-sl-playlogin";

  /// 报告很小，超过这么大的不收
  static const maxReport = 16 * 1024;

  final WindowChangeSink sink;
  final Duration pollTimeout;
  final int maxBody;

  /// “播放时使用登录账号”现在的开关：副窗口各有一份（核心库的 PlayLogin），
  /// 来等指令时不一样的（快照复制以后改的、没收到通知的）马上告诉它
  bool Function()? playLoginNow;

  /// 副窗口报告了在看的直播间、位置；[token] 是哪个副窗口的口令
  void Function(String token, WindowReport report)? onReport;

  /// 副窗口里按了一键静音：主窗口按自己的设置开、关，再告诉所有窗口
  void Function()? onQuickMute;

  /// 一键静音现在开着没有：新开的副窗口一连上就静音
  bool Function()? quickMuteNow;

  /// 副窗口转来的链接（[text]）；“又打开了程序”时 [text] 为 null
  void Function(String? text)? onOpen;

  /// 转来的链接超过这么长的不收（和原生拖进来的上限一样）
  static const maxOpenText = 32 * 1024;

  HttpServer? _server;
  final List<_Peer> _peers = [];
  Future<void> _tail = Future.value();

  bool get running => _server != null;
  InternetAddress? get address => _server?.address;
  int get port => _server?.port ?? 0;
  int get peerCount => _peers.length;

  Future<int> start() async {
    if (_server == null) {
      var server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.idleTimeout = const Duration(seconds: 60);
      _server = server;
      server.listen((request) => unawaited(_handle(request)));
    }
    return _server!.port;
  }

  /// 给一个新的副窗口发口令
  String addPeer() {
    var token = WindowToken.generate();
    var peer = _Peer(token);
    if (quickMuteNow?.call() ?? false) {
      peer.quickMute = true;
    }
    _peers.add(peer);
    return token;
  }

  /// 副窗口关了：口令作废
  void removePeer(String token) {
    var peer = _find(token);
    if (peer == null) {
      return;
    }
    _peers.remove(peer);
    _complete(peer, "none");
  }

  /// 主窗口的置顶变了：所有副窗口跟着置顶或取消（正在等的马上收到，没在等的下次来取）
  void setPin(bool value) {
    for (var peer in _peers) {
      peer.pin = value;
      _deliver(peer);
    }
  }

  /// 主窗口最小化了、又出来了：所有副窗口跟着（没来得及取的只留最后一次）
  void setMinimized(bool value) {
    for (var peer in _peers) {
      peer.minimized = value;
      _deliver(peer);
    }
  }

  /// “播放时使用登录账号”开、关了：所有副窗口跟着变（它们取清晰度、播放地址时带不带登录）
  void setPlayLogin(bool value) {
    for (var peer in _peers) {
      peer.playLogin = value;
      _deliver(peer);
    }
  }

  /// 一键静音开、关了：所有副窗口跟着（没来得及取的只留最后一次）
  void setQuickMute(bool value) {
    for (var peer in _peers) {
      peer.quickMute = value;
      _deliver(peer);
    }
  }

  /// 一键静音藏起、显示了所有窗口：所有副窗口跟着
  void setHidden(bool value) {
    for (var peer in _peers) {
      peer.hidden = value;
      _deliver(peer);
    }
  }

  /// 正在等的马上送到，没在等的下次来取
  void _deliver(_Peer peer) {
    if (peer.waiting != null && peer.command == null) {
      _complete(peer, peer.take()!);
    }
  }

  /// 让这个副窗口自己正常退出
  void requestClose(String token) {
    var peer = _find(token);
    if (peer == null) {
      return;
    }
    peer.command = "close";
    _complete(peer, "close");
  }

  Future<void> close() async {
    for (var peer in _peers) {
      _complete(peer, "none");
    }
    _peers.clear();
    var server = _server;
    _server = null;
    await server?.close(force: true);
  }

  _Peer? _find(String token) {
    for (var p in _peers) {
      if (p.token == token) {
        return p;
      }
    }
    return null;
  }

  void _complete(_Peer peer, String command) {
    var waiting = peer.waiting;
    peer.waiting = null;
    if (waiting != null && !waiting.isCompleted) {
      waiting.complete(command);
    }
  }

  /// 每个口令都比一遍，用时和对上了哪一个、错在哪一位无关
  _Peer? _auth(String? token) {
    if (!WindowToken.isWellFormed(token)) {
      return null;
    }
    _Peer? found;
    for (var p in _peers) {
      if (WindowToken.equals(token!, p.token)) {
        found = p;
      }
    }
    return found;
  }

  Future<void> _handle(HttpRequest request) async {
    var response = request.response;
    try {
      if (request.headers.value("origin") != null) {
        return await _reply(response, HttpStatus.forbidden);
      }
      var peer = _auth(request.headers.value(tokenHeader));
      if (peer == null) {
        return await _reply(response, HttpStatus.unauthorized);
      }
      var path = request.uri.path;
      if (request.method == "GET" && path == "/ping") {
        return await _reply(response, HttpStatus.ok, {"ok": true});
      }
      if (request.method == "GET" && path == "/wait") {
        return await _wait(peer, request, response);
      }
      if (request.method == "POST" && path == "/op") {
        return await _op(request, response);
      }
      if (request.method == "POST" && path == "/state") {
        return await _state(peer, request, response);
      }
      if (request.method == "POST" && path == "/quickmute") {
        return await _quickMute(request, response);
      }
      if (request.method == "POST" && path == "/open") {
        return await _open(request, response);
      }
      await _reply(response, HttpStatus.notFound);
    } catch (_) {
      try {
        await _reply(response, HttpStatus.internalServerError);
      } catch (_) {}
    }
  }

  Future<void> _wait(
      _Peer peer, HttpRequest request, HttpResponse response) async {
    var command = peer.command ?? peer.take() ?? _playLoginFor(request);
    if (command == null) {
      _complete(peer, "none");
      var waiting = Completer<String>();
      peer.waiting = waiting;
      command = await waiting.future.timeout(
        pollTimeout,
        onTimeout: () => "none",
      );
      if (identical(peer.waiting, waiting)) {
        peer.waiting = null;
      }
    }
    await _reply(response, HttpStatus.ok, {"cmd": command});
  }

  String? _playLoginFor(HttpRequest request) {
    var theirs = request.headers.value(playLoginHeader);
    var now = playLoginNow?.call();
    if (now == null || theirs == null || (theirs == "1") == now) {
      return null;
    }
    return now ? "playlogin" : "noplaylogin";
  }

  /// 只有口令对的副窗口能走到这里；太大的读完扔掉，返回 null（回 413，对方能收到回复）
  Future<List<int>?> _readBody(HttpRequest request, int max) async {
    var bytes = <int>[];
    var tooLarge = false;
    await for (var chunk in request) {
      if (tooLarge) {
        continue;
      }
      bytes.addAll(chunk);
      if (bytes.length > max) {
        tooLarge = true;
        bytes = const [];
      }
    }
    return tooLarge ? null : bytes;
  }

  Future<void> _state(
      _Peer peer, HttpRequest request, HttpResponse response) async {
    var bytes = await _readBody(request, maxReport);
    if (bytes == null) {
      return _reply(response, HttpStatus.requestEntityTooLarge);
    }
    WindowReport report;
    try {
      report = WindowReport.decode(json.decode(utf8.decode(bytes)));
    } on FormatException {
      return _reply(response, HttpStatus.badRequest);
    }
    onReport?.call(peer.token, report);
    await _reply(response, HttpStatus.ok, {"ok": true});
  }

  Future<void> _quickMute(HttpRequest request, HttpResponse response) async {
    if (await _readBody(request, maxReport) == null) {
      return _reply(response, HttpStatus.requestEntityTooLarge);
    }
    var handle = onQuickMute;
    if (handle == null) {
      return _reply(response, HttpStatus.notFound);
    }
    handle();
    await _reply(response, HttpStatus.ok, {"ok": true});
  }

  Future<void> _open(HttpRequest request, HttpResponse response) async {
    var bytes = await _readBody(request, maxOpenText * 4 + 64);
    if (bytes == null) {
      return _reply(response, HttpStatus.requestEntityTooLarge);
    }
    String? text;
    try {
      var body = json.decode(utf8.decode(bytes));
      if (body is! Map) {
        throw const FormatException();
      }
      var value = body["text"];
      if (value != null && (value is! String || value.length > maxOpenText)) {
        throw const FormatException();
      }
      text = value as String?;
    } on FormatException {
      return _reply(response, HttpStatus.badRequest);
    }
    var handle = onOpen;
    if (handle == null) {
      return _reply(response, HttpStatus.notFound);
    }
    handle(text);
    await _reply(response, HttpStatus.ok, {"ok": true});
  }

  Future<void> _op(HttpRequest request, HttpResponse response) async {
    var bytes = await _readBody(request, maxBody);
    if (bytes == null) {
      return _reply(response, HttpStatus.requestEntityTooLarge);
    }
    WindowChange change;
    try {
      var body = json.decode(utf8.decode(bytes));
      if (body is! Map || body["op"] is! String) {
        throw const FormatException("body");
      }
      change = WindowChange.decode(body["op"] as String, body["data"]);
    } on FormatException {
      return _reply(response, HttpStatus.badRequest);
    }
    // 一条一条按到达顺序存
    var done = _tail.then((_) => sink.apply(change));
    _tail = done.catchError((_) {});
    try {
      await done;
    } catch (_) {
      return _reply(response, HttpStatus.internalServerError);
    }
    await _reply(response, HttpStatus.ok, {"ok": true});
  }

  Future<void> _reply(HttpResponse response, int status,
      [Map<String, Object?>? body]) async {
    response.statusCode = status;
    response.headers.contentType = ContentType.json;
    response.write(json.encode(body ?? {"ok": false}));
    await response.close();
  }
}
