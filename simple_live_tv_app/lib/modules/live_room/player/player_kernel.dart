import 'dart:async';
import 'dart:io';

import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/player/exo_fallback.dart';
import 'package:simple_live_tv_app/modules/live_room/player/exo_player.dart';
import 'package:simple_live_tv_app/modules/live_room/player/play_relays.dart';
import 'package:simple_live_tv_app/modules/live_room/player/stream_tuning.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// “播放内核”设置：自动（出问题时换用 ExoPlayer）、media_kit、ExoPlayer，默认自动。
/// 没注册存储时（测试里）用默认值，改动也不保存
class PlayerKernelSetting {
  PlayerKernelSetting._();

  static PlayerKernelSetting? _instance;
  static PlayerKernelSetting get instance =>
      _instance ??= PlayerKernelSetting._().._load();

  static const String kPlayerKernel = "PlayerKernel";

  static const int auto = 0;
  static const int mediaKit = 1;
  static const int exo = 2;

  final kernel = auto.obs;

  static LocalStorageService? get _storage =>
      Get.isRegistered<LocalStorageService>()
          ? LocalStorageService.instance
          : null;

  void _load() {
    var value = _storage?.getValue(kPlayerKernel, auto) ?? auto;
    kernel.value = value >= auto && value <= exo ? value : auto;
  }

  void set(int value) {
    kernel.value = value;
    _storage?.setValue(kPlayerKernel, value);
  }
}

/// 这次运行里 media_kit 出过问题、已经换用 ExoPlayer。只在内存里，下次启动照旧先用 media_kit
class ExoSession {
  ExoSession._();

  static bool switched = false;
}

/// 直播间的播放内核：本机中转，选 media_kit 还是 ExoPlayer 播。
///
/// 默认用 media_kit。“播放内核”为自动时看着 media_kit 的播放情况（[ExoFallback]）：
/// 没画面、持续解码出错、反复卡住或大量丢帧时，这次运行改用 ExoPlayer，提示一句并重新打开
/// 当前线路。ExoPlayer 打不开的地址（edl:// 合成地址、它不支持的格式）照旧用 media_kit。
///
/// 打开一路时依次：[openExo]（返回 true 则已由 ExoPlayer 打开）→ [relayAddress] 换地址
/// → media_kit 打开 → [mediaKitOpened]
class PlayKernel {
  PlayKernel({
    required Player Function() player,
    required void Function(String error) onError,
    required void Function() onEnded,
    required void Function(int width, int height) onVideoSize,
    required void Function(String text) toast,
    this.reopen,
  })  : _player = player,
        _onError = onError,
        _onEnded = onEnded,
        _toast = toast {
    fallback.onSwitch = _onFallback;
    exo.onError = _onExoError;
    exo.onEnded = _onEnded;
    exo.onVideoSize = onVideoSize;
  }

  final Player Function() _player;
  final void Function(String error) _onError;
  final void Function() _onEnded;
  final void Function(String text) _toast;

  /// 重新打开当前线路（换用 ExoPlayer 以后、B 站的主播重新推流时）
  void Function()? reopen;

  final ExoLivePlayer exo = ExoLivePlayer();
  final ExoFallback fallback = ExoFallback();
  final PlayRelays relays = PlayRelays();

  /// 正在用 ExoPlayer 播
  RxBool get usingExo => exo.active;

  /// ExoPlayer 打不开的地址（平台给的原地址），这些照旧用 media_kit
  final Set<String> _exoUnsupported = {};

  /// 打开过一路，还没换直播间
  bool _open = false;

  /// ExoPlayer 正在播的平台原地址（它报不支持时记下）；没在用 ExoPlayer 时为 null
  String? _exoUrl;

  /// 这一轮重连已经告诉过 Kick 中转（ExoPlayer 打不开时一轮里会取两次地址）
  bool _recoverNoted = false;

  final List<StreamSubscription> _subscriptions = [];
  Timer? _timer;
  int _ticks = 0;
  bool _disposed = false;
  DateTime? _lastRestart;
  DateTime? _smoothSince;
  bool _stableSent = false;

  /// 连着这么久正常播放算稳定（Kick 中转的失败次数清零），同手机版
  static const Duration kStableDuration = Duration(seconds: 30);

  /// 这一路用不用 ExoPlayer：只在安卓上、ExoPlayer 打得开（[playable]）；
  /// 选了 ExoPlayer，或选了自动且这次运行已经换用（[switched]）
  static bool wantsExo({
    required int kernel,
    required bool switched,
    required bool android,
    required bool playable,
  }) =>
      android &&
      playable &&
      (kernel == PlayerKernelSetting.exo ||
          (kernel == PlayerKernelSetting.auto && switched));

