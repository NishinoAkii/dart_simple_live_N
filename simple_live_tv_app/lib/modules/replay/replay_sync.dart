import 'package:simple_live_core/simple_live_core.dart';

/// 读取第 [index] 段（从 1 开始）聊天回放
typedef ReplaySegmentLoader = Future<List<LiveReplayDanmaku>> Function(
    int index);

/// 一次投放的结果
class ReplayTick {
  /// 拖动了进度：清屏，这一次不投放
  final bool cleared;

  /// 这一次要上屏的弹幕，按时间先后
  final List<LiveReplayDanmaku> items;

  const ReplayTick({this.cleared = false, this.items = const []});

  static const ReplayTick idle = ReplayTick();
}

/// 回放聊天按播放进度上屏（照手机版 ReplayController 的弹幕部分）：
/// - 按段读取（Kick 每段一分钟），每段最后 30 秒预读下一段；
/// - 读失败的段过 [retryDelay] 再试；
/// - 倒退或一次前进超过 3 秒算拖动进度：清屏，跳过的部分不一下子放出来；
/// - 换回放、换分段时 [reset]，还在读的旧结果丢掉
class ReplayChatSync {
  ReplayChatSync({
    required this.segmentMs,
    required this.load,
    this.keep,
    this.onError,
    this.maxSegments = 1000,
    this.retryDelay = const Duration(seconds: 10),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// 每段时长（毫秒）
  final int segmentMs;
  final ReplaySegmentLoader load;

  /// 留下哪些（关键词屏蔽、屏蔽的人在这里去掉）；为空时全部留下
  final bool Function(LiveReplayDanmaku item)? keep;

  /// 读取出错（写日志用）
  final void Function(Object error)? onError;
  final int maxSegments;
  final Duration retryDelay;
  final DateTime Function() _clock;

  /// 视频时长（毫秒），0 表示还不知道
  int durationMs = 0;

  final Map<int, List<LiveReplayDanmaku>> _segments = {};
  final Set<int> _loading = {};
  final Map<int, DateTime> _retryAt = {};

  /// 上次投放到的位置；-1 时从头开始，进度 0 的也放
  int _lastMs = -1;
  int _generation = 0;

  /// 位置 [ms] 在第几段
  int segmentOf(int ms) => ms ~/ segmentMs + 1;

  bool isLoaded(int index) => _segments.containsKey(index);

  bool isLoading(int index) => _loading.contains(index);

  /// 已读取的段（测试和显示用）
  Iterable<int> get loadedSegments => _segments.keys;

  /// 换回放、换分段
  void reset() {
    _generation++;
    _segments.clear();
    _loading.clear();
    _retryAt.clear();
    _lastMs = -1;
  }

  /// 拖动进度后调用：从 [ms] 接着放，不清已读取的段
  void seekTo(int ms) {
    _lastMs = ms;
  }

  /// 按播放位置 [pos]（毫秒）投放一次，播放页每 250 毫秒调用。
  /// [playing] 为 false（暂停、正在拖动）时只读取、不投放
  ReplayTick tick(int pos, {required bool playing}) {
    var current = segmentOf(pos);
    _ensure(current);
    if (pos % segmentMs > segmentMs - 30000) {
      _ensure(current + 1);
    }
    if (!playing) {
      _lastMs = pos;
      return ReplayTick.idle;
    }
    if (pos < _lastMs || pos - _lastMs > 3000) {
      _lastMs = pos;
      return const ReplayTick(cleared: true);
    }
    // 这一段还在读：先不往前走，读到后把这几秒的补上（最多等 3 秒，再久算拖动）
    if (_loading.contains(current) && !_segments.containsKey(current)) {
      return ReplayTick.idle;
    }
    var from = _lastMs;
    _lastMs = pos;
    var items = <LiveReplayDanmaku>[];
    for (var index in {segmentOf(from < 0 ? 0 : from), current}) {
      for (var item in _segments[index] ?? const <LiveReplayDanmaku>[]) {
        if (item.progress > from && item.progress <= pos) {
          items.add(item);
        }
      }
    }
    if (items.length > 1) {
      items.sort((a, b) => a.progress.compareTo(b.progress));
    }
    return ReplayTick(items: items);
  }

  void _ensure(int index) {
    if (index < 1 ||
        index > maxSegments ||
        _segments.containsKey(index) ||
        _loading.contains(index)) {
      return;
    }
    // 不读视频结尾之后的段
    if (durationMs > 0 && (index - 1) * segmentMs > durationMs + segmentMs) {
      return;
    }
    var retry = _retryAt[index];
    if (retry != null && _clock().isBefore(retry)) {
      return;
    }
    _loading.add(index);
    _read(index, _generation);
  }

  Future<void> _read(int index, int generation) async {
    try {
      var list = await load(index);
      if (generation != _generation) {
        return;
      }
      var kept = [
        for (var item in list)
          if (keep?.call(item) ?? true) item,
      ]..sort((a, b) => a.progress.compareTo(b.progress));
      _segments[index] = kept;
      _retryAt.remove(index);
    } catch (e) {
      if (generation != _generation) {
        return;
      }
      onError?.call(e);
      _retryAt[index] = _clock().add(retryDelay);
    } finally {
      if (generation == _generation) {
        _loading.remove(index);
      }
    }
  }
}

/// 遥控器左右键快退、快进：按一下 10 秒，按住越来越快
/// （按住 2 秒后每次 30 秒，5 秒后每次 60 秒）。
/// 一秒内接着按的在同一个目标上累加；页面在松开或停下一会儿时 [commit]，
/// 真正跳过去
class ReplaySeekKeys {
  ReplaySeekKeys({DateTime Function()? clock}) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// 按一下的步长（毫秒）
  static const int baseStepMs = 10000;

  int? _target;
  bool _committed = true;
  DateTime? _holdStart;
  DateTime? _last;

  /// 还没跳过去的目标位置（毫秒），没有时为 null
  int? get pending => _committed ? null : _target;

  /// 按住了多久时每次跳多少（毫秒）
  static int stepFor(Duration held) {
    if (held >= const Duration(seconds: 5)) {
      return 60000;
    }
    if (held >= const Duration(seconds: 2)) {
      return 30000;
    }
    return baseStepMs;
  }

  /// 按下一次（[repeat] 为按住不放时的重复），返回新的目标位置（毫秒）。
  /// [duration] 为 0（时长未知）时只限制不小于 0
  int press({
    required bool forward,
    required bool repeat,
    required int position,
    required int duration,
  }) {
    var now = _clock();
    var continuing = _target != null &&
        _last != null &&
        now.difference(_last!) < const Duration(seconds: 1);
    if (!repeat || _holdStart == null) {
      _holdStart = now;
    }
    var step = stepFor(repeat ? now.difference(_holdStart!) : Duration.zero);
    var base = continuing ? _target! : position;
    var target = base + (forward ? step : -step);
    if (duration > 0 && target > duration) {
      target = duration;
    }
    if (target < 0) {
      target = 0;
    }
    _target = target;
    _committed = false;
    _last = now;
    return target;
  }

  /// 松开或停下：返回要跳到的位置，没有待跳的时为 null。
  /// 目标仍保留一秒，紧接着再按时从这里接着算（播放器的进度还没跟上）
  int? commit() {
    if (_committed || _target == null) {
      return null;
    }
    _committed = true;
    _holdStart = null;
    return _target;
  }

  /// 换回放等：全部作废
  void cancel() {
    _target = null;
    _committed = true;
    _holdStart = null;
    _last = null;
  }
}
