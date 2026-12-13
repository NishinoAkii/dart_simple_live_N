import 'dart:async';

import 'package:media_kit/media_kit.dart';

/// 回放的一个地址为什么不行
enum ReplayLoadFailure {
  /// 播放器放弃了这个地址（被拒绝、连不上、5 秒没有响应）
  gaveUp,

  /// 超过时限还没有读出来
  timeout,

  /// 播放中断流：一直在缓冲，没有新数据
  stalled,
}

/// 地址不行以后的下一步（见 [ReplaySourcePlan.failed]）
enum ReplayNextStep {
  /// 改用下一个备用地址
  nextSource,

  /// 这一批地址都不行：重新取流
  refetch,

  /// 重新取流以后还是不行：报错
  giveUp,
}

/// 一个播放地址用到的主机（音视频分离的 EDL 地址有两个），不含路径和签名
List<String> replaySourceHosts(String url) {
  var hosts = <String>[];
  for (var m in RegExp(r'https?://([^/;\s]+)').allMatches(url)) {
    var host = m.group(1)!;
    if (!hosts.contains(host)) {
      hosts.add(host);
    }
  }
  return hosts;
}

/// 把文字里的地址缩成“协议://主机/…”：路径和签名不写进日志、不显示
String replayHideUrls(String text) => text.replaceAllMapped(
      RegExp(r'''(https?://[^/\s'";]+)[^\s'";]*'''),
      (m) => "${m.group(1)}/…",
    );

/// 一次取流得到的地址怎么轮着用：按顺序试，都不行时重新取流一次，还不行就报错。
///
/// 不行的主机在这个页面里记着：之后取到的地址里，用到它的排到后面。
class ReplaySourcePlan {
  /// 一批地址都不行以后，最多重新取流几次
  static const int kMaxRefetch = 1;

  List<String> _sources = const [];
  int _index = 0;
  int _refetches = 0;
  final Set<String> _badHosts = {};

  List<String> get sources => _sources;

  /// 正在用第几个地址（从 0 起）
  int get index => _index;

  String get current => _sources[_index];

  /// 不行的主机
  Set<String> get badHosts => _badHosts;

  /// 后面没有可换的了：最后一个地址，也不会再重新取流
  bool get isLast =>
      _index >= _sources.length - 1 && _refetches >= kMaxRefetch;

  /// 新取到一批地址（主地址在前）：用到不行主机的排到后面，从第一个开始
  void begin(List<String> urls) {
    bool bad(String url) => replaySourceHosts(url).any(_badHosts.contains);
    _sources = [
      for (var url in urls)
        if (!bad(url)) url,
      for (var url in urls)
        if (bad(url)) url,
    ];
    _index = 0;
  }

  /// 用户重新打开（换分P、清晰度、线路，或点了重试）：重新计数。
  /// [forgetHosts] 为 true 时不行的主机也重新试
  void reset({bool forgetHosts = false}) {
    _refetches = 0;
    if (forgetHosts) {
      _badHosts.clear();
    }
  }

  /// 正常播放了一段：之后再断流时重新计数
  void progressed() {
    _refetches = 0;
  }

  /// 当前地址不行。[host] 是播放器报出的那个主机；不知道时，这个地址只用到
  /// 一个主机时记下它（两个主机时分不清是哪个，不记）
  ReplayNextStep failed({String? host}) {
    if (_sources.isNotEmpty) {
      var hosts = replaySourceHosts(current);
      if (host != null && host.isNotEmpty) {
        _badHosts.add(host);
      } else if (hosts.length == 1) {
        _badHosts.add(hosts.first);
      }
    }
    if (_index + 1 < _sources.length) {
      _index++;
      return ReplayNextStep.nextSource;
    }
    if (_refetches < kMaxRefetch) {
      _refetches++;
      return ReplayNextStep.refetch;
    }
    return ReplayNextStep.giveUp;
  }
}

