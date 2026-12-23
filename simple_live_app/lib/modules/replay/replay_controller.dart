import 'dart:async';
import 'dart:io';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/capture/capture_controller.dart';
import 'package:simple_live_app/app/capture/capture_widgets.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/active_players.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/danmaku_dedupe.dart';
import 'package:simple_live_app/app/event_bus.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/player_drag_adjust.dart';
import 'package:simple_live_app/app/player_mute.dart';
import 'package:simple_live_app/app/quick_mute.dart';
import 'package:simple_live_app/app/volume_boost.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/replay/replay_capture.dart';
import 'package:simple_live_app/modules/replay/replay_dedupe.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/modules/replay/replay_list.dart';
import 'package:simple_live_app/modules/replay/replay_load_guard.dart';
import 'package:simple_live_app/modules/replay/replay_source.dart';
import 'package:simple_live_app/services/danmaku_emotes.dart';
import 'package:simple_live_app/services/danmaku_export.dart';
import 'package:simple_live_app/services/obs_bridge/ass_writer.dart';
import 'package:simple_live_app/services/obs_bridge/obs_bridge_service.dart';
import 'package:simple_live_app/modules/live_room/player/fullscreen_orientation.dart';
import 'package:simple_live_app/services/ios_pip/ios_pip_session.dart';
import 'package:simple_live_app/services/chat_users/room_user_blocks.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 直播回放播放：可拖动进度、选择分段与清晰度，弹幕按播放进度出现
class ReplayController extends GetxController {
  /// 直播间所在的平台（观看记录、返回直播间用）
  late final Site site;
  late final String roomId;

  /// 读取回放的平台
  late Site sourceSite;
  LiveReplaySite get replaySite => sourceSite.liveSite as LiveReplaySite;

  /// 屏蔽的人：按回放来源的平台认人（和回放里的“只看这个人”一样）。
  /// 来源是别的平台时没有“只在这个直播间”
  late final RoomUserBlocks userBlocks = RoomUserBlocks(
    siteId: () => sourceSite.id,
    roomId: () => sourceSite.id == site.id ? roomId : null,
    roomLabel: () => detail.value?.userName ?? "",
  );

  /// 屏蔽了一个人以后，已经读到的弹幕里去掉他的
  void dropBlockedDanmaku() {
    for (var list in _segments.values) {
      list.removeWhere(userBlocks.dropsReplay);
    }
    recentDanmaku.removeWhere(userBlocks.dropsReplay);
  }

  /// 播放器的快捷键（方向键快进快退、空格暂停等），由普通视图的控制层设置；
  /// 回放页在焦点位于侧栏时把按键转给它
  KeyEventResult Function(KeyEvent event)? pageKeyHandler;

  final player = Player(
    configuration: const PlayerConfiguration(
      title: "Simple Live Replay",
      // 至少要 warn：地址被拒绝（HTTP 403 等）、断线重连在 mpv 里是警告，
      // 换备用地址时用它说明原因（见 [ReplayLoadGuard]）
      logLevel: MPVLogLevel.warn,
    ),
  );

  /// 全屏时按视频的横竖转屏幕（原来不管横竖都转横屏）
  late final replayFullscreen = ReplayFullscreen(player);

  /// 与直播间使用相同的解码/输出设置
  late final VideoController videoController = VideoController(
    player,
    configuration: AppSettingsController.instance.customPlayerOutput.value
        ? VideoControllerConfiguration(
            vo: AppSettingsController.instance.videoOutputDriver.value,
            hwdec: iosPipHwdec(
              AppSettingsController.instance.videoHardwareDecoder.value,
              hardware: true,
            ),
          )
        : AppSettingsController.instance.playerCompatMode.value
            ? const VideoControllerConfiguration(
                vo: 'mediacodec_embed',
                hwdec: 'mediacodec',
              )
            : VideoControllerConfiguration(
                enableHardwareAcceleration:
                    AppSettingsController.instance.hardwareDecode.value,
                androidAttachSurfaceAfterVideoParameters: false,
                // iOS 画中画需要拷回内存的硬件解码
                hwdec: iosPipHwdec(
                  null,
                  hardware: AppSettingsController.instance.hardwareDecode.value,
                ),
              ),
  );

  Future<void> _initPlayer() async {
    if (player.platform is! NativePlayer) {
      return;
    }
    var native = player.platform as NativePlayer;
    if (AppSettingsController.instance.customPlayerOutput.value) {
      await native.setProperty(
        'ao',
        AppSettingsController.instance.audioOutputDriver.value,
      );
    }
    if (Platform.isAndroid) {
      await native.setProperty('force-seekable', 'yes');
    }
  }

  var replayId = "".obs;
  Rx<LiveReplayDetail?> detail = Rx<LiveReplayDetail?>(null);
  var partIndex = 0.obs;

  /// 各分P看到的位置（毫秒），分P列表显示进度用。观看记录只保存最近播放的一P，
  /// 其他分P只有这次打开后看过的才有
  final partPositions = <int, int>{}.obs;

  /// 每次打开分P加一；播放器里还是之前的内容（正在打开新的回放或分P）时
  /// 不按播放器进度记录观看记录，避免把旧进度记到新的分P上
  int _openSeq = 0;
  int _openedSeq = 0;

  /// 地址打不开、播放中断流时换备用地址，都不行时重新取流，还不行就报错
  /// （见 [ReplayLoadGuard]、[ReplaySourcePlan]）
  final _sourcePlan = ReplaySourcePlan();
  late final ReplayLoadGuard _loadGuard;
  Map<String, String> _sourceHeaders = const {};

  /// 这次打开从哪里开始（毫秒）、用的清晰度请求：换地址、重新取流时沿用
  int _pendingStartMs = 0;
  int? _pendingQualityId;

  /// 当前地址已经读出来的那次打开（[_openSeq]）；正在打开、打不开时为 -1
  int _loadedSeq = -1;

  /// 读出来时的播放进度：之后正常播放了一段，再断流时重新计数
  int? _progressFromMs;

  /// 这次打开换过地址（读出来以后提示一次）
  bool _sourceSwitched = false;

  /// 上一次“提前播完”后重新取流的位置（毫秒），见 [_recoverEarlyEnd]
  int? _earlyEndMs;

  /// 正在等地址读出来，包括换备用地址、重新取流的过程
  var opening = false.obs;

  /// 换备用地址、重新取流时显示在转圈下面的说明
  var openNote = "".obs;

  /// 一个地址等多久算超时：有备用地址时短一些，后面没有可换的时多等一会
  static const Duration kOpenTimeout = Duration(seconds: 12);
  static const Duration kSingleOpenTimeout = Duration(seconds: 20);
  static const Duration kLastOpenTimeout = Duration(seconds: 45);

