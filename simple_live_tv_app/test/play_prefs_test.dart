// 电视端“记住上次”的清晰度（PlayPrefs）和音量增强（VolumeBoost）：不开播放器、不存盘。
//   flutter test --no-pub test/play_prefs_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/app/play_prefs.dart';
import 'package:simple_live_tv_app/app/volume_boost.dart';

List<LivePlayQuality> _list(List<String> names) => [
      for (var n in names)
        LivePlayQuality(quality: n, data: n, audioOnly: n == "仅音频"),
    ];

void main() {
  late PlayPrefs prefs;

  setUp(() {
    prefs = PlayPrefs.forTest();
    PlayPrefs.instance = prefs;
  });

  tearDown(() {
    PlayPrefs.instance = null;
    PlayPrefs.debugSkipHeavy = null;
    PlaybackSettings.instance = null;
  });

  group("记住上次", () {
    test("没选“记住上次”时用默认的一档，手动选的照样记下", () {
      var list = _list(["原画", "高清", "流畅"]);
      prefs.rememberManualQuality("a", list, 0);
      expect(prefs.remembered("a")!.name, "原画");
      expect(prefs.pickQuality("a", list, 1), 1);
      prefs.setRememberQuality(true);
      expect(prefs.pickQuality("a", list, 1), 0);
    });

    test("按平台记，别的平台没记过时用默认的一档", () {
      prefs.setRememberQuality(true);
      prefs.rememberManualQuality("a", _list(["原画", "高清"]), 1);
      expect(prefs.pickQuality("a", _list(["原画", "高清", "流畅"]), 0), 1);
      expect(prefs.pickQuality("b", _list(["原画", "高清", "流畅"]), 2), 2);
    });

    test("“仅音频”不记", () {
      var list = _list(["原画", "高清", "仅音频"]);
      prefs.rememberManualQuality("a", list, 1);
      prefs.rememberManualQuality("a", list, 2);
      expect(prefs.remembered("a")!.name, "高清");
    });

    test("先按名字找，找不到按位置，不落在只有声音的一档上", () {
      var list = _list(["蓝光", "超清", "高清", "仅音频"]);
      expect(
          RememberedQuality.resolve(list, const RememberedQuality("高清", 0)), 2);
      expect(
          RememberedQuality.resolve(list, const RememberedQuality("1080p", 1)),
          1);
      // 位置超出、落在只有声音的一档上：往高的方向找
      expect(
          RememberedQuality.resolve(list, const RememberedQuality("原画", 9)), 2);
      expect(RememberedQuality.resolve(list, null), -1);
      expect(RememberedQuality.resolve(const [], const RememberedQuality("高清", 0)),
          -1);
    });

    test("电视上按位置找时跳过 1440p、2160p", () {
      var youtube = [
        LivePlayQuality(quality: "2160p", data: "313", heavy: true),
        LivePlayQuality(quality: "1440p", data: "271", heavy: true),
        ..._list(["1080p", "720p", "仅音频"]),
      ];
      expect(PlayPrefs.videoIndexNear(youtube, 0), 2);
      expect(
          RememberedQuality.resolve(youtube, const RememberedQuality("2160p", 0)),
          0);
    });

    test("存的格式读回来一样，读坏了的项跳过", () {
      var text = RememberedQuality.encodeAll({
        "a": const RememberedQuality("原画", 0),
        "b": const RememberedQuality("高清", 2),
      });
      var back = RememberedQuality.decodeAll(text);
      expect(back.keys, ["a", "b"]);
      expect(back["b"]!.name, "高清");
      expect(back["b"]!.index, 2);
      expect(RememberedQuality.decodeAll(""), isEmpty);
      expect(RememberedQuality.decodeAll("not json"), isEmpty);
      expect(
        RememberedQuality.decodeAll('{"a":{"name":"","index":0},'
                '"b":{"name":"高清","index":"x"},"c":{"name":"流畅","index":1}}')
            .keys,
        ["c"],
      );
    });
  });

  group("音量增强", () {
    test("存的不是选项时当关闭", () {
      var settings = PlaybackSettings.forTest();
      PlaybackSettings.instance = settings;
      expect(VolumeBoost.gain, 100);
      settings.volumeBoost.value = 200;
      expect(VolumeBoost.gain, 200);
      settings.volumeBoost.value = 250;
      expect(VolumeBoost.gain, 100);
    });

    test("volume-max 默认 130，放大时跟着调高", () {
      expect(VolumeBoost.volumeMax(100), 130);
      expect(VolumeBoost.volumeMax(150), 150);
      expect(VolumeBoost.volumeMax(300), 300);
    });
  });
}
