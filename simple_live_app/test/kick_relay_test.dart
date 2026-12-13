import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/player/kick_relay.dart';
import 'package:simple_live_app/modules/live_room/player/stream_tuning.dart';
import 'package:simple_live_app/services/sync_compat.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// Kick 直播加速：哪些线路走本机中转、播不稳时改用原地址、开关
void main() {
  const hls = "https://a.playlist.live-video.net/v1/playlist/x.m3u8?token=1";

  group('哪些线路走中转', () {
    bool use({
      String siteId = Constant.kKick,
      String url = hls,
      bool overridden = false,
      bool enabled = true,
      bool bypass = false,
    }) =>
        KickRelaySetting.shouldUse(
          siteId: siteId,
          url: url,
          overridden: overridden,
          enabled: enabled,
          bypass: bypass,
        );

    test('Kick 的 HLS 地址走中转', () {
      expect(use(), isTrue);
    });

    test('别的平台、不是 HLS 的地址不走', () {
      expect(use(siteId: Constant.kTwitch), isFalse);
      expect(use(siteId: Constant.kBiliBili), isFalse);
      expect(use(url: "https://a.example/live/1.flv"), isFalse);
    });

    test('被直播源修正替换、开关关着、这次已改用原地址：不走', () {
      expect(use(overridden: true), isFalse);
      expect(use(enabled: false), isFalse);
      expect(use(bypass: true), isFalse);
    });
  });

  group('播不稳时改用原地址', () {
    late RelayFallback fallback;
    setUp(() => fallback = RelayFallback());

    test('连着两次重连：从第二次起改用原地址，只提示一次', () {
      fallback.opened(relayed: true);
      expect(fallback.onRecover(), isFalse);
      expect(fallback.bypass, isFalse);
      fallback.opened(relayed: true);
      expect(fallback.onRecover(), isTrue);
      expect(fallback.bypass, isTrue);
    });

    test('中间稳定播放过：重新算', () {
      fallback.opened(relayed: true);
      expect(fallback.onRecover(), isFalse);
      fallback.opened(relayed: true);
      fallback.stable();
      expect(fallback.onRecover(), isFalse);
      expect(fallback.bypass, isFalse);
    });

    test('用原地址稳定播放：这次进直播间一直用原地址', () {
      fallback
        ..opened(relayed: true)
        ..onRecover()
        ..opened(relayed: true)
        ..onRecover()
        ..opened(relayed: false)
        ..stable();
      expect(fallback.bypass, isTrue);
    });

    test('原地址也断：不是中转的问题，下一次重连再用中转', () {
      fallback
        ..opened(relayed: true)
        ..onRecover()
        ..opened(relayed: true)
        ..onRecover()
        ..opened(relayed: false);
      expect(fallback.onRecover(), isFalse);
      expect(fallback.bypass, isFalse);
      // 重新算：再连着两次则改用原地址
      fallback.opened(relayed: true);
      expect(fallback.onRecover(), isFalse);
      expect(fallback.bypass, isFalse);
    });

    test('没走中转（中转没接、开关关着）时的重连不算', () {
      fallback.opened(relayed: false);
      expect(fallback.onRecover(), isFalse);
      expect(fallback.onRecover(), isFalse);
      expect(fallback.bypass, isFalse);
    });

    test('换直播间、手动刷新：从头算', () {
      fallback
        ..opened(relayed: true)
        ..onRecover()
        ..opened(relayed: true)
        ..onRecover()
        ..reset();
      expect(fallback.bypass, isFalse);
      fallback.opened(relayed: true);
      expect(fallback.onRecover(), isFalse);
    });
  });

  test('开关默认开，只存本机，不进备份和同步', () {
    expect(KickRelaySetting.instance.enabled.value, isTrue);
    const key = KickRelaySetting.kKickLiveRelay;
    expect(SyncCompat.isLocalOnlySetting(key), isTrue);
    expect(SyncCompat.upstreamSettings({key: false}), isEmpty);
    expect(SyncCompat.extSettings({key: false}), isEmpty);
    expect(
      SyncCompat.mergeRestoredSettings({key: false}, {key: true}, {key: true}),
      {key: false},
    );
  });

  test('节点优选默认开，改了马上告诉中转，只存本机', () {
    var setting = KickRelaySetting.instance;
    expect(setting.smartDns.value, isTrue);
    expect(HlsLiveRelay.smartDns, isTrue);
    setting.setSmartDns(false);
    expect(HlsLiveRelay.smartDns, isFalse);
    setting.setSmartDns(true);
    expect(HlsLiveRelay.smartDns, isTrue);
    const key = KickRelaySetting.kKickSmartDns;
    expect(SyncCompat.isLocalOnlySetting(key), isTrue);
    expect(SyncCompat.upstreamSettings({key: false}), isEmpty);
    expect(SyncCompat.extSettings({key: false}), isEmpty);
  });

  test('卡住时看下载速度：中转还在从上游下载也算数据在进来', () {
    const speed = LiveRoomController.relayAwareSpeed;
    expect(speed(0, 500000), 500000);
    expect(speed(null, 500000), 500000);
    expect(speed(800000, 500000), 800000);
    // 没走中转：照播放器的
    expect(speed(1200, null), 1200);
    expect(speed(null, null), isNull);
    expect(
      LiveRoomController.keepWaitingForSlowNetwork(
        speed(0, 500000),
        const Duration(seconds: 20),
      ),
      isTrue,
    );
  });

  test('中转的本机地址按 HLS 设网络参数，不换成 https，没有节点名', () {
    const local = "http://127.0.0.1:50000/hlsl/0123456789abcdef/index.m3u8";
    expect(StreamTuning.isHls(local), isTrue);
    expect(StreamTuning.isSegmented(local), isTrue);
    expect(StreamTuning.forceHttps(local), local);
    expect(StreamTuning.lineNode(local), "");
  });
}