  /// 重新打开时从哪里接着放：播放器里已经是这次打开的内容时按它的进度；
  /// 还没读出来、读不出来时播放器的进度是 0，用这次要开始的位置
  int get _resumeMs => _openedSeq == _openSeq
      ? player.state.position.inMilliseconds
      : _pendingStartMs;
  var qualities = <LiveReplayQuality>[].obs;

  /// 正在播放的清晰度（平台实际给的那一档），只用于显示
  var quality = 0.obs;

  /// 用户手动选的清晰度，播放时作为请求
  final qualityChoice = ReplayQualityChoice();

  /// 发给当前来源平台的清晰度请求；为空时由平台按默认选

  /// 视频线路（CDN），记住上次的选择
  var line = "".obs;
  var speed = 1.0.obs;
  var loading = false.obs;
  var errorMsg = "".obs;
  var showDanmaku = true.obs;

  /// 宽屏时右侧栏是否展开
  var showPanel = true.obs;

  /// 同一主播的其他回放（沿用打开回放页的那个列表的来源与筛选）
  late final ReplayListController listController;

  /// 按列表连续播放（这里不会打开）
  var queueActive = false.obs;

  /// 连续播放开关（所有直播间共用，默认开启）
  var autoNext = true.obs;

  /// 正在按列表连续播放
  bool get inQueue => queueActive.value && listController.clips.value;


  /// 页面上的视频组件，用于画中画动画的起始位置
  final GlobalKey videoKey = GlobalKey();

  /// iOS 画中画会话
  IosPipSession? iosPip;

  /// 截图和录屏（顶栏、全屏时右边的按钮，见 app/capture 和 replay_capture.dart）
  late final CaptureController capture =
      createCaptureController(ReplayCaptureHost(this));

  /// 在 media_kit 的全屏页里（截图范围按播放器算，画面录制时右边的按键变透明）
  bool fullscreenShown = false;

  Future<void> enterPip() async {
    await iosPip?.enter();
  }

  /// 弹幕按的播放进度
  Duration get _danmakuPosition => player.state.position;
  bool get _danmakuPlaying => player.state.playing;

  Timer? _danmakuTimer;
  Timer? _historyTimer;
  StreamSubscription<bool>? _playingSubscription;

  Timer? _watchTimeTimer;
  StreamSubscription<bool>? _bufferingSubscription;
  StreamSubscription<bool>? _completedSubscription;
  StreamSubscription<Duration>? _positionSubscription;

  /// 正在自动切到下一P
  bool _advancing = false;
  Worker? _danmakuOptionWorker;