/// 看着回放地址有没有加载出来、播放中有没有断流。
///
/// media_kit 在 mpv 打不开地址时不报错，buffering 也一直是 true，界面只会一直转圈：
/// 视频和伴音有一个地址被拒绝、连不上或 5 秒没有响应（network-timeout），mpv 就放弃
/// 这次加载并进入空闲；主机中途不再发数据时，mpv 自己重连 40 多秒后只剩声音；
/// 地址过期、连接被对方断开时，mpv 重连 11 秒后把读不到的那一路当作已经结束，
/// 画面停住、声音接着放（两路都断时提前“播完”，由调用方处理）。
/// 这里在打开以后看着：
/// - mpv 进入空闲（idle-active），或超过时限还没读出时长：这个地址没有打开；
/// - 播放中连续缓冲 [stallTimeout]，这段时间缓存位置没有变：这个地址断流
///   （缓存位置还在变的只是慢，不算）；
/// - 播放进度一直走在缓存位置前面：有一路已经断了，只剩另一路在放。
/// 结果通过 [onLoaded]、[onFailed] 告知，换哪个地址由调用方决定。
class ReplayLoadGuard {
  ReplayLoadGuard({
    required Stream<Duration> durations,
    required Stream<Duration> positions,
    required Stream<bool> bufferings,
    required Stream<PlayerLog> logs,
    required this.isIdle,
    required this.isPlaying,
    required this.isBuffering,
    required this.duration,
    required this.position,
    required this.cachedTo,
    required this.onLoaded,
    required this.onFailed,
    this.pollInterval = const Duration(milliseconds: 500),
    this.stallTimeout = const Duration(seconds: 10),
    this.endedInterval = const Duration(seconds: 2),
  }) {
    _subscriptions = [
      durations.listen((d) {
        if (d > Duration.zero) {
          _loaded();
        }
      }),
      // 没有时长的内容：有了播放进度也算读出来了
      positions.listen((p) {
        if (p > Duration.zero) {
          _loaded();
        }
      }),
      bufferings.listen(_onBuffering),
      logs.listen(_onLog),
    ];
  }

  /// 用播放器 [player] 的状态
  factory ReplayLoadGuard.of(
    Player player, {
    required void Function() onLoaded,
    required void Function(ReplayLoadFailure failure) onFailed,
  }) {
    return ReplayLoadGuard(
      durations: player.stream.duration,
      positions: player.stream.position,
      bufferings: player.stream.buffering,
      logs: player.stream.log,
      isIdle: () async {
        var platform = player.platform;
        if (platform is! NativePlayer) {
          return false;
        }
        return await platform.getProperty("idle-active") == "yes";
      },
      isPlaying: () => player.state.playing,
      isBuffering: () => player.state.buffering,
      duration: () => player.state.duration,
      position: () => player.state.position,
      cachedTo: () => player.state.buffer,
      onLoaded: onLoaded,
      onFailed: onFailed,
    );
  }

  /// mpv 是否空闲（没有在加载或播放任何内容）
  final Future<bool> Function() isIdle;
  final bool Function() isPlaying;
  final bool Function() isBuffering;
  final Duration Function() duration;
  final Duration Function() position;

  /// 已经缓存到的时间位置（demuxer-cache-time）：各路流里缓存得最少的那一路
  final Duration Function() cachedTo;

  /// 地址读出来了
  final void Function() onLoaded;

  /// 地址不行。调用以后不再看着，直到下一次 [opening]
  final void Function(ReplayLoadFailure failure) onFailed;

  final Duration pollInterval;

  /// 连续缓冲多久、缓存位置没有变算断流。mpv 的一轮重连是 11 秒，要比它短
  final Duration stallTimeout;

  /// 每隔多久看一次有没有哪一路提前结束；连续 [kEndedChecks] 次都是则认定
  final Duration endedInterval;
  static const int kEndedChecks = 3;

  late final List<StreamSubscription<dynamic>> _subscriptions;

  /// 每次 [opening]、[cancel] 加一：之前的定时器和查询作废
  int _token = 0;

  /// [opened] 之后、读出来或失败之前
  bool _waiting = false;

  /// 读出来了，正在看有没有断流
  bool _watching = false;
  Timer? _openTimer;
  Timer? _pollTimer;
  Timer? _stallTimer;
  Timer? _endedTimer;
  int _endedSeen = 0;

