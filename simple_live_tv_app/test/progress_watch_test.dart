import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/modules/live_room/player/progress_watch.dart';

// 播放时间看门狗（照手机版 test/progress_watch_test.dart 的 ProgressWatch 部分）：
// 在播、时间却一直不走（画面停住了）就算卡住，不管 mpv 有没有报缓冲

void main() {
  group("ProgressWatch", () {
    var t0 = DateTime(2026, 11, 30, 15, 40);
    DateTime at(int seconds) => t0.add(Duration(seconds: seconds));
    Duration pos(int seconds) => Duration(seconds: seconds);

    test("时间在走：不算卡住", () {
      var watch = ProgressWatch();
      for (var s = 0; s <= 120; s += 5) {
        expect(
          watch.check(position: pos(s), active: true, buffering: false, now: at(s)),
          isFalse,
        );
      }
    });

    test("没在缓冲、20 秒没走：卡住了；报一次以后重新算", () {
      var watch = ProgressWatch();
      bool check(int s) =>
          watch.check(position: pos(7), active: true, buffering: false, now: at(s));
      expect(check(0), isFalse);
      expect(check(15), isFalse);
      expect(watch.stalledFor(at(15)), const Duration(seconds: 15));
      expect(check(20), isTrue);
      expect(check(25), isFalse);
      expect(check(40), isTrue);
    });

    test("在缓冲：等到 75 秒（网络慢时缓冲的看门狗会多等）", () {
      var watch = ProgressWatch();
      bool check(int s) =>
          watch.check(position: pos(7), active: true, buffering: true, now: at(s));
      expect(check(0), isFalse);
      expect(check(60), isFalse);
      expect(check(74), isFalse);
      expect(check(75), isTrue);
    });

    test("暂停、重连、没在播的时候不算，回来以后从头算", () {
      var watch = ProgressWatch();
      expect(
        watch.check(position: pos(7), active: true, buffering: false, now: at(0)),
        isFalse,
      );
      expect(
        watch.check(position: pos(7), active: false, buffering: false, now: at(30)),
        isFalse,
      );
      expect(
        watch.check(position: pos(7), active: true, buffering: false, now: at(35)),
        isFalse,
      );
      expect(
        watch.check(position: pos(7), active: true, buffering: false, now: at(50)),
        isFalse,
      );
      expect(
        watch.check(position: pos(7), active: true, buffering: false, now: at(55)),
        isTrue,
      );
      watch.reset();
      expect(watch.stalledFor(at(60)), Duration.zero);
    });
  });
}
