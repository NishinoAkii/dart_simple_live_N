import 'dart:async';

import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/modules/live_room/catch_up_policy.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_playback.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/player/stream_tuning.dart';
import 'package:simple_live_tv_app/modules/live_room/room_play_flow.dart';

/// 追帧加速（照手机版 live_room_controller.dart 的 _catchUpTick，没有 Kick 中转那部分）：
/// 画面落后时加快播放，卡住加载时恢复正常速度。规则见 [CatchUpPolicy]
mixin LiveCatchUp on PlayerController, RoomPlayFlow, LiveRoomPlayback {
  /// 当前播放倍速（追帧时大于 1）
  var playbackRate = 1.0.obs;
  Timer? _catchUpTimer;
  bool _catchingUp = false;
  bool _catchUpBusy = false;
  DateTime? _catchUpHoldUntil;

  /// 最近 10 秒缓冲的最低值：HLS 按整段到达，当前值会周期性跳高
  final _bufferFloor = BufferFloor();

  /// 当前播放的是按整段到达的流（HLS）。哔哩哔哩的线路有 FLV 也有 HLS，看当前线路
  bool get _playingHls {
    var i = currentLineIndex;
    if (i >= 0 && i < playUrls.length) {
      return StreamTuning.isHls(playUrls[i]);
    }
    return playUrls.any(StreamTuning.isHls);
  }

  void initCatchUp() {
    _catchUpTimer?.cancel();
    _catchUpTimer = Timer.periodic(
      const Duration(milliseconds: 500),
      (_) => _catchUpTick(),
    );
  }

  void disposeCatchUp() {
    _catchUpTimer?.cancel();
  }

  @override
  void onPlaylistOpened() {
    super.onPlaylistOpened();
    _bufferFloor.clear();
  }

  /// 已缓冲但尚未播放的时长（秒），近似表示落后于最新直播画面的时间
  Future<double?> _bufferedAheadSeconds() async {
    try {
      if (player.platform is NativePlayer) {
        var value = await (player.platform as NativePlayer)
            .getProperty('demuxer-cache-duration');
        var seconds = double.tryParse(value);
        if (seconds != null) {
          return seconds;
        }
      }
    } catch (_) {}
    var ahead = player.state.buffer - player.state.position;
    if (ahead.isNegative) {
      return null;
    }
    return ahead.inMilliseconds / 1000;
  }

  Future<void> _setPlaybackRate(double rate) async {
    rate = (rate * 100).round() / 100;
    if ((playbackRate.value - rate).abs() < 0.005) {
      return;
    }
    playbackRate.value = rate;
    try {
      await player.setRate(rate);
    } catch (e) {
      Log.logPrint(e);
    }
  }

  /// 追帧：缓冲比目标多 1 秒以上时开始加速（最多到设置的倍速，步长 0.01），
  /// 追到目标以内恢复 1 倍；出现卡顿加载时立即恢复 1 倍并暂停追帧 5 秒（HLS 15 秒）
  Future<void> _catchUpTick() async {
    if (_catchUpBusy || isClosed) {
      return;
    }
    _catchUpBusy = true;
    try {
      var settings = PlaybackSettings.instance;
      var live = liveStatus.value && !(detail.value?.isRecord ?? false);
      if (!settings.liveCatchUp.value ||
          !live ||
          livePause.paused.value ||
          !player.state.playing) {
        _catchingUp = false;
        _bufferFloor.clear();
        await _setPlaybackRate(1.0);
        return;
      }
      if (player.state.buffering) {
        _catchingUp = false;
        _bufferFloor.clear();
        // HLS 卡顿后要等几段下载完，暂停追帧更久
        _catchUpHoldUntil =
            DateTime.now().add(Duration(seconds: _playingHls ? 15 : 5));
        await _setPlaybackRate(1.0);
        return;
      }
      if (_catchUpHoldUntil != null &&
          DateTime.now().isBefore(_catchUpHoldUntil!)) {
        await _setPlaybackRate(1.0);
        return;
      }
      var ahead = await _bufferedAheadSeconds();
      if (ahead == null) {
        return;
      }
      _bufferFloor.add(ahead);
      var floor = _bufferFloor.floor();
      if (floor == null) {
        // 样本还不够，先按 1 倍播放
        _catchingUp = false;
        await _setPlaybackRate(1.0);
        return;
      }
      var target = CatchUpPolicy.targetFor(
        settings.liveCatchUpTarget.value,
        hls: _playingHls,
      );
      var decision = CatchUpPolicy.decide(
        ahead: floor,
        target: target,
        maxRate: settings.liveCatchUpMaxRate.value,
        catchingUp: _catchingUp,
      );
      _catchingUp = decision.catchingUp;
      await _setPlaybackRate(decision.rate);
    } finally {
      _catchUpBusy = false;
    }
  }
}
