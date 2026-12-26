// 电视端直播间取清晰度、取地址的流程（RoomPlayFlow）：假的站点由测试决定何时回、
// 回什么，不联网、不开播放器。
//   flutter test --no-pub test/room_play_flow_test.dart
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/live_room/room_play_flow.dart';

/// 一次请求：测试里用 [answer]、[fail] 决定结果
class _Call {
  final String what;
  final String roomId;
  final String? quality;
  final completer = Completer<Object>();
  _Call(this.what, this.roomId, [this.quality]);

  void answer(Object value) => completer.complete(value);
  void fail() => completer.completeError(Exception("offline"));
}

class _FakeLive extends LiveSite {
  final calls = <_Call>[];

  _Call _add(String what, String roomId, [String? quality]) {
    var call = _Call(what, roomId, quality);
    calls.add(call);
    return call;
  }

  /// 最近一次 [what] 请求（detail、qualities、urls）
  _Call last(String what) => calls.lastWhere((e) => e.what == what);

  List<String> get log => [
        for (var e in calls)
          "${e.what}:${e.roomId}${e.quality == null ? "" : ":${e.quality}"}",
      ];

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async =>
      await _add("detail", roomId).completer.future as LiveRoomDetail;

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) async =>
      (await _add("qualities", detail.roomId).completer.future as List)
          .cast<LivePlayQuality>();

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async =>
      await _add("urls", detail.roomId, quality.quality).completer.future
          as LivePlayUrl;
}

class _Room with RoomPlayFlow {
  _Room(this.site, this.roomId);

  @override
  Site site;
  @override
  String roomId;
  @override
  bool isClosed = false;
  @override
  int qualityLevel = 1;

  final toasts = <String>[];
  final opened = <String>[];
  final loaded = <String>[];

  @override
  void toast(String text) => toasts.add(text);

  @override
  void setLoading(bool loading) {}

  @override
  void onRoomLoaded(LiveRoomDetail room) => loaded.add(room.roomId);

  @override
  void changePlayLine(int index) {
    currentLineIndex = index;
    currentLineInfo.value = "线路${index + 1}";
    opened.add(playUrls[index]);
  }

  @override
  Duration recoverDelay(int attempt) => Duration.zero;

  /// 暂停中
  bool paused = false;

  @override
  bool get playbackPaused => paused;

  /// 不为空时进直播间选这一档（“记住上次”）
  int? initialPick;

  @override
  int pickInitialQuality(List<LivePlayQuality> list) =>
      initialPick ?? super.pickInitialQuality(list);

  /// 同 LiveRoomController.resetRoom
  void switchRoom(Site site, String roomId) {
    beginRoom();
    this.site = site;
    this.roomId = roomId;
    loadData();
  }
}

Site _site(String id, LiveSite live) =>
    Site(id: id, liveSite: live, logo: "", name: id, index: 0);

LiveRoomDetail _detail(String id, {bool live = true}) => LiveRoomDetail(
      roomId: id,
      title: "title $id",
      cover: "",
      userName: "user $id",
      userAvatar: "",
      online: 0,
      status: live,
      url: "",
    );

List<LivePlayQuality> _tiers(List<String> names) =>
    [for (var n in names) LivePlayQuality(quality: n, data: n)];

LivePlayUrl _urls(String room, String q, {String? served, String? note}) =>
    LivePlayUrl(
      urls: ["https://cdn.test/$room/$q/1", "https://cdn.test/$room/$q/2"],
      servedQuality: served,
      servedNote: note,
    );

