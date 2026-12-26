/// 播放时间看门狗：mpv 说在播，播放时间却一直不走（画面停住了），就算卡住。
///
/// 只看 mpv 的“缓冲中”不够：B 站的海外 CDN 慢下来时，mpv 读本机中转超时、跳过分段，
/// 可能一直不报缓冲，画面停着也不重连。这里每隔一会儿看一次播放时间：
/// - 没在缓冲，时间 [frozenLimit] 没走：卡住了；
/// - 在缓冲：网络慢时缓冲的看门狗会多等一会儿，[bufferingLimit] 还没走才算
class ProgressWatch {
  ProgressWatch({
    this.frozenLimit = const Duration(seconds: 20),
    this.bufferingLimit = const Duration(seconds: 75),
  });

  final Duration frozenLimit;
  final Duration bufferingLimit;

  Duration? _position;
  DateTime? _since;

  /// 看一次。[active] 是正在播（没暂停、没在重连、直播中）；
  /// 返回 true 表示卡住了，下一次从这时重新算
  bool check({
    required Duration position,
    required bool active,
    required bool buffering,
    required DateTime now,
  }) {
    if (!active) {
      reset();
      return false;
    }
    var since = _since;
    if (since == null || position != _position) {
      _position = position;
      _since = now;
      return false;
    }
    if (now.difference(since) < (buffering ? bufferingLimit : frozenLimit)) {
      return false;
    }
    _since = now;
    return true;
  }

  /// 时间多久没走了（日志用）
  Duration stalledFor(DateTime now) {
    var since = _since;
    return since == null ? Duration.zero : now.difference(since);
  }

  void reset() {
    _position = null;
    _since = null;
  }
}
