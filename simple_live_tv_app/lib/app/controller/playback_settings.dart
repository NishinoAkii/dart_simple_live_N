import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// 电视端补上的播放设置：播放器高级设置、追帧加速、音量增强、视频信息、使用 HTTPS 链接。
///
/// 键名、默认值和手机版相同（备份、同步时对得上）。
/// 没注册存储时（测试里）用默认值，改动也不保存
class PlaybackSettings {
  PlaybackSettings._();

  static PlaybackSettings? _instance;
  static PlaybackSettings get instance =>
      _instance ??= PlaybackSettings._()..load();

  @visibleForTesting
  static set instance(PlaybackSettings? value) => _instance = value;

  @visibleForTesting
  factory PlaybackSettings.forTest() => PlaybackSettings._();

  /// 安卓上可选的视频输出驱动（--vo）。mediacodec_embed 要配合 hwdec=mediacodec
  static const Map<String, String> videoOutputDrivers = {
    "gpu": "gpu",
    "gpu-next": "gpu-next",
    "mediacodec_embed": "mediacodec_embed",
  };

  /// 安卓上可选的音频输出驱动（--ao）
  static const Map<String, String> audioOutputDrivers = {
    "audiotrack": "audiotrack",
    "opensles": "opensles",
    "aaudio": "aaudio",
  };

  /// 安卓上可选的硬件解码器（--hwdec），no 是软件解码
  static const Map<String, String> hardwareDecoders = {
    "auto-safe": "auto-safe",
    "auto": "auto",
    "auto-copy": "auto-copy",
    "mediacodec": "mediacodec",
    "mediacodec-copy": "mediacodec-copy",
    "no": "no",
  };

  /// 自定义输出驱动与硬件加速（关闭时照“硬件解码”“兼容模式”两个开关）
  final customPlayerOutput = false.obs;
  final videoOutputDriver = "gpu".obs;
  final videoHardwareDecoder = "auto-safe".obs;
  final audioOutputDriver = "audiotrack".obs;

  /// 追帧加速：开关、最高倍速、目标缓冲（秒）
  final liveCatchUp = false.obs;
  final liveCatchUpMaxRate = 1.5.obs;
  final liveCatchUpTarget = 2.0.obs;

  /// 音量增强（%），100 是关闭
  final volumeBoost = 100.obs;

  /// 画面左上角显示视频信息
  final playerVideoStats = false.obs;

  /// 把 http 链接换成 https
  final playerForceHttps = false.obs;

  LocalStorageService? get _storage => Get.isRegistered<LocalStorageService>()
      ? LocalStorageService.instance
      : null;

  void load() {
    var storage = _storage;
    if (storage == null) {
      return;
    }
    customPlayerOutput.value =
        storage.getValue(LocalStorageService.kCustomPlayerOutput, false);
    videoOutputDriver.value =
        storage.getValue(LocalStorageService.kVideoOutputDriver, "gpu");
    videoHardwareDecoder.value = storage.getValue(
        LocalStorageService.kVideoHardwareDecoder, "auto-safe");
    audioOutputDriver.value =
        storage.getValue(LocalStorageService.kAudioOutputDriver, "audiotrack");
    liveCatchUp.value =
        storage.getValue(LocalStorageService.kLiveCatchUp, false);
    liveCatchUpMaxRate.value =
        storage.getValue(LocalStorageService.kLiveCatchUpMaxRate, 1.5);
    liveCatchUpTarget.value =
        storage.getValue(LocalStorageService.kLiveCatchUpTarget, 2.0);
    volumeBoost.value =
        storage.getValue(LocalStorageService.kPlayerVolumeBoost, 100);
    playerVideoStats.value =
        storage.getValue(LocalStorageService.kPlayerVideoStats, false);
    playerForceHttps.value =
        storage.getValue(LocalStorageService.kPlayerForceHttps, false);
  }

  void _save(String key, Object value) {
    _storage?.setValue(key, value);
  }

  void setCustomPlayerOutput(bool e) {
    customPlayerOutput.value = e;
    _save(LocalStorageService.kCustomPlayerOutput, e);
  }

  void setVideoOutputDriver(String e) {
    videoOutputDriver.value = e;
    _save(LocalStorageService.kVideoOutputDriver, e);
  }

  void setVideoHardwareDecoder(String e) {
    videoHardwareDecoder.value = e;
    _save(LocalStorageService.kVideoHardwareDecoder, e);
  }

  void setAudioOutputDriver(String e) {
    audioOutputDriver.value = e;
    _save(LocalStorageService.kAudioOutputDriver, e);
  }

  void setLiveCatchUp(bool e) {
    liveCatchUp.value = e;
    _save(LocalStorageService.kLiveCatchUp, e);
  }

  /// 1.01 ~ 2.00，按 0.01 取整（同手机版）
  void setLiveCatchUpMaxRate(double e) {
    var value = (e.clamp(1.01, 2.0) * 100).round() / 100;
    liveCatchUpMaxRate.value = value;
    _save(LocalStorageService.kLiveCatchUpMaxRate, value);
  }

  /// 0.5 ~ 10 秒，按 0.1 取整（同手机版）
  void setLiveCatchUpTarget(double e) {
    var value = (e.clamp(0.5, 10.0) * 10).round() / 10;
    liveCatchUpTarget.value = value;
    _save(LocalStorageService.kLiveCatchUpTarget, value);
  }

  void setVolumeBoost(int e) {
    volumeBoost.value = e;
    _save(LocalStorageService.kPlayerVolumeBoost, e);
  }

  void setPlayerVideoStats(bool e) {
    playerVideoStats.value = e;
    _save(LocalStorageService.kPlayerVideoStats, e);
  }

  void setPlayerForceHttps(bool e) {
    playerForceHttps.value = e;
    _save(LocalStorageService.kPlayerForceHttps, e);
  }

  /// 打开“自定义输出驱动与硬件加速”时交给 VideoController 的 vo、hwdec
  VideoControllerConfiguration customVideoConfiguration() =>
      VideoControllerConfiguration(
        vo: videoOutputDriver.value,
        hwdec: videoHardwareDecoder.value,
      );

  /// 画面直接交给系统解码器显示（vo=mediacodec_embed）：这时不能改成软件解码。
  /// [compatMode] 是“兼容模式”开关（没开自定义时它决定用不用 mediacodec_embed）
  bool embedOutput({required bool compatMode}) => customPlayerOutput.value
      ? videoOutputDriver.value == "mediacodec_embed"
      : compatMode;

  /// 一开始就是软件解码。[hardwareDecode] 是“硬件解码”开关
  bool softwareFromStart({
    required bool compatMode,
    required bool hardwareDecode,
  }) =>
      customPlayerOutput.value
          ? videoHardwareDecoder.value == "no"
          : !compatMode && !hardwareDecode;

  /// 在 [items] 里找 [value]，找不到时用最接近的一项（列表里选不到的值，
  /// 如同步来的 1.37 倍，左右键切换时不出错）
  static double nearest(Iterable<double> items, double value) {
    var best = items.first;
    for (var e in items) {
      if ((e - value).abs() < (best - value).abs()) {
        best = e;
      }
    }
    return best;
  }
}
