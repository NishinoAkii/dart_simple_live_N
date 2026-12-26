// 同步用的时间：原字段（本机钟点）照旧写，另加 UTC 毫秒；读时优先用毫秒，
// 换算成这台设备的时区。和手机的 sync_time_test 一样。
//   flutter test --no-pub test/sync_time_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/models/db/sync_time.dart';

/// 别的时区的设备写出的本机钟点（原字段的写法，不带时区）
String wallClock(DateTime utc, Duration offset) {
  var text = utc.toUtc().add(offset).toString();
  return text.substring(0, text.length - 1); // 去掉 Z
}

Map<String, dynamic> historyJson(String text, {int? ms, String id = "a"}) => {
      "id": id,
      "roomId": "1",
      "siteId": "bilibili",
      "userName": "u",
      "face": "",
      "updateTime": text,
      if (ms != null) "updateTimeMs": ms,
    };

void main() {
  const japan = Duration(hours: 9);
  final watched = DateTime.utc(2026, 11, 8, 10, 14, 5, 123); // 东京 19:14

  test('别的时区写的记录，在这台设备上按真实时刻显示', () {
    var here = watched.toLocal().timeZoneOffset;
    var writer = here == japan ? const Duration(hours: -6) : japan;
    var text = wallClock(watched, writer);
    var history = History.fromJson(
      historyJson(text, ms: watched.millisecondsSinceEpoch),
    );
    expect(history.updateTime.isUtc, isFalse);
    expect(history.updateTime.millisecondsSinceEpoch,
        watched.millisecondsSinceEpoch);
    expect(history.updateTime.hour, watched.toLocal().hour);
    // 没有时间戳时（原来的做法）钟点照搬，差的正好是两地的时差
    var naive = History.fromJson(historyJson(text)).updateTime;
    expect(naive.difference(history.updateTime).inHours.abs(),
        (writer - here).inHours.abs());
  });

  test('写出时保留原字段（本机钟点），另加时间戳', () {
    var local = DateTime(2026, 11, 8, 19, 14, 5, 123);
    var history = History.fromJson(historyJson(local.toString()));
    var json = history.toJson();
    expect(json["updateTime"], local.toString());
    expect(json["updateTimeMs"], local.millisecondsSinceEpoch);
    expect(History.fromJson(json).updateTime, local);
  });

  test('官方版和旧版的记录没有时间戳，照旧按本机时间解析', () {
    var history = History.fromJson(historyJson("2026-11-08 19:14:05.123"));
    expect(history.updateTime, DateTime.parse("2026-11-08 19:14:05.123"));
    expect(history.updateTime.isUtc, isFalse);
  });

  test('原字段带时区时换算成本地时间', () {
    var history =
        History.fromJson(historyJson("2026-11-08T19:14:05.123+09:00"));
    expect(history.updateTime.isUtc, isFalse);
    expect(history.updateTime.millisecondsSinceEpoch,
        watched.millisecondsSinceEpoch);
  });

  test('时间戳写成字符串也认', () {
    var history = History.fromJson(
      historyJson("", ms: null)
        ..["updateTimeMs"] = "${watched.millisecondsSinceEpoch}",
    );
    expect(history.updateTime.millisecondsSinceEpoch,
        watched.millisecondsSinceEpoch);
  });

  test('关注记录也带时间戳', () {
    var follow = FollowUser.fromJson({
      "id": "bilibili_1",
      "roomId": "1",
      "siteId": "bilibili",
      "userName": "u",
      "face": "",
      "addTime": wallClock(watched, japan),
      "addTimeMs": watched.millisecondsSinceEpoch,
    });
    expect(
        follow.addTime.millisecondsSinceEpoch, watched.millisecondsSinceEpoch);
    expect(follow.toJson()["addTimeMs"], watched.millisecondsSinceEpoch);
  });

  test('读不出时间时和原来一样报错', () {
    expect(() => History.fromJson(historyJson("")), throwsFormatException);
    expect(SyncTime.tryRead({}, "updateTime"), isNull);
  });
}