  /// 这次读出来以后见过正常的情形（缓存位置不落后于播放进度）：有的内容
  /// 不报告缓存位置，没见过时不按它判断
  bool _cacheSeen = false;
  int _idleSeen = 0;
  int _pollCount = 0;
  bool _polling = false;
  Duration _stallSample = Duration.zero;

  /// mpv 最近说的一条网络问题（如“http: HTTP error 403 Forbidden”），地址已缩成主机
  String _problem = "";

  /// 这次打开里 mpv 说打不开的地址所在的主机
  String? _failedHost;

  /// 没打开的是哪个主机；mpv 没说时为 null
  String? get failedHost => _failedHost;

  /// mpv 给出的原因；没有时为空。ffmpeg 的日志只发给进程里第一个 mpv 实例，
  /// 开着直播间再看回放时这里常常是空的（见 [replayFailureKind]）
  String get problem => _problem;

  /// [opened] 之后过了多久（按查询空闲的次数算，精确到 [pollInterval]）
  Duration get elapsed => pollInterval * _pollCount;

  /// 准备打开一个地址（在 player.open 之前调用）：之前的结果作废
  void opening() {
    cancel();
    _problem = "";
    _failedHost = null;
  }

  /// player.open 已返回：开始等它读出来，超过 [timeout] 算超时
  void opened({required Duration timeout}) {
    var token = _token;
    _waiting = true;
    _idleSeen = 0;
    _pollCount = 0;
    if (duration() > Duration.zero) {
      _loaded();
      return;
    }
    _openTimer = Timer(timeout, () {
      if (token == _token && _waiting) {
        _fail(ReplayLoadFailure.timeout);
      }
    });
    _pollTimer = Timer.periodic(pollInterval, (_) => _poll(token));
  }

  /// 不再看着（换了内容、已经报错、页面关闭）
  void cancel() {
    _token++;
    _waiting = false;
    _watching = false;
    _openTimer?.cancel();
    _pollTimer?.cancel();
    _stallTimer?.cancel();
    _endedTimer?.cancel();
    _openTimer = null;
    _pollTimer = null;
    _stallTimer = null;
    _endedTimer = null;
  }

  void dispose() {
    cancel();
    for (var s in _subscriptions) {
      s.cancel();
    }
  }

  /// 连续两次查到空闲则算放弃，只查到一次不算：player.open 刚返回时 mpv 可能还没开始加载
  Future<void> _poll(int token) async {
    _pollCount++;
    if (_polling) {
      return;
    }
    _polling = true;
    var idle = false;
    try {
      idle = await isIdle();
    } catch (_) {
      // 播放器已释放等
    } finally {
      _polling = false;
    }
    if (token != _token || !_waiting) {
      return;
    }
    _idleSeen = idle ? _idleSeen + 1 : 0;
    if (_idleSeen >= 2) {
      _fail(ReplayLoadFailure.gaveUp);
    }
  }

  void _loaded() {
    if (!_waiting) {
      return;
    }
    _waiting = false;
    _openTimer?.cancel();
    _pollTimer?.cancel();
    _watching = true;
    // 之后记下的是播放中的问题
    _problem = "";
    _failedHost = null;
    onLoaded();
    if (!_watching) {
      return;
    }
    if (isBuffering()) {
      _armStall();
    }
    var token = _token;
    _endedSeen = 0;
    _cacheSeen = false;
    _endedTimer = Timer.periodic(endedInterval, (_) => _checkEnded(token));
  }

  /// 有一路流提前结束：正在播放、没有在缓冲，播放进度却超过缓存位置 3 秒以上，
  /// 而缓存位置离结尾还远（mpv 把读不到的那一路当成结束，另一路接着放）。
  /// 拖动进度后的一小段时间里也可能是这样，所以要连续几次都是
  void _checkEnded(int token) {
    if (token != _token || !_watching) {
      return;
    }
    var total = duration();
    var cached = cachedTo();
    var at = position();
    if (cached >= at && cached > Duration.zero) {
      _cacheSeen = true;
    }
    var ended = _cacheSeen &&
        total > Duration.zero &&
        isPlaying() &&
        !isBuffering() &&
        at - cached > const Duration(seconds: 3) &&
        cached < total - const Duration(seconds: 5);
    _endedSeen = ended ? _endedSeen + 1 : 0;
    if (_endedSeen >= kEndedChecks) {
      _fail(ReplayLoadFailure.stalled);
    }
  }

