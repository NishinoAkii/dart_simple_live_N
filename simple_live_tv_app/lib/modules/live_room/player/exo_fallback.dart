/// 换用 ExoPlayer 的原因
enum ExoFallbackReason {
  /// 有声音（播放时间在走），一直没有画面
  noPicture,

  /// 持续解码出错
  decodeErrors,

  /// 反复卡住缓冲，或几次长时间缓冲
  stalls,

  /// 持续大量丢帧（解码跟不上，画面一卡一卡）
  stutter,
}

/// 什么时候自动换用 ExoPlayer。只看 media_kit 播放时报来的情况，不碰播放器。
///
/// 电视版默认用 media_kit；部分电视（如联发科芯片）上 media_kit 有声音没画面，
/// 或高清卡顿，这时换用系统的 ExoPlayer。阈值偏保守，偶尔一次不算：
/// - 没画面：有视频轨，播放时间走了 [noPictureAfter] 还没有画面尺寸；
///   日志里视频输出或解码器打不开时 [noPictureAfterVideoFailure]；
/// - 解码出错：最近 [errorWindow] 里有 [minErrorSeconds] 个不同的秒报错。刚打开
///   [settle] 内的不算（从关键帧之前开始解码也会报几条），重新打开、换线路后接着算；
/// - 卡住：播出以后，最近 [stallWindow] 里缓冲超过 [minStall] 的有 [maxStalls] 次，
///   或缓冲超过 [longStall] 的有 [maxLongStalls] 次；
/// - 丢帧：最近 [dropWindow] 里丢的帧占应播帧数的 [maxDropRatio] 以上，
///   且至少 [minDroppedFrames] 帧。
///
/// 触发一次以后不再判断；换直播间时 [resetRoom] 从头算
class ExoFallback {
  ExoFallback({DateTime Function()? clock, this.onSwitch})
      : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;

  /// 要换用 ExoPlayer 时调用（只调用一次）
  void Function(ExoFallbackReason reason)? onSwitch;

  static const Duration noPictureAfter = Duration(seconds: 10);
  static const Duration noPictureAfterVideoFailure = Duration(seconds: 4);
  static const Duration settle = Duration(seconds: 5);
  static const Duration errorWindow = Duration(seconds: 60);
  static const int minErrorSeconds = 12;
  static const Duration stallWindow = Duration(minutes: 3);
  static const Duration minStall = Duration(seconds: 2);
  static const int maxStalls = 6;
  static const Duration longStall = Duration(seconds: 15);
  static const int maxLongStalls = 2;
  static const Duration dropWindow = Duration(seconds: 20);
  static const double maxDropRatio = 0.3;
  static const int minDroppedFrames = 60;

  /// 两次报告之间播放时间最多算这么多，跳得更多（追帧、重新打开）的不算
  static const Duration maxStep = Duration(seconds: 3);

  ExoFallbackReason? _triggered;

  /// 已经触发的原因；没有时为 null
  ExoFallbackReason? get triggered => _triggered;

  DateTime? _openedAt;
  bool _audioOnly = false;
  bool _hasVideoTrack = false;
  bool _pictureSeen = false;
  bool _videoFailed = false;
  Duration? _lastPosition;
  Duration _played = Duration.zero;

  bool _buffering = false;
  DateTime? _bufferStart;
  bool _bufferAfterPlay = false;
  bool _longCounted = false;

  final List<int> _errorSeconds = [];
  final List<DateTime> _stalls = [];
  final List<DateTime> _longStalls = [];
  final List<({DateTime time, int dropped})> _drops = [];

  bool get _started => _pictureSeen || _played > Duration.zero;

  /// 打开或重新打开直播流（换线路、换清晰度、重连）时调用。[audioOnly] 是只有声音的一档
  void reportOpened({bool audioOnly = false}) {
    _openedAt = _clock();
    _audioOnly = audioOnly;
    _hasVideoTrack = false;
    _pictureSeen = false;
    _videoFailed = false;
    _lastPosition = null;
    _played = Duration.zero;
    _buffering = false;
    _bufferStart = null;
    _bufferAfterPlay = false;
    _longCounted = false;
    _drops.clear();
  }

  /// 换了直播间：全部从头算
  void resetRoom() {
    reportOpened();
    _openedAt = null;
    _errorSeconds.clear();
    _stalls.clear();
    _longStalls.clear();
    _triggered = null;
  }

  /// 流里有没有视频轨（只有声音的流不判断没画面）
  void reportVideoTrack(bool hasVideo) {
    _hasVideoTrack = hasVideo;
  }

  /// 解码出了画面，[width]、[height] 为画面尺寸
  void reportVideoSize(int width, int height) {
    if (width > 0 && height > 0) {
      _pictureSeen = true;
    }
  }

  /// 画出了第一帧
  void reportFirstFrame() {
    _pictureSeen = true;
  }

  /// 开始、结束缓冲
  ExoFallbackReason? reportBuffering(bool buffering) {
    if (_triggered != null || buffering == _buffering) {
      return null;
    }
    var now = _clock();
    _buffering = buffering;
    if (buffering) {
      _bufferStart = now;
      _bufferAfterPlay = _started;
      _longCounted = false;
      // 缓冲时的丢帧不算
      _drops.clear();
      return null;
    }
    var start = _bufferStart;
    _bufferStart = null;
    if (start == null || !_bufferAfterPlay || _longCounted) {
      return null;
    }
    if (now.difference(start) >= minStall) {
      return _addStall(now);
    }
    return null;
  }