  @override
  void onInit() {
    ActivePlayers.add(player);
    var args = Get.arguments as Map;
    site = args["site"];
    roomId = args["roomId"].toString();
    sourceSite =
        replayPlaybackSite(site, roomId, args["sourceSiteId"]?.toString());
    var settings = AppSettingsController.instance;
    // 弹幕设置按平台、按直播间记忆：回放用它所属直播间的那一份
    _enterRoomContext();
    // 与直播间共用音量（手机上开满，音量由系统管；音量增强的增益从 100% 起）。
    // 先设音量上限，否则超过 130% 的音量无效
    VolumeBoost.phoneGain = 100;
    unawaited(VolumeBoost.apply(player));
    player.setVolume(PlayerMute.outputVolume);
    showDanmaku.value = settings.danmuEnable.value;
    // 弹幕设置改动后应用到所有弹幕层（普通/全屏）
    _danmakuOptionWorker = everAll(
      [
        settings.danmuSize,
        settings.danmuSizeFullscreen,
        settings.emoteSizeSeparate,
        settings.emoteScale,
        settings.danmuArea,
        settings.danmuSpeed,
        settings.danmuOpacity,
        settings.danmuFontWeight,
      ],
      (_) {
        _eachScreen(
          (dc) => dc.updateOption(
            danmakuOptionFor(fullscreen: _fullscreenScreens.contains(dc)),
          ),
        );
      },
    );
    line.value = LocalStorageService.instance
        .getValue(LocalStorageService.kReplayLine, "");
    if (!replaySite.replayLines.any((e) => e.id == line.value)) {
      line.value = "";
    }
    var listState = args["listState"] as ReplayListState?;
    queueActive.value = listState?.clips == true;
    listController = Get.put(
      ReplayListController(
        site: site,
        roomId: roomId,
        initialState: listState,
      ),
      tag: "replay_page_$roomId",
    );
    if (Platform.isIOS) {
      iosPip = IosPipSession(
        player: player,
        videoController: videoController,
        videoKey: videoKey,
        isLive: false,
      );
    }
    _danmakuTimer = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _danmakuTick(),
    );
    _historyTimer = Timer.periodic(
      const Duration(seconds: 10),
      (_) => saveHistory(),
    );
    _playingSubscription = player.stream.playing.listen((playing) {
      _eachScreen((dc) => playing ? dc.resume() : dc.pause());
      _updateWatchTime();
    });
    _bufferingSubscription =
        player.stream.buffering.listen((_) => _updateWatchTime());
    // iOS 系统播放器小窗的播放状态没有通知，每秒看一次
    _watchTimeTimer = Timer.periodic(
      const Duration(seconds: 1),
      (_) => _updateWatchTime(),
    );
    // 多P回放：一P放完自动接着放下一P（小窗、后台也一样）
    _completedSubscription = player.stream.completed.listen((completed) {
      if (completed && !_recoverEarlyEnd()) {
        _playNextPart();
      }
    });
    // 要在下面的进度监听之前建立：同一次进度变化里先认定“读出来了”
    _loadGuard = ReplayLoadGuard.of(
      player,
      onLoaded: _onSourceLoaded,
      onFailed: _onSourceFailed,
    );
    _positionSubscription = player.stream.position.listen(_onPosition);
    _initPlayer().whenComplete(
      () => load(
        args["replayId"].toString(),
        partIndex: args["partIndex"] as int?,
        positionMs: args["positionMs"] as int?,
      ),
    );
    super.onInit();
  }

  /// 打开一条回放：读取详情后从记录的位置继续播放
  Future<void> load(String id, {int? partIndex, int? positionMs}) async {
    await saveHistory();
    // 之后播放器里还是上一条回放，打开新的分P前不再记录
    _openSeq++;
    // 上一条回放不再看着：它的地址这时断流，不能去换它的备用地址
    _loadGuard.cancel();
    _loadedSeq = -1;
    opening.value = false;
    openNote.value = "";
    partPositions.clear();
    replayId.value = id;
    detail.value = null;
    errorMsg.value = "";
    loading.value = true;
    try {
      var source = replaySite;
      // Kick 的回放详情在频道的回放列表里找：告知所属频道
      if (source is KickSite) {
        source.setReplayChannel(id, roomId);
      }
      var result = await source.getReplayDetail(replayId: id);
      detail.value = result;
      _enterRoomContext();
      if (result.parts.isEmpty) {
        throw "回放没有可播放的内容".t;
      }
      var index = partIndex ?? 0;
      if (index < 0 || index >= result.parts.length) {
        index = 0;
      }
      var start = positionMs;
      await playPart(index, startMs: start ?? 0);
    } catch (e) {
      Log.logPrint(e);
      errorMsg.value = e.toString();
    } finally {
      loading.value = false;
    }
  }

  /// 取流并打开第 [index] 个分P，从 [startMs] 开始。[refetch] 为 true 是换地址
  /// 过程中的重新取流（上一批地址都不行），其余是用户打开的
  Future<void> playPart(
    int index, {
    int startMs = 0,
    int? qualityId,
    bool refetch = false,
  }) async {
    var d = detail.value;
    if (d == null) {
      return;
    }
    if (index != partIndex.value) {
      await saveHistory();
    }
    var seq = ++_openSeq;
    _loadGuard.cancel();
    _loadedSeq = -1;
    _pendingStartMs = startMs;
    _pendingQualityId = qualityId;
    if (!refetch) {
      _sourcePlan.reset();
      _sourceSwitched = false;
      _earlyEndMs = null;
      openNote.value = "";
    }
    opening.value = true;
    partIndex.value = index;
    errorMsg.value = "";
    // 清晰度列表记在取流时的平台名下
    var site = sourceSite;
    var request = qualityChoice.begin(seq, site.id, qualityId: qualityId);
    try {
      var info = await replaySite.getReplayPlayInfo(
        detail: d,
        part: d.parts[index],
        qualityId: request,
        line: line.value,
      );
      // 连续切换分P时，较早的请求晚返回不能覆盖后选的分P；换了平台时作废
      if (seq != _openSeq) {
        return;
      }
      if (!qualityChoice.arrived(seq, site.id, sourceSite.id)) {
        opening.value = false;
        return;
      }
      qualities.value = info.qualities;
      // 实际播放的清晰度只显示，不作为下一个视频的请求
      quality.value = info.quality;
      // 请求的清晰度不能播放时改播了其他清晰度：说明原因和实际清晰度
      if (info.notice.isNotEmpty) {
        SmartDialog.showToast(info.notice);
      }
      // 同一个分P重新打开（切清晰度、线路）时保留已读取的弹幕、侧栏列表和搜索结果
      var danmakuKey = "${d.id}#$index";
      if (danmakuKey != _danmakuKey) {
        _resetDanmaku();
        _danmakuKey = danmakuKey;
      }
      _sourcePlan.begin(info.urls);
      _sourceHeaders = info.headers;
      await _openSource(seq);
      if (seq != _openSeq) {
        return;
      }
      await saveHistory(force: true, positionMs: startMs);
    } catch (e) {
      Log.logPrint(e);
      qualityChoice.failed(seq);
      // 较早的请求失败时，后面的打开还在进行：不显示它的错误
      if (seq != _openSeq) {
        return;
      }
      if (refetch) {
        _openFailed(seq, e);
      } else {
        _loadGuard.cancel();
        opening.value = false;
        openNote.value = "";
        errorMsg.value = e.toString();
      }
    }
  }

  /// 打开 [_sourcePlan] 当前的地址，之后由 [_loadGuard] 看着它有没有读出来。
  /// 读出来以前播放器的进度不属于这次打开（[_openedSeq]），不记观看记录
  Future<void> _openSource(int seq) async {
    var url = _sourcePlan.current;
    var total = _sourcePlan.sources.length;
    _loadedSeq = -1;
    _openedSeq = -1;
    _progressFromMs = null;
    _loadGuard.opening();
    Log.d(
      "回放：打开地址 ${_sourcePlan.index + 1}/$total"
      "（${replaySourceHosts(url).join("、")}），从 ${_pendingStartMs ~/ 1000} 秒开始",
    );
    await player.open(
      Media(
        url,
        httpHeaders: _sourceHeaders,
        start: Duration(milliseconds: _pendingStartMs),
      ),
    );
    if (seq != _openSeq) {
      return;
    }
    await player.setRate(speed.value);
    if (seq != _openSeq) {
      return;
    }
    _loadGuard.opened(
      timeout: _sourcePlan.isLast
          ? kLastOpenTimeout
          : total > 1
              ? kOpenTimeout
              : kSingleOpenTimeout,
    );
  }

  void _onSourceLoaded() {
    _loadedSeq = _openSeq;
    opening.value = false;
    openNote.value = "";
    Log.d(
      "回放：地址 ${_sourcePlan.index + 1}/${_sourcePlan.sources.length} 已读出",
    );
    if (_sourceSwitched) {
      _sourceSwitched = false;
      SmartDialog.showToast("已改用备用地址播放".t);
    }
  }

  /// 播放进度变化：读出来以后的第一次变化起，播放器的进度属于这次打开的内容
  void _onPosition(Duration position) {
    if (_loadedSeq != _openSeq) {
      return;
    }
    if (_openedSeq != _openSeq) {
      _openedSeq = _openSeq;
      _progressFromMs = position.inMilliseconds;
      return;
    }
    var from = _progressFromMs;
    if (from != null && position.inMilliseconds - from > 30000) {
      _progressFromMs = null;
      _sourcePlan.progressed();
    }
  }

  /// 播放器说播完了，离结尾却还远：地址过期（平台的地址约两小时后失效）或两路的
  /// 连接都被对方断开以后，mpv 重连不上，把读不到的部分当成了结尾。重新取流，
  /// 从断的位置接着放，返回 true。
  ///
  /// 同一位置只这样做一次：文件本身就到这里的（平台给的时长比内容长），
  /// 重新打开后还会在这里结束，那次按播完处理。
  bool _recoverEarlyEnd() {
    if (_openedSeq != _openSeq) {
      return false;
    }
    var duration = player.state.duration.inMilliseconds;
    var position = player.state.position.inMilliseconds;
    if (duration <= 0 || position >= duration - 15000) {
      return false;
    }
    var last = _earlyEndMs;
    if (last != null && (position - last).abs() < 20000) {
      return false;
    }
    _earlyEndMs = position;
    Log.d(
      "回放：在 ${position ~/ 1000} 秒提前结束（全长 ${duration ~/ 1000} 秒），重新取流",
    );
    unawaited(saveHistory(force: true, positionMs: position));
    opening.value = true;
    openNote.value = "正在重新获取播放地址".t;
    unawaited(
      playPart(
        partIndex.value,
        startMs: position,
        qualityId: _pendingQualityId,
        refetch: true,
      ),
    );
    return true;
  }

  /// 当前地址没有读出来，或播放中断流：换下一个备用地址；这一批都不行时重新取流；
  /// 还不行就停下并报错
  void _onSourceFailed(ReplayLoadFailure failure) {
    var seq = _openSeq;
    if (failure == ReplayLoadFailure.stalled) {
      // 从断的位置接着放。重新打开期间播放器的进度是 0，先把位置记进观看记录
      _pendingStartMs = player.state.position.inMilliseconds;
      unawaited(saveHistory(force: true, positionMs: _pendingStartMs));
    }
    _loadedSeq = -1;
    _openedSeq = -1;
    var host = _loadGuard.failedHost ?? "";
    var problem = _loadGuard.problem;
    var what = switch (failure) {
      ReplayLoadFailure.gaveUp => "没有打开",
      ReplayLoadFailure.timeout => "超时还没有读出",
      ReplayLoadFailure.stalled => "播放中断流",
    };
    var after = failure == ReplayLoadFailure.stalled
        ? ""
        : "（打开后 ${_loadGuard.elapsed.inMilliseconds / 1000} 秒）";
    Log.d(
      "回放：地址 ${_sourcePlan.index + 1}/${_sourcePlan.sources.length} $what$after"
      "${host.isEmpty ? "" : "，$host"}${problem.isEmpty ? "" : "，$problem"}",
    );
    opening.value = true;
    switch (_sourcePlan.failed(host: _loadGuard.failedHost)) {
      case ReplayNextStep.nextSource:
        _sourceSwitched = true;
        openNote.value = "正在尝试备用地址 {index}/{total}".tf({
          "index": _sourcePlan.index + 1,
          "total": _sourcePlan.sources.length,
        });
        unawaited(
          _openSource(seq).catchError((Object e) => _openFailed(seq, e)),
        );
      case ReplayNextStep.refetch:
        _sourceSwitched = true;
        openNote.value = "正在重新获取播放地址".t;
        Log.d("回放：这一批地址都不行，重新取流");
        unawaited(
          playPart(
            partIndex.value,
            startMs: _pendingStartMs,
            qualityId: _pendingQualityId,
            refetch: true,
          ),
        );
      case ReplayNextStep.giveUp:
        _openFailed(
          seq,
          _loadErrorText(
            host,
            problem,
            replayFailureKind(failure, problem, _loadGuard.elapsed),
          ),
        );
    }
  }

  /// 第 [seq] 次打开最终没有成功：停下播放器（mpv 可能还在重连），显示 [error]
  void _openFailed(int seq, Object error) {
    if (seq != _openSeq) {
      return;
    }
    Log.d("回放：加载失败");
    _loadGuard.cancel();
    qualityChoice.failed(seq);
    opening.value = false;
    openNote.value = "";
    errorMsg.value = error.toString();
    unawaited(player.stop().catchError((Object e) => Log.logPrint(e)));
  }

  /// 地址都不行时的说明：带上最后一个地址的主机（mpv 说了是哪个时）和原因
  String _loadErrorText(String host, String problem, ReplayProblem kind) {
    var status = replayProblemStatus(problem);
    var why = switch (kind) {
      ReplayProblem.none => "",
      ReplayProblem.refused => status == null
          ? "请求被拒绝".t
          : "服务器拒绝访问（HTTP {code}）".tf({"code": status}),
      ReplayProblem.noAnswer => "没有响应".t,
      ReplayProblem.noConnection => "无法连接".t,
      ReplayProblem.other => problem,
    };
    var detail = [host, why].where((e) => e.isNotEmpty).join("：");
    var text = "播放地址均无法加载，请更换线路或稍后重试".t;
    return detail.isEmpty ? text : "$text\n$detail";
  }

  /// 当前分P放完后播放下一P
  void _playNextPart() {
    var d = detail.value;
    if (d == null || loading.value || _advancing) {
      return;
    }
    var next = partIndex.value + 1;
    if (next >= d.parts.length) {
      if (inQueue && autoNext.value) {
        _advancing = true;
        playQueue(forward: true, auto: true)
            .whenComplete(() => _advancing = false);
      }
      return;
    }
    _advancing = true;
    SmartDialog.showToast("P{next} 已播完，自动播放 P{p}".tf({"next": next, "p": next + 1}));
    playPart(next).whenComplete(() => _advancing = false);
  }

  int get partCount => detail.value?.parts.length ?? 0;
  bool get hasPrevPart => partCount > 1 && partIndex.value > 0;
  bool get hasNextPart => partIndex.value + 1 < partCount;

  /// 控制栏的上一P / 下一P；已经是第一P / 最后一P时不处理
  Future<void> prevPart() async {
    if (hasPrevPart) {
      await playPart(partIndex.value - 1);
    }
  }

  Future<void> nextPart() async {
    if (hasNextPart) {
      await playPart(partIndex.value + 1);
    }
  }

  void switchReplay(LiveReplayItem item) {
    queueActive.value = listController.clips.value;
    // 侧栏里可能刚换了回放来源
    var source = listController.replaySource.value?.site;
    var sourceChanged = source != null && source.id != sourceSite.id;
    if (item.id == replayId.value && !sourceChanged) {
      return;
    }
    if (sourceChanged) {
      sourceSite = source;
      if (!replaySite.replayLines.any((e) => e.id == line.value)) {
        line.value = "";
      }
      // 清晰度 id 各平台含义不同，换平台后由新平台按默认选；
      // 旧平台的清晰度列表不再显示，也不能点
      qualityChoice.sourceChanged();
      qualities.clear();
      quality.value = 0;
    }
    load(item.id);
  }

  /// 已在播放页时从别处打开（openReplay）：带了列表时沿用那个列表
  void openFromOutside(
    String id, {
    LiveReplayItem? item,
    ReplayListState? listState,
    int? partIndex,
    int? positionMs,
  }) {
    queueActive.value = listState?.clips == true;
    if (listState != null) {
      listController.applyState(listState);
    }
    load(id, partIndex: partIndex, positionMs: positionMs);
  }

  // ---------------- 连续播放 ----------------

  void setAutoNext(bool value) {
    autoNext.value = value;
  }


  /// 已加载的列表里当前视频的下一个（[forward]）或上一个，不读取更多（界面显示标题用）
  LiveReplayItem? peekQueue({required bool forward}) {
    if (!inQueue) {
      return null;
    }
    return null;
  }

  /// 找队列里的前后视频。列表还没读到那里时接着读取
  /// （读过的页在会话缓存里，回放页的列表重新翻到当前位置不会重复请求）
  Future<LiveReplayItem?> _queueNeighbor({required bool forward}) async {
    return null;
  }

  /// 播放队列里的下一个（[forward]）或上一个视频；[auto] 为播完后自动播放
  Future<void> playQueue({required bool forward, bool auto = false}) async {
    if (!inQueue) {
      return;
    }
    LiveReplayItem? item;
    try {
      item = await _queueNeighbor(forward: forward);
    } catch (e) {
      Log.logPrint(e);
    }
    if (item == null) {
      SmartDialog.showToast(
        forward ? "已经是最后一个".t : "已经是第一个".t,
      );
      return;
    }
    if (auto) {
      SmartDialog.showToast("自动播放下一个：{cleanTitle}".tf({"cleanTitle": ReplayFormat.cleanTitle(item.title)}));
    }
    await load(item.id);
  }

  Future<void> nextInQueue() => playQueue(forward: true);

  Future<void> prevInQueue() => playQueue(forward: false);

  /// 切换清晰度；当前账号不能选的只提示原因。
  /// 点正在播放的一档时记为选择、不重新取流（见 [ReplayQualityChoice.tap]）
  void changeQuality(int id) {
    var q = qualities.firstWhereOrNull((e) => e.id == id);
    if (q != null && !q.available) {
      SmartDialog.showToast(q.unavailableHint ?? "暂时无法选择这个清晰度".t);
      return;
    }
    var action =
        qualityChoice.tap(sourceSite.id, id, playing: quality.value);
    if (action != ReplayQualityTap.reload) {
      return;
    }
    playPart(partIndex.value, startMs: _resumeMs, qualityId: id);
  }

  void changeLine(String id) {
    line.value = id;
    LocalStorageService.instance.setValue(LocalStorageService.kReplayLine, id);
    // 用户重新选了线路：之前记为不行的主机也重新试
    _sourcePlan.reset(forgetHosts: true);
    playPart(partIndex.value, startMs: _resumeMs);
  }

  void changeSpeed(double value) {
    speed.value = value;
    player.setRate(value);
  }

  /// 音量 0 到音量增强的上限，与直播间共用设置。手动调了音量：不再跟着一键静音
  void setVolume(double value) {
    var volume = VolumeBoost.clamp(value);
    QuickMute.instance.leave(player);
    player.setVolume(volume);
    AppSettingsController.instance.setPlayerVolume(volume);
  }

  /// 手机上滑过 100%：系统音量开满，播放器加增益（静音时只记下）
  void setPhoneGain(double gain) {
    if (gain == VolumeBoost.phoneGain) {
      return;
    }
    VolumeBoost.phoneGain = gain;
    if (!PlayerMute.isMuted(player)) {
      player.setVolume(PlayerMute.outputVolume);
    }
  }

  void retry() {
    if (detail.value == null) {
      load(replayId.value);
    } else {
      _sourcePlan.reset(forgetHosts: true);
      playPart(partIndex.value, startMs: _resumeMs);
    }
  }

  // ---------------- 观看记录 ----------------

  Future<void> saveHistory({bool force = false, int? positionMs}) async {
    var d = detail.value;
    if (d == null || d.parts.isEmpty) {
      return;
    }
    // 正在打开新的回放或分P：播放器里的进度还是之前内容的
    if (positionMs == null && _openedSeq != _openSeq) {
      return;
    }
    if (!force && !player.state.playing) {
      return;
    }
    var index = partIndex.value.clamp(0, d.parts.length - 1);
    var position = positionMs ?? player.state.position.inMilliseconds;
    partPositions[index] = position;
  }

  // ---------------- 弹幕 ----------------

  final List<DanmakuController> _danmakuControllers = [];

  /// 全屏播放器上的弹幕层（手机、平板上全屏单独一套弹幕大小）
  final Set<DanmakuController> _fullscreenScreens = {};
  final Map<int, List<LiveReplayDanmaku>> _segments = {};
  final Set<int> _loadingSegments = {};
  int _lastMs = 0;

  /// 已读取的弹幕属于哪个回放的哪一P（"id#分P"）
  String? _danmakuKey;

  /// 拖动进度后目标位置所在的分段还没读取：读取完成后再补齐侧栏列表
  int? _refillSegment;

  /// 侧栏里随播放滚动的弹幕（最新的在前）
  final recentDanmaku = <LiveReplayDanmaku>[].obs;
  static const int _recentLimit = 300;

  /// 弹幕搜索：结果、标题、读取进度
  final danmakuResults = <LiveReplayDanmaku>[].obs;
  var danmakuResultTitle = "".obs;
  var danmakuLoading = false.obs;
  var danmakuLoaded = 0.obs;
  var danmakuTotal = 0.obs;
  int _searchToken = 0;

  /// 当前弹幕设置（与直播间相同）
  DanmakuOption danmakuOptionFor({bool fullscreen = false}) {
    var settings = AppSettingsController.instance;
    var mode = fullscreen ? DanmakuViewMode.fullscreen : DanmakuViewMode.normal;
    return DanmakuOption(
      fontSize: settings.danmuSizeFor(mode),
      area: settings.danmuArea.value,
      duration: settings.danmuSpeedFor(mode),
      emoteScale: settings.effectiveEmoteScale,
      opacity: settings.danmuOpacity.value,
      fontWeight: settings.danmuFontWeight.value,
    );
  }

  /// 弹幕层创建完成后调用（canvas_danmaku 在 createdController 回调时
  /// 还没初始化动画，必须等第一帧之后再操作）
  void attachDanmaku(DanmakuController controller, {bool fullscreen = false}) {
    _danmakuControllers.add(controller);
    if (fullscreen) _fullscreenScreens.add(controller);
    if (!player.state.playing) {
      _safe(controller.pause);
    }
  }

  void detachDanmaku(DanmakuController controller) {
    _danmakuControllers.remove(controller);
    _fullscreenScreens.remove(controller);
  }

  /// 弹幕出错不能影响播放
  void _safe(void Function() action) {
    try {
      action();
    } catch (e) {
      Log.logPrint(e);
    }
  }

  void _eachScreen(void Function(DanmakuController dc) action) {
    for (var dc in List.of(_danmakuControllers)) {
      _safe(() => action(dc));
    }
  }

  void _clearScreens() {
    _eachScreen((dc) => dc.clear());
    iosPip?.clearDanmaku();
    _dedupe.clear();
  }

  /// 重复弹幕过滤（见 [ReplayDanmakuDedupe]）
  late final ReplayDanmakuDedupe _dedupe = ReplayDanmakuDedupe(
    options: () => AppSettingsController.instance.danmakuDedupeOptions,
    siteId: () => site.id,
  );

  void _resetDanmaku() {
    _segments.clear();
    _loadingSegments.clear();
    _lastMs = 0;
    _danmakuKey = null;
    _refillSegment = null;
    _clearScreens();
    recentDanmaku.clear();
    clearDanmakuSearch();
  }

  Future<void> _loadSegment(int index) async {
    var d = detail.value;
    if (d == null ||
        index < 1 ||
        _segments.containsKey(index) ||
        _loadingSegments.contains(index)) {
      return;
    }
    var part = d.parts[partIndex.value];
    var segMs = replaySite.replayDanmakuSegmentMs;
    if ((index - 1) * segMs > part.duration * 1000 + segMs) {
      return;
    }
    _loadingSegments.add(index);
    var partAtStart = partIndex.value;
    var idAtStart = d.id;
    try {
      var list = await replaySite.getReplayDanmaku(
        detail: d,
        part: part,
        segmentIndex: index,
      );
      if (idAtStart == detail.value?.id && partAtStart == partIndex.value) {
        var kept = list
            .where((e) => !_shielded(e.content) && !userBlocks.dropsReplay(e))
            .toList();
        _segments[index] = kept;
        if (_refillSegment == index) {
          _refillSegment = null;
          _refillRecent(_danmakuPosition.inMilliseconds);
        }
      }
    } catch (e) {
      Log.logPrint(e);
      // 失败后稍后重试
      Future.delayed(const Duration(seconds: 10), () {
        _loadingSegments.remove(index);
      });
      return;
    }
    _loadingSegments.remove(index);
  }

  bool _shielded(String text) {
    for (var keyword in AppSettingsController.instance.shieldList) {
      if (Utils.isRegexFormat(keyword)) {
        try {
          if (RegExp(Utils.removeRegexFormat(keyword)).hasMatch(text)) {
            return true;
          }
        } catch (_) {}
      } else if (text.contains(keyword)) {
        return true;
      }
    }
    return false;
  }

  /// 每 250 毫秒按播放进度投放弹幕；拖动进度后清屏，侧栏列表按新位置补齐
  void _danmakuTick() {
    // 还没打开（切清晰度、线路重新打开时进度会先回到 0），不算拖动进度
    if (detail.value == null || player.state.duration <= Duration.zero) {
      return;
    }
    var pos = _danmakuPosition.inMilliseconds;
    var segMs = replaySite.replayDanmakuSegmentMs;
    var current = pos ~/ segMs + 1;
    _loadSegment(current);
    if (pos % segMs > segMs - 30000) {
      _loadSegment(current + 1);
    }
    if (!_danmakuPlaying) {
      _lastMs = pos;
      return;
    }
    if (pos < _lastMs || pos - _lastMs > 3000) {
      // 拖动了进度：屏幕上的弹幕清掉（否则会一下涌出一大片）；
      // 侧栏列表不清空，用已读取的分段补齐到新位置，不重新请求
      _clearScreens();
      _lastMs = pos;
      _refillRecent(pos);
      return;
    }
    var from = _lastMs;
    _lastMs = pos;
    for (var index in {from ~/ segMs + 1, current}) {
      for (var item in _segments[index] ?? const <LiveReplayDanmaku>[]) {
        if (item.progress > from && item.progress <= pos) {
          _emit(item);
        }
      }
    }
  }

  /// 侧栏列表换成新位置之前最近的弹幕（最新的在前），只用已读取的分段；
  /// 新位置所在的分段还在读取时，读完后再补一次
  void _refillRecent(int pos) {
    var segMs = replaySite.replayDanmakuSegmentMs;
    var current = pos ~/ segMs + 1;
    if (!_segments.containsKey(current)) {
      _refillSegment = current;
    }
    var list = <LiveReplayDanmaku>[];
    for (var index = current;
        index >= 1 && list.length < _recentLimit;
        index--) {
      var items = (_segments[index] ?? const <LiveReplayDanmaku>[])
          .where((e) => e.progress <= pos)
          .toList()
        ..sort((a, b) => b.progress.compareTo(a.progress));
      list.addAll(items.take(_recentLimit - list.length));
    }
    recentDanmaku.assignAll(list);
  }

  void _emit(LiveReplayDanmaku item) {
    // 重复弹幕过滤：默认只是不上视频；开了“聊天区也去掉重复”时侧栏列表也不显示
    var repeat = _dedupe.check(item, isSelf: () => isMyDanmaku(item));
    if (repeat == DanmakuRepeat.all) {
      return;
    }
    // 侧栏弹幕列表不受“隐藏弹幕”影响
    recentDanmaku.insert(0, item);
    if (recentDanmaku.length > _recentLimit) {
      recentDanmaku.removeRange(_recentLimit, recentDanmaku.length);
    }
    // iOS 画中画和投屏（电视侧栏带时间点）
    iosPip?.addMessage(
      text: item.content,
      color: item.color,
      mode: item.mode == 5
          ? 1
          : item.mode == 4
              ? 2
              : 0,
      user: item.senderName,
      onVideo: showDanmaku.value && repeat == DanmakuRepeat.none,
    );
    if (!showDanmaku.value || repeat != DanmakuRepeat.none) {
      return;
    }
    var type = item.mode == 4
        ? DanmakuItemType.bottom
        : item.mode == 5
            ? DanmakuItemType.top
            : DanmakuItemType.scroll;
    var color = Color(0xff000000 | item.color);
    // 表情图片已解码好时直接显示，否则等一小会儿（没加载好的表情显示为文字）
    var cache = DanmakuEmotes.instance;
    void add() {
      var content = cache.build(
        item.content,
        emotes: item.emotes,
        color: color,
        type: type,
      );
      _eachScreen((dc) => dc.addDanmaku(content));
    }

    if (item.emotes == null ||
        cache.isReady(item.content, emotes: item.emotes)) {
      add();
      return;
    }
    cache.prepare(item.content, emotes: item.emotes).then((_) {
      if (!isClosed && showDanmaku.value) {
        add();
      }
    });
  }

  // ---------------- 弹幕搜索 ----------------

  /// 读取当前分P的全部弹幕（按段读取，已读过的不再请求）
  Future<List<LiveReplayDanmaku>?> _loadAllDanmaku(int token) =>
      _loadDanmakuSegments(token, fetch: replaySite.replayDanmakuSearchAll);

  /// 读取当前分P第 1 段到第 [lastIndex] 段（为空时到最后一段）的弹幕。
  /// [fetch] 为 false 时只用已经读过的段，不再请求
  Future<List<LiveReplayDanmaku>?> _loadDanmakuSegments(
    int token, {
    int? lastIndex,
    bool fetch = true,
  }) async {
    var d = detail.value;
    if (d == null) {
      return null;
    }
    var part = d.parts[partIndex.value];
    var segMs = replaySite.replayDanmakuSegmentMs;
    var total = (part.duration * 1000 / segMs).ceil().clamp(1, 1000);
    if (lastIndex != null) {
      total = lastIndex.clamp(1, total);
    }
    danmakuTotal.value = total;
    danmakuLoaded.value = _segments.keys.where((e) => e <= total).length;
    var missing = [
      if (fetch)
        for (var i = 1; i <= total; i++)
          if (!_segments.containsKey(i)) i,
    ];
    if (missing.isNotEmpty) {
      danmakuLoading.value = true;
    }
    try {
      for (var index in missing) {
        if (token != _searchToken || detail.value?.id != d.id) {
          return null;
        }
        // 正在被播放进度读取的段，等它读完
        for (var wait = 0;
            _loadingSegments.contains(index) && wait < 50;
            wait++) {
          await Future.delayed(const Duration(milliseconds: 200));
        }
        if (!_segments.containsKey(index)) {
          await _loadSegment(index);
          // 段与段之间稍作间隔，避免触发风控
          await Future.delayed(const Duration(milliseconds: 300));
        }
        danmakuLoaded.value = _segments.keys.where((e) => e <= total).length;
      }
    } finally {
      if (token == _searchToken) {
        danmakuLoading.value = false;
      }
    }
    var all = <LiveReplayDanmaku>[
      for (var i = 1; i <= total; i++) ...?_segments[i],
    ]..sort((a, b) => a.progress.compareTo(b.progress));
    return all;
  }

  Future<void> _runSearch(
    String title,
    bool Function(LiveReplayDanmaku item) test,
  ) async {
    var token = ++_searchToken;
    // 多P时只搜当前这一P
    if ((detail.value?.parts.length ?? 0) > 1) {
      title = "{title}（P{n}）".tf({"title": title, "n": partIndex.value + 1});
    }
    // 聊天回放读完整场请求太多，只搜已经读取的部分
    if (!replaySite.replayDanmakuSearchAll) {
      title = "{title}（仅已加载的部分）".tf({"title": title});
    }
    danmakuResultTitle.value = title;
    danmakuResults.clear();
    var all = await _loadAllDanmaku(token);
    if (all == null || token != _searchToken) {
      return;
    }
    danmakuResults.value = all.where(test).toList();
  }

  /// 按内容搜索弹幕
  void searchDanmakuContent(String text) {
    var keyword = text.trim().toLowerCase();
    if (keyword.isEmpty) {
      clearDanmakuSearch();
      return;
    }
    _runSearch(
      "包含“{text}”的弹幕".tf({"text": text.trim()}),
      (e) => e.content.toLowerCase().contains(keyword),
    );
  }

  /// 按发送者搜索：UID，或用户名（先查到 UID）
  Future<void> searchDanmakuSender(String text) async {
    var query = text.trim();
    if (query.isEmpty) {
      clearDanmakuSearch();
      return;
    }
    var uid = RegExp(r'^(?:uid:?)?\s*(\d+)$', caseSensitive: false)
        .firstMatch(query)
        ?.group(1);
    var title = "UID {uid} 的弹幕".tf({"uid": uid});
    if (uid == null) {
      try {
        var user = await replaySite.findReplayUser(query);
        if (user == null) {
          SmartDialog.showToast("没有找到用户：{query}".tf({"query": query}));
          return;
        }
        uid = user.$1;
        title = "{p}（UID {p2}）的弹幕".tf({"p": user.$2, "p2": user.$1});
      } catch (e) {
        SmartDialog.showToast(e.toString());
        return;
      }
    }
    var id = uid;
    await _runSearch(title, (e) => replaySite.isDanmakuSentBy(e, id));
  }

  /// 查看与这条弹幕同一发送者的全部弹幕
  void showSenderDanmaku(LiveReplayDanmaku item) {
    if (item.sender.isEmpty) {
      SmartDialog.showToast("这条弹幕没有发送者信息".t);
      return;
    }
    _runSearch("同一用户发送的弹幕".t, (e) => e.sender == item.sender);
  }

  void clearDanmakuSearch() {
    _searchToken++;
    danmakuResultTitle.value = "";
    danmakuResults.clear();
    danmakuLoading.value = false;
  }

  late final String _danmuContextId = "replay:${identityHashCode(this)}";
  void _enterRoomContext() {
    var name = detail.value?.userName ?? "";
    AppSettingsController.instance.enterRoomContext(
      RoomContext(
        id: _danmuContextId,
        siteId: site.id,
        siteName: site.name,
        roomId: roomId,
        roomLabel: name.isNotEmpty ? name : roomId,
      ),
    );
  }

  /// 这里没有自己的弹幕
  bool isMyDanmaku(LiveReplayDanmaku item) => false;
  
  // ---------------- 导出弹幕（ASS） ----------------

  /// 当前播放位置（毫秒）
  int get danmakuPositionMs => _danmakuPosition.inMilliseconds;

  /// 已经读到的、当前分P里 [fromMs]～[toMs] 之间的弹幕（录屏时的同名弹幕文件用，不再请求）
  List<LiveReplayDanmaku> cachedDanmakuBetween(int fromMs, int toMs) => [
        for (var list in _segments.values)
          for (var item in list)
            if (item.progress >= fromMs && item.progress <= toMs) item,
      ];

  /// 导出当前分P的弹幕为 ASS，时间就是回放的进度。
  /// [untilNow] 为 true 时只导出到当前播放位置。
  /// 要读取的段会按顺序读取（读过的不再请求），读取进度显示在弹幕页上方
  Future<(File, String)?> exportDanmakuAss({required bool untilNow}) async {
    var d = detail.value;
    if (d == null) {
      return null;
    }
    var pos = _danmakuPosition.inMilliseconds;
    var segMs = replaySite.replayDanmakuSegmentMs;
    clearDanmakuSearch();
    var token = ++_searchToken;
    var all = await _loadDanmakuSegments(
      token,
      lastIndex: untilNow ? pos ~/ segMs + 1 : null,
    );
    if (all == null || token != _searchToken) {
      return null;
    }
    var comments = replayExportComments(all, untilMs: untilNow ? pos : null);
    if (comments.isEmpty) {
      SmartDialog.showToast("没有可以导出的弹幕".t);
      return null;
    }
    var part = d.parts[partIndex.value];
    var multi = d.parts.length > 1;
    var range = untilNow
        ? "开头到 {duration}".tf({"duration": ReplayFormat.duration(pos ~/ 1000)})
        : (multi ? "整P".t : "整场".t);
    var content = AssDanmakuWriter.build(
      exportAssOptions(ObsBridgeService.danmakuConfig()),
      comments,
      title: "SimpleLive 弹幕 - {title}".tf({"title": d.title}),
      notes: [
        "回放：{title}{p}".tf({"title": d.title, "p": multi ? "（P{n} {title}）".tf({"n": partIndex.value + 1, "title": part.title}) : ""}),
        "时间轴：与回放进度一致，0 秒为视频开头".t,
        "范围：{range}".tf({"range": range}),
        "导出时间：{formatExportTime}".tf({"formatExportTime": formatExportTime(DateTime.now())}),
        "弹幕：{commentsCount} 条".tf({"commentsCount": comments.length}),
      ],
    );
    var dir = await ObsBridgeService.danmakuRecordDirectory();
    var name = assFileName(
      site: sourceSite.id,
      roomId: multi ? "${d.id}_P${partIndex.value + 1}" : d.id,
      time: DateTime.now(),
    ).replaceFirst(".ass", untilNow ? "_to${pos ~/ 1000}s.ass" : "_all.ass");
    var file = await writeAssExport(dir: dir, name: name, content: content);
    var note = replaySite.replayDanmakuSearchAll
        ? ""
        : "（{name}的聊天回放分段读取，未能读取的部分会缺失）".tf({"name": sourceSite.name});
    return (file, "已导出弹幕 {commentsCount} 条，范围：{range}{note}".tf({"commentsCount": comments.length, "range": range, "note": note}));
  }

  void seekTo(int ms) {
    player.seek(Duration(milliseconds: ms));
    if (!player.state.playing) {
      player.play();
    }
  }

  void togglePanel() {
    showPanel.value = !showPanel.value;
  }

  void toggleDanmaku() {
    showDanmaku.value = !showDanmaku.value;
    if (!showDanmaku.value) {
      _clearScreens();
    }
  }

  void _updateWatchTime() {}

  @override
  void onClose() {
    _watchTimeTimer?.cancel();
    _bufferingSubscription?.cancel();
    // 正在录的直接保存（要在播放器释放前停下）
    capture.dispose();
    AppSettingsController.instance.leaveRoomContext(_danmuContextId);
    PlayerDragAdjust.resetBrightness();
    iosPip?.dispose();
    _danmakuTimer?.cancel();
    _historyTimer?.cancel();
    _playingSubscription?.cancel();
    _completedSubscription?.cancel();
    _positionSubscription?.cancel();
    _loadGuard.dispose();
    _danmakuOptionWorker?.dispose();
    replayFullscreen.dispose();
    // 观看记录页在返回动画结束前就刷新了，这里保存最终进度后再通知一次
    saveHistory(force: true)
        .then((_) => EventBus.instance.emit(Constant.kUpdateHistory, 0));
    ActivePlayers.remove(player);
    player.dispose();
    Get.delete<ReplayListController>(tag: "replay_page_$roomId");
    super.onClose();
  }
}

