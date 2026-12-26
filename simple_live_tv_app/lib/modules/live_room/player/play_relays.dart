import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/live_room/player/kick_relay.dart';
import 'package:simple_live_tv_app/modules/live_room/player/stream_tuning.dart';

/// 直播间的本机中转（同手机版的直播间控制器）：
/// - B 站的 HLS 线路走 HlsSegmentRelay：长连接、并行下载、多留几段，主播重新推流时重新打开；
/// - Kick 走 HlsLiveRelay（“Kick 直播加速”），播不稳时这次进直播间改用原地址（[RelayFallback]）。
///
/// 两种中转都按原地址登记，同一个地址再登记接着用；没人请求的过一会儿自己停掉。
/// YouTube 的两种中转在 core 的 YouTubeSite 里，取地址时就已经接好
class PlayRelays {
  /// Kick 中转播不稳时这次进直播间改用原地址
  final RelayFallback kickFallback = RelayFallback();

  /// 正在播的这一路 Kick 中转的本机地址；没走中转时为 null
  String? _kickRelayUrl;

  /// B 站的 HLS 线路交给本机中转播放
  static bool useHlsRelay(String siteId, String url) =>
      siteId == Constant.kBiliBili && StreamTuning.isHls(url);

  /// 是不是 Kick 中转的本机地址（电视版只有 Kick 走 HlsLiveRelay）
  static bool isKickRelay(String? url) =>
      url != null && HlsLiveRelay.isRelayUrl(url);

  /// Kick 的直播交给本机中转播放（见 [KickRelaySetting.shouldUse]）。
  /// 装了修正 Kick 的直播源时不走中转（同手机版）
  bool useKickRelay(String siteId, String url) => KickRelaySetting.shouldUse(
        siteId: siteId,
        url: url,
        overridden: Sites.allSites[siteId]?.activeOverride != null,
        enabled: KickRelaySetting.instance.enabled.value,
        bypass: kickFallback.bypass,
      );

  /// 交给播放器的地址：B 站的 HLS 线路、Kick 换成本机中转的地址；别的平台，
  /// 或中转不接（列表取不到、不是支持的格式）时照旧用原地址。
  /// [onRestart] 在 B 站的流换了初始化分段（主播重新推流）时调用
  Future<String> resolve(
    String siteId,
    String url, {
    Map<String, String>? headers,
    void Function()? onRestart,
  }) async {
    if (useHlsRelay(siteId, url)) {
      return await HlsSegmentRelay.instance.register(
        url,
        headers: headers,
        onRestart: onRestart,
      );
    }
    if (useKickRelay(siteId, url)) {
      var local = await HlsLiveRelay.instance.register(url, headers: headers);
      if (local != null) {
        return local;
      }
    }
    return url;
  }

  /// 播放器打开了 [target]（交给它的地址）：上一路 Kick 中转不再用，马上停掉
  void opened(String target) {
    var relay = isKickRelay(target) ? target : null;
    _releaseOld(relay);
    kickFallback.opened(relayed: relay != null);
  }

  void _releaseOld(String? relay) {
    var old = _kickRelayUrl;
    if (old != null && old != relay) {
      HlsLiveRelay.instance.release(old);
    }
    _kickRelayUrl = relay;
  }

  /// 要断流重连了。返回 true 表示从这一次起改用原地址（提示一次）
  bool onRecover() => kickFallback.onRecover();

  /// 稳定播放了一段时间
  void stable() => kickFallback.stable();

  /// 换了直播间或者手动刷新：从头算
  void reset() => kickFallback.reset();

  /// 换直播间、关闭直播间：停掉正在播的 Kick 中转
  void release() => _releaseOld(null);
}
