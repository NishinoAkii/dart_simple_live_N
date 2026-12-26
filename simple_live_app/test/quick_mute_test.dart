import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/active_players.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/player_mute.dart';
import 'package:simple_live_app/app/quick_mute.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_shortcuts.dart';
import 'package:simple_live_app/services/sync_compat.dart';
import 'package:simple_live_core/simple_live_core.dart';

import 'fakes/fake_player.dart';
import 'fakes/memory_storage.dart';

// 一键静音（1.28.5）：按键表里的规则、静音这一层、按键后藏起和显示窗口、
// 什么时候收这个键，以及直播间的静音按钮

/// 假的窗口：记下调了什么
class _FakeWindows implements QuickMuteWindows {
  final calls = <String>[];

  /// 是连着主窗口的副窗口
  var isLinked = false;

  /// 主窗口收不收副窗口交过去的按键
  var accepted = true;

  /// 热键注册不注册得上
  var registers = true;

  /// 设了时注册热键要等它
  Completer<bool>? registerWait;

  @override
  bool get linked => isLinked;

  @override
  Future<bool> sendPress() async {
    calls.add("send");
    return accepted;
  }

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
  Future<bool> registerHotKey(int vk) async {
    calls.add("register $vk");
    var wait = registerWait;
    return wait == null ? registers : await wait.future;
  }

  @override
  Future<void> unregisterHotKey() async => calls.add("unregister");
}

class _TestSettings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

class _Room extends LiveRoomController {
  _Room()
      : super(
          pSite: Site(id: "test", liveSite: LiveSite(), logo: "", name: "测试"),
          pRoomId: "1",
        );

  @override
  // ignore: overridden_fields
  final Player player = FakePlayer();

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  // ignore: must_call_super
  void onClose() {}
}

