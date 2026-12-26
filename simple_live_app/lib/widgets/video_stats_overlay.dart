import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/capture/capture_settings.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/i18n/i18n.dart';

/// 视频信息浮层读取的 mpv 属性及显示格式。
/// mpv 以字符串返回属性值，读不到时为空字符串，统一显示为 [empty]
class VideoStats {
  static const String empty = "-";

  static const List<String> properties = [
    "video-params/w",
    "video-params/h",
    "estimated-vf-fps",
    "container-fps",
    "video-bitrate",
    "audio-bitrate",
    "video-format",
    "video-codec",
    "hwdec-current",
    "file-format",
    "frame-drop-count",
    "decoder-frame-drop-count",
    "demuxer-cache-duration",
    "cache-speed",
  ];

  static double? _number(String? raw) {
    var value = double.tryParse(raw?.trim() ?? "");
    if (value == null || value.isNaN || value.isInfinite) {
      return null;
    }
    return value;
  }

  /// 去掉小数末尾的 0：60.00 → 60，59.90 → 59.9
  static String _trimZeros(String text) {
    if (!text.contains(".")) {
      return text;
    }
    return text.replaceFirst(RegExp(r'\.?0+$'), "");
  }

  /// 1920×1080
  static String resolution(String? width, String? height) {
    var w = _number(width);
    var h = _number(height);
    if (w == null || h == null || w <= 0 || h <= 0) {
      return empty;
    }
    return "${w.round()}×${h.round()}";
  }

  /// 实际输出帧率（estimated-vf-fps），刚开始播放还没有时用容器标称帧率
  static String fps(String? estimated, String? container) {
    var value = _number(estimated);
    if (value == null || value <= 0) {
      value = _number(container);
    }
    if (value == null || value <= 0) {
      return empty;
    }
    return "${_trimZeros(value.toStringAsFixed(2))} fps";
  }

  /// 码率：mpv 给出的是 bit/s
  static String bitrate(String? raw) {
    var value = _number(raw);
    if (value == null || value < 0) {
      return empty;
    }
    if (value < 1000) {
      return "${value.round()} bps";
    }
    var kbps = value / 1000;
    if (kbps.round() < 1000) {
      return "${kbps.round()} kbps";
    }
    return "${(kbps / 1000).toStringAsFixed(2)} Mbps";
  }

  /// 下载速度：mpv 的 cache-speed 单位是 字节/秒
  static String speed(String? raw) {
    var value = _number(raw);
    if (value == null || value < 0) {
      return empty;
    }
    if (value < 1024) {
      return "${value.round()} B/s";
    }
    var kb = value / 1024;
    if (kb < 1024) {
      return "${kb.toStringAsFixed(kb < 10 ? 1 : 0)} KB/s";
    }
    return "${(kb / 1024).toStringAsFixed(2)} MB/s";
  }

  /// 缓冲时长（秒）：10 秒以内保留一位小数
  static String seconds(String? raw) {
    var value = _number(raw);
    if (value == null || value < 0) {
      return empty;
    }
    return value < 10 ? "${value.toStringAsFixed(1)}s" : "${value.round()}s";
  }

  /// 编码与解码器：h264 · d3d11va；hwdec-current 为 no 表示软件解码。
  /// video-format 是简短的编码名，没有时取 video-codec 括号前的部分
  static String codec(String? format, String? codec, String? hwdec) {
    var name = format?.trim() ?? "";
    if (name.isEmpty) {
      name = (codec ?? "").split("(").first.trim();
    }
    var hw = hwdec?.trim() ?? "";
    var decoder = hw.isEmpty
        ? ""
        : hw == "no"
            ? "软解".t
            : hw;
    var parts = [name, decoder].where((e) => e.isNotEmpty);
    return parts.isEmpty ? empty : parts.join(" · ");
  }

  /// 直播流的格式：mpv 的 file-format 是 ffmpeg 的格式名（flv、hls、mov,mp4,…）
  static String format(String? raw) {
    var name = raw?.trim().toLowerCase() ?? "";
    if (name.isEmpty) {
      return empty;
    }
    if (name.contains("hls") || name.contains("applehttp")) {
      return "HLS";
    }
    if (name.contains("mp4") || name.contains("mov")) {
      return "MP4";
    }
    return name.split(",").first.toUpperCase();
  }

  /// 丢帧：输出丢帧 + 解码丢帧
  static String drops(String? output, String? decoder) {
    var a = int.tryParse(output?.trim() ?? "");
    var b = int.tryParse(decoder?.trim() ?? "");
    if (a == null && b == null) {
      return empty;
    }
    return "${(a ?? 0) + (b ?? 0)}";
  }

  /// 各行的编号，设置里“视频信息显示的内容”按它记
  static const List<String> fieldIds = [
    "resolution",
    "fps",
    "videoBitrate",
    "audioBitrate",
    "codec",
    "format",
    "drops",
    "buffer",
    "speed",
  ];

