import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/link_forward.dart';
import 'package:simple_live_app/app/multi_window/multi_window.dart';
import 'package:simple_live_app/app/multi_window/window_args.dart';
import 'package:simple_live_app/app/multi_window/window_changes.dart';
import 'package:simple_live_app/app/multi_window/window_link.dart';
import 'package:simple_live_app/app/multi_window/window_server.dart';
import 'package:simple_live_app/app/multi_window/window_set.dart';
import 'package:simple_live_app/app/quick_mute.dart';
import 'package:simple_live_app/app/window_pin.dart';

// 一键静音在窗口之间怎么传：副窗口按的交给主窗口，主窗口告诉所有副窗口，
// 又打开了一次程序时让主窗口显示藏起来的窗口。只在本机的随机端口上测

class _NullSink implements WindowChangeSink {
  @override
  Future<void> apply(WindowChange change) async {}
}

/// 假的窗口：记下调了什么
class _FakeWindows implements QuickMuteWindows {
  final calls = <String>[];

  @override
  bool get linked => false;

  @override
  Future<bool> sendPress() async => false;

  @override
  void broadcast({bool? muted, bool? hidden}) {
    if (muted != null) calls.add(muted ? "all muted" : "all unmuted");
    if (hidden != null) calls.add(hidden ? "all hidden" : "all shown");
  }

  @override
  Future<void> hide() async => calls.add("hide");

  @override
  Future<void> show({required bool front}) async =>
      calls.add(front ? "show front" : "show");

  @override
  Future<bool> registerHotKey(int vk) async => true;

  @override
  Future<void> unregisterHotKey() async {}
}

