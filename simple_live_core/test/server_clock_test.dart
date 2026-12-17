import 'dart:io';

import 'package:simple_live_core/src/common/core_log.dart';
import 'package:simple_live_core/src/common/server_clock.dart';
import 'package:simple_live_core/src/douyu_site.dart';
import 'package:test/test.dart';

void main() {
  const host = "www.douyu.com";
  final pc = DateTime.utc(2026, 12, 17, 8, 58, 31);

  setUp(() {
    CoreLog.enableLog = false;
    ServerClock.debugReset();
  });
  tearDown(ServerClock.debugReset);

  Duration offset([String name = host]) =>
      ServerClock.now(name).difference(DateTime.now());

  /// 服务器比设备快 [seconds] 秒时的 Date
  String date(int seconds) =>
      HttpDate.format(pc.add(Duration(seconds: seconds)));

  test('没有收到过响应：就是设备时间', () {
    expect(offset().inMilliseconds.abs(), lessThan(100));
  });

  test('设备慢了两个多小时：补上；别的主机不受影响', () {
    ServerClock.note(host, date(8116), now: pc);
    expect(offset().inSeconds, inInclusiveRange(8115, 8116));
    expect(offset("www.huya.com").inSeconds.abs(), 0);
  });

  test('设备快了也补；后来调准了就不补', () {
    ServerClock.note(host, date(-600), now: pc);
    expect(offset().inSeconds, inInclusiveRange(-600, -599));
    ServerClock.note(host, date(1), now: pc);
    expect(offset().inMilliseconds.abs(), lessThan(100));
  });

  test('差几秒不补', () {
    ServerClock.note(host, date(12), now: pc);
    expect(offset().inMilliseconds.abs(), lessThan(100));
  });

  test('缓存里的响应加上存了多久；认不出的 Date 不用', () {
    ServerClock.note(host, date(-300), age: "300", now: pc);
    expect(offset().inMilliseconds.abs(), lessThan(100));
    ServerClock.note(host, date(8116), now: pc);
    ServerClock.note(host, "yesterday", now: pc);
    ServerClock.note(host, null, now: pc);
    expect(offset().inSeconds, inInclusiveRange(8115, 8116));
  });

  test('斗鱼取流签名用的时间跟着走', () {
    ServerClock.note(host, date(8116), now: pc);
    var site = DouyuSite();
    expect(
      site.playClock().difference(DateTime.now()).inSeconds,
      inInclusiveRange(8115, 8116),
    );
  });
}
