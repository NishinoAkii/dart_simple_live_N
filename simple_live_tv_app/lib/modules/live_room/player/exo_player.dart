import 'dart:async';

import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/log.dart';

/// 原生的 Media3 ExoPlayer（android/.../ExoLivePlayer.kt），只在安卓上有。
///
/// 一次只播一路；画面用 AndroidView（[viewType]）显示，见 ExoPlayerView
class ExoLivePlayer {
  static const MethodChannel _channel =
      MethodChannel("simple_live_tv/exo_player");
  static const EventChannel _eventChannel =
      EventChannel("simple_live_tv/exo_player_events");

  /// 画面的类型名（MainActivity 里注册）
  static const String viewType = "simple_live_tv/exo_player_view";

  /// 全部共用一个事件流：原生只有一个接收端，各自订阅、取消会互相顶掉
  static final Stream<dynamic> _events =
      _eventChannel.receiveBroadcastStream();

  /// 这些错误说明 ExoPlayer 不支持这个地址的格式，换用 media_kit 播它
  static const Set<String> unsupportedErrors = {
    "ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED",
    "ERROR_CODE_PARSING_MANIFEST_UNSUPPORTED",
    "ERROR_CODE_DECODING_FORMAT_UNSUPPORTED",
    "ERROR_CODE_DECODING_FORMAT_EXCEEDS_CAPABILITIES",
  };

  /// ExoPlayer 能不能打开这个地址：只有 http(s)。YouTube 高清几档的合成地址
  /// （edl://）只有 mpv 认识
  static bool canPlay(String url) {
    var scheme = Uri.tryParse(url)?.scheme.toLowerCase();
    return scheme == "http" || scheme == "https";
  }

  /// 正在用 ExoPlayer 播
  final active = false.obs;
  final playing = false.obs;
  final buffering = false.obs;
  final firstFrame = false.obs;
  final width = 0.obs;
  final height = 0.obs;
  final fps = 0.0.obs;
  final renderedFrames = 0.obs;
  final droppedFrames = 0.obs;

  /// 播放出错（错误码名、说明），每次打开最多一次
  void Function(String code, String message)? onError;

  /// 播完了（直播流断开），每次打开最多一次
  void Function()? onEnded;

  /// 画出了画面，或画面尺寸变了
  void Function(int width, int height)? onVideoSize;

  StreamSubscription? _subscription;

  /// 每次打开、停下加一；原生的事件带着打开时的序号，不是这次的不用
  int _seq = 0;
  bool _used = false;
  bool _errorSent = false;
  bool _endSent = false;

  void _listen() {
    _subscription ??= _events.listen(
      _onEvent,
      onError: (e) => Log.d("ExoPlayer 事件出错：$e"),
    );
  }

  void _reset() {
    playing.value = false;
    buffering.value = false;
    firstFrame.value = false;
    width.value = 0;
    height.value = 0;
    fps.value = 0;
    renderedFrames.value = 0;
    droppedFrames.value = 0;
    _errorSent = false;
    _endSent = false;
  }

  /// 打开 [url]，带上请求头 [headers]（User-Agent、Referer、Cookie 等）。
  /// [hls] 为 HLS，否则按 FLV 等连续的流打开。原生没有 ExoPlayer 时抛出异常
  Future<void> open(
    String url,
    Map<String, String>? headers, {
    required bool hls,
  }) async {
    _listen();
    var seq = ++_seq;
    _reset();
    _used = true;
    active.value = true;
    buffering.value = true;
    await _channel.invokeMethod("open", {
      "url": url,
      "headers": headers ?? const <String, String>{},
      "hls": hls,
      "seq": seq,
    });
  }

  /// 停下（换用 media_kit、换直播间）
  Future<void> stop() async {
    if (!active.value) {
      return;
    }
    _seq++;
    _reset();
    active.value = false;
    try {
      await _channel.invokeMethod("stop");
    } catch (e) {
      Log.d("ExoPlayer 停止失败：$e");
    }
  }

  Future<void> pause() => _call("pause");

  Future<void> play() => _call("play");

  Future<void> _call(String method) async {
    if (!active.value) {
      return;
    }
    try {
      await _channel.invokeMethod(method);
    } catch (e) {
      Log.d("ExoPlayer $method：$e");
    }
  }

  /// 关闭直播间：放掉原生的播放器
  Future<void> release() async {
    await stop();
    await _subscription?.cancel();
    _subscription = null;
    if (!_used) {
      return;
    }
    _used = false;
    try {
      await _channel.invokeMethod("dispose");
    } catch (e) {
      Log.d("ExoPlayer 释放失败：$e");
    }
  }

  void _onEvent(dynamic event) {
    if (event is! Map || !active.value) {
      return;
    }
    var seq = (event["seq"] as num?)?.toInt();
    if (seq != null && seq != _seq) {
      return;
    }
    switch (event["type"]) {
      case "state":
        _onState(event);
        break;
      case "error":
        if (_errorSent) {
          return;
        }
        _errorSent = true;
        var code = event["code"]?.toString() ?? "";
        var message = event["message"]?.toString() ?? "";
        Log.w("ExoPlayer 出错：$code $message");
        onError?.call(code, message);
        break;
      case "ended":
        if (_endSent) {
          return;
        }
        _endSent = true;
        onEnded?.call();
        break;
      case "log":
        Log.d("ExoPlayer：${event["message"]}");
        break;
    }
  }

  void _onState(Map event) {
    playing.value = event["isPlaying"] == true;
    buffering.value = event["isBuffering"] == true;
    renderedFrames.value = (event["renderedFrames"] as num?)?.toInt() ?? 0;
    droppedFrames.value = (event["droppedFrames"] as num?)?.toInt() ?? 0;
    var rate = (event["fps"] as num?)?.toDouble() ?? 0;
    if (rate > 0) {
      fps.value = rate;
    }
    var w = (event["width"] as num?)?.toInt() ?? 0;
    var h = (event["height"] as num?)?.toInt() ?? 0;
    var first = event["firstFrameRendered"] == true;
    var changed = first != firstFrame.value || w != width.value || h != height.value;
    firstFrame.value = first;
    if (w > 0 && h > 0) {
      width.value = w;
      height.value = h;
    }
    if (changed && first && w > 0 && h > 0) {
      onVideoSize?.call(w, h);
    }
  }
}
