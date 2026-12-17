import 'dart:io' as io;

import 'package:simple_live_core/src/common/core_log.dart';

/// 按服务器的时间算的当前时间。
///
/// 有的接口签名里带着时间，和服务器差得多了就不给（斗鱼取流回“时间戳错误”）。设备的
/// 时钟不准时（主板电池没电、异常关机、手动改过），照响应头里的 Date 记下差多少，
/// 签名时补上。差得不多（[tolerance] 以内）时和设备时间完全一样。
class ServerClock {
  ServerClock._();

  /// 差这么多以内不补：Date 只精确到秒，路上也要时间
  static const Duration tolerance = Duration(seconds: 30);

  static final Map<String, Duration> _offsets = {};

  /// 收到 [host] 的响应时调用。[date]、[age] 是响应头 Date、Age 的值：
  /// 缓存里的响应 Date 是存进去时的时间，Age 是存了多少秒
  static void note(String host, String? date, {String? age, DateTime? now}) {
    if (date == null) return;
    DateTime server;
    try {
      server = io.HttpDate.parse(date);
    } catch (_) {
      return;
    }
    var stored = int.tryParse(age?.trim() ?? "") ?? 0;
    if (stored > 0) server = server.add(Duration(seconds: stored));
    var offset = server.difference(now ?? DateTime.now());
    if (offset.abs() < tolerance) offset = Duration.zero;
    var before = _offsets[host] ?? Duration.zero;
    _offsets[host] = offset;
    if ((offset - before).abs() >= tolerance) {
      CoreLog.w(
        offset == Duration.zero
            ? "设备时间和 $host 的一致了，不用再补"
            : "设备时间比 $host 的${offset.isNegative ? "快" : "慢"} "
                  "${offset.inSeconds.abs()} 秒，签名按服务器的时间算",
      );
    }
  }

  /// [host] 那边的当前时间；还没有收到过它的响应时是设备时间
  static DateTime now(String host) {
    var offset = _offsets[host];
    var time = DateTime.now();
    return offset == null ? time : time.add(offset);
  }

  /// 测试用：清掉记下的
  static void debugReset() => _offsets.clear();
}
