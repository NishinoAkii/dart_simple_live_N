import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/play_prefs.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_playback.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart';
import 'package:simple_live_app/widgets/superchat_card.dart';
import 'package:simple_live_core/simple_live_core.dart';

import 'fakes/fake_player.dart';

/// 不读本地存储的设置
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

  int verticalStarts = 0;

  @override
  void onVerticalDragStart(DragStartDetails details, {Size? area}) {
    verticalStarts++;
  }

  @override
  void onVerticalDragUpdate(DragUpdateDetails details) {}

  @override
  void onVerticalDragEnd(DragEndDetails details) {}
}

class _FakeVideoController extends Fake implements VideoController {
  @override
  final Player player = FakePlayer();
}

class _FakeVideoState extends Fake with Diagnosticable implements VideoState {
  _FakeVideoState(this.context, this.widget);
  @override
  final BuildContext context;
  @override
  final Video widget;
}

/// 手机、平板全屏时视频左下角的 SC 卡片（斗鱼的高能弹幕）：放在真的全屏控制层里，
/// 下面有点击、双击、长按、上下滑的手势层和拖动窗口的区域。iOS 和安卓各跑一遍
final _phones =
    TargetPlatformVariant({TargetPlatform.android, TargetPlatform.iOS});

void main() {
  late _Room room;
  setUp(() {
    Get.testMode = true;
    Get.put<AppSettingsController>(_TestSettings());
    PlayPrefs.instance = PlayPrefs.forTest();
    room = _Room();
    room.initLivePause();
    // 不放真的弹幕层（它自己的计时器在测试结束时还没停）
    room.danmakuView = const SizedBox();
    AppSettingsController.instance.playershowSuperChat.value = true;
    room.fullScreenState.value = true;
    var now = DateTime.now();
    room.scNow.value = now.millisecondsSinceEpoch ~/ 1000;
    room.superChats.add(
      LiveSuperChatMessage(
        backgroundBottomColor: "#000000",
        backgroundColor: "#000000",
        endTime: now.add(const Duration(minutes: 5)),
        face: "",
        message: "看完了",
        price: 30,
        startTime: now,
        userName: "用户C",
      ),
    );
  });
  tearDown(() {
    room.hideControls();
    room.livePause.dispose();
    PlayPrefs.instance = null;
    Get.reset();
  });

  Future<void> pumpFull(WidgetTester tester) async {
    tester.view.physicalSize = const Size(2400, 1080);
    tester.view.devicePixelRatio = 3;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => buildFullControls(
              _FakeVideoState(
                context,
                Video(controller: _FakeVideoController()),
              ),
              room,
            ),
          ),
        ),
      ),
    );
    // 卡片滑进来
    await tester.pump(const Duration(milliseconds: 300));
  }

  /// 收起页面，停掉卡片的计时器
  Future<void> unmount(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
  }

  final card = find.byType(SuperChatCard);

  testWidgets('横着滑走：卡片没了，没有当成上下滑（不出亮度、音量提示）', (tester) async {
    await pumpFull(tester);
    expect(card, findsOneWidget);
    await tester.timedDrag(
      card,
      const Offset(-160, 0),
      const Duration(milliseconds: 300),
      warnIfMissed: false,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(card, findsNothing);
    expect(room.verticalStarts, 0);
    expect(room.showControlsState.value, isFalse);
    await unmount(tester);
  }, variant: _phones);

  testWidgets('点卡片：照常显示控制栏，卡片还在', (tester) async {
    await pumpFull(tester);
    await tester.tap(card, warnIfMissed: false);
    // 等双击的判定时间过去
    await tester.pump(const Duration(milliseconds: 400));
    expect(room.showControlsState.value, isTrue);
    expect(card, findsOneWidget);
    // 停掉自动收起控制栏的计时器
    room.hideControls();
    await unmount(tester);
  }, variant: _phones);

  testWidgets('在卡片上竖着滑：交给画面调亮度、音量，卡片不动', (tester) async {
    await pumpFull(tester);
    var before = tester.getTopLeft(card);
    await tester.timedDrag(
      card,
      const Offset(0, -150),
      const Duration(milliseconds: 300),
      warnIfMissed: false,
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(room.verticalStarts, 1);
    expect(tester.getTopLeft(card), before);
    await unmount(tester);
  }, variant: _phones);
}