/// 回放页上用户手动选的清晰度。
///
/// 只发给选它的那个平台（各平台清晰度 id 含义不同），在这个页面里接着用于
/// 下一个视频、分P、重试和 iOS 画中画；平台自动选的、实际给的清晰度不记在这里
class ReplayQualityChoice {
  String? _siteId;
  int? _id;

  /// 界面上的清晰度列表是哪个平台给的
  String? _listSiteId;

  /// 发给平台 [siteId] 的清晰度请求；没选过或是在别的平台选的为 null
  int? requestFor(String siteId) => siteId == _siteId ? _id : null;

  void choose(String siteId, int id) {
    _siteId = siteId;
    _id = id;
  }

  void clear() {
    _siteId = null;
    _id = null;
  }

  /// 记下界面上的清晰度列表由平台 [siteId] 给出（取到播放地址时）
  void listedBy(String siteId) => _listSiteId = siteId;

  /// 换了来源平台、新平台的列表还没取到：界面上的列表作废
  void dropList() => _listSiteId = null;

  /// 换了来源平台（switchReplay）：选择和界面上的列表都作废
  void sourceChanged() {
    clear();
    dropList();
  }

  /// 最近一次取流（playPart）的序号
  int _seq = 0;

  /// 最近一次取流还没有回答
  bool _busy = false;

