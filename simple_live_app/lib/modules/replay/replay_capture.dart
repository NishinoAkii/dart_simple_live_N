import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/capture/capture_controller.dart';
import 'package:simple_live_app/app/capture/capture_meta.dart';
import 'package:simple_live_app/app/capture/stream_recorder.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/services/danmaku_export.dart';
import 'package:simple_live_app/services/obs_bridge/ass_writer.dart';
import 'package:simple_live_app/services/obs_bridge/obs_bridge_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 回放页给截图和录屏的东西
class ReplayCaptureHost implements CaptureHost {
  final ReplayController replay;
  ReplayCaptureHost(this.replay);

  @override
  Player get player => replay.player;

  @override
  CaptureMeta meta() {
    var detail = replay.detail.value;
    var parts = detail?.parts.length ?? 0;
    var position = replay.danmakuPositionMs ~/ 1000;
    var title = ReplayFormat.cleanTitle(detail?.title ?? "");
    return CaptureMeta(
      siteId: replay.sourceSite.id,
      siteName: replay.sourceSite.name,
      roomId: replay.roomId,
      title: parts > 1 ? "$title P${replay.partIndex.value + 1}" : title,
      streamer: detail?.userName ?? "",
      url: replayWebUrl(replay.sourceSite.id, detail?.id ?? ""),
      time: DateTime.now(),
      software: captureSoftware(),
      extra: "{label}：{value}".tf({
        "label": "回放进度".t,
        "value": ReplayFormat.duration(position, withHours: position >= 3600),
      }),
    );
  }

  // 回放页的 Video 没用直播间的“画面尺寸”设置：一直是适应、按视频本身的比例
  @override
  BoxFit get videoFit => BoxFit.contain;

  @override
  double? get videoAspectRatio => null;

  @override
  bool get fullscreen => replay.fullscreenShown;

  @override
  Stream<Object?>? get reopened => replay.player.stream.playlist;

  @override
  Future<CaptureSidecar?> startSidecar(String assPath) async =>
      _ReplaySidecar(replay, assPath)..start();
}

/// 回放的网页地址（知道怎么拼的平台），不知道时为空
String replayWebUrl(String siteId, String id) {
  if (id.isEmpty) {
    return "";
  }
  return "";
}

/// 流录制时同名的弹幕文件：录的这段时间里（回放进度从开始到停下）读到的弹幕，
/// 时间从开始录的位置算起。弹幕是分段读的，换 P 时会清掉，所以录着的时候隔几秒收一次
class _ReplaySidecar implements CaptureSidecar {
  final ReplayController replay;
  final String path;
  _ReplaySidecar(this.replay, this.path);

  late final int _part = replay.partIndex.value;
  late final int _fromMs = replay.danmakuPositionMs;
  int _toMs = 0;
  final Map<String, LiveReplayDanmaku> _items = {};
  Timer? _timer;

  void start() {
    _collect();
    _timer = Timer.periodic(const Duration(seconds: 2), (_) => _collect());
  }

  void _collect() {
    if (replay.partIndex.value != _part) {
      return;
    }
    var now = replay.danmakuPositionMs;
    if (now > _toMs) {
      _toMs = now;
    }
    for (var item in replay.cachedDanmakuBetween(_fromMs, _toMs)) {
      _items["${item.progress}|${item.sender}|${item.content}"] = item;
    }
  }

  @override
  Future<void> stop() async {
    _collect();
    _timer?.cancel();
    var shifted = [
      for (var item in _items.values)
        LiveReplayDanmaku(
          content: item.content,
          progress: item.progress - _fromMs,
          color: item.color,
          mode: item.mode,
          sender: item.sender,
          senderName: item.senderName,
        ),
    ]..sort((a, b) => a.progress.compareTo(b.progress));
    var detail = replay.detail.value;
    var content = AssDanmakuWriter.build(
      exportAssOptions(ObsBridgeService.danmakuConfig()),
      replayExportComments(shifted),
      title: "SimpleLive 弹幕 - {title}".tf({"title": detail?.title ?? ""}),
      notes: [
        "时间轴：0 秒为开始录制时的回放进度 {from}".tf({
          "from": ReplayFormat.duration(_fromMs ~/ 1000),
        }),
        "弹幕：{commentsCount} 条".tf({"commentsCount": shifted.length}),
      ],
    );
    await File(path).writeAsBytes(utf8.encode("﻿$content"), flush: true);
  }
}
