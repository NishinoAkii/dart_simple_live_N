// 播放内核：什么时候用 ExoPlayer、ExoPlayer 打得开哪些地址、画面缩放，
// 以及新加的 Twitch、Kick、YouTube 三个平台。
//   flutter test --no-pub test/player_kernel_test.dart
import 'dart:io';
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/live_room/player/exo_player.dart';
import 'package:simple_live_tv_app/modules/live_room/player/exo_player_view.dart';
import 'package:simple_live_tv_app/modules/live_room/player/play_relays.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_kernel.dart';

/// 假的播放器：只记下调用了什么
class _FakePlayer implements Player {
  final calls = <Symbol>[];

  /// 不是 mpv：设网络参数时跳过
  @override
  PlatformPlayer? get platform => null;

  @override
  dynamic noSuchMethod(Invocation invocation) {
    calls.add(invocation.memberName);
    return Future<void>.value();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('用不用 ExoPlayer', () {
    bool wants({
      int kernel = PlayerKernelSetting.auto,
      bool switched = false,
      bool android = true,
      bool playable = true,
    }) =>
        PlayKernel.wantsExo(
          kernel: kernel,
          switched: switched,
          android: android,
          playable: playable,
        );

    test('默认自动：平时用 media_kit，这次运行换用以后用 ExoPlayer', () {
      expect(PlayerKernelSetting.instance.kernel.value, PlayerKernelSetting.auto);
      expect(wants(), isFalse);
      expect(wants(switched: true), isTrue);
    });

    test('手动选的内核照选的来', () {
      expect(wants(kernel: PlayerKernelSetting.exo), isTrue);
      expect(wants(kernel: PlayerKernelSetting.mediaKit), isFalse);
      expect(wants(kernel: PlayerKernelSetting.mediaKit, switched: true),
          isFalse);
    });

    test('不是安卓、ExoPlayer 打不开这一路：用 media_kit', () {
      expect(wants(kernel: PlayerKernelSetting.exo, android: false), isFalse);
      expect(wants(switched: true, playable: false), isFalse);
    });

    test('ExoPlayer 只开 http(s)；YouTube 合成的 edl:// 地址交给 mpv', () {
      expect(ExoLivePlayer.canPlay("https://a.example/live/x.flv?t=1"), isTrue);
      expect(ExoLivePlayer.canPlay("http://127.0.0.1:5000/hlsr/1/index.m3u8"),
          isTrue);
      expect(
        ExoLivePlayer.canPlay(
            "edl://!new_stream;%27%http://127.0.0.1:50/yta/3/v"),
        isFalse,
      );
      expect(ExoLivePlayer.canPlay("rtmp://a.example/live"), isFalse);
      expect(
        ExoLivePlayer.unsupportedErrors,
        contains("ERROR_CODE_PARSING_CONTAINER_UNSUPPORTED"),
      );
    });
  });

  group('打开一路（media_kit）', () {
    PlayKernel create(_FakePlayer player, List<String> log) => PlayKernel(
          player: () => player,
          onError: (e) => log.add("error"),
          onEnded: () => log.add("ended"),
          onVideoSize: (w, h) {},
          toast: log.add,
        );
    const url = "https://a.example/live/x.flv";
    const kickRelay = "http://127.0.0.1:5000/hlsl/abc/index.m3u8";

    test('不该用 ExoPlayer 时不碰播放器，交给 media_kit', () async {
      var player = _FakePlayer();
      var log = <String>[];
      var kernel = create(player, log);
      expect(
        await kernel.openExo(url, siteId: "douyu", stale: () => false),
        isFalse,
      );
      expect(player.calls, isEmpty);
      expect(kernel.usingExo.value, isFalse);
      await kernel.leaveRoom();
      await kernel.dispose();
    });

    test('不走中转的平台照原地址', () async {
      var kernel = create(_FakePlayer(), []);
      expect(await kernel.relayAddress(url, siteId: "douyu"), url);
      expect(await kernel.relayAddress(url, siteId: "kick"), url);
      expect(PlayRelays.isKickRelay(kickRelay), isTrue);
      expect(PlayRelays.isKickRelay(url), isFalse);
    });

    test('走 Kick 中转时连着两轮重连：提示一次；一轮里取两次地址只算一次', () async {
      var log = <String>[];
      var kernel = create(_FakePlayer(), log);
      kernel.mediaKitOpened(kickRelay);
      await kernel.relayAddress(url, siteId: "douyu", reconnect: true);
      await kernel.relayAddress(url, siteId: "douyu", reconnect: true);
      expect(log, isEmpty);
      kernel.mediaKitOpened(kickRelay);
      await kernel.relayAddress(url, siteId: "douyu", reconnect: true);
      expect(log, ["直播加速连续两次未能恢复，本次改用原地址播放"]);
      expect(kernel.relays.kickFallback.bypass, isTrue);
      await kernel.leaveRoom();
      expect(kernel.relays.kickFallback.bypass, isFalse);
    });
  });

  test('B 站的 HLS 线路走本机中转，FLV 和别的平台不走', () {
    expect(PlayRelays.useHlsRelay("bilibili", "https://a.example/x.m3u8?t=1"),
        isTrue);
    expect(PlayRelays.useHlsRelay("bilibili", "https://a.example/x.flv"),
        isFalse);
    expect(PlayRelays.useHlsRelay("huya", "https://a.example/x.m3u8"), isFalse);
  });

  group('ExoPlayer 画面的大小', () {
    const box = Size(1920, 1080);

    test('适应：整个画面放得下，居中', () {
      expect(ExoPlayerView.fitSize(box, 16 / 9, 0), box);
      expect(ExoPlayerView.fitSize(box, 4 / 3, 0), const Size(1440, 1080));
      expect(ExoPlayerView.fitSize(box, 9 / 16, 0).height, 1080);
      // 还不知道画面尺寸时按 16:9
      expect(ExoPlayerView.fitSize(box, null, 0), box);
    });

    test('拉伸、铺满、16:9、4:3', () {
      expect(ExoPlayerView.fitSize(box, 4 / 3, 1), box);
      expect(ExoPlayerView.fitSize(box, 4 / 3, 2), const Size(1920, 1440));
      expect(ExoPlayerView.fitSize(box, 4 / 3, 3), box);
      expect(ExoPlayerView.fitSize(box, 16 / 9, 4), const Size(1440, 1080));
    });
  });

  test('Twitch、Kick、YouTube 三个平台都在，图标文件也在', () {
    expect(Sites.allSites["twitch"]!.liveSite, isA<TwitchSite>());
    expect(Sites.allSites["kick"]!.liveSite, isA<KickSite>());
    expect(Sites.allSites["youtube"]!.liveSite, isA<YouTubeSite>());
    expect(Sites.supportSites.map((e) => e.id), [
      "bilibili",
      "douyu",
      "huya",
      "douyin",
      "twitch",
      "kick",
      "youtube",
    ]);
    for (var site in Sites.supportSites) {
      expect(File(site.logo).existsSync(), isTrue, reason: site.logo);
    }
  });
}
