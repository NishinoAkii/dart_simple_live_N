import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/key_navigation.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/live_room/follow_key_list.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_shortcuts.dart';
import 'package:simple_live_app/modules/live_room/live_room_tabs.dart';
import 'package:simple_live_app/widgets/shown_in_tab.dart';
import 'package:simple_live_core/simple_live_core.dart';

import 'fakes/fake_player.dart';
import 'fakes/follow_fakes.dart';
import 'fakes/memory_storage.dart';

// 键盘操作：主窗口里方向键移动焦点时画框、空格弹出长按菜单；直播间侧栏 ←→ 切换标签页，
// “关注”页里 ↑↓ 选直播间、Enter 切过去、空格弹出菜单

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

  final opened = <String>[];

  @override
  // ignore: overridden_fields
  final Player player = FakePlayer();

  @override
  // ignore: must_call_super
  void onInit() {}

  @override
  // ignore: must_call_super
  void onClose() {}

  @override
  void resetRoomOf(String siteId, String roomId) {
    opened.add("$siteId/$roomId");
    rxSite.value =
        Site(id: siteId, liveSite: LiveSite(), logo: "", name: siteId);
    rxRoomId.value = roomId;
  }
}

/// 框的位置：那一项往外扩 2，收在 800×600 的窗口里
Rect ring(Rect item) =>
    item.inflate(2).intersect(Offset.zero & const Size(800, 600));

