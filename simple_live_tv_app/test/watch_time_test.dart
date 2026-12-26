// 照手机的 watch_time_test（去掉了页面和 WebDAV 的部分）：时间段、合并、按时间范围统计、
// 保存、局域网同步和计时。
//   flutter test --no-pub test/watch_time_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_data.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';

// 直播间观看时长（1.27.12）：只算 App 里看直播的时间。同步时取并集：
// 同一时间在两台设备上看同一个直播间只算一次，不同时间的相加，不同的直播间分别统计

/// 测试用的起点（2027 年初，秒）
const t = 1800000000;

WatchTimeRoom room(
  String id,
  List<int> runs, {
  int cut = 0,
  String name = "",
  int seen = 0,
}) =>
    WatchTimeRoom(
      id: id,
      siteId: id.split("_").first,
      roomId: id.split("_").last,
      userName: name,
      seen: seen,
      runs: runs,
      cut: cut,
    );

WatchTimeData data(List<WatchTimeRoom> rooms, {int cut = 0}) =>
    WatchTimeData(cut: cut, rooms: {for (var r in rooms) r.id: r});

/// 照合并结果改本机的数据
WatchTimeData apply(WatchTimeData local, WatchTimeMerge merge) {
  var rooms = {...local.rooms};
  for (var id in merge.delete) {
    rooms.remove(id);
  }
  for (var r in merge.put) {
    rooms[r.id] = r;
  }
  return WatchTimeData(cut: merge.cut, rooms: rooms);
}

/// 按房间号排好的 JSON，比较两份数据用
String canonical(WatchTimeData d) {
  var ids = d.rooms.keys.toList()..sort();
  return jsonEncode({
    "cut": d.cut,
    "rooms": [for (var id in ids) d.rooms[id]!.toJson()],
  });
}

const info = WatchTimeRoomInfo(
  id: "douyu_1",
  siteId: "douyu",
  roomId: "1",
  userName: "主播一",
  face: "https://example.com/1.jpg",
);

