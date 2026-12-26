// 电视端直播间控制器：还没有地址（进直播间取地址失败、刚换了直播间）时，
// 断流、出错的重试不去打开播放器，也不会因线路序号 -1 越界而停在那里。
// 不注册控制器（不跑 onInit），不创建播放器。
//   flutter test --no-pub test/live_room_controller_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';

/// 假的播放器：只记下调用了什么；[stopping] 不为空时停止要等它
class _FakePlayer implements Player {
  final calls = <Symbol>[];
  Completer<void>? stopping;

  /// 不是 mpv：设网络参数（StreamTuning）时跳过
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName);
    if (invocation.memberName == #stop && stopping != null) {
      return stopping!.future;
    }
    return Future<void>.value();
  }
}

/// 读信息一直不回的站点
class _PendingLive extends LiveSite {
  final rooms = <String>[];

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) {
    rooms.add(roomId);
    return Completer<LiveRoomDetail>().future;
  }
}

/// 不建真的播放器、不弹界面的控制器
class _TestController extends LiveRoomController {
  _TestController(Site site) : super(pSite: site, pRoomId: "1");

  final fakePlayer = _FakePlayer();

  /// 不为空时初始化播放器要等它
  Completer<void>? initializing;

  @override
  Player get player => fakePlayer;

  @override
  Future<void> initializePlayer() =>
      initializing?.future ?? Future<void>.value();

  @override
  void setLoading(bool loading) => pageLoadding.value = loading;

  final toasts = <String>[];

  @override
  void toast(String text) => toasts.add(text);

  @override
  void onRoomLoaded(LiveRoomDetail room) {}
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  LiveRoomController create() => LiveRoomController(
        pSite: Site(
          id: "a",
          liveSite: LiveSite(),
          logo: "",
          name: "a",
          index: 0,
        ),
        pRoomId: "1",
      );

  test("没有线路时断流、出错：不重试，不越界", () async {
    var controller = create();
    expect(controller.playUrls, isEmpty);
    expect(controller.currentLineIndex, -1);
    controller.mediaEnd();
    controller.mediaError("error");
    controller.setPlayer();
    await pumpEventQueue();
    expect(controller.mediaErrorRetryCount, 0);
    expect(controller.recovering, isFalse);
    expect(controller.currentLineInfo.value, "");
  });

  test("线路序号越界时不播", () async {
    var controller = create();
    controller.playUrls.value = ["https://cdn.test/1"];
    controller.currentLineIndex = 3;
    controller.setPlayer();
    await pumpEventQueue();
    expect(controller.currentLineInfo.value, "");
  });

  Site site(String id, LiveSite live) =>
      Site(id: id, liveSite: live, logo: "", name: id, index: 0);

  test("等播放器初始化时换了直播间：不播上一个直播间的地址", () async {
    var controller = _TestController(site("a", LiveSite()));
    controller.playUrls.value = ["https://cdn.test/1"];
    controller.currentLineIndex = 0;
    controller.initializing = Completer<void>();
    controller.setPlayer();
    controller.beginRoom();
    controller.initializing!.complete();
    await pumpEventQueue();
    expect(controller.fakePlayer.calls, isNot(contains(#open)));

    // 没换直播间时照常播
    controller.playUrls.value = ["https://cdn.test/2"];
    controller.currentLineIndex = 0;
    controller.initializing = Completer<void>();
    controller.setPlayer();
    controller.initializing!.complete();
    await pumpEventQueue();
    expect(controller.fakePlayer.calls, contains(#open));
  });

  test("换直播间：等播放器停下时不显示上一个直播间的信息，也不显示未开播", () async {
    var controller = _TestController(site("a", LiveSite()));
    controller.detail.value = LiveRoomDetail(
      roomId: "1",
      title: "title 1",
      cover: "",
      userName: "user 1",
      userAvatar: "",
      online: 0,
      status: true,
      url: "",
    );
    controller.liveStatus.value = true;
    controller.fakePlayer.stopping = Completer<void>();
    var next = _PendingLive();
    controller.resetRoom(site("b", next), "2");
    expect(controller.detail.value, isNull);
    expect(controller.liveStatus.value, isFalse);
    // 页面上的未开播只在不加载时显示
    expect(controller.pageLoadding.value, isTrue);
    controller.fakePlayer.stopping!.complete();
    await pumpEventQueue();
    expect(next.rooms, ["2"]);
    expect(controller.pageLoadding.value, isTrue);
  });

  /// 三条线路、在播的控制器，从第 [start] 条打开
  Future<_TestController> threeLines(int start) async {
    var controller = _TestController(site("a", _PendingLive()));
    controller.liveStatus.value = true;
    controller.playUrls.value = [
      "https://cdn.test/1",
      "https://cdn.test/2",
      "https://cdn.test/3",
    ];
    controller.currentLineIndex = start;
    controller.setPlayer();
    await pumpEventQueue();
    return controller;
  }

  test("还没播起来的线路打不开：直接换下一条，不重连；播起来以后说一句", () async {
    var controller = await threeLines(1);
    expect(controller.fakePlayer.calls, contains(#open));
    controller.mediaError("Failed to open https://cdn.test/2.");
    expect(controller.currentLineIndex, 2);
    expect(controller.recovering, isFalse);
    // 列表里的下一条 mpv 自己接着播
    expect(controller.fakePlayer.calls, isNot(contains(#jump)));
    // 最后一条也打不开：mpv 停下，跳到前面还没试过的第 1 条
    controller.mediaError("Failed to open https://cdn.test/3.");
    await pumpEventQueue();
    expect(controller.currentLineIndex, 0);
    expect(controller.fakePlayer.calls, contains(#jump));
    expect(controller.recovering, isFalse);
    controller.noteLineBuffering(true);
    controller.noteLineBuffering(false);
    expect(controller.lineMemory.lastPlayed, 0);
    expect(controller.lineMemory.bad, {1, 2});
    expect(controller.toasts, ["线路2、3 无法播放，已换到线路1"]);
    // 播起来以后断的：照原来重新取地址
    controller.mediaError("Failed to open https://cdn.test/1.");
    expect(controller.recovering, isTrue);
  });

  test("线路都打不开：交给断流重连", () async {
    var controller = await threeLines(0);
    controller.mediaError("Failed to open https://cdn.test/1.");
    controller.mediaError("Failed to open https://cdn.test/2.");
    expect(controller.recovering, isFalse);
    controller.mediaError("Failed to open https://cdn.test/3.");
    expect(controller.recovering, isTrue);
  });

  test("暂停中：断流、出错都不重连，不换线路", () async {
    var controller = await threeLines(0);
    await controller.pauseLive();
    expect(controller.livePause.paused.value, isTrue);
    expect(controller.fakePlayer.calls, contains(#pause));
    controller.mediaEnd();
    controller.mediaError("Failed to open https://cdn.test/1.");
    await pumpEventQueue();
    expect(controller.recovering, isFalse);
    expect(controller.currentLineIndex, 0);
    expect(controller.toasts, isEmpty);
  });
}