void main() {
  group("主窗口：方向键移动焦点、空格弹出长按菜单", () {
    Future<void> settle(WidgetTester tester) async {
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 700));
    }

    Finder ringBox() => find.byKey(KeyFocusRing.ringKey);

    testWidgets("播放器这类自己处理按键的不画框；页面用掉的方向键不算移动焦点", (tester) async {
      var player = FocusNode();
      addTearDown(player.dispose);
      var seeks = 0;
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => KeyNavigation(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              TextButton(onPressed: () {}, child: const Text("按钮")),
              Focus(
                focusNode: player,
                autofocus: true,
                onKeyEvent: (_, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.arrowRight) {
                    seeks++;
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: const SizedBox(width: 300, height: 200),
              ),
            ],
          ),
        ),
      ));
      await tester.pump();
      expect(player.hasPrimaryFocus, isTrue);
      expect(KeyNavigation.isControl(player), isFalse);

      // 回放页快进：焦点没动，不画
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await settle(tester);
      expect(seeks, 1);
      expect(ringBox(), findsNothing);

      // ↑ 移到按钮上：画
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await settle(tester);
      // 框贴着按钮看得到的部分（不含外面加大的点击区域）
      var button = tester.getRect(find.descendant(
          of: find.byType(TextButton), matching: find.byType(InkWell)));
      expect(tester.getRect(ringBox()), ring(button));

      // 打开新页面时焦点自己落到播放器上：不画
      player.requestFocus();
      await settle(tester);
      expect(ringBox(), findsNothing);
    });

    testWidgets("框跟着缩放；滚到列表外面的部分不画，整个滚出去就不画", (tester) async {
      var scroll = ScrollController();
      addTearDown(scroll.dispose);
      var first = FocusNode();
      var scaled = FocusNode();
      addTearDown(first.dispose);
      addTearDown(scaled.dispose);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => KeyNavigation(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              const SizedBox(height: 100),
              Expanded(
                child: ListView(
                  controller: scroll,
                  children: [
                    for (var i = 0; i < 20; i++)
                      ListTile(
                        focusNode: i == 0 ? first : null,
                        title: Text("行 $i"),
                        onTap: () {},
                      ),
                  ],
                ),
              ),
              Transform.scale(
                scale: 0.5,
                child: SizedBox(
                  width: 200,
                  height: 100,
                  child: InkWell(
                    focusNode: scaled,
                    onTap: () {},
                    child: const Text("缩小的"),
                  ),
                ),
              ),
            ],
          ),
        ),
      ));

      // 先用键盘移一次焦点，进入键盘模式
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      await settle(tester);
      scaled.requestFocus();
      await settle(tester);
      var small = tester.getRect(find.byType(InkWell).last);
      expect(small.width, 100);
      expect(tester.getRect(ringBox()), ring(small));

      first.requestFocus();
      await settle(tester);
      scroll.jumpTo(30);
      await settle(tester);
      var row = tester.getRect(find.byType(ListTile).first);
      expect(row.top, 70);
      expect(tester.getRect(ringBox()),
          ring(Rect.fromLTRB(row.left, 100, row.right, row.bottom)));

      scroll.jumpTo(60);
      await settle(tester);
      expect(first.hasPrimaryFocus, isTrue);
      expect(ringBox(), findsNothing);
    });

    testWidgets("用键盘移动焦点时画框，点了鼠标就不画；空格弹出长按菜单，没有长按的照旧按下", (tester) async {
      var log = <String>[];
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => KeyNavigation(child: child!),
        home: Scaffold(
          body: Column(
            children: [
              ListTile(
                title: const Text("a"),
                onTap: () => log.add("tap a"),
                onLongPress: () => log.add("menu a"),
              ),
              ListTile(
                title: const Text("b"),
                onTap: () => log.add("tap b"),
              ),
              const SizedBox(height: 200),
            ],
          ),
        ),
      ));
      expect(find.byKey(KeyFocusRing.ringKey), findsNothing);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      var tileA = tester.getRect(find.byType(ListTile).first);
      expect(tester.getRect(find.byKey(KeyFocusRing.ringKey)), ring(tileA));

      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.sendKeyEvent(LogicalKeyboardKey.enter);
      expect(log, ["menu a", "tap a"]);

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      var tileB = tester.getRect(find.byType(ListTile).last);
      expect(tester.getRect(find.byKey(KeyFocusRing.ringKey)), ring(tileB));
      // b 没有长按：空格和以前一样是按下
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(log, ["menu a", "tap a", "tap b"]);

      // 点了空白处：框不画了，焦点还在 b
      await tester.tapAt(const Offset(400, 500));
      await settle(tester);
      expect(find.byKey(KeyFocusRing.ringKey), findsNothing);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await settle(tester);
      expect(tester.getRect(find.byKey(KeyFocusRing.ringKey)), ring(tileA));
    });

    testWidgets("切了标签以后焦点不留在看不见的那一页，方向键从显示着的那一页开始", (tester) async {
      var first = FocusNode();
      var second = FocusNode();
      addTearDown(first.dispose);
      addTearDown(second.dispose);
      late TabController tabs;
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => KeyNavigation(child: child!),
        home: DefaultTabController(
          length: 2,
          child: Builder(builder: (context) {
            tabs = DefaultTabController.of(context);
            return Scaffold(
              body: TabBarView(
                children: focusShownTab([
                  ListView(children: [
                    ListTile(
                        focusNode: first, title: const Text("一"), onTap: () {}),
                  ]),
                  ListView(children: [
                    ListTile(
                        focusNode: second,
                        title: const Text("二"),
                        onTap: () {}),
                  ]),
                ]),
              ),
            );
          }),
        ),
      ));
      first.requestFocus();
      await tester.pump();
      expect(first.hasPrimaryFocus, isTrue);

      // 用鼠标点了第二个标签
      tabs.animateTo(1);
      await tester.pumpAndSettle();
      expect(first.hasFocus, isFalse);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await settle(tester);
      expect(second.hasPrimaryFocus, isTrue);
      expect(tester.getRect(ringBox()),
          ring(tester.getRect(find.byType(ListTile).last)));
    });

    testWidgets("在输入框里空格照常输入；行里的勾选框按空格是勾选，不弹出这一行的菜单", (tester) async {
      var log = <String>[];
      var checked = false;
      var field = FocusNode();
      var box = FocusNode();
      addTearDown(field.dispose);
      addTearDown(box.dispose);
      await tester.pumpWidget(MaterialApp(
        builder: (context, child) => KeyNavigation(child: child!),
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Column(
              children: [
                ListTile(
                  title: TextField(focusNode: field),
                  onLongPress: () => log.add("menu field"),
                ),
                ListTile(
                  leading: Checkbox(
                    focusNode: box,
                    value: checked,
                    onChanged: (v) => setState(() => checked = v!),
                  ),
                  title: const Text("c"),
                  onLongPress: () => log.add("menu c"),
                ),
              ],
            ),
          ),
        ),
      ));

      field.requestFocus();
      await tester.pump();
      expect(KeyMenuAction.menuOf(field), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      expect(log, isEmpty);

      box.requestFocus();
      await tester.pump();
      expect(KeyMenuAction.menuOf(box), isNull);
      await tester.sendKeyEvent(LogicalKeyboardKey.space);
      await tester.pump();
      expect(checked, isTrue);
      expect(log, isEmpty);
    });
  });

  group("页面先看方向键操作", () {
    late DesktopShortcuts shortcuts;

    setUp(() {
      MemoryStorage.install();
      shortcuts = DesktopShortcuts();
    });
    tearDown(Get.reset);

    testWidgets("处理了就不当快捷键；打字、关了快捷键时不问；原生端截下的键也先问", (tester) async {
      var asked = <(LogicalKeyboardKey, bool)>[];
      var done = <ShortcutAction>[];
      var take = true;
      var target = ShortcutTarget(
        isActive: () => true,
        perform: (action, _) {
          done.add(action);
          return true;
        },
        navigate: (key, repeat) {
          asked.add((key, repeat));
          return take;
        },
      );
      var field = FocusNode();
      var area = FocusNode();
      addTearDown(field.dispose);
      addTearDown(area.dispose);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Focus(
            focusNode: area,
            autofocus: true,
            onKeyEvent: (_, e) => shortcuts.handle(e, target),
            child: TextField(focusNode: field),
          ),
        ),
      ));
      await tester.pump();

      await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowUp);
      await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowUp);
      expect(asked, [
        (LogicalKeyboardKey.arrowUp, false),
        (LogicalKeyboardKey.arrowUp, true),
      ]);
      expect(done, isEmpty);

      // 页面不要这个键：还是音量
      take = false;
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      expect(done, [ShortcutAction.volumeUp]);

      asked.clear();
      field.requestFocus();
      await tester.pump();
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      area.requestFocus();
      await tester.pump();
      shortcuts.setEnabled(false);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      shortcuts.setEnabled(true);
      expect(asked, isEmpty);

      // Windows 上空格设成了暂停时由原生端截下
      shortcuts.attach(target);
      addTearDown(() => shortcuts.detach(target));
      take = true;
      done.clear();
      await shortcuts.onNativeCall(
          const MethodCall("keyDown", {"vk": 0x20, "repeat": false}));
      expect(asked, [(LogicalKeyboardKey.space, false)]);
      expect(done, isEmpty);
      take = false;
      await shortcuts.onNativeCall(
          const MethodCall("keyDown", {"vk": 0x20, "repeat": false}));
      expect(done, [ShortcutAction.pause]);
    });
  });

  group("直播间侧栏的方向键", () {
    late _Room room;
    late List<FollowUser> follows;
    var original = LiveRoomShortcuts.followList;
    var tabs = liveRoomTabs(superChat: false, gifts: true, replay: false);

    setUp(() {
      Get.testMode = true;
      MemoryStorage.install();
      Get.put<AppSettingsController>(_TestSettings());
      room = Get.put<LiveRoomController>(_Room()) as _Room;
      // 正在看的是 test_1
      follows = [
        fakeFollow("x", "1"),
        fakeFollow("test", "1"),
        fakeFollow("x", "3"),
      ];
      LiveRoomShortcuts.followList = () => follows;
    });
    tearDown(() {
      LiveRoomShortcuts.followList = original;
      room.chatLog.dispose();
      Get.reset();
    });

    Future<void> pumpTabs(WidgetTester tester,
        {bool collapsible = false, String key = "a", Widget? extra}) async {
      var keys = LiveRoomKeyState.of(room).tabs;
      await tester.pumpWidget(GetMaterialApp(
        home: Scaffold(
          body: DefaultTabController(
            key: ValueKey(key),
            length: tabs.length,
            // 和直播间页面一样
            initialIndex: keys.initialIndex(
                LiveRoomTabKeys.roomKey(room.site.id, room.roomId), tabs),
            child: Column(
              children: [
                if (extra != null) extra,
                LiveRoomTabJumper(
                  tabs: tabs,
                  jumps: const Stream.empty(),
                  keys: LiveRoomKeyState.of(room).tabs,
                  collapsible: collapsible,
                  child: const SizedBox.shrink(),
                ),
                Expanded(
                  child: TabBarView(
                    children: [for (var tab in tabs) Text(tab.name)],
                  ),
                ),
              ],
            ),
          ),
        ),
      ));
      await tester.pump();
    }

    bool press(LogicalKeyboardKey key, {bool repeat = false}) =>
        LiveRoomShortcuts.navigate(room, key, repeat);

    testWidgets("←→ 切换标签页，到头不动；聊天页里 ↑↓、空格不管（还是音量、暂停）", (tester) async {
      await pumpTabs(tester);
      var state = LiveRoomKeyState.of(room);
      expect(state.tabs.current, LiveRoomTab.chat);
      expect(press(LogicalKeyboardKey.arrowUp), isFalse);
      expect(press(LogicalKeyboardKey.space), isFalse);
      expect(press(LogicalKeyboardKey.enter), isFalse);

      expect(press(LogicalKeyboardKey.arrowLeft), isTrue);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.chat);
      press(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.gifts);
      // 按住不放只切一页
      expect(press(LogicalKeyboardKey.arrowRight, repeat: true), isTrue);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.gifts);
      for (var i = 0; i < 5; i++) {
        press(LogicalKeyboardKey.arrowRight);
        await tester.pumpAndSettle();
      }
      expect(state.tabs.current, LiveRoomTab.settings);
    });

    testWidgets("关注页：先选正在看的，↑↓ 走、到头不动；Enter 切过去；空格弹出菜单；换了标签页不再选中",
        (tester) async {
      await pumpTabs(tester);
      var state = LiveRoomKeyState.of(room);
      state.tabs.step(2);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.follow);

      expect(press(LogicalKeyboardKey.arrowDown), isTrue);
      expect(state.followPick.value, "test_1");
      press(LogicalKeyboardKey.arrowDown);
      expect(state.followPick.value, "x_3");
      press(LogicalKeyboardKey.arrowDown, repeat: true);
      expect(state.followPick.value, "x_3");
      press(LogicalKeyboardKey.arrowUp);
      press(LogicalKeyboardKey.arrowUp);
      press(LogicalKeyboardKey.arrowUp);
      expect(state.followPick.value, "x_1");

      expect(press(LogicalKeyboardKey.enter, repeat: true), isTrue);
      expect(room.opened, isEmpty);
      press(LogicalKeyboardKey.enter);
      expect(room.opened, ["x/1"]);

      expect(press(LogicalKeyboardKey.space), isTrue);
      await tester.pumpAndSettle();
      expect(find.text("取消关注"), findsOneWidget);
      Navigator.of(tester.element(find.text("取消关注"))).pop();
      await tester.pumpAndSettle();

      press(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.gifts);
      expect(state.followPick.value, isNull);
    });

    testWidgets("还没选时 Enter、空格先选上；选的那个不在列表里了重新选", (tester) async {
      await pumpTabs(tester);
      var state = LiveRoomKeyState.of(room);
      state.tabs.step(2);
      await tester.pumpAndSettle();
      expect(press(LogicalKeyboardKey.enter), isTrue);
      expect(room.opened, isEmpty);
      expect(state.followPick.value, "test_1");
      follows.removeAt(1);
      expect(press(LogicalKeyboardKey.space), isTrue);
      await tester.pumpAndSettle();
      expect(find.text("取消关注"), findsNothing);
      expect(state.followPick.value, "x_1");
    });

    testWidgets("全屏、宽屏收起了侧栏、没有开播的关注时不管", (tester) async {
      await pumpTabs(tester, collapsible: true);
      var state = LiveRoomKeyState.of(room);
      room.fullScreenState.value = true;
      expect(press(LogicalKeyboardKey.arrowRight), isFalse);
      room.fullScreenState.value = false;
      room.smallWindowState.value = true;
      expect(press(LogicalKeyboardKey.arrowRight), isFalse);
      room.smallWindowState.value = false;
      state.chatCollapsed.value = true;
      expect(press(LogicalKeyboardKey.arrowRight), isFalse);
      state.chatCollapsed.value = false;

      state.tabs.step(2);
      await tester.pumpAndSettle();
      follows.clear();
      expect(press(LogicalKeyboardKey.arrowDown), isFalse);
      expect(press(LogicalKeyboardKey.space), isFalse);
    });

    testWidgets("手机竖屏（不能收起）时收起状态不算；换直播间时新的一组登记上，选中的清掉", (tester) async {
      await pumpTabs(tester);
      var state = LiveRoomKeyState.of(room);
      state.chatCollapsed.value = true;
      expect(press(LogicalKeyboardKey.arrowRight), isTrue);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.gifts);
      state.tabs.step(1);
      await tester.pumpAndSettle();
      press(LogicalKeyboardKey.arrowDown);
      expect(state.followPick.value, "test_1");

      // 标签页按直播间重建
      await pumpTabs(tester, key: "b");
      await tester.pumpAndSettle();
      expect(state.tabs.attached, isTrue);
      expect(state.tabs.current, LiveRoomTab.chat);
      expect(state.followPick.value, isNull);

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(state.tabs.attached, isFalse);
    });

    testWidgets("Enter 换过去以后还在“关注”页、选中的还在；鼠标点的换过去从“聊天”开始", (tester) async {
      await pumpTabs(tester);
      var state = LiveRoomKeyState.of(room);
      state.tabs.step(2);
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.follow);
      press(LogicalKeyboardKey.arrowDown);
      press(LogicalKeyboardKey.arrowDown);
      expect(state.followPick.value, "x_3");
      // 正在看的不用换
      press(LogicalKeyboardKey.arrowUp);
      press(LogicalKeyboardKey.enter);
      expect(room.opened, isEmpty);
      press(LogicalKeyboardKey.arrowDown);
      press(LogicalKeyboardKey.enter);
      expect(room.opened, ["x/3"]);

      // 页面按新的直播间重建标签页
      await pumpTabs(tester, key: "x/3");
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.follow);
      expect(state.followPick.value, "x_3");
      press(LogicalKeyboardKey.arrowUp);
      expect(state.followPick.value, "test_1");

      // 鼠标点的
      room.resetRoomOf("x", "1");
      await pumpTabs(tester, key: "x/1");
      await tester.pumpAndSettle();
      expect(state.tabs.current, LiveRoomTab.chat);
      expect(state.followPick.value, isNull);
    });

    testWidgets("用 Tab 移到按钮上时 Enter、空格按的是按钮，↑↓ 还是选直播间", (tester) async {
      var button = FocusNode();
      addTearDown(button.dispose);
      var pressed = 0;
      await pumpTabs(tester,
          extra: TextButton(
            focusNode: button,
            onPressed: () => pressed++,
            child: const Text("取消关注"),
          ));
      var state = LiveRoomKeyState.of(room);
      state.tabs.step(2);
      await tester.pumpAndSettle();
      press(LogicalKeyboardKey.arrowDown);
      expect(state.followPick.value, "test_1");
      press(LogicalKeyboardKey.arrowDown);

      button.requestFocus();
      await tester.pump();
      expect(press(LogicalKeyboardKey.enter), isFalse);
      expect(press(LogicalKeyboardKey.space), isFalse);
      expect(room.opened, isEmpty);
      expect(press(LogicalKeyboardKey.arrowUp), isTrue);
      expect(state.followPick.value, "test_1");

      button.unfocus();
      await tester.pump();
      press(LogicalKeyboardKey.arrowDown);
      expect(press(LogicalKeyboardKey.enter), isTrue);
      expect(room.opened, ["x/3"]);
      expect(pressed, 0);
    });
  });

  testWidgets("关注列表：选中的行滚进视野（离得远的先跳过去）；点了列表就不再选中", (tester) async {
    var items = [for (var i = 0; i < 60; i++) fakeFollow("x", "$i")];
    var pick = RxnString();
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Align(
          alignment: Alignment.topLeft,
          child: SizedBox(
            height: 300,
            width: 200,
            child: FollowKeyList(
              items: items,
              pick: pick,
              itemBuilder: (item) => SizedBox(height: 50, child: Text(item.id)),
            ),
          ),
        ),
      ),
    ));

    Future<void> expectShown(String id) async {
      await tester.pump();
      await tester.pump();
      await tester.pump();
      var rect = tester.getRect(find.text(id));
      expect(rect.top, greaterThanOrEqualTo(0), reason: id);
      expect(rect.bottom, lessThanOrEqualTo(300), reason: id);
    }

    // 离得远：跳过去时放在中间
    pick.value = "x_45";
    await expectShown("x_45");
    expect(tester.getRect(find.text("x_45")).center.dy, 150);
    // 一行一行走：看得到时不滚，露不全时只滚到刚好露出来
    pick.value = "x_46";
    await expectShown("x_46");
    expect(tester.getRect(find.text("x_46")).top, 175);
    pick.value = "x_47";
    pick.value = "x_48";
    await expectShown("x_48");
    expect(tester.getRect(find.text("x_48")).bottom, 300);
    pick.value = "x_40";
    await expectShown("x_40");
    expect(tester.getRect(find.text("x_40")).top, 0);
    pick.value = "x_0";
    await expectShown("x_0");

    await tester.tap(find.text("x_0"));
    expect(pick.value, isNull);
  });

  test("还没选时先选正在看的，不在列表里时选第一个", () {
    var list = [fakeFollow("x", "1"), fakeFollow("x", "2")];
    bool none(FollowUser _) => false;
    expect(LiveRoomShortcuts.stepPick([], null, none, 1), isNull);
    expect(LiveRoomShortcuts.stepPick(list, null, none, 1), "x_1");
    expect(LiveRoomShortcuts.stepPick(list, null, (e) => e.roomId == "2", 0),
        "x_2");
    expect(LiveRoomShortcuts.stepPick(list, "gone", none, 1), "x_1");
    expect(LiveRoomShortcuts.stepPick(list, "x_1", none, -1), "x_1");
    expect(LiveRoomShortcuts.stepPick(list, "x_1", none, 1), "x_2");
    expect(Sites.allSites["x"], isNull);
  });
}