  void _onBuffering(bool buffering) {
    if (!_watching) {
      return;
    }
    if (buffering) {
      if (_stallTimer == null) {
        _armStall();
      }
    } else {
      _stallTimer?.cancel();
      _stallTimer = null;
    }
  }

  void _armStall() {
    var token = _token;
    _stallSample = cachedTo();
    _stallTimer?.cancel();
    _stallTimer = Timer(stallTimeout, () {
      _stallTimer = null;
      if (token != _token || !_watching || !isBuffering()) {
        return;
      }
      // 用户暂停着、或缓存位置变了（还在收数据，只是慢；拖动进度后位置
      // 也会变，可能变小）：接着看
      if (!isPlaying() ||
          (cachedTo() - _stallSample).abs() >
              const Duration(milliseconds: 500)) {
        _armStall();
        return;
      }
      _fail(ReplayLoadFailure.stalled);
    });
  }

  void _fail(ReplayLoadFailure failure) {
    cancel();
    onFailed(failure);
  }

  /// 记下 mpv 说的网络问题。[opening] 之后的都记：mpv 可能在 player.open
  /// 返回之前就已经失败
  void _onLog(PlayerLog log) {
    if (log.level != "error" && log.level != "fatal" && log.level != "warn") {
      return;
    }
    var text = log.text.trim();
    // “Failed to open 地址”“Could not open source file '地址'”：记下是哪个主机
    if (_failedHost == null &&
        (text.contains("Failed to open") || text.contains("Could not open"))) {
      var hosts = replaySourceHosts(text);
      if (hosts.isNotEmpty) {
        _failedHost = hosts.first;
      }
    }
    if (log.prefix.startsWith("ffmpeg") &&
        (text.startsWith("http:") ||
            text.startsWith("https:") ||
            text.startsWith("tcp:") ||
            text.startsWith("tls:"))) {
      _problem = replayHideUrls(text);
    }
  }
}

/// mpv 的网络报错属于哪一类，界面按它给出说法；认不出的为 [ReplayProblem.other]
enum ReplayProblem { none, refused, noAnswer, noConnection, other }

/// HTTP 状态码（被拒绝时），没有为 null
int? replayProblemStatus(String problem) => int.tryParse(
      RegExp(r'HTTP error (\d{3})').firstMatch(problem)?.group(1) ?? "",
    );

ReplayProblem replayProblemKind(String problem) {
  if (problem.isEmpty) {
    return ReplayProblem.none;
  }
  if (replayProblemStatus(problem) != null) {
    return ReplayProblem.refused;
  }
  // -138：Windows 上的连接超时
  if (problem.contains("Error reading HTTP response") ||
      problem.contains("Will reconnect") ||
      problem.contains("timed out") ||
      problem.contains("Error number -138")) {
    return ReplayProblem.noAnswer;
  }
  if (problem.startsWith("tcp:") || problem.startsWith("tls:")) {
    return ReplayProblem.noConnection;
  }
  return ReplayProblem.other;
}

/// 地址不行的原因属于哪一类。mpv 说了原因（[problem]）时按它；没说时按经过推断：
/// mpv 等满 5 秒没有数据即放弃（network-timeout），打开后 3 秒内就放弃的是对方
/// 明确拒绝了；超时、播放中断流都是没有数据。
ReplayProblem replayFailureKind(
  ReplayLoadFailure failure,
  String problem,
  Duration elapsed,
) {
  if (problem.isNotEmpty) {
    return replayProblemKind(problem);
  }
  if (failure == ReplayLoadFailure.gaveUp &&
      elapsed < const Duration(seconds: 3)) {
    return ReplayProblem.refused;
  }
  return ReplayProblem.noAnswer;
}