LivePlayUrl _urls3(String room, String q) => LivePlayUrl(
      urls: [for (var i = 1; i <= 3; i++) "https://cdn.test/$room/$q/$i"],
    );

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _FakeLive live;
  late _Room room;

  /// 打开直播间 1，默认中等（三档里的高清），地址取到并在播
  Future<void> playing() async {
    room.loadData();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "高清"));
    await pumpEventQueue();
  }

  setUp(() {
    live = _FakeLive();
    room = _Room(_site("a", live), "1");
  });

  tearDown(() {
    PlayLogin.enabled = true;
  });

  test("进直播间：地址取到以后再显示清晰度名字和线路", () async {
    room.loadData();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    // 列表先列出，标上要的一档；名字、线路等地址
    expect(room.qualites.map((e) => e.quality), ["原画", "高清", "流畅"]);
    expect(room.currentQuality, 1);
    expect(room.currentQualityInfo.value, "");
    expect(room.playUrls, isEmpty);
    expect(live.last("urls").quality, "高清");
    live.last("urls").answer(_urls("1", "高清"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "高清");
    expect(room.playUrls, hasLength(2));
    expect(room.currentLineIndex, 0);
    expect(room.opened, ["https://cdn.test/1/高清/1"]);
    expect(room.liveStatus.value, isTrue);
  });

  test("换清晰度：等地址时名字、线路都不变，到了一起换", () async {
    await playing();
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "高清");
    expect(room.currentQuality, 1);
    expect(room.playUrls.first, "https://cdn.test/1/高清/1");
    live.last("urls").answer(_urls("1", "原画"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "原画");
    expect(room.currentQuality, 0);
    expect(room.opened.last, "https://cdn.test/1/原画/1");
  });

  test("取地址出错：原来的照旧播，名字、线路、序号不变，提示一句", () async {
    await playing();
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    live.last("urls").fail();
    await pumpEventQueue();
    expect(room.toasts, ["无法读取播放地址"]);
    expect(room.currentQualityInfo.value, "高清");
    expect(room.currentQuality, 1);
    expect(room.playUrls, ["https://cdn.test/1/高清/1", "https://cdn.test/1/高清/2"]);
    // 线路序号仍指向有效的地址：之后断流重试不会越界
    expect(room.currentLineIndex, 0);
    expect(room.opened, hasLength(1));
  });

  test("取地址没有地址：同出错", () async {
    await playing();
    room.openQuality(2, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(LivePlayUrl(urls: []));
    await pumpEventQueue();
    expect(room.toasts, ["无法读取播放地址"]);
    expect(room.currentQualityInfo.value, "高清");
    expect(room.currentQuality, 1);
    expect(room.playUrls, hasLength(2));
    expect(room.opened, hasLength(1));
  });

  test("连着换两次：先发的后回来不用", () async {
    await playing();
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    var first = live.last("urls");
    room.openQuality(2, manual: true);
    await pumpEventQueue();
    var second = live.last("urls");
    second.answer(_urls("1", "流畅"));
    await pumpEventQueue();
    first.answer(_urls("1", "原画"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "流畅");
    expect(room.currentQuality, 2);
    expect(room.opened.last, "https://cdn.test/1/流畅/1");
    expect(room.opened, hasLength(2));
  });

  test("连着换两次：先发的先回来也不用", () async {
    await playing();
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    var first = live.last("urls");
    room.openQuality(2, manual: true);
    await pumpEventQueue();
    first.answer(_urls("1", "原画"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "高清");
    expect(room.opened, hasLength(1));
    live.last("urls").answer(_urls("1", "流畅"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "流畅");
    expect(room.opened, hasLength(2));
  });

  test("换直播间：清掉上一个的清晰度、线路和名字", () async {
    await playing();
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    expect(room.qualites, isEmpty);
    expect(room.currentQuality, -1);
    expect(room.currentQualityInfo.value, "");
    expect(room.playUrls, isEmpty);
    expect(room.currentLineIndex, -1);
    expect(room.currentLineInfo.value, "");
    // 新直播间没开播：不留上一个的清晰度
    other.last("detail").answer(_detail("2", live: false));
    await pumpEventQueue();
    expect(room.liveStatus.value, isFalse);
    expect(room.qualites, isEmpty);
    expect(room.currentQualityInfo.value, "");
  });

  test("换直播间：上一个直播间读到的信息、清晰度、地址都不用", () async {
    // 直播间 1 还在读信息
    room.loadData();
    var oldDetail = live.last("detail");
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    oldDetail.answer(_detail("1"));
    await pumpEventQueue();
    expect(room.loaded, isEmpty);
    expect(room.detail.value, isNull);
    // 只向原来的站点读过一次信息，没有拿旧信息去新站点读清晰度
    expect(live.log, ["detail:1"]);
    expect(other.log, ["detail:2"]);
    other.last("detail").answer(_detail("2"));
    await pumpEventQueue();
    expect(room.loaded, ["2"]);
    other.last("qualities").answer(_tiers(["蓝光", "超清"]));
    await pumpEventQueue();
    other.last("urls").answer(_urls("2", "超清"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "超清");
    expect(room.opened, ["https://cdn.test/2/超清/1"]);
  });

  test("换直播间：上一个直播间没回来的清晰度、地址不用", () async {
    room.loadData();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    var oldQualities = live.last("qualities");
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    other.last("detail").answer(_detail("2"));
    await pumpEventQueue();
    other.last("qualities").answer(_tiers(["蓝光", "超清"]));
    await pumpEventQueue();
    // 旧的清晰度后回来：不清掉新的列表，也不再取地址
    oldQualities.answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    expect(room.qualites.map((e) => e.quality), ["蓝光", "超清"]);
    expect(live.log, ["detail:1", "qualities:1"]);
    other.last("urls").answer(_urls("2", "超清"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "超清");

    // 在播时换清晰度、没回来就换了直播间：地址回来也不用
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    var pending = other.last("urls");
    var third = _FakeLive();
    room.switchRoom(_site("c", third), "3");
    pending.answer(_urls("2", "蓝光"));
    await pumpEventQueue();
    expect(room.playUrls, isEmpty);
    expect(room.currentQualityInfo.value, "");
    expect(room.opened, ["https://cdn.test/2/超清/1"]);
  });

  test("平台给的不是选的一档：显示给的，说明原因，同样的只说一次", () async {
    room.loadData();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    live.last("urls").answer(
          _urls("1", "高清", served: "流畅", note: "未登录时不提供所选清晰度"),
        );
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "流畅");
    // 选的还是高清
    expect(room.currentQuality, 1);
    expect(room.toasts, ["实际播放的是「流畅」：未登录时不提供所选清晰度"]);

    // 断流重连拿到同样的：不再提示
    room.recoverPlayback(() {});
    await pumpEventQueue();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    expect(live.last("urls").quality, "高清");
    live.last("urls").answer(
          _urls("1", "高清", served: "流畅", note: "未登录时不提供所选清晰度"),
        );
    await pumpEventQueue();
    expect(room.toasts.where((e) => e.startsWith("实际播放")), hasLength(1));

    // 自己点的每次都提示；没给原因时说平台没有给
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "原画", served: "高清"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "高清");
    expect(room.currentQuality, 0);
    expect(room.toasts.last, "实际播放的是「高清」，平台没有提供「原画」");

    // 给的就是选的：显示选的，不提示
    var count = room.toasts.length;
    room.openQuality(2, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "流畅", served: "流畅"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "流畅");
    expect(room.toasts, hasLength(count));
  });

  test("开关关闭时平台的说明原样显示（PlayLogin.offNote）", () async {
    PlayLogin.enabled = false;
    room.qualityLevel = 2;
    room.loadData();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清"]));
    await pumpEventQueue();
    live.last("urls").answer(
          _urls("1", "原画", served: "高清", note: PlayLogin.offNote),
        );
    await pumpEventQueue();
    expect(room.toasts, ["实际播放的是「高清」：${PlayLogin.offNote}"]);
    expect(room.toasts.single, isNot(contains("请登录")));
  });

  test("播放登录开关不改变电视端发出的请求（电视端自己不带登录）", () async {
    Future<List<String>> run(bool enabled) async {
      PlayLogin.enabled = enabled;
      live = _FakeLive();
      room = _Room(_site("a", live), "1");
      await playing();
      room.openQuality(0, manual: true);
      await pumpEventQueue();
      live.last("urls").answer(_urls("1", "原画"));
      await pumpEventQueue();
      return [...live.log, ...room.opened, room.currentQualityInfo.value];
    }

    var on = await run(true);
    var off = await run(false);
    expect(off, on);
  });

  test("默认清晰度只在有画面的几档里选", () {
    var list = [
      LivePlayQuality(quality: "仅音频", data: 0, audioOnly: true),
      ..._tiers(["原画", "高清", "流畅"]),
    ];
    expect(RoomPlayFlow.pickByLevel(list, 2), 1);
    expect(RoomPlayFlow.pickByLevel(list, 0), 3);
    expect(RoomPlayFlow.pickByLevel(list, 1), 2);
    var tail = [
      ..._tiers(["原画", "高清"]),
      LivePlayQuality(quality: "仅音频", data: 0, audioOnly: true),
    ];
    expect(RoomPlayFlow.pickByLevel(tail, 0), 1);
    var audio = [
      LivePlayQuality(quality: "仅音频", data: 0, audioOnly: true),
    ];
    expect(RoomPlayFlow.pickByLevel(audio, 2), 0);
    // 码率高、解码重的几档（YouTube 的 1440p、2160p）不自动选；只有它有画面时照常选
    var youtube = [
      LivePlayQuality(quality: "2160p60", data: "itag:315", heavy: true),
      ..._tiers(["1080p60", "720p60", "480p"]),
    ];
    expect(RoomPlayFlow.pickByLevel(youtube, 2), 1);
    expect(RoomPlayFlow.pickByLevel(youtube, 1), 2);
    expect(RoomPlayFlow.pickByLevel(youtube, 0), 3);
    var onlyHeavy = [
      LivePlayQuality(quality: "2160p60", data: "itag:315", heavy: true),
      LivePlayQuality(quality: "仅音频", data: 0, audioOnly: true),
    ];
    expect(RoomPlayFlow.pickByLevel(onlyHeavy, 2), 0);
  });

  test("断流重连：重新读信息、清晰度和地址，按名字找原来那一档", () async {
    await playing();
    var gaveUp = 0;
    room.liveStatus.value = true;
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    // 新列表里高清换了位置
    live.last("qualities").answer(_tiers(["蓝光", "原画", "高清"]));
    await pumpEventQueue();
    expect(live.last("urls").quality, "高清");
    // 地址到之前名字和列表不变
    expect(room.qualites.map((e) => e.quality), ["原画", "高清", "流畅"]);
    live.last("urls").answer(_urls("1", "高清-新"));
    await pumpEventQueue();
    expect(room.qualites.map((e) => e.quality), ["蓝光", "原画", "高清"]);
    expect(room.currentQuality, 2);
    expect(room.currentQualityInfo.value, "高清");
    expect(room.opened.last, "https://cdn.test/1/高清-新/1");
    expect(gaveUp, 0);
    expect(room.recovering, isFalse);
  });

  test("断流重连：已下播时显示未开播，不再重试", () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    live.last("detail").answer(_detail("1", live: false));
    await pumpEventQueue();
    expect(room.liveStatus.value, isFalse);
    expect(gaveUp, 0);
    expect(live.log.where((e) => e.startsWith("detail")), hasLength(2));
  });

  test("断流重连：几次都没成功时交给原来的处理", () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() => gaveUp++);
    for (var i = 0; i < RoomPlayFlow.kMaxRecoverTries; i++) {
      await pumpEventQueue();
      live.last("detail").fail();
    }
    await pumpEventQueue();
    expect(gaveUp, 1);
    expect(room.recovering, isFalse);
    expect(room.toasts, [
      "正在重新连接（1/3）",
      "正在重新连接（2/3）",
      "正在重新连接（3/3）",
    ]);
    // 名字和线路还是原来的，可以手动换清晰度
    expect(room.currentQualityInfo.value, "高清");
    expect(room.playUrls, hasLength(2));
  });

  test("断流重连时换清晰度失败：重连接着进行，不会停下", () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    // 重连在读信息；用户换清晰度
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    var manual = live.last("urls");
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    // 用户的请求还没回来：重连不盖掉它
    expect(live.last("urls"), same(manual));
    manual.fail();
    await pumpEventQueue();
    expect(room.toasts, contains("无法读取播放地址"));
    // 重连接着用读到的清晰度取地址（没有多耗一次）
    expect(room.toasts.where((e) => e.startsWith("正在重新连接")), hasLength(1));
    expect(live.last("urls"), isNot(same(manual)));
    expect(live.last("urls").quality, "高清");
    live.last("urls").answer(_urls("1", "高清-新"));
    await pumpEventQueue();
    expect(room.opened.last, "https://cdn.test/1/高清-新/1");
    expect(gaveUp, 0);
    expect(room.recovering, isFalse);
  });

  test("断流重连时换清晰度成功：重连停下", () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    var recoverDetail = live.last("detail");
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "原画"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "原画");
    var before = live.calls.length;
    recoverDetail.answer(_detail("1"));
    await pumpEventQueue();
    expect(live.calls, hasLength(before));
    expect(room.recovering, isFalse);
    expect(gaveUp, 0);
  });

  test("断流重连时换了直播间：重连停下，不交给原来的处理", () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    var recoverDetail = live.last("detail");
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    recoverDetail.answer(_detail("1"));
    await pumpEventQueue();
    expect(live.log.last, "detail:1");
    expect(gaveUp, 0);
    expect(room.recovering, isFalse);
    // 新直播间断流时可以重连
    other.last("detail").answer(_detail("2"));
    await pumpEventQueue();
    other.last("qualities").answer(_tiers(["超清"]));
    await pumpEventQueue();
    other.last("urls").answer(_urls("2", "超清"));
    await pumpEventQueue();
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    expect(room.recovering, isTrue);
    expect(other.log.last, "detail:2");
  });

  test("断流重连第 3 次读信息时换清晰度成功，之后读信息出错：不交给原来的处理",
      () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() {
      gaveUp++;
      room.liveStatus.value = false;
    });
    for (var i = 0; i < RoomPlayFlow.kMaxRecoverTries - 1; i++) {
      await pumpEventQueue();
      live.last("detail").fail();
    }
    await pumpEventQueue();
    var recoverDetail = live.last("detail");
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "原画"));
    await pumpEventQueue();
    var before = live.calls.length;
    recoverDetail.fail();
    await pumpEventQueue();
    expect(gaveUp, 0);
    expect(room.liveStatus.value, isTrue);
    expect(room.currentQualityInfo.value, "原画");
    expect(live.calls, hasLength(before));
    expect(room.recovering, isFalse);
  });

  test("断流重连读清晰度时换清晰度成功，之后读清晰度出错：不再提示重新连接",
      () async {
    await playing();
    var gaveUp = 0;
    room.recoverPlayback(() => gaveUp++);
    await pumpEventQueue();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    var recoverQualities = live.last("qualities");
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "原画"));
    await pumpEventQueue();
    var before = live.calls.length;
    recoverQualities.fail();
    await pumpEventQueue();
    expect(room.toasts, ["正在重新连接（1/3）"]);
    expect(live.calls, hasLength(before));
    expect(gaveUp, 0);
    expect(room.recovering, isFalse);
  });

  test("换直播间后上一个直播间的重连读信息出错：不占新直播间的次数，不提示", () async {
    await playing();
    room.recoverPlayback(() {});
    await pumpEventQueue();
    var oldDetail = live.last("detail");
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    other.last("detail").answer(_detail("2"));
    await pumpEventQueue();
    other.last("qualities").answer(_tiers(["超清"]));
    await pumpEventQueue();
    other.last("urls").answer(_urls("2", "超清"));
    await pumpEventQueue();
    room.toasts.clear();
    oldDetail.fail();
    await pumpEventQueue();
    expect(room.toasts, isEmpty);
    // 新直播间断流：从第 1 次算起
    room.recoverPlayback(() {});
    await pumpEventQueue();
    expect(room.toasts, ["正在重新连接（1/3）"]);
  });

  test("换直播间后上一个直播间的重连出错：不对新直播间执行原来的处理", () async {
    await playing();
    var oldGaveUp = 0;
    room.recoverPlayback(() => oldGaveUp++);
    await pumpEventQueue();
    var oldDetail = live.last("detail");
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    other.last("detail").answer(_detail("2"));
    await pumpEventQueue();
    other.last("qualities").answer(_tiers(["超清"]));
    await pumpEventQueue();
    other.last("urls").answer(_urls("2", "超清"));
    await pumpEventQueue();
    // 新直播间断流，重连已到第 3 次
    var newGaveUp = 0;
    room.recoverPlayback(() => newGaveUp++);
    for (var i = 0; i < RoomPlayFlow.kMaxRecoverTries - 1; i++) {
      await pumpEventQueue();
      other.last("detail").fail();
    }
    await pumpEventQueue();
    var third = other.last("detail");
    oldDetail.fail();
    await pumpEventQueue();
    expect(oldGaveUp, 0);
    expect(newGaveUp, 0);
    expect(room.recovering, isTrue);
    // 新直播间自己的第 3 次照常进行
    third.answer(_detail("2"));
    await pumpEventQueue();
    other.last("qualities").answer(_tiers(["超清"]));
    await pumpEventQueue();
    other.last("urls").answer(_urls("2", "超清-新"));
    await pumpEventQueue();
    expect(room.opened.last, "https://cdn.test/2/超清-新/1");
    expect(newGaveUp, 0);
    expect(room.recovering, isFalse);
  });

  test("换直播间：上一个直播间的信息清掉，新的读不到时不显示旧的", () async {
    await playing();
    expect(room.detail.value?.roomId, "1");
    var other = _FakeLive();
    room.switchRoom(_site("b", other), "2");
    expect(room.detail.value, isNull);
    expect(room.liveStatus.value, isFalse);
    other.last("detail").fail();
    await pumpEventQueue();
    expect(room.detail.value, isNull);
    expect(room.liveStatus.value, isFalse);
    expect(room.loaded, ["1"]);
    expect(room.toasts, ["Exception: offline"]);
  });

  test("显示未开播以后手动换清晰度成功：去掉未开播", () async {
    await playing();
    room.recoverPlayback(() {});
    await pumpEventQueue();
    // 重连读到已下播（平台误报）
    live.last("detail").answer(_detail("1", live: false));
    await pumpEventQueue();
    expect(room.liveStatus.value, isFalse);
    room.openQuality(0, manual: true);
    await pumpEventQueue();
    live.last("urls").answer(_urls("1", "原画"));
    await pumpEventQueue();
    expect(room.currentQualityInfo.value, "原画");
    expect(room.liveStatus.value, isTrue);
  });

  test("同一直播间重新读取：先发的那次后回来不用", () async {
    room.loadData();
    var first = live.last("detail");
    room.loadData();
    var second = live.last("detail");
    second.answer(_detail("1"));
    await pumpEventQueue();
    first.answer(_detail("1"));
    await pumpEventQueue();
    expect(room.loaded, ["1"]);
    expect(live.log.where((e) => e.startsWith("qualities")), hasLength(1));
  });

  test("重新读取（刷新）以后断流仍可重连", () async {
    await playing();
    room.recoverPlayback(() {});
    await pumpEventQueue();
    // 重连在等信息时刷新
    room.loadData();
    expect(room.recovering, isFalse);
    room.recoverPlayback(() {});
    expect(room.recovering, isTrue);
  });

  test("页面关了：回来的结果不用", () async {
    room.loadData();
    room.isClosed = true;
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    expect(room.loaded, isEmpty);
    expect(live.log, ["detail:1"]);
  });

  group("线路记忆", () {
    /// 断流重连一次：信息、清晰度照旧，地址三条
    Future<void> recoverOnce() async {
      room.recoverPlayback(() {});
      await pumpEventQueue();
      live.last("detail").answer(_detail("1"));
      await pumpEventQueue();
      live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
      await pumpEventQueue();
      live.last("urls").answer(_urls3("1", "高清"));
      await pumpEventQueue();
    }

    test("断流重连从上次播起来的那条线路开始", () async {
      await playing();
      room.lineMemory.played(1);
      await recoverOnce();
      expect(room.currentLineIndex, 1);
      expect(room.opened.last, "https://cdn.test/1/高清/2");
    });

    test("打不开过的线路排在最后，连着断时依次换", () async {
      await playing();
      room.lineMemory.failed(0);
      await recoverOnce();
      expect(room.currentLineIndex, 1);
      // 还没播起来又断：第 2 次换下一条
      await recoverOnce();
      expect(room.currentLineIndex, 2);
      await recoverOnce();
      expect(room.currentLineIndex, 0);
    });

    test("播起来以后次数重新计，仍从播起来的那条开始", () async {
      await playing();
      room.lineMemory.failed(0);
      await recoverOnce();
      await recoverOnce();
      expect(room.currentLineIndex, 2);
      room.lineMemory.played(2);
      room.playbackStarted();
      await recoverOnce();
      expect(room.currentLineIndex, 2);
      expect(room.toasts.last, "正在重新连接（1/3）");
    });

    test("自己换清晰度：忘掉线路的情况，从第 1 条开始", () async {
      await playing();
      room.lineMemory.played(1);
      room.lineMemory.failed(0);
      room.openQuality(0, manual: true);
      await pumpEventQueue();
      live.last("urls").answer(_urls3("1", "原画"));
      await pumpEventQueue();
      expect(room.currentLineIndex, 0);
      expect(room.lineMemory.lastPlayed, isNull);
      expect(room.lineMemory.bad, isEmpty);
    });

    test("刷新、换直播间：忘掉线路的情况", () async {
      await playing();
      room.lineMemory.played(1);
      room.loadData();
      expect(room.lineMemory.lastPlayed, isNull);
      room.lineMemory.failed(1);
      room.switchRoom(_site("b", _FakeLive()), "2");
      expect(room.lineMemory.bad, isEmpty);
    });
  });

  group("暂停", () {
    test("暂停中断流不重连，也不交给原来的处理", () async {
      await playing();
      room.paused = true;
      var gaveUp = 0;
      var before = live.calls.length;
      room.recoverPlayback(() => gaveUp++);
      await pumpEventQueue();
      expect(room.recovering, isFalse);
      expect(live.calls, hasLength(before));
      expect(room.toasts, isEmpty);
      expect(gaveUp, 0);
    });

    test("进行中的重连作废：回来的结果不用，之后从第 1 次算起", () async {
      await playing();
      var gaveUp = 0;
      room.recoverPlayback(() => gaveUp++);
      await pumpEventQueue();
      var pending = live.last("detail");
      room.cancelRecovery();
      expect(room.recovering, isFalse);
      var before = live.calls.length;
      pending.answer(_detail("1"));
      await pumpEventQueue();
      expect(live.calls, hasLength(before));
      expect(gaveUp, 0);
      room.toasts.clear();
      room.recoverPlayback(() {});
      await pumpEventQueue();
      expect(room.recovering, isTrue);
      expect(room.toasts, ["正在重新连接（1/3）"]);
    });
  });

  group("继续播放（reopenCurrent）", () {
    test("重新读地址，按名字找原来那一档，从给的线路打开", () async {
      await playing();
      var done = room.reopenCurrent(line: 1);
      await pumpEventQueue();
      live.last("detail").answer(_detail("1"));
      await pumpEventQueue();
      live.last("qualities").answer(_tiers(["蓝光", "原画", "高清"]));
      await pumpEventQueue();
      expect(live.last("urls").quality, "高清");
      live.last("urls").answer(_urls3("1", "高清"));
      expect(await done, isTrue);
      expect(room.currentQuality, 2);
      expect(room.currentLineIndex, 1);
      expect(room.opened.last, "https://cdn.test/1/高清/2");
      expect(room.toasts, isEmpty);
    });

    test("已下播：显示未开播，不取地址", () async {
      await playing();
      var done = room.reopenCurrent();
      await pumpEventQueue();
      live.last("detail").answer(_detail("1", live: false));
      expect(await done, isTrue);
      expect(room.liveStatus.value, isFalse);
      expect(live.log.where((e) => e.startsWith("qualities")), hasLength(1));
    });

    test("读不到：返回 false（交给断流重连）", () async {
      await playing();
      var done = room.reopenCurrent();
      await pumpEventQueue();
      live.last("detail").fail();
      expect(await done, isFalse);
    });

    test("中途又暂停（cancelled）：回来的结果不用", () async {
      await playing();
      var cancelled = false;
      var done = room.reopenCurrent(cancelled: () => cancelled);
      await pumpEventQueue();
      cancelled = true;
      live.last("detail").answer(_detail("1"));
      expect(await done, isTrue);
      expect(live.log.where((e) => e.startsWith("qualities")), hasLength(1));
    });

    test("等的时候换了直播间：回来的结果不用", () async {
      await playing();
      var done = room.reopenCurrent();
      await pumpEventQueue();
      var pending = live.last("detail");
      var other = _FakeLive();
      room.switchRoom(_site("b", other), "2");
      pending.answer(_detail("1"));
      expect(await done, isTrue);
      expect(live.log.where((e) => e.startsWith("qualities")), hasLength(1));
      expect(room.detail.value, isNull);
    });
  });

  test("进直播间选哪一档可以换（记住上次）", () async {
    room.initialPick = 2;
    room.loadData();
    live.last("detail").answer(_detail("1"));
    await pumpEventQueue();
    live.last("qualities").answer(_tiers(["原画", "高清", "流畅"]));
    await pumpEventQueue();
    expect(live.last("urls").quality, "流畅");
  });
}
