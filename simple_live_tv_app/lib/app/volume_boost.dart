import 'package:media_kit/media_kit.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/app/log.dart';

/// 音量增强（同手机版 app/volume_boost.dart 的选项）：播放器音量可以超过 100%。
///
/// 电视的音量由遥控器调系统音量，播放器音量平常是 100%。
/// 这里直接把播放器音量设成选的倍数：系统音量开满还嫌小时用
class VolumeBoost {
  /// 设置里的选项，100 是关闭
  static const options = [100, 150, 200, 300];

  /// 播放器音量（%）：存的不是选项时当关闭
  static int get gain {
    var value = PlaybackSettings.instance.volumeBoost.value;
    return options.contains(value) ? value : 100;
  }

  /// mpv 的 volume-max：默认 130，要放大到 [gain] 时跟着调高
  static int volumeMax(int gain) => gain > 130 ? gain : 130;

  /// 设播放器的 volume-max 和音量（先设上限，否则超过 130% 的音量无效）
  static Future<void> apply(Player player) async {
    try {
      var platform = player.platform;
      if (platform is NativePlayer) {
        var value = gain;
        await platform.setProperty('volume-max', volumeMax(value).toString());
        await player.setVolume(value.toDouble());
      }
    } catch (e) {
      Log.logPrint(e);
    }
  }
}
