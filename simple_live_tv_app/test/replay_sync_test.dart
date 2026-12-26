import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/danmaku_dedupe.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/replay/replay_dedupe.dart';
import 'package:simple_live_tv_app/modules/replay/replay_entry.dart';
import 'package:simple_live_tv_app/modules/replay/replay_format.dart';
import 'package:simple_live_tv_app/modules/replay/replay_sync.dart';

LiveReplayDanmaku dm(int ms, String text, {String sender = "1"}) =>
    LiveReplayDanmaku(
      progress: ms,
      content: text,
      color: 0xffffff,
      mode: 1,
      sender: sender,
      senderName: "u$sender",
    );

/// 每段一分钟；段号 → 内容
Map<int, List<LiveReplayDanmaku>> sample() => {
      1: [dm(500, "a"), dm(0, "zero"), dm(59900, "end1")],
      2: [dm(60100, "b"), dm(61000, "c")],
      3: [dm(125000, "d")],
    };

Future<void> settle() => Future<void>.delayed(Duration.zero);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('ReplayChatSync', () {
    late List<int> requested;
    late Map<int, List<LiveReplayDanmaku>> data;
    late ReplayChatSync sync;

    setUp(() {
      requested = [];
      data = sample();
      sync = ReplayChatSync(
        segmentMs: 60000,
        load: (i) async {
          requested.add(i);
          return data[i] ?? [];
        },
      );
    });

    test('emits by position, in order, including the very first message',
        () async {
      sync.tick(0, playing: true);
      await settle();
      expect(requested, [1]);
      var r = sync.tick(250, playing: true);
      expect(r.items.map((e) => e.content), ["zero"]);
      r = sync.tick(500, playing: true);
      expect(r.items.map((e) => e.content), ["a"]);
      r = sync.tick(750, playing: true);
      expect(r.items, isEmpty);
    });

    test('prefetches the next segment in the last 30 s and crosses over',
        () async {
      sync.tick(0, playing: true);
      await settle();
      sync.tick(29000, playing: false);
      await settle();
      expect(requested, [1]);
      sync.tick(31000, playing: false);
      await settle();
      expect(requested, [1, 2]);
      sync.tick(59000, playing: true);
      var r = sync.tick(61500, playing: true);
      expect(r.items.map((e) => e.content), ["end1", "b", "c"]);
    });

    test('paused ticks emit nothing and resume without a flood', () async {
      sync.tick(0, playing: true);
      await settle();
      sync.tick(250, playing: true);
      expect(sync.tick(400, playing: false).items, isEmpty);
      // 暂停期间位置不动，继续后只放新的
      var r = sync.tick(600, playing: true);
      expect(r.items.map((e) => e.content), ["a"]);
    });

    test('seeking back or jumping ahead clears the screen', () async {
      sync.tick(0, playing: true);
      await settle();
      sync.tick(1000, playing: true);
      var r = sync.tick(61500, playing: true);
      expect(r.cleared, isTrue);
      expect(r.items, isEmpty);
      await settle();
      r = sync.tick(61600, playing: true);
      expect(r.cleared, isFalse);
      r = sync.tick(200, playing: true);
      expect(r.cleared, isTrue);
    });

    test('seekTo continues from the new position without clearing', () async {
      sync.tick(0, playing: true);
      await settle();
      sync.tick(250, playing: true);
      sync.seekTo(60000);
      await settle();
      sync.tick(60000, playing: false);
      await settle();
      var r = sync.tick(61200, playing: true);
      expect(r.cleared, isFalse);
      expect(r.items.map((e) => e.content), ["b", "c"]);
    });

    test('a failed segment is retried only after the delay', () async {
      var now = DateTime(2026, 12, 26, 12);
      var fail = true;
      var calls = 0;
      sync = ReplayChatSync(
        segmentMs: 60000,
        clock: () => now,
        load: (i) async {
          calls++;
          if (fail) throw Exception("network");
          return data[i] ?? [];
        },
      );
      sync.tick(0, playing: true);
      await settle();
      expect(calls, 1);
      expect(sync.isLoaded(1), isFalse);
      sync.tick(250, playing: true);
      await settle();
      expect(calls, 1);
      now = now.add(const Duration(seconds: 11));
      fail = false;
      sync.tick(500, playing: true);
      await settle();
      expect(calls, 2);
      expect(sync.isLoaded(1), isTrue);
    });

    test('reset drops results that arrive late', () async {
      var gate = Completer<List<LiveReplayDanmaku>>();
      sync = ReplayChatSync(segmentMs: 60000, load: (i) => gate.future);
      sync.tick(0, playing: true);
      sync.reset();
      gate.complete([dm(100, "old")]);
      await settle();
      expect(sync.isLoaded(1), isFalse);
      expect(sync.isLoading(1), isFalse);
    });

    test('keep filter removes blocked users and keywords', () async {
      sync = ReplayChatSync(
        segmentMs: 60000,
        load: (i) async => [dm(100, "hi", sender: "bad"), dm(200, "ok")],
        keep: (e) => e.sender != "bad",
      );
      sync.tick(0, playing: true);
      await settle();
      var r = sync.tick(300, playing: true);
      expect(r.items.map((e) => e.content), ["ok"]);
    });

    test('does not read past the end of the video', () async {
      sync.durationMs = 90000;
      sync.tick(89000, playing: false);
      await settle();
      expect(requested, [2]);
      // 第 4 段起点 180 秒，超过时长加一段
      sync.tick(185000, playing: false);
      await settle();
      expect(requested, [2]);
    });
  });

  group('ReplaySeekKeys', () {
    late DateTime now;
    late ReplaySeekKeys keys;
    setUp(() {
      now = DateTime(2026, 12, 26, 12);
      keys = ReplaySeekKeys(clock: () => now);
    });

    int press(bool forward, {bool repeat = false, int position = 600000}) =>
        keys.press(
          forward: forward,
          repeat: repeat,
          position: position,
          duration: 3600000,
        );

    test('one press moves 10 s and is clamped', () {
      expect(press(true), 610000);
      expect(keys.commit(), 610000);
      expect(keys.commit(), isNull);
      now = now.add(const Duration(seconds: 2));
      expect(press(false, position: 4000), 0);
      keys.commit();
      now = now.add(const Duration(seconds: 2));
      expect(press(true, position: 3595000), 3600000);
    });

    test('quick presses add up on the same target', () {
      press(true);
      now = now.add(const Duration(milliseconds: 300));
      expect(press(true), 620000);
      expect(keys.commit(), 620000);
      // 刚跳过去，播放器进度还没跟上：接着按从目标算
      now = now.add(const Duration(milliseconds: 300));
      expect(press(true), 630000);
      // 停了一秒多：从播放位置重新算
      keys.commit();
      now = now.add(const Duration(seconds: 2));
      expect(press(false, position: 700000), 690000);
    });

    test('holding speeds up after 2 s and 5 s', () {
      var t = press(true);
      expect(t, 610000);
      for (var i = 0; i < 4; i++) {
        now = now.add(const Duration(milliseconds: 500));
        t = press(true, repeat: true);
      }
      // 按住 2 秒：这一下 30 秒
      expect(t, 610000 + 3 * 10000 + 30000);
      for (var i = 0; i < 6; i++) {
        now = now.add(const Duration(milliseconds: 500));
        t = press(true, repeat: true);
      }
      // 5 秒起每下 60 秒
      expect(t, 610000 + 3 * 10000 + 6 * 30000 + 60000);
      expect(keys.pending, t);
      expect(keys.commit(), t);
      expect(keys.pending, isNull);
    });

    test('step table', () {
      expect(ReplaySeekKeys.stepFor(Duration.zero), 10000);
      expect(ReplaySeekKeys.stepFor(const Duration(seconds: 2)), 30000);
      expect(ReplaySeekKeys.stepFor(const Duration(seconds: 5)), 60000);
    });
  });

  group('ReplayDanmakuDedupe', () {
    test('uses the video time, by user', () {
      var dedupe = ReplayDanmakuDedupe(
        options: () => const DanmakuDedupeOptions(),
        siteId: () => "kick",
      );
      expect(dedupe.check(dm(1000, "LOL")), DanmakuRepeat.none);
      expect(dedupe.check(dm(5000, "lol")), DanmakuRepeat.video);
      expect(dedupe.check(dm(5000, "lol", sender: "2")), DanmakuRepeat.none);
      expect(dedupe.check(dm(20000, "lol")), DanmakuRepeat.none);
      dedupe.clear();
      expect(dedupe.check(dm(21000, "lol")), DanmakuRepeat.none);
    });

    test('off lets everything through', () {
      var dedupe = ReplayDanmakuDedupe(
        options: () => DanmakuDedupeOptions.off,
        siteId: () => "kick",
      );
      expect(dedupe.check(dm(1000, "a")), DanmakuRepeat.none);
      expect(dedupe.check(dm(1001, "a")), DanmakuRepeat.none);
    });
  });

  group('ReplayFormat', () {
    test('durations and counts', () {
      expect(ReplayFormat.duration(45 * 60 + 12), "45:12");
      expect(ReplayFormat.duration(3723), "1:02:03");
      expect(ReplayFormat.duration(5, withHours: true), "0:00:05");
      expect(ReplayFormat.count(1234), "1234");
      expect(ReplayFormat.count(23456), "2.3万");
      expect(ReplayFormat.cleanTitle("【直播回放】周末杂谈"), "周末杂谈");
    });

    test('relative days', () {
      var now = DateTime(2026, 12, 26, 20);
      expect(ReplayFormat.relativeDay(DateTime(2026, 12, 26, 1), now: now),
          "今天");
      expect(ReplayFormat.relativeDay(DateTime(2026, 12, 25), now: now), "昨天");
      expect(ReplayFormat.relativeDay(DateTime(2026, 12, 1), now: now), "");
    });

    test('part labels (from the phone tests)', () {
      const title = "【直播回放】周末杂谈 2026年10月25日";
      expect(ReplayFormat.partLabel("3", 2, title), "P3");
      expect(ReplayFormat.partLabel("游戏", 1, title), "P2 游戏");
      expect(ReplayFormat.partLabel("周末杂谈 2026年10月25日", 1, title), "P2");
    });
  });

  group('replay entry', () {
    test('only Kick has replays', () {
      var kick = Site(
        id: "kick",
        liveSite: KickSite(),
        logo: "",
        name: "Kick",
        index: 0,
      );
      var bili = Site(
        id: "bilibili",
        liveSite: BiliBiliSite(),
        logo: "",
        name: "哔哩哔哩",
        index: 1,
      );
      expect(siteHasReplay(kick), isTrue);
      expect(siteHasReplay(bili), isFalse);
    });
  });
}