  /// 一行的名称
  static String fieldLabel(String id) => switch (id) {
        "resolution" => "分辨率".t,
        "fps" => "帧率".t,
        "videoBitrate" => "视频码率".t,
        "audioBitrate" => "音频码率".t,
        "codec" => "编解码".t,
        "format" => "格式".t,
        "drops" => "丢帧".t,
        "buffer" => "缓冲".t,
        "speed" => "下载速度".t,
        _ => id,
      };

  /// 浮层上的各行（名称, 值）。[only] 不为空时只要这些行（[fieldIds] 里的编号）
  static List<(String, String)> lines(
    Map<String, String> v, {
    Iterable<String>? only,
  }) {
    var values = <String, String>{
      "resolution": resolution(v["video-params/w"], v["video-params/h"]),
      "fps": fps(v["estimated-vf-fps"], v["container-fps"]),
      "videoBitrate": bitrate(v["video-bitrate"]),
      "audioBitrate": bitrate(v["audio-bitrate"]),
      "codec": codec(v["video-format"], v["video-codec"], v["hwdec-current"]),
      "format": format(v["file-format"]),
      "drops": drops(v["frame-drop-count"], v["decoder-frame-drop-count"]),
      "buffer": seconds(v["demuxer-cache-duration"]),
      "speed": speed(v["cache-speed"]),
    };
    var wanted = only?.toSet() ?? const <String>{};
    return [
      for (var id in fieldIds)
        if (wanted.isEmpty || wanted.contains(id))
          (fieldLabel(id), values[id]!),
    ];
  }
}

/// 播放器左上角的视频信息（帧率、码率等），顶栏的按钮或设置里开关，
/// 显示哪几行在直播间设置里选（CaptureSettings.videoStatsFields）。
/// 只在显示时每秒读取一次；页面被盖住时暂停读取。
/// 不拦截手势（双击浮层隐藏由播放器的手势层按位置判断），位置由外层 Positioned 决定
class VideoStatsOverlay extends StatefulWidget {
  final Player player;
  const VideoStatsOverlay({required this.player, super.key});

  @override
  State<VideoStatsOverlay> createState() => _VideoStatsOverlayState();
}

class _VideoStatsOverlayState extends State<VideoStatsOverlay> {
  static final TextStyle _style = TextStyle(
    fontSize: 11,
    height: 1.25,
    color: Colors.white.withAlpha(230),
    fontFamily: Platform.isWindows
        ? "Consolas"
        : Platform.isIOS || Platform.isMacOS
            ? "Menlo"
            : "monospace",
    fontFamilyFallback: Platform.isWindows
        ? const ["Microsoft YaHei"]
        : Platform.isLinux
            ? AppStyle.linuxCjkFonts
            : null,
    fontFeatures: const [FontFeature.tabularFigures()],
    shadows: const [Shadow(blurRadius: 2)],
  );

  Timer? _timer;
  Worker? _worker;
  bool _tickerEnabled = true;
  bool _reading = false;
  List<(String, String)> _lines = VideoStats.lines(const {});

  bool get _enabled => AppSettingsController.instance.playerVideoStats.value;

  @override
  void initState() {
    super.initState();
    _worker = ever<bool>(
      AppSettingsController.instance.playerVideoStats,
      (_) => _sync(),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _tickerEnabled = TickerMode.valuesOf(context).enabled;
    _sync();
  }

  /// 显示时开始定时读取，隐藏时停止
  void _sync() {
    var active = mounted && _enabled && _tickerEnabled;
    if (active && _timer == null) {
      _read();
      _timer = Timer.periodic(const Duration(seconds: 1), (_) => _read());
    } else if (!active && _timer != null) {
      _timer!.cancel();
      _timer = null;
    }
  }

  Future<String> _property(NativePlayer native, String name) async {
    try {
      return await native.getProperty(name);
    } catch (_) {
      // 播放器已释放或属性不可用
      return "";
    }
  }

  Future<void> _read() async {
    var native = widget.player.platform;
    if (_reading || native is! NativePlayer) {
      return;
    }
    _reading = true;
    try {
      var values = await Future.wait(
        VideoStats.properties.map((e) => _property(native, e)),
      );
      if (!mounted || _timer == null) {
        return;
      }
      setState(() {
        _lines = VideoStats.lines(
          Map.fromIterables(VideoStats.properties, values),
        );
      });
    } finally {
      _reading = false;
    }
  }

  /// 设置里选了的行（没选时全部）
  List<(String, String)> _visibleLines() {
    var wanted = CaptureSettings.instance.videoStatsFields.toSet();
    if (wanted.isEmpty) {
      return _lines;
    }
    var labels = {
      for (var id in VideoStats.fieldIds)
        if (wanted.contains(id)) VideoStats.fieldLabel(id),
    };
    return _lines.where((e) => labels.contains(e.$1)).toList();
  }

  @override
  void dispose() {
    _timer?.cancel();
    _timer = null;
    _worker?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!_enabled) {
        return const SizedBox.shrink();
      }
      return IgnorePointer(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.black.withAlpha(110),
            borderRadius: BorderRadius.circular(4),
          ),
          child: DefaultTextStyle(
            style: _style,
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              children: [
                for (var (label, value) in _visibleLines())
                  TableRow(
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(right: 8),
                        child: Text(label),
                      ),
                      Text(value),
                    ],
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }
}
