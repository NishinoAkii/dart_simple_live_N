import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';

/// 视频信息浮层读取的 mpv 属性及显示格式（照手机版 widgets/video_stats_overlay.dart）。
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

  /// 编码与解码器：h264 · mediacodec；hwdec-current 为 no 表示软件解码。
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

  /// CDN 节点：正在播的地址的主机名（本机中转、合成地址没有）
  static String host(String? url) {
    var text = url?.trim() ?? "";
    if (text.isEmpty || text.startsWith("edl://")) {
      return empty;
    }
    var host = Uri.tryParse(text)?.host ?? "";
    if (host.isEmpty || host == "127.0.0.1") {
      return empty;
    }
    return host;
  }

  /// 各行的编号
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
        "host" => "节点".t,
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

/// 播放器左上角的视频信息（帧率、码率、丢帧、节点等），在设置或直播间菜单里开关。
/// 只在显示时每秒读取一次
class VideoStatsOverlay extends StatefulWidget {
  final Player player;

  /// 正在播的地址（显示 CDN 节点）
  final String? Function() address;
  const VideoStatsOverlay({
    required this.player,
    required this.address,
    super.key,
  });

  @override
  State<VideoStatsOverlay> createState() => _VideoStatsOverlayState();
}

class _VideoStatsOverlayState extends State<VideoStatsOverlay> {
  Timer? _timer;
  Worker? _worker;
  bool _reading = false;
  List<(String, String)> _lines = VideoStats.lines(const {});

  bool get _enabled => PlaybackSettings.instance.playerVideoStats.value;

  @override
  void initState() {
    super.initState();
    _worker = ever<bool>(
      PlaybackSettings.instance.playerVideoStats,
      (_) => _sync(),
    );
    _sync();
  }

  /// 显示时开始定时读取，隐藏时停止
  void _sync() {
    var active = mounted && _enabled;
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
        _lines = [
          ...VideoStats.lines(
            Map.fromIterables(VideoStats.properties, values),
          ),
          (VideoStats.fieldLabel("host"), VideoStats.host(widget.address())),
        ];
      });
    } finally {
      _reading = false;
    }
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
          padding: EdgeInsets.symmetric(horizontal: 16.w, vertical: 12.w),
          decoration: BoxDecoration(
            color: Colors.black.withAlpha(140),
            borderRadius: BorderRadius.circular(8.w),
          ),
          child: DefaultTextStyle(
            style: TextStyle(
              fontSize: 22.w,
              height: 1.3,
              color: Colors.white.withAlpha(230),
              fontFamily: "monospace",
              fontFeatures: const [FontFeature.tabularFigures()],
              shadows: const [Shadow(blurRadius: 2)],
            ),
            child: Table(
              defaultColumnWidth: const IntrinsicColumnWidth(),
              children: [
                for (var (label, value) in _lines)
                  TableRow(
                    children: [
                      Padding(
                        padding: EdgeInsets.only(right: 16.w),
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
