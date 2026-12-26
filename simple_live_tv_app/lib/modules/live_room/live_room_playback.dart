import 'dart:async';

import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_core/simple_live_core.dart' show LivePlayQuality;
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/play_prefs.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/player/line_failover.dart';
import 'package:simple_live_tv_app/modules/live_room/player/picture_guard.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/player/progress_watch.dart';
import 'package:simple_live_tv_app/modules/live_room/player/stream_tuning.dart';
import 'package:simple_live_tv_app/modules/live_room/room_play_flow.dart';

/// 直播的暂停状态（照手机版 live_room_playback.dart）。
///
/// 暂停期间断流不重连，也不算播放失败；继续时重新拉流，回到最新画面
class LivePauseState {
  /// 用户按了暂停（或者进入后台时自动暂停了）
  final paused = false.obs;

  /// 播放器在不在播。换清晰度、换线路让它播起来时，暂停状态跟着取消
  final playing = false.obs;

  /// 是进入后台时自动暂停的：回到前台时自动继续
  bool byBackground = false;

  /// 正在继续（重新拉流中）
  bool resuming = false;
}

/// 直播间的播放处理（照手机版 live_room_controller.dart 的对应部分）：
/// - 一档的几条线路作为播放列表交给 mpv，打不开的一条直接换下一条（[LineRound]），
///   断流重连从上次播起来的那条开始（[RoomPlayFlow.lineMemory]）；
/// - 花屏（持续解码出错）时依次重新拉流、换线路、软件解码（[PictureGuard]）；
/// - 播放时间 20 秒不走就重新连接（[ProgressWatch]）；
/// - 暂停、继续（继续时回到最新画面）、进入后台自动暂停；
/// - 清晰度“记住上次”、使用 HTTPS 链接。
///
/// 给后续处理（如换播放内核）留的钩子：[onPictureFault]、[onPictureGiveUp]、
/// [onProgressStalled]、[onPlaylistOpened]
mixin LiveRoomPlayback on PlayerController, RoomPlayFlow {
  /// 暂停状态
  final livePause = LivePauseState();

  @override
  bool get playbackPaused => livePause.paused.value;

  /// 进直播间时：选了“记住上次”并且这个平台记过时用记下的那一档
  @override
  int pickInitialQuality(List<LivePlayQuality> list) => PlayPrefs.instance
      .pickQuality(site.id, list, super.pickInitialQuality(list));

  StreamSubscription<bool>? _playingSubscription;
  StreamSubscription<bool>? _bufferingSubscription;

  /// 直播间打开时调用
  void initPlaybackGuard() {
    var state = livePause;
    state.playing.value = player.state.playing;
    _playingSubscription = player.stream.playing.listen((playing) {
      state.playing.value = playing;
      // 换清晰度、换线路、刷新以后播放器又播起来了：不再算暂停。
      // 事件是异步到的，以播放器现在的状态为准
      if (playing &&
          player.state.playing &&
          state.paused.value &&
          !state.resuming) {
        state.paused.value = false;
        state.byBackground = false;
      }
    });
    _bufferingSubscription = player.stream.buffering.listen(noteLineBuffering);
    _progressTimer = Timer.periodic(kProgressCheck, (_) => checkProgress());
  }

  void disposePlaybackGuard() {
    _playingSubscription?.cancel();
    _bufferingSubscription?.cancel();
    _progressTimer?.cancel();
    _lineWaitTimer?.cancel();
  }

  /// 换直播间、手动刷新：原来的线路、花屏处理、暂停都不再算
  void resetPlaybackGuard() {
    _resetLineRound();
    progressWatch.reset();
    resetPictureFixes();
    livePause.paused.value = false;
    livePause.byBackground = false;
  }

  /// 断流重连；几次都没成功时提示播放失败。[reason] 写进日志
  void recoverOrFail(String reason) {
    Log.w("断流恢复：$reason");
    recoverPlayback(() {
      errorMsg.value = "播放失败".t;
      toast("播放失败：{reason}".tf({"reason": reason.t}));
    });
  }

  // ---------------- 播放列表与无缝换线路（见 line_failover.dart） ----------------

  /// 开了“使用HTTPS链接”时把 http 换成 https
  String playAddress(String url) =>
      PlaybackSettings.instance.playerForceHttps.value
          ? StreamTuning.forceHttps(url)
          : url;

  /// 交给播放器之前的地址处理（直播间控制器另外接上本机中转）
  Future<String> prepareAddress(String url) async => playAddress(url);

  /// 正在用换用的播放内核（ExoPlayer）播：mpv 的线路列表、暂停交给它
  bool get otherKernelActive => false;

  Future<void> pauseOtherKernel() async {}

  Future<void> resumeOtherKernel() async {}

  /// 打开播放列表之前按要打开的地址调整播放器（如 HLS 与 FLV 的网络参数）
  Future<void> tunePlayer(String target) async {}

  /// 马上就要把 [target] 交给 mpv（这之后没有等待）
  void playlistOpening(String target) {}

  /// 打开、换直播间时加一：等初始化的时候又打开了别的，这一次不再打开
  int _openId = 0;

  /// 打开了哪一次加载（[roomGeneration]）的播放列表：手动刷新、换直播间以后，
  /// 新的列表打开之前不看播放时间（画面还是原来的）
  int _watchedLoad = -1;

  /// 这次打开的播放列表里各条线路的情况
  final LineRound lineRound = LineRound();

  /// 交给播放器的这个列表的地址
  List<String> _playlistAddresses = const [];

  /// 打开、换线路、重置时加一：换线路的中途又打开了别的，就不再跳
  int _lineRoundId = 0;

  /// 还没播起来的线路报了别的错：等 mpv 报打不开（连不上时它紧接着就报），没报再重连
  Timer? _lineWaitTimer;
  static const Duration kLineVerdictWait = Duration(seconds: 1);

  /// 把当前清晰度的几条线路作为一个播放列表打开，从第 [startIndex] 条开始
  Future<void> openPlaylist({int startIndex = 0}) async {
    var urls = playUrls.toList();
    if (urls.isEmpty) {
      return;
    }
    var start = startIndex < 0 || startIndex >= urls.length ? 0 : startIndex;
    var id = ++_openId;
    var generation = roomGeneration;
    var headers = playHeaders;
    currentLineIndex = start;
    currentLineInfo.value = "线路{p}".tf({"p": start + 1});
    errorMsg.value = "";
    _resetLineRound();
    var media = <Media>[];
    for (var url in urls) {
      media.add(Media(await prepareAddress(url), httpHeaders: headers));
    }
    // 初始化播放器（音频输出驱动、音量增强）
    await initializePlayer();
    await tunePlayer(media[start].uri);
    // 等的时候换了直播间、又打开了别的：不播这个
    if (isClosed || generation != roomGeneration || id != _openId) {
      return;
    }
    playlistOpening(media[start].uri);
    // 在打开之前记：打开以后紧接着报的错要算在这个列表上
    startLineRound([for (var e in media) e.uri], start);
    await player.open(Playlist(media, index: start));
    _watchedLoad = roomGeneration;
    pictureGuard.opened();
    onPlaylistOpened();
    Log.d("播放链接\r\n：${media[start].uri}");
  }

  /// 打开了一个播放列表（新的地址、换线路、重新拉流）
  void onPlaylistOpened() {}

  /// 要打开播放列表 [addresses]（交给播放器的地址，mpv 报打不开时写的就是它），
  /// 从第 [start] 条开始：打不开的一条直接换下一条
  @visibleForTesting
  void startLineRound(List<String> addresses, int start) {
    _playlistAddresses = addresses;
    lineMemory.useFor(lineKey);
    _startLineRound(start);
  }

  void _startLineRound(int start) {
    _lineRoundId++;
    _lineWaitTimer?.cancel();
    lineRound.open(_playlistAddresses, start);
  }

  void _resetLineRound() {
    _lineRoundId++;
    _lineWaitTimer?.cancel();
    lineRound.reset();
  }

  /// 播放出错时先看能不能换线路：现在这条还没播起来就打不开、列表里还有没试过的，
  /// 直接播下一条，不走断流重连。返回 false 时照原来重连
  bool tryNextLine(String error) {
    if (otherKernelActive ||
        isClosed ||
        recovering ||
        livePause.paused.value ||
        !liveStatus.value) {
      return false;
    }
    var verdict = lineRound.onError(error);
    if (verdict.from >= 0 && verdict.action != LineAction.ignore) {
      lineMemory.failed(verdict.from);
    }
    switch (verdict.action) {
      case LineAction.recover:
        return false;
      case LineAction.ignore:
        return true;
      case LineAction.wait:
        _waitLineVerdict();
        return true;
      case LineAction.next:
      case LineAction.jump:
        _lineWaitTimer?.cancel();
        Log.w("线路${verdict.from + 1}打不开，换到线路${verdict.to + 1}");
        unawaited(_switchLine(
          verdict.from,
          verdict.to,
          jump: verdict.action == LineAction.jump,
        ));
        return true;
    }
  }

  void _waitLineVerdict() {
    if (_lineWaitTimer?.isActive ?? false) {
      return;
    }
    _lineWaitTimer = Timer(kLineVerdictWait, () {
      if (!isClosed) {
        recoverOrFail("播放出错");
      }
    });
  }

  /// 第 [from] 条打不开，换到第 [to] 条。[jump] 为 false 时 mpv 已经自己接着播它
  Future<void> _switchLine(int from, int to, {required bool jump}) async {
    var id = _lineRoundId;
    currentLineIndex = to;
    currentLineInfo.value = "线路{p}".tf({"p": to + 1});
    errorMsg.value = "";
    pictureGuard.opened();
    if (jump && !isClosed && id == _lineRoundId) {
      await player.jump(to);
    }
  }

  /// 播放器报缓冲状态：这次打开的线路播起来了就记下；前面有打不开的，提示一句
  @visibleForTesting
  void noteLineBuffering(bool buffering) {
    if (isClosed || !lineRound.onBuffering(buffering)) {
      return;
    }
    var line = lineRound.current;
    lineMemory.played(line);
    // 播起来了：断流重连的次数重新计
    playbackStarted();
    var skipped = lineRound.takeSkipped();
    if (skipped.isNotEmpty) {
      toast("线路{lines} 无法播放，已换到线路{p}".tf({
        "lines": skipped.map((e) => e + 1).join("、".t),
        "p": line + 1,
      }));
    }
  }

  /// 自己选线路：之前哪条打不开不再算，进行中的重连作废
  void selectLine(int index) {
    lineMemory.clear();
    cancelRecovery();
    changePlayLine(index);
  }

  /// 自己选清晰度：换过去以后记下来（“记住上次”用）。没换成时不记
  Future<void> switchQualityManually(int index) async {
    if (!await openQuality(index, manual: true)) {
      return;
    }
    PlayPrefs.instance.rememberManualQuality(site.id, qualites, currentQuality);
  }

  // ---------------- 画面花屏（见 picture_guard.dart） ----------------

  final PictureGuard pictureGuard = PictureGuard();
  int _pictureStep = 0;
  DateTime? _pictureLastFix;
  bool _pictureGaveUp = false;

  /// 两次花屏隔了这么久，下次又从重新拉流开始试
  static const Duration kPictureCalm = Duration(minutes: 3);

  void resetPictureFixes() {
    _pictureStep = 0;
    _pictureLastFix = null;
    _pictureGaveUp = false;
  }

  /// 这次观看改用了软件解码（花屏时自动改，也可以在直播间菜单里切换）
  final softwareDecode = false.obs;
  String? _hwdecBefore;

  /// 能不能切换软件解码：画面直接交给系统解码器显示（mediacodec_embed）时不能
  bool get canToggleDecoder =>
      player.platform is NativePlayer &&
      !PlaybackSettings.instance.embedOutput(
        compatMode: AppSettingsController.instance.playerCompatMode.value,
      );

  /// 花屏时还能不能改用软件解码（一开始就是软件解码的不算）
  bool get _canSoftware {
    if (softwareDecode.value || !canToggleDecoder) {
      return false;
    }
    var settings = AppSettingsController.instance;
    return !PlaybackSettings.instance.softwareFromStart(
      compatMode: settings.playerCompatMode.value,
      hardwareDecode: settings.hardwareDecode.value,
    );
  }

  Future<void> setSoftwareDecode(bool on) async {
    var native = player.platform;
    if (native is! NativePlayer) {
      return;
    }
    try {
      if (on) {
        _hwdecBefore ??= await native.getProperty('hwdec');
        await native.setProperty('hwdec', 'no');
      } else {
        await native.setProperty('hwdec', _hwdecBefore ?? 'auto-safe');
      }
      softwareDecode.value = on;
    } catch (e) {
      Log.logPrint(e);
    }
  }

  @override
  void onPlayerLog(PlayerLog event) {
    var fault = pictureGuard.onLog(event.prefix, event.level, event.text);
    if (fault != PictureFault.none) {
      Log.d("花屏：$fault（${event.prefix} ${event.text}）");
      unawaited(_fixPicture(fault));
    }
  }

  /// 每次认出持续花屏时调用，[fix] 是这次用的办法
  void onPictureFault(PictureFix fix) {}

  /// 重新拉流、换线路、软件解码都试过了还是花屏（每轮只调一次）
  void onPictureGiveUp() {}

  /// 花屏时依次：重新拉流 → 换下一条线路 → 改用软件解码 → 放弃。
  /// 隔了 [kPictureCalm] 没再花屏，或者手动刷新、换直播间后，又从第一步开始
  Future<void> _fixPicture(PictureFault fault) async {
    if (isClosed ||
        recovering ||
        livePause.paused.value ||
        !liveStatus.value ||
        playUrls.isEmpty) {
      return;
    }
    var now = DateTime.now();
    var last = _pictureLastFix;
    if (last == null || now.difference(last) > kPictureCalm) {
      _pictureStep = 0;
      _pictureGaveUp = false;
    }
    _pictureLastFix = now;
    var line = currentLineIndex < 0 ? 0 : currentLineIndex;
    _pictureStep++;
    var fix = PictureGuard.fixFor(
      _pictureStep,
      canSoftware: _canSoftware,
      lineCount: playUrls.length,
    );
    onPictureFault(fix);
    switch (fix) {
      case PictureFix.reopen:
        recoverOrFail("画面花屏");
      case PictureFix.software:
        toast("画面还是花屏，这次观看改用软件解码".t);
        await setSoftwareDecode(true);
        await openPlaylist(startIndex: line);
      case PictureFix.nextLine:
        var next = (line + 1) % playUrls.length;
        toast("画面还是花屏，换到线路{p}".tf({"p": next + 1}));
        changePlayLine(next);
      case PictureFix.giveUp:
        // 只提示一次；之后一直花屏也不再折腾
        if (!_pictureGaveUp) {
          _pictureGaveUp = true;
          toast("画面一直花屏，重新拉流、换线路、软件解码都没用，可能是直播源本身的问题".t);
          onPictureGiveUp();
        }
    }
  }

  // ---------------- 画面卡住（见 progress_watch.dart） ----------------

  /// 播放时间多久没走，每 [kProgressCheck] 看一次
  final ProgressWatch progressWatch = ProgressWatch();
  Timer? _progressTimer;
  static const Duration kProgressCheck = Duration(seconds: 5);

  /// 看门狗认定画面卡住了（随后重新连接），[stalled] 是播放时间多久没走
  void onProgressStalled(Duration stalled) {}

  /// 看一次播放时间：在播、时间却一直不走，就当卡住了重新连接
  @visibleForTesting
  void checkProgress({DateTime? now}) {
    now ??= DateTime.now();
    var state = player.state;
    var active = !isClosed &&
        !recovering &&
        // 重连已经放弃（等手动刷新）时 recoverPlayback 会直接提示失败
        !recoverExhausted &&
        _watchedLoad == roomGeneration &&
        liveStatus.value &&
        detail.value != null &&
        state.playing &&
        !livePause.paused.value &&
        qualites.isNotEmpty &&
        currentQuality >= 0;
    var stalled = progressWatch.stalledFor(now);
    if (progressWatch.check(
      position: state.position,
      active: active,
      buffering: state.buffering,
      now: now,
    )) {
      Log.w("播放时间 ${stalled.inSeconds} 秒没走"
          "（${state.buffering ? "缓冲中" : "没在缓冲"}），重新连接");
      onProgressStalled(stalled);
      recoverOrFail("卡住太久");
    }
  }

  // ---------------- 暂停、继续（见手机版 live_room_playback.dart） ----------------

  /// 暂停、继续（遥控器的播放/暂停键、菜单）。正在重新拉流时不动
  void toggleLivePause() {
    if (livePause.resuming) {
      return;
    }
    if (livePause.paused.value) {
      resumeLive();
    } else {
      pauseLive();
    }
  }

  Future<void> pauseLive({bool background = false}) async {
    var state = livePause;
    state.paused.value = true;
    state.byBackground = background;
    // 正在进行的断流重连作废，暂停期间也不再重连
    cancelRecovery();
    _resetLineRound();
    progressWatch.reset();
    try {
      if (otherKernelActive) {
        await pauseOtherKernel();
      } else {
        await player.pause();
      }
    } catch (e) {
      Log.logPrint(e);
    }
  }

  /// 继续：重新读直播间和播放地址（暂停久了可能已经下播，有的平台的地址只能用一次），
  /// 按当前清晰度和线路打开，回到最新画面
  Future<void> resumeLive() async {
    var state = livePause;
    state.paused.value = false;
    state.byBackground = false;
    if (isClosed) {
      return;
    }
    if (detail.value == null ||
        !liveStatus.value ||
        qualites.isEmpty ||
        currentQuality < 0 ||
        currentQuality >= qualites.length) {
      if (otherKernelActive) {
        await resumeOtherKernel();
      } else {
        await player.play();
      }
      return;
    }
    cancelRecovery();
    errorMsg.value = "";
    state.resuming = true;
    try {
      var ok = await reopenCurrent(
        line: currentLineIndex < 0 ? 0 : currentLineIndex,
        // 又按了暂停：这次继续作废
        cancelled: () => state.paused.value,
      );
      if (!ok && !isClosed && !state.paused.value) {
        // 一次没拉到：交给断流重连
        state.resuming = false;
        recoverOrFail("播放出错");
      }
    } finally {
      state.resuming = false;
    }
  }

  /// 进入后台、回到前台。设置了“进入后台自动暂停”时：进入后台暂停，回来时重新拉流
  void onLifecycleForPause(AppLifecycleState lifecycle) {
    var state = livePause;
    if (lifecycle == AppLifecycleState.paused ||
        lifecycle == AppLifecycleState.detached) {
      if (!AppSettingsController.instance.playerAutoPause.value ||
          state.paused.value ||
          !(player.state.playing || otherKernelActive)) {
        return;
      }
      pauseLive(background: true);
    } else if (lifecycle == AppLifecycleState.resumed) {
      if (state.paused.value && state.byBackground) {
        resumeLive();
      }
    }
  }
}
