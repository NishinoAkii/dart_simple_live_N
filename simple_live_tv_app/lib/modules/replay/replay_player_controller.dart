import 'dart:async';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/danmaku_dedupe.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/name_color.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_tv_app/modules/replay/replay_dedupe.dart';
import 'package:simple_live_tv_app/modules/replay/replay_sync.dart';
import 'package:simple_live_tv_app/services/chat_users/room_user_blocks.dart';
import 'package:simple_live_tv_app/services/danmaku_emotes.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 回放播放页：取流、播放、按播放进度把聊天回放放成弹幕。
/// 播放器设置（硬件解码、兼容模式、音量增强）与直播间相同（[PlayerMixin]）
class ReplayPlayerController extends GetxController with PlayerMixin {
  ReplayPlayerController({
    required this.site,
    required this.roomId,
    required this.item,
  });

  final Site site;
  final String roomId;
  final LiveReplayItem item;

  LiveReplaySite get replaySite => site.liveSite as LiveReplaySite;

  /// 页面上接收按键的焦点
  final focusNode = FocusNode();

  final detail = Rxn<LiveReplayDetail>();
  final partIndex = 0.obs;
  final loading = true.obs;
  final errorMsg = "".obs;
  final qualities = <LiveReplayQuality>[].obs;
  final quality = 0.obs;
  final rate = 1.0.obs;
  late final showDanmaku = AppSettingsController.instance.danmuEnable.value.obs;

  final playing = false.obs;
  final buffering = false.obs;
  final position = Duration.zero.obs;
  final duration = Duration.zero.obs;

  /// 底部信息栏（标题、进度）
  final overlay = true.obs;

  /// 快进快退还没跳过去的目标（毫秒）
  final seekTarget = RxnInt();