  /// 别处（如画面卡住的看门狗）认定卡住了一次
  ExoFallbackReason? reportStall() {
    if (_triggered != null) {
      return null;
    }
    return _addStall(_clock());
  }

  /// 别处（如画面看门狗）试过各种办法仍然没有画面：马上换用。只有声音的一档不算
  ExoFallbackReason? reportPictureGiveUp() {
    if (_triggered != null || _audioOnly) {
      return null;
    }
    return _trigger(ExoFallbackReason.noPicture);
  }

  /// 每秒报一次当前播放时间（缓冲时也报，用来看长时间缓冲）
  ExoFallbackReason? reportProgress(Duration position) {
    if (_triggered != null) {
      return null;
    }
    var now = _clock();
    var last = _lastPosition;
    _lastPosition = position;
    if (_buffering) {
      var start = _bufferStart;
      if (start != null &&
          _bufferAfterPlay &&
          !_longCounted &&
          now.difference(start) >= longStall) {
        _longCounted = true;
        return _addStall(now, long: true);
      }
      return null;
    }
    if (last != null) {
      var step = position - last;
      if (step > Duration.zero && step <= maxStep) {
        _played += step;
      }
    }
    if (_audioOnly || !_hasVideoTrack || _pictureSeen) {
      return null;
    }
    var limit = _videoFailed ? noPictureAfterVideoFailure : noPictureAfter;
    if (_played >= limit) {
      return _trigger(ExoFallbackReason.noPicture);
    }
    return null;
  }

  /// 收到一条解码错误。[videoFailed] 为视频输出或解码器打不开
  ExoFallbackReason? reportDecodeError({bool videoFailed = false}) {
    if (_triggered != null) {
      return null;
    }
    if (videoFailed) {
      _videoFailed = true;
    }
    var now = _clock();
    var opened = _openedAt;
    if (opened == null || now.difference(opened) < settle) {
      return null;
    }
    var second = now.millisecondsSinceEpoch ~/ 1000;
    if (_errorSeconds.isEmpty || _errorSeconds.last != second) {
      _errorSeconds.add(second);
    }
    var oldest = second - errorWindow.inSeconds + 1;
    _errorSeconds.removeWhere((s) => s < oldest);
    if (_errorSeconds.length >= minErrorSeconds) {
      return _trigger(ExoFallbackReason.decodeErrors);
    }
    return null;
  }

  /// 报一次累计丢帧数 [dropped] 和帧率 [fps]（每隔几秒一次）
  ExoFallbackReason? reportFrames({required int dropped, required double fps}) {
    if (_triggered != null) {
      return null;
    }
    var now = _clock();
    var opened = _openedAt;
    if (opened == null || _buffering || now.difference(opened) < settle) {
      _drops.clear();
      return null;
    }
    if (fps <= 0) {
      return null;
    }
    // 计数从头开始了（换了地址）
    if (_drops.isNotEmpty && dropped < _drops.last.dropped) {
      _drops.clear();
    }
    _drops.add((time: now, dropped: dropped));
    while (_drops.length > 1 && now.difference(_drops.first.time) > dropWindow) {
      _drops.removeAt(0);
    }
    var first = _drops.first;
    var span = now.difference(first.time);
    if (span < dropWindow * 3 ~/ 4) {
      return null;
    }
    var lost = dropped - first.dropped;
    var expected = fps * span.inMilliseconds / 1000;
    if (lost >= minDroppedFrames && lost >= expected * maxDropRatio) {
      return _trigger(ExoFallbackReason.stutter);
    }
    return null;
  }

  ExoFallbackReason? _addStall(DateTime now, {bool long = false}) {
    _stalls.removeWhere((t) => now.difference(t) > stallWindow);
    _stalls.add(now);
    if (long) {
      _longStalls.removeWhere((t) => now.difference(t) > stallWindow);
      _longStalls.add(now);
      if (_longStalls.length >= maxLongStalls) {
        return _trigger(ExoFallbackReason.stalls);
      }
    }
    if (_stalls.length >= maxStalls) {
      return _trigger(ExoFallbackReason.stalls);
    }
    return null;
  }

  ExoFallbackReason _trigger(ExoFallbackReason reason) {
    _triggered = reason;
    onSwitch?.call(reason);
    return reason;
  }

  /// mpv 日志里视频解码器报的错误
  static bool isDecodeError(String prefix, String level, String text) {
    if (prefix == "ffmpeg/video" && (level == "error" || level == "fatal")) {
      return true;
    }
    return prefix == "vd" && text.contains("Error while decoding frame");
  }

  static const List<String> _videoFailureTexts = [
    "Could not open codec",
    "Failed to initialize a decoder",
    "Error opening/initializing the selected video_out",
    "Could not initialize video chain",
  ];

  /// mpv 日志里视频输出或视频解码器打不开（音频的不算）
  static bool isVideoFailure(String prefix, String level, String text) {
    if (level != "error" && level != "fatal") {
      return false;
    }
    if (prefix.startsWith("ad") ||
        prefix.startsWith("ao") ||
        prefix == "ffmpeg/audio") {
      return false;
    }
    return _videoFailureTexts.any(text.contains);
  }
}