  /// 最近一次取流或打开失败
  bool _failed = false;

  /// 开始第 [seq] 次取流（平台 [siteId]），返回发给平台的清晰度请求：
  /// 指定的 [qualityId]，没指定时为这个平台上的选择
  int? begin(int seq, String siteId, {int? qualityId}) {
    _seq = seq;
    _busy = true;
    _failed = false;
    return qualityId ?? requestFor(siteId);
  }

  /// 第 [seq] 次取流有了回答，取流时的平台为 [requestSiteId]、现在的来源平台
  /// 为 [siteId]。不是最近一次、或平台已经换了时返回 false（结果作废）；
  /// 否则记下界面上的列表由这个平台给出
  bool arrived(int seq, String requestSiteId, String siteId) {
    if (seq != _seq) {
      return false;
    }
    _busy = false;
    if (requestSiteId != siteId) {
      return false;
    }
    listedBy(siteId);
    return true;
  }

  /// 第 [seq] 次取流或打开失败
  void failed(int seq) {
    if (seq == _seq) {
      _busy = false;
      _failed = true;
    }
  }

  /// 在清晰度列表里点了 [id]：当前来源平台为 [siteId]，正在播放 [playing]。
  ///
  /// - 列表不是这个平台给的（换平台后还没取到新列表）：不处理，不记下；
  /// - 点的就是正在播放的那一档、且没有在取流、上次没失败：记为选择（之后的
  ///   分P、视频按它请求），不重新取流；之前选的那一档不可用、改播了这一档时
  ///   也是这样；
  /// - 其他（包括正在取别的档时点回亮着的这一档、失败后再点）：记为选择，
  ///   重新取流。
  ReplayQualityTap tap(String siteId, int id, {required int playing}) {
    if (_listSiteId != siteId) {
      return ReplayQualityTap.ignore;
    }
    if (id == playing && !_busy && !_failed) {
      if (requestFor(siteId) == id) {
        return ReplayQualityTap.ignore;
      }
      choose(siteId, id);
      return ReplayQualityTap.keep;
    }
    choose(siteId, id);
    return ReplayQualityTap.reload;
  }
}

/// 点清晰度后要做的事（见 [ReplayQualityChoice.tap]）
enum ReplayQualityTap {
  /// 不处理
  ignore,

  /// 已记下选择，正在播放的就是这一档
  keep,

  /// 已记下选择，按它重新取流
  reload,
}