  static const rates = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0];

  List<String> _urls = const [];
  int _urlIndex = 0;
  Map<String, String> _headers = const {};

  /// 每次打开加一：等待中又换了清晰度、分段时，旧的结果不用
  int _openToken = 0;

  late final userBlocks = RoomUserBlocks(
    siteId: () => site.id,
    roomId: () => roomId,
    roomLabel: () => detail.value?.userName ?? item.userName,
  );

  late final ReplayChatSync chat = ReplayChatSync(
    segmentMs: replaySite.replayDanmakuSegmentMs,
    load: _loadSegment,
    keep: (e) => !_shielded(e.content) && !userBlocks.dropsReplay(e),
    onError: (e) => Log.w("回放聊天读取失败：$e"),
  );

  late final ReplayDanmakuDedupe _dedupe = ReplayDanmakuDedupe(
    options: () => DanmakuSettings.instance.danmakuDedupeOptions,
    siteId: () => site.id,
  );

  final seekKeys = ReplaySeekKeys();
  Timer? _seekTimer;
  Timer? _overlayTimer;
  Timer? _ticker;
  final List<StreamSubscription> _subscriptions = [];

  DanmakuController? danmakuController;

  /// 清屏时加一：还在等表情图片的弹幕不再上屏
  int _screenGeneration = 0;

  DanmakuOption get danmakuOption => DanmakuOption(
        fontSize: AppSettingsController.instance.danmuSize.value.w,
        area: AppSettingsController.instance.danmuArea.value,
        duration: AppSettingsController.instance.danmuSpeed.value.toInt(),
        opacity: AppSettingsController.instance.danmuOpacity.value,
        fontWeight: DanmakuSettings.instance.danmakuFontWeight,
      );

  @override
  void onInit() {
    super.onInit();
    WakelockPlus.enable();
    _subscriptions.addAll([
      player.stream.playing.listen((e) {
        playing.value = e;
        _safe(() {
          if (e) {
            danmakuController?.resume();
          } else {
            danmakuController?.pause();
          }
        });
        if (!e) {
          showOverlay();
        }
      }),
      player.stream.buffering.listen((e) => buffering.value = e),
      player.stream.position.listen((e) => position.value = e),
      player.stream.duration.listen((e) {
        duration.value = e;
        if (e > Duration.zero) {
          chat.durationMs = e.inMilliseconds;
        }
      }),
      player.stream.error.listen(_onPlayerError),
    ]);
    _ticker = Timer.periodic(
      const Duration(milliseconds: 250),
      (_) => _danmakuTick(),
    );
    _start();
  }

  Future<void> _start() async {
    try {
      await initializePlayer();
    } catch (e) {
      Log.logPrint(e);
    }
    await load();
  }

  /// 读取详情并播放（出错后按 OK 重试也走这里）
  Future<void> load() async {
    var token = ++_openToken;
    loading.value = true;
    errorMsg.value = "";
    try {
      var source = replaySite;
      // Kick 的回放详情在频道的回放列表里找：告知所属频道
      if (source is KickSite) {
        source.setReplayChannel(item.id, roomId);
      }
      var d = await source.getReplayDetail(replayId: item.id);
      if (token != _openToken || isClosed) {
        return;
      }
      if (d.parts.isEmpty) {
        throw CoreError("这个回放暂时无法播放".t);
      }
      detail.value = d;
      var index = partIndex.value.clamp(0, d.parts.length - 1);
      await _openPart(index, token: token);
    } catch (e, s) {
      if (token != _openToken || isClosed) {
        return;
      }
      Log.e("回放打开失败：$e", s);
      errorMsg.value = errorText(e);
    } finally {
      if (token == _openToken) {
        loading.value = false;
      }
    }
  }

  static String errorText(Object e) {
    if (e is CoreError) {
      return e.toString().isEmpty ? "这个回放暂时无法播放".t : e.toString();
    }
    return "这个回放暂时无法播放".t;
  }

  /// 打开第 [index] 段，从 [startMs] 开始；[qualityId] 为空时用平台默认
  Future<void> _openPart(
    int index, {
    required int token,
    int startMs = 0,
    int? qualityId,
  }) async {
    var d = detail.value!;
    var part = d.parts[index];
    var info = await replaySite.getReplayPlayInfo(
      detail: d,
      part: part,
      qualityId: qualityId,
    );
    if (token != _openToken || isClosed) {
      return;
    }
    if (partIndex.value != index) {
      partIndex.value = index;
      chat.reset();
    }
    chat.durationMs = part.duration * 1000;
    qualities.assignAll(info.qualities);
    quality.value = info.quality;
    if (info.notice.isNotEmpty) {
      SmartDialog.showToast(info.notice);
    }
    _urls = info.urls;
    _urlIndex = 0;
    _headers = info.headers;
    await _openUrl(startMs);
  }

  Future<void> _openUrl(int startMs) async {
    clearScreen();
    chat.seekTo(startMs);
    await player.open(
      Media(
        _urls[_urlIndex],
        httpHeaders: _headers,
        start: startMs > 0 ? Duration(milliseconds: startMs) : null,
      ),
    );
    if (rate.value != 1.0) {
      await player.setRate(rate.value);
    }
  }

  /// 打不开时依次改用备用地址
  void _onPlayerError(String message) {
    Log.w("回放播放出错：$message");
    if (isClosed || detail.value == null || _urls.isEmpty) {
      return;
    }
    // 已经播起来了的偶尔出错由播放器自己处理
    if (player.state.duration > Duration.zero) {
      return;
    }
    if (_urlIndex + 1 < _urls.length) {
      _urlIndex++;
      _openUrl(position.value.inMilliseconds);
      return;
    }
    errorMsg.value = "播放失败".t;
  }

  /// 换清晰度：从当前位置接着播
  Future<void> setQuality(int id) async {
    if (detail.value == null || id == quality.value) {
      return;
    }
    var token = ++_openToken;
    var at = position.value.inMilliseconds;
    loading.value = true;
    try {
      await _openPart(partIndex.value, token: token, startMs: at, qualityId: id);
    } catch (e) {
      if (token == _openToken && !isClosed) {
        SmartDialog.showToast(errorText(e));
      }
    } finally {
      if (token == _openToken) {
        loading.value = false;
      }
    }
  }

  /// 换分段：从头播
  Future<void> setPart(int index) async {
    var d = detail.value;
    if (d == null ||
        index == partIndex.value ||
        index < 0 ||
        index >= d.parts.length) {
      return;
    }
    var token = ++_openToken;
    loading.value = true;
    errorMsg.value = "";
    try {
      await _openPart(index, token: token);
    } catch (e) {
      if (token == _openToken && !isClosed) {
        errorMsg.value = errorText(e);
      }
    } finally {
      if (token == _openToken) {
        loading.value = false;
      }
    }
  }

  void setRate(double value) {
    rate.value = value;
    player.setRate(value);
  }

  void setShowDanmaku(bool value) {
    showDanmaku.value = value;
    if (!value) {
      clearScreen();
    }
  }

  void togglePlay() {
    if (player.state.duration <= Duration.zero) {
      return;
    }
    player.playOrPause();
    showOverlay();
  }

  /// 左右键按下或按住
  void pressSeek({required bool forward, required bool repeat}) {
    var total = player.state.duration.inMilliseconds;
    if (total <= 0) {
      return;
    }
    seekTarget.value = seekKeys.press(
      forward: forward,
      repeat: repeat,
      position: player.state.position.inMilliseconds,
      duration: total,
    );
    showOverlay();
    // 停下 0.4 秒也跳过去（有的遥控器没有松开事件）
    _seekTimer?.cancel();
    _seekTimer = Timer(const Duration(milliseconds: 400), commitSeek);
  }

  /// 松开左右键：跳到目标位置
  void commitSeek() {
    _seekTimer?.cancel();
    var target = seekKeys.commit();
    seekTarget.value = null;
    if (target == null) {
      return;
    }
    clearScreen();
    chat.seekTo(target);
    player.seek(Duration(milliseconds: target));
    showOverlay();
  }

  void showOverlay() {
    overlay.value = true;
    _overlayTimer?.cancel();
    _overlayTimer = Timer(const Duration(seconds: 4), () {
      if (player.state.playing && seekTarget.value == null) {
        overlay.value = false;
      }
    });
  }

  void toggleOverlay() {
    if (overlay.value && player.state.playing) {
      _overlayTimer?.cancel();
      overlay.value = false;
    } else {
      showOverlay();
    }
  }

  // ---------------- 弹幕 ----------------

  void attachDanmaku(DanmakuController controller) {
    danmakuController = controller;
    // 弹幕组件在回调时还没准备好，等第一帧之后再暂停
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!player.state.playing) {
        _safe(controller.pause);
      }
    });
  }

  Future<List<LiveReplayDanmaku>> _loadSegment(int index) async {
    var d = detail.value;
    if (d == null || d.parts.isEmpty) {
      return [];
    }
    var part = d.parts[partIndex.value.clamp(0, d.parts.length - 1)];
    return replaySite.getReplayDanmaku(
      detail: d,
      part: part,
      segmentIndex: index,
    );
  }

  final Map<String, Pattern?> _patterns = {};

  /// 关键词屏蔽（“/…/”写法按正则），与直播间相同
  bool _shielded(String text) {
    for (var keyword in AppSettingsController.instance.shieldList) {
      var pattern = _patterns.putIfAbsent(keyword, () {
        if (!Utils.isRegexFormat(keyword)) {
          return keyword;
        }
        try {
          return RegExp(Utils.removeRegexFormat(keyword));
        } catch (_) {
          return null;
        }
      });
      if (pattern != null && text.contains(pattern)) {
        return true;
      }
    }
    return false;
  }

  void _danmakuTick() {
    if (detail.value == null || player.state.duration <= Duration.zero) {
      return;
    }
    var result = chat.tick(
      player.state.position.inMilliseconds,
      playing: player.state.playing && seekTarget.value == null,
    );
    if (result.cleared) {
      clearScreen();
      return;
    }
    for (var item in result.items) {
      _emit(item);
    }
  }

  void clearScreen() {
    _screenGeneration++;
    _safe(() => danmakuController?.clear());
    _dedupe.clear();
  }

  void _emit(LiveReplayDanmaku item) {
    if (!showDanmaku.value || danmakuController == null) {
      return;
    }
    if (_dedupe.check(item) != DanmakuRepeat.none) {
      return;
    }
    // 关掉“彩色弹幕”时全部为白色；名字颜色太暗的提亮
    var color = DanmakuSettings.instance.danmuColorful.value
        ? readableColor(Color(0xff000000 | item.color), dark: true)
        : Colors.white;
    var type = item.mode == 4
        ? DanmakuItemType.bottom
        : item.mode == 5
            ? DanmakuItemType.top
            : DanmakuItemType.scroll;
    var emotes = item.emotes;
    var cache = DanmakuEmotes.instance;
    void add() => _safe(() => danmakuController?.addDanmaku(
          cache.build(item.content, emotes: emotes, color: color, type: type),
        ));
    if (emotes == null ||
        emotes.isEmpty ||
        cache.isReady(item.content, emotes: emotes)) {
      add();
      return;
    }
    var generation = _screenGeneration;
    cache.prepare(item.content, emotes: emotes).then((_) {
      if (!isClosed && showDanmaku.value && generation == _screenGeneration) {
        add();
      }
    });
  }

  /// 弹幕出错不能影响播放
  void _safe(void Function() action) {
    try {
      action();
    } catch (e) {
      Log.logPrint(e);
    }
  }

  @override
  void onClose() {
    _openToken++;
    _ticker?.cancel();
    _seekTimer?.cancel();
    _overlayTimer?.cancel();
    for (var s in _subscriptions) {
      s.cancel();
    }
    chat.reset();
    danmakuController = null;
    focusNode.dispose();
    WakelockPlus.disable();
    player.dispose();
    super.onClose();
  }
}