  /// 现在要不要看 media_kit 的情况：安卓、自动、这次运行还没换用、正在用 media_kit 播
  bool get _watching =>
      Platform.isAndroid &&
      !_disposed &&
      _open &&
      !exo.active.value &&
      !ExoSession.switched &&
      PlayerKernelSetting.instance.kernel.value == PlayerKernelSetting.auto;

  /// 订阅 media_kit 的事件，每秒检查一次。直播间 onInit 时调用
  void attach() {
    if (_timer != null || _disposed) {
      return;
    }
    var player = _player();
    _subscriptions.addAll([
      player.stream.buffering.listen((buffering) {
        if (_watching) {
          fallback.reportBuffering(buffering);
        }
      }),
      player.stream.videoParams.listen((params) {
        if (_watching) {
          fallback.reportVideoSize(params.dw ?? 0, params.dh ?? 0);
        }
      }),
      player.stream.tracks.listen((tracks) {
        if (_watching) {
          fallback.reportVideoTrack(
            tracks.video.any((e) => e.id != "auto" && e.id != "no"),
          );
        }
      }),
    ]);
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _onTick());
  }

  /// mpv 的一条日志（直播间控制器的 onPlayerLog 转来）：视频解码出错、视频输出打不开时报给 [fallback]
  void onPlayerLog(PlayerLog log) {
    if (!_watching) {
      return;
    }
    var failed = ExoFallback.isVideoFailure(log.prefix, log.level, log.text);
    if (failed || ExoFallback.isDecodeError(log.prefix, log.level, log.text)) {
      fallback.reportDecodeError(videoFailed: failed);
    }
  }

  /// 别处（画面看门狗）认定卡住了一次
  void onStalled() {
    if (_watching) {
      fallback.reportStall();
    }
  }

  /// 画面看门狗试过各种办法仍然没有画面：马上换用 ExoPlayer
  void onPictureGiveUp() {
    if (_watching) {
      fallback.reportPictureGiveUp();
    }
  }

  void _onTick() {
    if (_disposed || !_open) {
      return;
    }
    if (exo.active.value) {
      _noteSmooth(exo.playing.value && !exo.buffering.value);
      return;
    }
    var player = _player();
    _noteSmooth(player.state.playing && !player.state.buffering);
    if (!_watching) {
      return;
    }
    fallback.reportProgress(player.state.position);
    // 丢帧每两秒看一次
    if (++_ticks % 2 == 0) {
      unawaited(_readFrames(player));
    }
  }

  /// 连着正常播放 [kStableDuration] 算稳定一次
  void _noteSmooth(bool smooth) {
    if (!smooth) {
      _smoothSince = null;
      _stableSent = false;
      return;
    }
    var now = DateTime.now();
    var since = _smoothSince ??= now;
    if (!_stableSent && now.difference(since) >= kStableDuration) {
      _stableSent = true;
      relays.stable();
    }
  }

  Future<void> _readFrames(Player player) async {
    var native = player.platform;
    if (native is! NativePlayer) {
      return;
    }
    try {
      Future<double> read(String name) async =>
          double.tryParse(
            await native.getProperty(name, waitForInitialization: false),
          ) ??
          0;
      var dropped = await read("frame-drop-count") +
          await read("decoder-frame-drop-count");
      // 应播的帧数按流的帧率算；没有时用实际输出的
      var fps = await read("container-fps");
      if (fps <= 0) {
        fps = await read("estimated-vf-fps");
      }
      if (_watching) {
        fallback.reportFrames(dropped: dropped.round(), fps: fps);
      }
    } catch (e) {
      Log.d("读取丢帧数失败：$e");
    }
  }

  void _onFallback(ExoFallbackReason reason) {
    if (_disposed || ExoSession.switched) {
      return;
    }
    ExoSession.switched = true;
    Log.w("media_kit 播放异常（${reason.name}），这次运行改用 ExoPlayer");
    var stutter = reason == ExoFallbackReason.stalls ||
        reason == ExoFallbackReason.stutter;
    _toast(stutter ? "播放卡顿，已换用 ExoPlayer 播放".t : "画面异常，已换用 ExoPlayer 播放".t);
    reopen?.call();
  }

  void _onExoError(String code, String message) {
    var url = _exoUrl;
    if (url != null && ExoLivePlayer.unsupportedErrors.contains(code)) {
      // ExoPlayer 不支持这一路的格式（如 FLV 里的 HEVC）：重试时改用 media_kit
      Log.w("ExoPlayer 不支持这一路（$code），改用 media_kit");
      _exoUnsupported.add(url);
    }
    _onError("$code: $message");
  }

  /// 中转发现初始化分段换了（主播重新推流）：ffmpeg 会一直按旧参数解码，重新打开
  void _onStreamRestarted() {
    if (_disposed) {
      return;
    }
    var now = DateTime.now();
    var last = _lastRestart;
    if (last != null && now.difference(last) < const Duration(seconds: 10)) {
      return;
    }
    _lastRestart = now;
    _toast("主播重新推流了，正在重新打开".t);
    reopen?.call();
  }

  /// 本机中转：B 站的 HLS 线路、Kick 的直播换成本机地址，其余原样返回（见 [PlayRelays]）。
  /// [url] 是平台给的地址，[siteId] 用来判断走不走中转，[reconnect] 为断流后重新取了地址再播
  /// （Kick 中转连着两次重连时，这次进直播间改用原地址）
  Future<String> relayAddress(
    String url, {
    required String siteId,
    Map<String, String>? headers,
    bool reconnect = false,
  }) async {
    if (!reconnect) {
      _recoverNoted = false;
    } else if (!_recoverNoted) {
      _recoverNoted = true;
      if (relays.onRecover()) {
        Log.w("Kick 直播加速：连着两次重连，这次进直播间改用原地址");
        _toast("直播加速连续两次未能恢复，本次改用原地址播放".t);
      }
    }
    return await relays.resolve(
      siteId,
      url,
      headers: headers,
      onRestart: _onStreamRestarted,
    );
  }

  /// 这一路该用 ExoPlayer 播（选了 ExoPlayer，或自动且这次运行已经换用）时，接上本机中转
  /// 并在这里打开，返回 true；等的时候 [stale] 变为 true（换了直播间）也返回 true。
  /// 其余返回 false，调用方照旧交给 media_kit。ExoPlayer 打不开时记下这一路，以后也用 media_kit
  Future<bool> openExo(
    String url, {
    required String siteId,
    Map<String, String>? headers,
    bool reconnect = false,
    required bool Function() stale,
  }) async {
    var useExo = !_disposed &&
        wantsExo(
          kernel: PlayerKernelSetting.instance.kernel.value,
          switched: ExoSession.switched,
          android: Platform.isAndroid,
          playable: ExoLivePlayer.canPlay(url) && !_exoUnsupported.contains(url),
        );
    if (!useExo) {
      await exo.stop();
      return false;
    }
    var target = await relayAddress(
      url,
      siteId: siteId,
      headers: headers,
      reconnect: reconnect,
    );
    try {
      await _player().stop();
    } catch (e) {
      Log.d("media_kit 停止失败：$e");
    }
    if (stale()) {
      return true;
    }
    _opened(target);
    _exoUrl = url;
    try {
      await exo.open(target, headers, hls: StreamTuning.isHls(target));
      Log.d("播放链接（ExoPlayer）\r\n：$target");
      return true;
    } catch (e) {
      Log.w("ExoPlayer 打开失败，改用 media_kit：$e");
      _exoUnsupported.add(url);
      _exoUrl = null;
      await exo.stop();
      // 接着交给 media_kit，这一轮重连已经算过
      _recoverNoted = reconnect;
      return false;
    }
  }

  /// media_kit 打开了 [target]（交给它的地址，即 [relayAddress] 返回的）：
  /// 上一路 Kick 中转停掉，从这一次起看 media_kit 的播放情况
  void mediaKitOpened(String target) {
    unawaited(exo.stop());
    _exoUrl = null;
    _opened(target);
  }

  void _opened(String target) {
    relays.opened(target);
    _open = true;
    _recoverNoted = false;
    fallback.reportOpened();
  }

  /// 暂停、继续（ExoPlayer 在播时）
  Future<void> pause() => exo.pause();

  Future<void> resume() => exo.play();

  /// 换直播间：ExoPlayer 停下，Kick 中转停掉，判断从头算
  Future<void> leaveRoom() async {
    _open = false;
    _exoUrl = null;
    fallback.resetRoom();
    relays.reset();
    relays.release();
    await exo.stop();
  }

  /// 关闭直播间
  Future<void> dispose() async {
    _disposed = true;
    _timer?.cancel();
    for (var subscription in _subscriptions) {
      subscription.cancel();
    }
    _subscriptions.clear();
    relays.release();
    await exo.release();
  }
}
