import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';

void main() {
  group('ReplayQualityChoice', () {
    test('nothing chosen: every site picks its default', () {
      var choice = ReplayQualityChoice();
      expect(choice.requestFor("bilibili"), isNull);
      expect(choice.requestFor("twitch"), isNull);
    });

    test('a choice goes only to the site it was made on', () {
      var choice = ReplayQualityChoice()..choose("bilibili", 80);
      expect(choice.requestFor("bilibili"), 80);
      // 哔哩哔哩的 qn 不发给 Twitch、Kick、YouTube
      expect(choice.requestFor("twitch"), isNull);
      expect(choice.requestFor("kick"), isNull);
      expect(choice.requestFor("youtube"), isNull);
      choice.choose("twitch", 720060);
      expect(choice.requestFor("twitch"), 720060);
      expect(choice.requestFor("bilibili"), isNull);
    });

    test('clear drops the choice', () {
      var choice = ReplayQualityChoice()..choose("kick", 480030);
      choice.clear();
      expect(choice.requestFor("kick"), isNull);
    });
  });

  group('ReplayQualityChoice.tap', () {
    test('a stale list from the previous site is ignored after a switch', () {
      // 正在看哔哩哔哩的回放，列表是哔哩哔哩给的
      var choice = ReplayQualityChoice()..listedBy("bilibili");
      expect(
        choice.tap("bilibili", 64, playing: 80),
        ReplayQualityTap.reload,
      );
      expect(choice.requestFor("bilibili"), 64);
      // 换成 Twitch（switchReplay）：选择和列表都作废
      choice.sourceChanged();
      // Twitch 的列表还没取到时点了旧列表里的 80：不记下、不取流
      expect(choice.tap("twitch", 80, playing: 80), ReplayQualityTap.ignore);
      expect(choice.tap("twitch", 32, playing: 80), ReplayQualityTap.ignore);
      expect(choice.requestFor("twitch"), isNull);
      // Twitch 的列表到了之后照常
      choice.listedBy("twitch");
      expect(
        choice.tap("twitch", 720060, playing: 1080060),
        ReplayQualityTap.reload,
      );
      expect(choice.requestFor("twitch"), 720060);
    });

    test('a list from another site never stores a choice', () {
      // 取流晚到的旧平台列表（listedBy 记的还是旧平台）
      var choice = ReplayQualityChoice()..listedBy("bilibili");
      expect(choice.tap("kick", 80, playing: 80), ReplayQualityTap.ignore);
      expect(choice.requestFor("kick"), isNull);
    });

    test('tapping the served tier after a fallback adopts it', () {
      var choice = ReplayQualityChoice()..listedBy("twitch");
      // 选了 720p30，这个回放没有，改播 720p60
      choice.tap("twitch", 720030, playing: 1080060);
      expect(choice.requestFor("twitch"), 720030);
      // 点亮着的 720p60：记为选择，不重新取流
      expect(
        choice.tap("twitch", 720060, playing: 720060),
        ReplayQualityTap.keep,
      );
      expect(choice.requestFor("twitch"), 720060);
      // 再点一次：没有变化
      expect(
        choice.tap("twitch", 720060, playing: 720060),
        ReplayQualityTap.ignore,
      );
    });

    test('tapping the automatic pick records it without reloading', () {
      var choice = ReplayQualityChoice()..listedBy("bilibili");
      expect(choice.requestFor("bilibili"), isNull);
      expect(
        choice.tap("bilibili", 80, playing: 80),
        ReplayQualityTap.keep,
      );
      expect(choice.requestFor("bilibili"), 80);
    });
  });

  // playPart、switchReplay 经由 begin / arrived / failed / sourceChanged
  group('ReplayQualityChoice requests', () {
    test('a tap on the highlighted tier during a reload is not lost', () {
      var choice = ReplayQualityChoice();
      // 第一次取流：平台按默认给了 1080p60
      expect(choice.begin(1, "twitch"), isNull);
      expect(choice.arrived(1, "twitch", "twitch"), isTrue);
      // 选 720p60：重新取流
      expect(
        choice.tap("twitch", 720060, playing: 1080060),
        ReplayQualityTap.reload,
      );
      expect(choice.begin(2, "twitch", qualityId: 720060), 720060);
      // 还没回答时点回仍亮着的 1080p60：重新取流，不是只记下
      expect(
        choice.tap("twitch", 1080060, playing: 1080060),
        ReplayQualityTap.reload,
      );
      expect(choice.requestFor("twitch"), 1080060);
      expect(choice.begin(3, "twitch", qualityId: 1080060), 1080060);
      // 720p 的回答晚到：作废
      expect(choice.arrived(2, "twitch", "twitch"), isFalse);
      expect(choice.arrived(3, "twitch", "twitch"), isTrue);
      // 之后再点亮着的那一档：没有变化
      expect(
        choice.tap("twitch", 1080060, playing: 1080060),
        ReplayQualityTap.ignore,
      );
      // 下一P按最后点的那一档请求
      expect(choice.begin(4, "twitch"), 1080060);
    });

    test('after a failed reload the highlighted tier loads again', () {
      var choice = ReplayQualityChoice();
      choice.begin(1, "kick");
      choice.arrived(1, "kick", "kick");
      expect(
        choice.tap("kick", 480030, playing: 1080060),
        ReplayQualityTap.reload,
      );
      choice.begin(2, "kick", qualityId: 480030);
      choice.failed(2);
      // 出错页上点亮着的 1080p60：重新取流
      expect(
        choice.tap("kick", 1080060, playing: 1080060),
        ReplayQualityTap.reload,
      );
      choice.begin(3, "kick", qualityId: 1080060);
      // 更早那次的失败不影响最近一次
      choice.failed(2);
      expect(choice.arrived(3, "kick", "kick"), isTrue);
      expect(
        choice.tap("kick", 1080060, playing: 1080060),
        ReplayQualityTap.ignore,
      );
    });

    test('switching the source drops the choice and the list', () {
      var choice = ReplayQualityChoice();
      choice.begin(1, "bilibili");
      choice.arrived(1, "bilibili", "bilibili");
      choice.tap("bilibili", 64, playing: 80);
      expect(choice.begin(2, "bilibili", qualityId: 64), 64);
      // 哔哩哔哩的请求还没回答时换成 Twitch（switchReplay）
      choice.sourceChanged();
      expect(choice.requestFor("bilibili"), isNull);
      // 哔哩哔哩的回答晚到：不用，界面上的列表仍作废
      expect(choice.arrived(2, "bilibili", "twitch"), isFalse);
      expect(choice.tap("twitch", 80, playing: 80), ReplayQualityTap.ignore);
      expect(choice.tap("twitch", 32, playing: 80), ReplayQualityTap.ignore);
      // Twitch 按默认取，不带哔哩哔哩的 qn
      expect(choice.begin(3, "twitch"), isNull);
      expect(choice.arrived(3, "twitch", "twitch"), isTrue);
      expect(
        choice.tap("twitch", 720060, playing: 1080060),
        ReplayQualityTap.reload,
      );
      expect(choice.begin(4, "twitch"), 720060);
      // 换走又换回 Twitch、还没取到新列表：之前的列表也不能点
      choice
        ..sourceChanged()
        ..sourceChanged();
      expect(
        choice.tap("twitch", 480030, playing: 1080060),
        ReplayQualityTap.ignore,
      );
      expect(choice.requestFor("twitch"), isNull);
    });
  });
}
