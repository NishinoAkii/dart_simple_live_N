// 什么时候自动换用 ExoPlayer：没画面、持续解码出错、反复卡住、大量丢帧。
//   flutter test --no-pub test/exo_fallback_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/modules/live_room/player/exo_fallback.dart';

void main() {
  late DateTime now;
  late ExoFallback fallback;
  late List<ExoFallbackReason> switched;

  void wait(Duration d) => now = now.add(d);

  setUp(() {
    now = DateTime(2026, 12, 26, 20);
    switched = [];
    fallback = ExoFallback(clock: () => now, onSwitch: switched.add);
  });

  /// 正常播放 [seconds] 秒：每秒报一次播放时间
  ExoFallbackReason? play(int seconds, {Duration? from}) {
    var position = from ?? Duration.zero;
    ExoFallbackReason? result;
    for (var i = 0; i <= seconds; i++) {
      result ??= fallback.reportProgress(position + Duration(seconds: i));
      if (i < seconds) {
        wait(const Duration(seconds: 1));
      }
    }
    return result;
  }

  /// 打开一路有视频轨的流，播出画面
  void openWithPicture() {
    fallback.reportOpened();
    fallback.reportVideoTrack(true);
    fallback.reportVideoSize(1920, 1080);
  }

  /// 缓冲 [d] 后恢复
  ExoFallbackReason? stall(Duration d) {
    fallback.reportBuffering(true);
    wait(d);
    return fallback.reportBuffering(false);
  }

  group('没画面', () {
    test('有视频轨、播放时间走了 10 秒还没有画面：换用', () {
      fallback.reportOpened();
      fallback.reportVideoTrack(true);
      expect(play(9), isNull);
      expect(fallback.reportProgress(const Duration(seconds: 10)),
          ExoFallbackReason.noPicture);
      expect(switched, [ExoFallbackReason.noPicture]);
    });

    test('有画面、只有声音的流、只有声音的一档：不换', () {
      openWithPicture();
      expect(play(30), isNull);

      fallback.reportOpened();
      fallback.reportVideoTrack(false);
      expect(play(30), isNull);

      fallback.reportOpened(audioOnly: true);
      fallback.reportVideoTrack(true);
      expect(play(30), isNull);
      expect(switched, isEmpty);
    });

    test('日志说视频输出打不开：4 秒就换用', () {
      fallback.reportOpened();
      fallback.reportVideoTrack(true);
      fallback.reportDecodeError(videoFailed: true);
      expect(play(3), isNull);
      expect(fallback.reportProgress(const Duration(seconds: 4)),
          ExoFallbackReason.noPicture);
    });

    test('缓冲时、播放时间跳着走（重新打开、追帧）不算', () {
      fallback.reportOpened();
      fallback.reportVideoTrack(true);
      expect(play(5), isNull);
      fallback.reportBuffering(true);
      for (var i = 0; i < 30; i++) {
        wait(const Duration(seconds: 1));
        expect(fallback.reportProgress(Duration(seconds: 5 + i)), isNull);
      }
      fallback.reportBuffering(false);
      // 一下跳了 60 秒
      expect(fallback.reportProgress(const Duration(seconds: 95)), isNull);
      expect(play(4, from: const Duration(seconds: 95)), isNull);
      expect(fallback.reportProgress(const Duration(seconds: 100)),
          ExoFallbackReason.noPicture);
    });

    test('重新打开后从头算', () {
      fallback.reportOpened();
      fallback.reportVideoTrack(true);
      expect(play(8), isNull);
      fallback.reportOpened();
      fallback.reportVideoTrack(true);
      expect(play(9), isNull);
      expect(switched, isEmpty);
    });

    test('画面看门狗放弃了：马上换用；只有声音的一档不算', () {
      fallback.reportOpened(audioOnly: true);
      expect(fallback.reportPictureGiveUp(), isNull);
      fallback.reportOpened();
      expect(fallback.reportPictureGiveUp(), ExoFallbackReason.noPicture);
      expect(switched, [ExoFallbackReason.noPicture]);
    });
  });

  group('解码出错', () {
    /// [count] 个不同的秒各报一条
    ExoFallbackReason? errors(int count) {
      ExoFallbackReason? result;
      for (var i = 0; i < count; i++) {
        result ??= fallback.reportDecodeError();
        wait(const Duration(seconds: 2));
      }
      return result;
    }

    test('一分钟里 12 个不同的秒报错：换用；11 个不换', () {
      openWithPicture();
      wait(ExoFallback.settle);
      expect(errors(11), isNull);
      expect(fallback.reportDecodeError(), ExoFallbackReason.decodeErrors);
    });

    test('同一秒里报很多条只算一次', () {
      openWithPicture();
      wait(ExoFallback.settle);
      for (var i = 0; i < 50; i++) {
        expect(fallback.reportDecodeError(), isNull);
      }
    });

    test('刚打开 5 秒内的不算', () {
      openWithPicture();
      for (var i = 0; i < 4; i++) {
        for (var j = 0; j < 5; j++) {
          expect(fallback.reportDecodeError(), isNull);
        }
        wait(const Duration(seconds: 1));
      }
      wait(const Duration(seconds: 1));
      expect(errors(11), isNull);
    });

    test('重新打开、换线路后接着算；超过一分钟的不算', () {
      openWithPicture();
      wait(ExoFallback.settle);
      expect(errors(6), isNull);
      openWithPicture();
      wait(ExoFallback.settle);
      expect(errors(5), isNull);
      expect(fallback.reportDecodeError(), ExoFallbackReason.decodeErrors);

      fallback.resetRoom();
      switched.clear();
      openWithPicture();
      wait(ExoFallback.settle);
      expect(errors(6), isNull);
      wait(const Duration(seconds: 61));
      expect(errors(11), isNull);
    });

    test('认得出视频解码错误和视频输出打不开', () {
      expect(ExoFallback.isDecodeError("ffmpeg/video", "error", "h264: x"),
          isTrue);
      expect(ExoFallback.isDecodeError("vd", "warn", "Error while decoding frame!"),
          isTrue);
      expect(ExoFallback.isDecodeError("ffmpeg/audio", "error", "aac: x"),
          isFalse);
      expect(ExoFallback.isDecodeError("ffmpeg/demuxer", "error", "x"), isFalse);
      expect(
        ExoFallback.isVideoFailure("cplayer", "error",
            "Error opening/initializing the selected video_out (--vo) device."),
        isTrue,
      );
      expect(ExoFallback.isVideoFailure("vd", "error", "Could not open codec."),
          isTrue);
      expect(ExoFallback.isVideoFailure("ad", "error", "Could not open codec."),
          isFalse);
      expect(ExoFallback.isVideoFailure("vd", "info", "Could not open codec."),
          isFalse);
    });
  });

  group('卡住', () {
    test('播出以后三分钟里卡住 6 次：换用；5 次不换', () {
      openWithPicture();
      expect(play(3), isNull);
      for (var i = 0; i < 5; i++) {
        expect(stall(const Duration(seconds: 3)), isNull);
        expect(play(10), isNull);
      }
      expect(stall(const Duration(seconds: 3)), ExoFallbackReason.stalls);
    });

    test('开头的缓冲、不到 2 秒的缓冲不算', () {
      fallback.reportOpened();
      fallback.reportVideoTrack(true);
      for (var i = 0; i < 10; i++) {
        expect(stall(const Duration(seconds: 5)), isNull);
      }
      fallback.reportVideoSize(1280, 720);
      for (var i = 0; i < 10; i++) {
        expect(stall(const Duration(milliseconds: 1500)), isNull);
        expect(play(5), isNull);
      }
      expect(switched, isEmpty);
    });

    test('超过三分钟的不算', () {
      openWithPicture();
      expect(play(3), isNull);
      for (var i = 0; i < 20; i++) {
        expect(stall(const Duration(seconds: 3)), isNull);
        expect(play(40), isNull);
      }
    });

    test('两次各缓冲 15 秒以上：换用', () {
      openWithPicture();
      expect(play(3), isNull);
      fallback.reportBuffering(true);
      for (var i = 0; i < 15; i++) {
        wait(const Duration(seconds: 1));
        expect(fallback.reportProgress(const Duration(seconds: 3)), isNull);
      }
      // 同一次缓冲只算一次
      wait(const Duration(seconds: 5));
      expect(fallback.reportProgress(const Duration(seconds: 3)), isNull);
      expect(fallback.reportBuffering(false), isNull);
      expect(play(20, from: const Duration(seconds: 3)), isNull);
      fallback.reportBuffering(true);
      ExoFallbackReason? result;
      for (var i = 0; i < 15; i++) {
        wait(const Duration(seconds: 1));
        result ??= fallback.reportProgress(const Duration(seconds: 23));
      }
      expect(result, ExoFallbackReason.stalls);
    });

    test('别处认定的卡住也算', () {
      openWithPicture();
      for (var i = 0; i < 5; i++) {
        expect(fallback.reportStall(), isNull);
        wait(const Duration(seconds: 20));
      }
      expect(fallback.reportStall(), ExoFallbackReason.stalls);
    });
  });

  group('丢帧', () {
    /// 每 2 秒报一次，每秒丢 [perSecond] 帧，共 [seconds] 秒
    ExoFallbackReason? drops(int seconds, double perSecond, {double fps = 60}) {
      ExoFallbackReason? result;
      var total = 0.0;
      for (var i = 0; i <= seconds; i += 2) {
        result ??= fallback.reportFrames(dropped: total.round(), fps: fps);
        total += perSecond * 2;
        wait(const Duration(seconds: 2));
      }
      return result;
    }

    test('60 帧的流每秒丢 25 帧，持续 15 秒以上：换用', () {
      openWithPicture();
      wait(ExoFallback.settle);
      expect(drops(30, 25), ExoFallbackReason.stutter);
    });

    test('偶尔丢几帧、刚打开时丢的、缓冲时丢的不算', () {
      openWithPicture();
      expect(drops(4, 60), isNull);
      expect(drops(60, 3), isNull);
      fallback.reportBuffering(true);
      expect(drops(30, 60), isNull);
      fallback.reportBuffering(false);
      expect(drops(10, 60), isNull);
      expect(switched, isEmpty);
    });

    test('没有帧率时不判断', () {
      openWithPicture();
      wait(ExoFallback.settle);
      expect(drops(60, 50, fps: 0), isNull);
    });
  });

  test('只触发一次；换直播间后从头算', () {
    fallback.reportOpened();
    fallback.reportVideoTrack(true);
    expect(play(10), ExoFallbackReason.noPicture);
    expect(fallback.triggered, ExoFallbackReason.noPicture);
    expect(play(30, from: const Duration(seconds: 10)), isNull);
    expect(fallback.reportStall(), isNull);
    expect(switched, [ExoFallbackReason.noPicture]);

    fallback.resetRoom();
    expect(fallback.triggered, isNull);
    openWithPicture();
    expect(play(30), isNull);
  });
}