void main() {
  // 先建好测试用的 binding（GetX 会在第一次用到时建普通的）
  TestWidgetsFlutterBinding.ensureInitialized();

  group("时间段", () {
    test("整理：排好序，重叠和相接的段连起来，不对的段去掉", () {
      expect(
        WatchRuns.normalize([30, 40, 10, 20, 15, 25, 40, 50, 60, 60, 70, 65]),
        [10, 25, 30, 50],
      );
    });

    test("读存档：不是数字的、不成对的跳过", () {
      expect(WatchRuns.parse([10, 20, "x", 30, 40, 50, 60]), [10, 20, 40, 50]);
      expect(WatchRuns.parse("bad"), isEmpty);
      expect(WatchRuns.parse(null), isEmpty);
    });

    test("删除时间以前的去掉，跨过删除时间的段从删除时间算起", () {
      var runs = WatchRuns.cutBefore([10, 20, 30, 50], 35);
      expect(runs, [35, 50]);
      expect(WatchRuns.total(runs), 15);
      expect(WatchRuns.cutBefore([10, 20], 0), [10, 20]);
    });

    test("段数太多时连起最早的几段，总数不超过上限", () {
      var flat = <int>[
        for (var i = 0; i < WatchRuns.maxRuns + 5; i++) ...[i * 10, i * 10 + 5]
      ];
      var runs = WatchRuns.normalize(flat);
      expect(runs.length, WatchRuns.maxRuns * 2);
      expect(runs.first, 0);
      expect(runs.last, flat.last);
    });
  });

  group("合并", () {
    test("同一时间在两台设备上开着同一个直播间只算一次，不同时间的相加", () {
      // 电脑看了一小时；手机从半小时起也开着，多看了半小时，后来又单独看了半小时
      var pc = data([
        room("douyu_1", [t, t + 3600])
      ]);
      var phone = data([
        room("douyu_1", [t + 1800, t + 5400, t + 7200, t + 9000])
      ]);
      var merged = apply(pc, mergeWatchTime(pc, phone));
      expect(merged.rooms["douyu_1"]!.runs, [t, t + 5400, t + 7200, t + 9000]);
      expect(merged.rooms["douyu_1"]!.total, 5400 + 1800);
    });

    test("不同的直播间分别统计", () {
      var pc = data([
        room("douyu_1", [t, t + 3600])
      ]);
      var phone = data([
        room("huya_2", [t, t + 3600])
      ]);
      var merged = apply(pc, mergeWatchTime(pc, phone));
      expect(merged.rooms.keys, unorderedEquals(["douyu_1", "huya_2"]));
      expect(merged.rooms["douyu_1"]!.total, 3600);
      expect(merged.rooms["huya_2"]!.total, 3600);
    });

    test("按什么顺序合并、合并几次，结果都一样", () {
      var a = data([
        room("douyu_1", [t, t + 100], name: "旧名字", seen: t + 100),
        room("huya_2", [t, t + 50]),
      ]);
      var b = data([
        room("douyu_1", [t + 50, t + 300], name: "新名字", seen: t + 300),
        room("bilibili_3", [t, t + 10], cut: t - 100),
      ], cut: t - 500);
      var ab = apply(a, mergeWatchTime(a, b));
      var ba = apply(b, mergeWatchTime(b, a));
      expect(canonical(ab), canonical(ba));
      // 再合一次：没有变化，也不用再传
      var again = mergeWatchTime(ab, ba);
      expect(again.changed, isFalse);
      expect(again.localKept, isFalse);
      // 只合进对方的一部分：本机有对方没有的，对方还要再拿
      var partial = mergeWatchTime(ab, b);
      expect(partial.changed, isFalse);
      expect(partial.localKept, isTrue);
    });

    test("本机的都在云端里：不用再传；本机多看了一段：要传", () {
      var cloud = data([
        room("douyu_1", [t, t + 3600])
      ]);
      var same = data([
        room("douyu_1", [t + 600, t + 1200])
      ]);
      var m = mergeWatchTime(same, cloud);
      expect(m.localKept, isFalse);
      expect(m.put.single.runs, [t, t + 3600]);
      var more = data([
        room("douyu_1", [t + 3600, t + 4000])
      ]);
      expect(mergeWatchTime(more, cloud).localKept, isTrue);
    });

    test("全部清空：两边以前的都不要了，之后看的留着", () {
      // 这台清空了，之后又看了一会儿；那台还没收到清空
      var cleared = data([
        room("douyu_1", [t + 200, t + 300])
      ], cut: t + 100);
      var other = data([
        room("douyu_1", [t, t + 500]),
        room("huya_2", [t, t + 50]),
      ]);
      var m = mergeWatchTime(other, cleared);
      expect(m.cutChanged, isTrue);
      expect(m.delete, ["huya_2"]);
      var after = apply(other, m);
      expect(after.cut, t + 100);
      expect(after.rooms.keys, ["douyu_1"]);
      expect(after.rooms["douyu_1"]!.runs, [t + 100, t + 500]);
      // 清空的那台：收下对方在清空以后看的
      var back = apply(cleared, mergeWatchTime(cleared, other));
      expect(canonical(back), canonical(after));
      expect(mergeWatchTime(cleared, other).localKept, isTrue);
    });

    test("删除一个直播间：同步后别的设备也删掉，删除以后看的照常算", () {
      var removed = data([room("douyu_1", [], cut: t + 100)]);
      var other = data([
        room("douyu_1", [t, t + 50, t + 150, t + 200])
      ]);
      var m = mergeWatchTime(other, removed);
      var after = apply(other, m);
      expect(after.rooms["douyu_1"]!.runs, [t + 150, t + 200]);
      expect(after.rooms["douyu_1"]!.cut, t + 100);
      // 只记着删除时间的一项也要传给别的设备
      expect(mergeWatchTime(removed, data([])).localKept, isTrue);
    });

    test("名字和头像用较新的；平台和房间号空着时用另一边的", () {
      var a = const WatchTimeRoom(
        id: "douyu_1",
        siteId: "",
        roomId: "",
        cut: t,
      );
      var b = room("douyu_1", [t + 10, t + 20], name: "新名字", seen: t + 20);
      var m = WatchTimeRoom.merge(a, b);
      expect(m.siteId, "douyu");
      expect(m.roomId, "1");
      expect(m.userName, "新名字");
      var older = room("douyu_1", [t, t + 5], name: "旧名字", seen: t + 5);
      expect(WatchTimeRoom.merge(b, older).userName, "新名字");
      expect(WatchTimeRoom.merge(older, b).userName, "新名字");
    });

    test("坏数据：不是对象的、缺房间号的项跳过，删除时间不是数字时当作没有", () {
      var d = WatchTimeData.fromJson({
        "cut": "x",
        "rooms": [
          1,
          {"id": "a"},
          {
            "id": "douyu_1",
            "siteId": "douyu",
            "roomId": "1",
            "runs": [t, t + 10]
          },
        ],
      });
      expect(d.cut, 0);
      expect(d.rooms.keys, ["douyu_1"]);
      expect(WatchTimeData.fromJson(null).rooms, isEmpty);
      expect(WatchTimeData.fromJson([1, 2]).rooms, isEmpty);
    });
  });

  group("按本周、本月、今年统计", () {
    int at(int y, int m, int d) =>
        DateTime(y, m, d).millisecondsSinceEpoch ~/ 1000;

    test("本周从周一 0 点算起，本月从 1 日，今年从 1 月 1 日（本机时间）；累计从 0", () {
      // 2026-12-09 是周三
      var wednesday = DateTime(2026, 12, 9, 15, 30);
      expect(WatchPeriod.week.start(wednesday), at(2026, 12, 7));
      expect(WatchPeriod.month.start(wednesday), at(2026, 12, 1));
      expect(WatchPeriod.year.start(wednesday), at(2026, 1, 1));
      expect(WatchPeriod.all.start(wednesday), 0);
      // 周日还算这一周；周一 0 点是新的一周
      expect(WatchPeriod.week.start(DateTime(2026, 12, 13, 23, 59)),
          at(2026, 12, 7));
      expect(WatchPeriod.week.start(DateTime(2026, 12, 14)), at(2026, 12, 14));
      // 跨月、跨年的一周从上个月（去年）的周一算起
      expect(WatchPeriod.week.start(DateTime(2027, 1, 1, 8)), at(2026, 12, 28));
      expect(WatchPeriod.week.start(DateTime(2026, 3, 1)), at(2026, 2, 23));
    });

    test("设置里存的名字：认识的照读，不认识的当作累计", () {
      expect(WatchPeriod.parse("week"), WatchPeriod.week);
      expect(WatchPeriod.parse("year"), WatchPeriod.year);
      expect(WatchPeriod.parse("day"), WatchPeriod.all);
      expect(WatchPeriod.parse(null), WatchPeriod.all);
    });

    test("只算起点以后的：跨过起点的一段从起点算，排名跟着变", () {
      var a = room("douyu_1", [t - 7200, t - 3600, t - 600, t + 600]);
      var b = room("huya_2", [t + 2000, t + 3200]);
      expect(rankWatchTime([a, b]).map((e) => e.id), ["douyu_1", "huya_2"]);
      var since = rankWatchTime([a, b], since: t);
      expect(since.map((e) => e.id), ["huya_2", "douyu_1"]);
      expect(since[1].liveTotal, 600);
      // 起点以后没看过的不出现
      expect(rankWatchTime([a, b], since: t + 4000), isEmpty);
      // 没有要去掉的时原样返回
      expect(identical(b.since(t), b), isTrue);
    });
  });

  group("保存和计时", () {
    late Directory temp;
    late WatchTimeService service;
    late List<void> uploads;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp("watch_time");
      Hive.init(temp.path);
      service = Get.put(WatchTimeService());
      await service.init();
      uploads = [];
      service.uploadRequests.listen(uploads.add);
    });

    tearDown(() async {
      Get.reset();
      await Hive.close();
      await temp.delete(recursive: true);
    });

    Future<void> settled() => Future<void>.delayed(Duration.zero);

    test("看着的时候一段段记到现在，同一段只留一项；排行按时长", () async {
      var before = service.version.value;
      await service.record(info, t, t + 30);
      await service.record(info, t, t + 60);
      expect(service.room("douyu_1")!.runs, [t, t + 60]);
      expect(service.room("douyu_1")!.userName, "主播一");
      expect(service.version.value, before + 2);
      const other =
          WatchTimeRoomInfo(id: "huya_2", siteId: "huya", roomId: "2");
      await service.record(other, t, t + 600);
      expect(service.ranking().map((e) => e.id), ["huya_2", "douyu_1"]);
      // 一样多时最近看的在前
      await service.record(info, t + 1000, t + 1540);
      expect(service.ranking().map((e) => e.id), ["douyu_1", "huya_2"]);
    });

    test("看完一个直播间时请求上传一次；没有新的时长不再请求", () async {
      await service.record(info, t, t + 30);
      expect(uploads, isEmpty);
      await service.record(info, t, t + 40, ended: true);
      await settled();
      expect(uploads, hasLength(1));
      await service.record(info, t + 40, t + 40, ended: true);
      await settled();
      expect(uploads, hasLength(1));
    });

    test("删除一个直播间、全部清空：记下时间，之后看的照常算", () async {
      await service.record(info, t, t + 100);
      await service.remove("douyu_1", at: t + 30);
      expect(service.room("douyu_1")!.runs, [t + 30, t + 100]);
      await service.remove("", at: t + 1000);
      expect(service.cut, t + 1000);
      expect(service.ranking(), isEmpty);
      // 清空时正在看的直播间：从清空的时间算起
      await service.record(info, t + 900, t + 1100);
      expect(service.room("douyu_1")!.runs, [t + 1000, t + 1100]);
      await settled();
      expect(uploads, isNotEmpty);
    });

    test("局域网同步：合并；选了覆盖时换成对方的", () async {
      await service.record(info, t, t + 100);
      var theirs = data([
        room("douyu_1", [t + 50, t + 200]),
        room("huya_2", [t, t + 10]),
      ]);
      var m = await service.importSync(theirs.toJson());
      expect(m.changed, isTrue);
      expect(service.room("douyu_1")!.runs, [t, t + 200]);
      expect(service.room("huya_2")!.total, 10);
      await settled();
      expect(uploads, hasLength(1));
      // 覆盖
      var only = data([
        room("bilibili_3", [t, t + 5])
      ], cut: t - 1);
      await service.importSync(only.toJson(), replace: true);
      expect(canonical(service.snapshot()), canonical(only));
    });

    test("WebDAV 拉取时合并不请求上传，由同步自己决定", () async {
      await service.record(info, t, t + 100);
      var m = await service.importSync(
        data([
          room("huya_2", [t, t + 10])
        ]).toJson(),
        quiet: true,
      );
      expect(m.localKept, isTrue);
      await settled();
      expect(uploads, isEmpty);
    });

    test("计时：开始看、每 30 秒记到现在、停下时记完这一段", () async {
      var now = t;
      var recorder = WatchTimeRecorder(service: service, clock: () => now);
      recorder.update(info);
      expect(recorder.watching, isTrue);
      now += 30;
      await recorder.checkpoint();
      expect(service.room("douyu_1")!.runs, [t, t + 30]);
      now += 10;
      recorder.update(null);
      await settled();
      expect(recorder.watching, isFalse);
      expect(service.room("douyu_1")!.runs, [t, t + 40]);
      expect(uploads, hasLength(1));
      recorder.dispose();
    });

    test("计时：电脑睡眠、手机挂起（两次之间隔得太久）时中间的不算", () async {
      var now = t;
      var recorder = WatchTimeRecorder(service: service, clock: () => now);
      recorder.update(info);
      now += 30;
      await recorder.checkpoint();
      // 睡了一小时
      now += 3600;
      await recorder.checkpoint();
      now += 30;
      await recorder.checkpoint();
      expect(service.room("douyu_1")!.runs, [t, t + 30, t + 3630, t + 3660]);
      // 关掉页面前又睡了一会儿：记到上一次
      now += 600;
      recorder.dispose();
      await settled();
      expect(service.room("douyu_1")!.total, 60);
    });

    test("计时：换直播间时原来的记完，新的从现在算；同一个直播间改了名字接着算", () async {
      var now = t;
      var recorder = WatchTimeRecorder(service: service, clock: () => now);
      recorder.update(info);
      now += 20;
      recorder.update(const WatchTimeRoomInfo(
          id: "douyu_1", siteId: "douyu", roomId: "1", userName: "改了名"));
      now += 20;
      const other =
          WatchTimeRoomInfo(id: "huya_2", siteId: "huya", roomId: "2");
      recorder.update(other);
      await settled();
      expect(service.room("douyu_1")!.runs, [t, t + 40]);
      expect(service.room("douyu_1")!.userName, "改了名");
      now += 15;
      recorder.dispose();
      await settled();
      expect(service.room("huya_2")!.runs, [t + 40, t + 55]);
    });

    test("要上传之前：正在看的记到现在；之前记过时长就返回 true", () async {
      var now = t;
      var recorder = WatchTimeRecorder(service: service, clock: () => now);
      expect(await service.settle(), isFalse);
      recorder.update(info);
      now += 20;
      expect(await service.settle(), isTrue);
      expect(service.room("douyu_1")!.runs, [t, t + 20]);
      // 刚记过，时间也没走：没有新的
      expect(await service.settle(), isFalse);
      now += 10;
      expect(await service.settle(), isTrue);
      recorder.dispose();
      await settled();
      service.markPending();
      expect(await service.settle(), isTrue);
      expect(await service.settle(), isFalse);
    });
  });
}