/// 等没等完的异步（假窗口、按键后的处理）走完
Future<void> _settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  var readFullScreen = QuickMuteKeys.readFullScreen;
  late MemoryStorage storage;
  late DesktopShortcuts shortcuts;
  late _FakeWindows windows;
  late Map<Player, bool> mpv;
  late QuickMute quick;
  var opened = <Player>[];

  FakePlayer open() {
    var player = FakePlayer();
    opened.add(player);
    ActivePlayers.add(player);
    return player;
  }

  setUp(() {
    Get.testMode = true;
    storage = MemoryStorage.install();
    shortcuts = DesktopShortcuts.instance = DesktopShortcuts();
    DesktopShortcuts.debugCanHide = true;
    // 热键码按 Windows 的虚拟键码断言（Esc 是 27）；macOS、Linux 的另有测试
    ShortcutKeys.debugHotKeyOs = "windows";
    windows = _FakeWindows();
    mpv = {};
    QuickMute.instance.dispose();
    quick = QuickMute.instance = QuickMute(
      windows: windows,
      hotKeyTime: const Duration(milliseconds: 200),
      setMute: (player, mute) async => mpv[player] = mute,
    );
  });

  tearDown(() {
    for (var player in opened) {
      ActivePlayers.remove(player);
    }
    opened.clear();
    quick.dispose();
    QuickMute.instance = QuickMute();
    DesktopShortcuts.debugCanHide = null;
    ShortcutKeys.debugHotKeyOs = null;
    DesktopShortcuts.instance = DesktopShortcuts();
    QuickMuteKeys.readFullScreen = readFullScreen;
    Get.reset();
  });

  group("按键表", () {
    test("默认 Esc；Esc 只能给一键静音，←、Tab、Shift 一键静音也不能用", () {
      expect(ShortcutKeys.defaults[ShortcutAction.quickMute],
          LogicalKeyboardKey.escape);
      expect(
          ShortcutKeys.reservedReason(
              LogicalKeyboardKey.escape, ShortcutAction.quickMute),
          isNull);
      expect(ShortcutKeys.reservedReason(LogicalKeyboardKey.escape), isNotNull);
      expect(
          ShortcutKeys.reservedReason(
              LogicalKeyboardKey.escape, ShortcutAction.mute),
          isNotNull);
      for (var key in [
        LogicalKeyboardKey.arrowLeft,
        LogicalKeyboardKey.tab,
        LogicalKeyboardKey.shiftLeft,
      ]) {
        expect(ShortcutKeys.reservedReason(key, ShortcutAction.quickMute),
            isNotNull,
            reason: "$key");
      }
    });

    test("存着的 Esc 留给一键静音；别的动作存着 Esc 时退回默认；改了、关了都存得住", () {
      var esc = LogicalKeyboardKey.escape.keyId;
      expect(
          ShortcutKeys.decode('{"quickMute": $esc}')[ShortcutAction.quickMute],
          LogicalKeyboardKey.escape);
      var map = ShortcutKeys.decode('{"danmaku": $esc}');
      expect(map[ShortcutAction.danmaku], LogicalKeyboardKey.keyD);
      expect(map[ShortcutAction.quickMute], LogicalKeyboardKey.escape);
      // 以前存的按键表里没有一键静音：用 Esc
      expect(
          ShortcutKeys.decode('{"pause": ${LogicalKeyboardKey.keyP.keyId}}')[
              ShortcutAction.quickMute],
          LogicalKeyboardKey.escape);
      var q = ShortcutKeys.assign(ShortcutKeys.defaultMap,
          ShortcutAction.quickMute, LogicalKeyboardKey.keyQ);
      expect(ShortcutKeys.decode(ShortcutKeys.encode(q)), q);
      var off = ShortcutKeys.assign(
          ShortcutKeys.defaultMap, ShortcutAction.quickMute, null);
      expect(
          ShortcutKeys.decode(
              ShortcutKeys.encode(off))[ShortcutAction.quickMute],
          isNull);
    });

    test("一键静音的键不当直播间、回放页的快捷键：不截、不交给页面，原生端转来的也不算", () async {
      shortcuts.setKey(ShortcutAction.quickMute, LogicalKeyboardKey.keyQ);
      var done = <ShortcutAction>[];
      var target = ShortcutTarget(
        isActive: () => true,
        perform: (action, _) {
          done.add(action);
          return true;
        },
      );
      shortcuts.attach(target);
      var keys = shortcuts.captureState()["keys"] as List<int>;
      expect(keys, isNot(contains(0x51)));
      expect(keys, isNot(contains(0x1B)));
      expect(
          ShortcutKeys.actionOf(
              shortcuts.bindings.value, LogicalKeyboardKey.keyQ),
          isNull);
      var event = const KeyDownEvent(
        physicalKey: PhysicalKeyboardKey.keyQ,
        logicalKey: LogicalKeyboardKey.keyQ,
        timeStamp: Duration.zero,
      );
      expect(shortcuts.handle(event, target), KeyEventResult.ignored);
      await shortcuts.onNativeCall(
          const MethodCall("keyDown", {"vk": 0x51, "repeat": false}));
      expect(done, isEmpty);

      // 原生端的全局热键
      var hotKeys = 0;
      shortcuts.onHotKey = () => hotKeys++;
      await shortcuts.onNativeCall(const MethodCall("hotKey"));
      expect(hotKeys, 1);
      shortcuts.detach(target);
    });

    test("方式：默认静音，存下来、跟着设置同步；不能藏窗口的系统上“静音并最小化”当作静音", () {
      expect(shortcuts.quickMuteMode.value, QuickMuteMode.mute);
      shortcuts.setQuickMuteMode(QuickMuteMode.hide);
      expect(storage.values[DesktopShortcuts.kQuickMuteMode], "hide");
      var again = DesktopShortcuts()..load();
      expect(again.quickMuteMode.value, QuickMuteMode.hide);
      expect(again.quickMuteNow, QuickMuteMode.hide);
      DesktopShortcuts.debugCanHide = false;
      expect(again.quickMuteNow, QuickMuteMode.mute);
      again.setQuickMuteMode(QuickMuteMode.off);
      expect(again.quickMuteNow, QuickMuteMode.off);
      expect(QuickMuteMode.parse(null), QuickMuteMode.mute);
      expect(QuickMuteMode.parse("nonsense"), QuickMuteMode.mute);
      expect(DesktopShortcuts.storageKeys,
          contains(DesktopShortcuts.kQuickMuteMode));
      expect(SyncCompat.isLocalOnlySetting(DesktopShortcuts.kQuickMuteMode),
          isFalse);
      expect(SyncCompat.isExtSetting(DesktopShortcuts.kQuickMuteMode), isTrue);
    });
  });

  group("静音这一层", () {
    test("开了以后所有播放器没声音，不改音量和回放的静音；新开的也没声音；关了都回来", () async {
      var a = open();
      var b = open();
      quick.setLayer(true);
      await _settle();
      expect(mpv, {a: true, b: true});
      expect(quick.silences(a), isTrue);
      expect(a.calls, isEmpty);
      expect(PlayerMute.isMuted(a), isFalse);

      var c = open();
      await _settle();
      expect(mpv[c], isTrue);

      quick.setLayer(false);
      await _settle();
      expect(mpv, {a: false, b: false, c: false});
      expect(quick.silences(a), isFalse);
      expect([...a.calls, ...b.calls, ...c.calls], isEmpty);

      // 关着时新开的不动
      var d = open();
      await _settle();
      expect(mpv.containsKey(d), isFalse);
    });

    test("开着时手动调了某个播放器：只有它出声，别的照旧；下次打开又都静音", () async {
      var a = open();
      var b = open();
      expect(quick.leave(a), isFalse);
      quick.setLayer(true);
      var changes = 0;
      var sub = quick.active.listen((_) => changes++);
      addTearDown(sub.cancel);
      expect(quick.leave(a), isTrue);
      await _settle();
      expect(changes, greaterThan(0));
      expect(mpv, {a: false, b: true});
      expect(quick.silences(a), isFalse);
      expect(quick.silences(b), isTrue);
      expect(quick.leave(a), isFalse);

      quick.setLayer(false);
      quick.setLayer(true);
      await _settle();
      expect(mpv, {a: true, b: true});
      expect(quick.silences(a), isTrue);
    });

    test("设 mpv 失败（播放器已经关了）不出错", () async {
      var failing = QuickMute(
        windows: windows,
        setMute: (_, __) => Future.error(StateError("closed")),
      );
      addTearDown(failing.dispose);
      open();
      failing.setLayer(true);
      await _settle();
      expect(failing.active.value, isTrue);
    });
  });

  group("按键、藏起和显示", () {
    test("静音：按一下所有窗口静音，再按一下取消；不藏窗口", () async {
      await quick.press();
      expect(quick.active.value, isTrue);
      expect(windows.calls, ["all muted"]);
      await quick.press();
      expect(quick.active.value, isFalse);
      expect(windows.calls, ["all muted", "all unmuted"]);
      expect(quick.hidden, isFalse);
    });

    test("选了关闭：按了什么都不做", () async {
      shortcuts.setQuickMuteMode(QuickMuteMode.off);
      await quick.press();
      await quick.toggle(QuickMuteMode.off);
      expect(quick.active.value, isFalse);
      expect(windows.calls, isEmpty);
    });

    test("静音并最小化：藏起所有窗口、占着热键；按热键都显示出来，还静音着，再按一下取消静音", () async {
      shortcuts.setQuickMuteMode(QuickMuteMode.hide);
      shortcuts.onHotKey = quick.onHotKey;
      await quick.press();
      expect(windows.calls, ["all muted", "all hidden", "hide", "register 27"]);
      expect(quick.hidden, isTrue);
      expect(quick.hotKeyOn, isTrue);

      windows.calls.clear();
      await shortcuts.onNativeCall(const MethodCall("hotKey"));
      await _settle();
      expect(windows.calls, ["unregister", "all shown", "show front"]);
      expect(quick.hidden, isFalse);
      expect(quick.hotKeyOn, isFalse);
      expect(quick.active.value, isTrue);

      windows.calls.clear();
      await quick.press();
      expect(windows.calls, ["all unmuted"]);
      expect(quick.active.value, isFalse);
      // 计时器已经停了，时间到了也不再放一次
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(windows.calls, ["all unmuted"]);
    });

    test("热键到时间就放掉；之后重新打开程序时都显示出来", () async {
      shortcuts.setQuickMuteMode(QuickMuteMode.hide);
      await quick.press();
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(windows.calls.last, "unregister");
      expect(quick.hotKeyOn, isFalse);
      expect(quick.hidden, isTrue);

      windows.calls.clear();
      expect(quick.relaunched(), isTrue);
      await _settle();
      expect(windows.calls, ["all shown", "show front"]);
      expect(quick.hidden, isFalse);
      expect(quick.active.value, isTrue);
      // 没藏着时重新打开程序：不管
      expect(quick.relaunched(), isFalse);
    });

    test("改了键时热键跟着换；热键注册不上时窗口照样藏起来，重新打开程序能显示", () async {
      shortcuts.setQuickMuteMode(QuickMuteMode.hide);
      shortcuts.setKey(ShortcutAction.quickMute, LogicalKeyboardKey.f8);
      windows.registers = false;
      await quick.press();
      expect(
          windows.calls, ["all muted", "all hidden", "hide", "register 119"]);
      expect(quick.hidden, isTrue);
      expect(quick.hotKeyOn, isFalse);
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(windows.calls, isNot(contains("unregister")));
      expect(quick.relaunched(), isTrue);
      await _settle();
      expect(quick.hidden, isFalse);
    });

    test("热键还没注册好就已经显示出来了：注册上以后马上放掉", () async {
      shortcuts.setQuickMuteMode(QuickMuteMode.hide);
      var wait = windows.registerWait = Completer<bool>();
      var pressing = quick.press();
      await _settle();
      expect(windows.calls.last, "register 27");
      expect(quick.relaunched(), isTrue);
      await _settle();
      wait.complete(true);
      await pressing;
      expect(windows.calls.last, "unregister");
      expect(quick.hotKeyOn, isFalse);
      expect(quick.hidden, isFalse);
    });

    test("副窗口交过来的按主窗口的设置：藏起来，再按显示出来，再按取消静音", () async {
      shortcuts.setQuickMuteMode(QuickMuteMode.hide);
      quick.pressedInSub();
      await _settle();
      expect(quick.hidden, isTrue);
      expect(quick.active.value, isTrue);
      quick.pressedInSub();
      await _settle();
      expect(quick.hidden, isFalse);
      expect(quick.active.value, isTrue);
      quick.pressedInSub();
      await _settle();
      expect(quick.active.value, isFalse);
      expect(windows.calls, [
        "all muted",
        "all hidden",
        "hide",
        "register 27",
        "unregister",
        "all shown",
        "show front",
        "all unmuted",
      ]);
    });

    test("副窗口：按的交给主窗口，自己不改；主窗口不在了时自己处理；跟着主窗口藏起、显示", () async {
      windows.isLinked = true;
      await quick.press();
      expect(windows.calls, ["send"]);
      expect(quick.active.value, isFalse);

      windows.accepted = false;
      await quick.press();
      expect(windows.calls, ["send", "send", "all muted"]);
      expect(quick.active.value, isTrue);

      // 主窗口的通知
      windows.calls.clear();
      quick.setLayer(false);
      quick.followHidden(true);
      quick.followHidden(false);
      await _settle();
      expect(quick.active.value, isFalse);
      // 显示时不拿焦点（主窗口在最前面）
      expect(windows.calls, ["hide", "show"]);
      expect(quick.hidden, isFalse);
    });
  });

  group("收哪些键", () {
    late bool fullScreen;
    late int outerEscapes;
    late FocusNode field;
    late FocusNode area;

    Future<void> pumpApp(WidgetTester tester) async {
      fullScreen = false;
      outerEscapes = 0;
      QuickMuteKeys.readFullScreen = () async => fullScreen;
      field = FocusNode();
      area = FocusNode();
      addTearDown(field.dispose);
      addTearDown(area.dispose);
      await tester.pumpWidget(MaterialApp(
        // 外面这层相当于 main.dart 里全屏时按 Esc 退出全屏的那个
        builder: (context, child) => Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent &&
                event.logicalKey == LogicalKeyboardKey.escape) {
              outerEscapes++;
            }
            return KeyEventResult.ignored;
          },
          child: QuickMuteKeys(child: child!),
        ),
        home: Scaffold(
          body: Column(
            children: [
              TextField(focusNode: field),
              Focus(
                focusNode: area,
                autofocus: true,
                child: const SizedBox(width: 200, height: 100),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
    }

    /// 窗口大小变了（进出全屏）：重新读是不是全屏
    Future<void> resize(WidgetTester tester, Size size) async {
      tester.view.physicalSize = size;
      addTearDown(tester.view.reset);
      await tester.pump();
      await tester.pump();
    }

    testWidgets("在哪个页面都收：按一下静音，再按一下取消；按住只算一次", (tester) async {
      await pumpApp(tester);
      await tester.sendKeyDownEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isTrue);
      expect(windows.calls, ["all muted"]);
      expect(outerEscapes, 0);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isFalse);
    });

    testWidgets("打字、按着 Ctrl、关了快捷键、选了关闭时不管", (tester) async {
      await pumpApp(tester);
      field.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isFalse);
      area.requestFocus();
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
      await tester.pump();
      expect(quick.active.value, isFalse);

      shortcuts.setEnabled(false);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isFalse);
      shortcuts.setEnabled(true);

      shortcuts.setQuickMuteMode(QuickMuteMode.off);
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isFalse);
      expect(outerEscapes, 4);
      expect(windows.calls, isEmpty);
    });

    testWidgets("最上面是对话框、底部弹窗时 Esc 关掉它们，不静音", (tester) async {
      await pumpApp(tester);
      var context = tester.element(find.byType(Scaffold));
      unawaited(showDialog<void>(
          context: context,
          builder: (_) => const AlertDialog(title: Text("对话框"))));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text("对话框"), findsNothing);
      expect(quick.active.value, isFalse);

      unawaited(showModalBottomSheet<void>(
          context: context, builder: (_) => const Text("底部弹窗")));
      await tester.pumpAndSettle();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pumpAndSettle();
      expect(find.text("底部弹窗"), findsNothing);
      expect(quick.active.value, isFalse);
      expect(windows.calls, isEmpty);

      // 回到页面上：静音
      area.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isTrue);
    });

    testWidgets("全屏时 Esc 照旧退出全屏；一键静音改成别的键时全屏里也能用", (tester) async {
      await pumpApp(tester);
      fullScreen = true;
      await resize(tester, const Size(1920, 1080));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isFalse);
      expect(outerEscapes, 1);

      shortcuts.setKey(ShortcutAction.quickMute, LogicalKeyboardKey.keyQ);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.pump();
      expect(quick.active.value, isTrue);

      // 退出全屏以后 Esc 也不再是一键静音
      fullScreen = false;
      await resize(tester, const Size(800, 600));
      await tester.sendKeyEvent(LogicalKeyboardKey.escape);
      await tester.pump();
      expect(quick.active.value, isTrue);
      expect(outerEscapes, 2);
      await tester.sendKeyEvent(LogicalKeyboardKey.keyQ);
      await tester.pump();
      expect(quick.active.value, isFalse);
    });
  });

  group("直播间的静音按钮和快捷键", () {
    late _Room room;

    setUp(() {
      Get.put<AppSettingsController>(_TestSettings());
      room = Get.put<LiveRoomController>(_Room()) as _Room;
      opened.add(room.player);
      ActivePlayers.add(room.player);
    });
    tearDown(() {
      LiveRoomKeyState.of(room).tipTimer?.cancel();
      room.chatLog.dispose();
    });

    FakePlayer player() => room.player as FakePlayer;

    test("一键静音时显示成静音；点静音（或按 M）就是取消静音，只有这个直播间出声", () async {
      quick.setLayer(true);
      await _settle();
      expect(room.shownMuted, isTrue);
      expect(room.muted.value, isFalse);
      expect(mpv[room.player], isTrue);

      room.toggleMuted();
      await _settle();
      expect(room.shownMuted, isFalse);
      expect(room.muted.value, isFalse);
      expect(mpv[room.player], isFalse);
      expect(player().volume, PlayerMute.outputVolume);
      // 一键静音还开着（别的窗口还静音）
      expect(quick.active.value, isTrue);

      room.toggleMuted();
      expect(room.muted.value, isTrue);
      expect(room.shownMuted, isTrue);
      expect(player().volume, 0);

      // 自己静音着、一键静音又开了：按一下两个都取消
      quick.setLayer(false);
      quick.setLayer(true);
      LiveRoomShortcuts.perform(room, ShortcutAction.mute, false);
      await _settle();
      expect(room.muted.value, isFalse);
      expect(room.shownMuted, isFalse);
      expect(mpv[room.player], isFalse);
      expect(player().volume, PlayerMute.outputVolume);
    });

    test("一键静音时调音量：这个直播间出声", () async {
      quick.setLayer(true);
      LiveRoomShortcuts.perform(room, ShortcutAction.volumeDown, false);
      await _settle();
      expect(room.shownMuted, isFalse);
      expect(mpv[room.player], isFalse);
      // 一键静音的键不交给直播间
      expect(LiveRoomShortcuts.perform(room, ShortcutAction.quickMute, false),
          isFalse);
    });
  });
}