/// 等异步收到的指令
Future<void> _until(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  expect(done(), isTrue, reason: "等了 2 秒还没到");
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // 测试框架默认把 HTTP 请求都换成假的 400，这里要真连本机的服务
  HttpOverrides.global = null;

  group("多开窗口", () {
    late WindowServer server;
    var links = <MainWindowLink>[];

    MainWindowLink link(String token) {
      var l = MainWindowLink(port: server.port, token: token);
      links.add(l);
      return l;
    }

    setUp(() async {
      server =
          WindowServer(_NullSink(), pollTimeout: const Duration(seconds: 2));
      await server.start();
    });

    tearDown(() async {
      for (var l in links) {
        l.dispose();
      }
      links.clear();
      await server.close();
    });

    test("副窗口里按的交给主窗口；口令不对的不收；主窗口没接时不算收下", () async {
      var l = link(server.addPeer());
      expect(await l.quickMute(), isFalse);
      expect(l.online, isTrue);

      var presses = 0;
      server.onQuickMute = () => presses++;
      expect(await l.quickMute(), isTrue);
      expect(presses, 1);

      var stranger = link(WindowToken.generate());
      expect(await stranger.quickMute(), isFalse);
      expect(stranger.online, isFalse);
      expect(presses, 1);

      // 太大的内容
      var client = HttpClient();
      addTearDown(() => client.close(force: true));
      var token = server.addPeer();
      var request = await client.post(
          InternetAddress.loopbackIPv4.address, server.port, "/quickmute");
      request.headers.set(WindowServer.tokenHeader, token);
      request.add(utf8.encode("x" * (WindowServer.maxReport + 1)));
      var response = await request.close();
      try {
        await response.drain<void>();
      } on HttpException {
        // 回了 413 就断开
      }
      expect(response.statusCode, HttpStatus.requestEntityTooLarge);
      expect(presses, 1);
    });

    test("macOS：系统交给副窗口的链接、“又打开了程序”转给主窗口；口令不对、太长的不收", () async {
      var l = link(server.addPeer());
      // 主窗口还没接
      expect(await l.openInMain("simpleliven://open?x=1"), isFalse);
      expect(l.online, isTrue);

      var got = <String?>[];
      server.onOpen = got.add;
      expect(await l.openInMain("simpleliven://open?x=1"), isTrue);
      expect(await l.openInMain(null), isTrue);
      expect(got, ["simpleliven://open?x=1", null]);

      expect(await l.openInMain("x" * (WindowServer.maxOpenText + 1)), isFalse);
      expect(got, hasLength(2));

      var stranger = link(WindowToken.generate());
      expect(await stranger.openInMain("simpleliven://open?x=2"), isFalse);
      expect(got, hasLength(2));
    });

    test("主窗口开、关一键静音，藏起、显示所有窗口：副窗口都收到，没来得及取的只留最后一次", () async {
      var first = <String>[];
      var second = <String>[];
      void watch(MainWindowLink l, List<String> got) => unawaited(l.watch(
            onClose: () {},
            onQuickMute: (on) => got.add(on ? "mute" : "unmute"),
            onHide: (hidden) => got.add(hidden ? "hide" : "show"),
          ));
      var a = link(server.addPeer());
      var b = link(server.addPeer());
      watch(a, first);
      await Future<void>.delayed(const Duration(milliseconds: 100));

      server.setQuickMute(true);
      await _until(() => first.length == 1);
      server.setHidden(true);
      await _until(() => first.length == 2);
      server.setHidden(false);
      await _until(() => first.length == 3);
      expect(first, ["mute", "hide", "show"]);

      // 第二个此时开始读取：静音先送，藏起、显示只留最后一次
      watch(b, second);
      await _until(() => second.length == 2);
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(second, ["mute", "show"]);
    });

    test("一键静音开着时新开的副窗口一连上就静音；关着时什么都不送", () async {
      var muted = true;
      server.quickMuteNow = () => muted;
      var got = <bool>[];
      unawaited(
          link(server.addPeer()).watch(onClose: () {}, onQuickMute: got.add));
      await _until(() => got.length == 1);
      expect(got, [true]);

      muted = false;
      var none = <bool>[];
      unawaited(
          link(server.addPeer()).watch(onClose: () {}, onQuickMute: none.add));
      await Future<void>.delayed(const Duration(milliseconds: 200));
      expect(none, isEmpty);
    });

    test("主窗口不在了：按的交不出去，算主窗口不在了（副窗口自己处理）", () async {
      var l = link(server.addPeer());
      await server.close();
      expect(await l.quickMute(), isFalse);
      expect(l.online, isFalse);
    });
  });

  test("主窗口接上一键静音：副窗口按的按主窗口的设置，静音时新开的副窗口一连上也静音", () async {
    var windows = _FakeWindows();
    QuickMute.instance.dispose();
    var quick = QuickMute.instance = QuickMute(
      windows: windows,
      setMute: (_, __) async {},
    );
    DesktopShortcuts.instance = DesktopShortcuts();
    var host = WindowHost(_NullSink(), WindowSetRecorder());
    var links = <MainWindowLink>[];
    addTearDown(() async {
      for (var l in links) {
        l.dispose();
      }
      host.dispose();
      WindowPin.instance.pinned.value = false;
      await host.server.close();
      quick.dispose();
      QuickMute.instance = QuickMute();
      DesktopShortcuts.instance = DesktopShortcuts();
      Get.reset();
    });
    await host.server.start();
    var a =
        MainWindowLink(port: host.server.port, token: host.server.addPeer());
    links.add(a);
    expect(await a.quickMute(), isTrue);
    await _until(() => quick.active.value);
    expect(windows.calls, ["all muted"]);

    var got = <bool>[];
    var b =
        MainWindowLink(port: host.server.port, token: host.server.addPeer());
    links.add(b);
    unawaited(b.watch(onClose: () {}, onQuickMute: got.add));
    await _until(() => got.length == 1);
    expect(got, [true]);

    expect(await a.quickMute(), isTrue);
    await _until(() => !quick.active.value);
    expect(windows.calls, ["all muted", "all unmuted"]);
  });

  group("又打开了一次程序", () {
    late Directory dir;
    late LinkForwardServer server;
    var hidden = false;
    var asked = 0;

    setUp(() async {
      dir = await Directory.systemTemp.createTemp("sl_quick_mute_");
      hidden = false;
      asked = 0;
      server = LinkForwardServer(
        (_) {},
        onShow: () {
          asked++;
          return hidden;
        },
        processId: 4242,
      );
      await server.start(dir.path);
    });

    tearDown(() async {
      await server.close();
      await dir.delete(recursive: true);
    });

    Future<int> post(String path, {String? token, String? origin}) async {
      var client = HttpClient();
      try {
        var request = await client.post(
            InternetAddress.loopbackIPv4.address, server.port, path);
        if (token != null) {
          request.headers.set(WindowServer.tokenHeader, token);
        }
        if (origin != null) {
          request.headers.set("origin", origin);
        }
        var response = await request.close();
        await response.drain<void>();
        return response.statusCode;
      } finally {
        client.close(force: true);
      }
    }

    test("窗口藏着时主窗口都显示出来，这个进程退出；没藏着时照常启动", () async {
      var allowed = <int>[];
      expect(await LinkForwardClient.show(dir.path, beforeSend: allowed.add),
          isFalse);
      expect(asked, 1);
      hidden = true;
      expect(await LinkForwardClient.show(dir.path, beforeSend: allowed.add),
          isTrue);
      expect(asked, 2);
      expect(allowed, [4242, 4242]);
    });

    test("口令不对、浏览器发来的不收", () async {
      hidden = true;
      var token = (await LinkForwardInfo.read(dir.path))!.token;
      expect(await post("/show"), HttpStatus.unauthorized);
      expect(await post("/show", token: WindowToken.generate()),
          HttpStatus.unauthorized);
      expect(await post("/show", token: token, origin: "https://evil.example"),
          HttpStatus.forbidden);
      expect(await post("/show", token: token), HttpStatus.ok);
      expect(asked, 1);
    });

    test("没有主窗口、旧版本的主窗口（没有 /show）、没接一键静音时照常启动", () async {
      await server.close();
      expect(await LinkForwardClient.show(dir.path), isFalse);

      // 旧版本：回 404
      var old = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => old.close(force: true));
      old.listen((request) async {
        request.response.statusCode = HttpStatus.notFound;
        request.response.write(json.encode({"ok": false}));
        await request.response.close();
      });
      await File(p.join(dir.path, LinkForwardInfo.fileName)).writeAsString(
          json.encode(LinkForwardInfo(
                  pid: 4242, port: old.port, token: WindowToken.generate())
              .toJson()));
      expect(await LinkForwardClient.show(dir.path), isFalse);

      server = LinkForwardServer((_) {}, processId: 7);
      await server.start(dir.path);
      expect(await LinkForwardClient.show(dir.path), isFalse);
      expect(asked, 0);
    });
  });
}
