import 'package:get/get.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/modules/live_room/player/stream_tuning.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// “Kick 直播加速”的开关：Kick 的直播经本机中转播放（见 core 的 HlsLiveRelay）。
/// 默认开。只存本机，不进备份和同步（见 SyncCompat.localOnlySettingKeys）：各设备的网络不同；
/// 没注册存储时（测试里）用默认值，改动也不保存
class KickRelaySetting {
  KickRelaySetting._();

  static KickRelaySetting? _instance;
  static KickRelaySetting get instance =>
      _instance ??= KickRelaySetting._().._load();

  static const String kKickLiveRelay = "KickLiveRelay";
  static const String kKickSmartDns = "KickSmartDns";
  static const List<String> storageKeys = [kKickLiveRelay, kKickSmartDns];

  final enabled = true.obs;

  /// “Kick 节点优选”：中转下载视频分段时，在几家 DNS 给的节点里用连得最快的
  /// （见 core 的 SmartDns）。默认开，只在走中转时有用
  final smartDns = true.obs;

  static LocalStorageService? get _storage =>
      Get.isRegistered<LocalStorageService>()
          ? LocalStorageService.instance
          : null;

  void _load() {
    enabled.value = _storage?.getValue(kKickLiveRelay, true) ?? true;
    smartDns.value = _storage?.getValue(kKickSmartDns, true) ?? true;
    HlsLiveRelay.smartDns = smartDns.value;
  }

  void set(bool value) {
    enabled.value = value;
    _storage?.setValue(kKickLiveRelay, value);
  }

  /// 马上生效：之后新开的连接照新的来
  void setSmartDns(bool value) {
    smartDns.value = value;
    HlsLiveRelay.smartDns = value;
    _storage?.setValue(kKickSmartDns, value);
  }

  /// 这条线路走不走中转：Kick 自带的实现（没被直播源修正替换）的 HLS 地址，开关开着，
  /// 这次进直播间没有改用原地址（[RelayFallback.bypass]）
  static bool shouldUse({
    required String siteId,
    required String url,
    required bool overridden,
    required bool enabled,
    required bool bypass,
  }) =>
      siteId == Constant.kKick &&
      !overridden &&
      enabled &&
      !bypass &&
      StreamTuning.isHls(url);
}

/// 中转播不稳时改用原地址。
///
/// 走中转的播放连着 [kMaxStrikes] 次要断流重连、中间没有稳定播放过，这次进直播间就改用
/// 原地址；改用原地址以后还是断，说明不是中转的问题，下一次重连再用中转。
class RelayFallback {
  static const int kMaxStrikes = 2;

  int _strikes = 0;
  bool _bypass = false;
  bool _relayed = false;

  /// 这次进直播间先不用中转
  bool get bypass => _bypass;

  /// 打开了播放列表，[relayed] 是这一次走没走中转
  void opened({required bool relayed}) {
    _relayed = relayed;
  }

  /// 要断流重连了。返回 true 表示从这一次起改用原地址（提示一次）
  bool onRecover() {
    if (_relayed) {
      _strikes++;
      if (_strikes >= kMaxStrikes && !_bypass) {
        _bypass = true;
        return true;
      }
      return false;
    }
    if (_bypass) {
      _bypass = false;
      _strikes = 0;
    }
    return false;
  }

  /// 稳定播放了一段时间
  void stable() {
    if (_relayed) {
      _strikes = 0;
    }
  }

  /// 换了直播间或者手动刷新：从头算
  void reset() {
    _strikes = 0;
    _bypass = false;
    _relayed = false;
  }
}
