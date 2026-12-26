import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/modules/live_room/player/line_failover.dart';

// 无缝换线路：一条打不开时换下一条还没试过的；断流重连从上次播起来的那条开始，
// 打不开过的排在最后

const _urls = [
  "https://a.example/live.flv?t=1",
  "https://b.example/live.flv?t=2",
  "https://c.example/live.flv?t=3",
];

String failed(String url) => "Failed to open $url.";

void main() {
  group("LineRound：打不开的地址", () {
    test("读出 mpv 报的地址；别的错不是", () {
      expect(LineRound.failedAddress(failed(_urls[0])), _urls[0]);
      expect(LineRound.failedAddress("  ${failed(_urls[1])}  "), _urls[1]);
      expect(
        LineRound.failedAddress(
            "tcp: Connection to tcp://a.example:443 failed: Error number -138 occurred"),
        isNull,
      );
      expect(LineRound.failedAddress("Failed to open ."), isNull);
      expect(LineRound.failedAddress("Failed to open something"), isNull);
    });
  });

  group("LineRound：一次打开里换线路", () {
    test("第一条打不开：换第二条，mpv 自己会接着播它", () {
      var round = LineRound()..open(_urls, 0);
      var v = round.onError(failed(_urls[0]));
      expect(v.action, LineAction.next);
      expect((v.from, v.to), (0, 1));
      expect(round.current, 1);
      expect(round.started, isFalse);
    });

    test("从中间开始、最后一条打不开：跳回第一条（mpv 已经停下）", () {
      var round = LineRound()..open(_urls, 2);
      var v = round.onError(failed(_urls[2]));
      expect(v.action, LineAction.jump);
      expect((v.from, v.to), (2, 0));
      // 第一条也打不开：第二条 mpv 自己接着播
      v = round.onError(failed(_urls[0]));
      expect(v.action, LineAction.next);
      expect((v.from, v.to), (0, 1));
      // 都试过了：交给断流重连，打不开的那条照样记下
      v = round.onError(failed(_urls[1]));
      expect(v.action, LineAction.recover);
      expect(v.from, 1);
    });

    test("同一条又报一次：不管，不再往后换", () {
      var round = LineRound()..open(_urls, 0);
      round.onError(failed(_urls[0]));
      var v = round.onError(failed(_urls[0]));
      expect(v.action, LineAction.ignore);
      expect(round.current, 1);
    });

    test("还没播起来时先报 tcp 的错：等 mpv 的结论；只有一条线路时照原来重连", () {
      const tcp = "tcp: Failed to resolve hostname a.example: unknown host";
      var round = LineRound()..open(_urls, 0);
      expect(round.onError(tcp).action, LineAction.wait);
      expect(round.onError(failed(_urls[0])).action, LineAction.next);

      var single = LineRound()..open([_urls[0]], 0);
      expect(single.onError(tcp).action, LineAction.recover);
      expect(single.onError(failed(_urls[0])).action, LineAction.recover);
    });

    test("播起来以后出的错（包括又打不开）：照原来重连", () {
      var round = LineRound()..open(_urls, 0);
      expect(round.onBuffering(true), isFalse);
      expect(round.onBuffering(false), isTrue);
      expect(round.started, isTrue);
      expect(round.onError("tcp: Connection to tcp://a.example:443 failed").action,
          LineAction.recover);
      var v = round.onError(failed(_urls[1]));
      expect(v.action, LineAction.recover);
      expect(v.from, -1);
    });

    test("不在这个列表里的地址打不开（旧列表的）：照原来重连", () {
      var round = LineRound()..open(_urls, 0);
      expect(round.onError(failed("https://old.example/x.flv")).action,
          LineAction.recover);
      expect(round.current, 0);
    });

    test("打开时 media_kit 先报一次“没在缓冲”：不算播起来，见过“在缓冲”以后再报的算", () {
      var round = LineRound()..open(_urls, 0);
      expect(round.onBuffering(false), isFalse);
      expect(round.started, isFalse);
      expect(round.onBuffering(true), isFalse);
      expect(round.onBuffering(false), isTrue);
      // 之后再卡、再好：不再算一次
      expect(round.onBuffering(true), isFalse);
      expect(round.onBuffering(false), isFalse);
    });

    test("换到的下一条播起来：前面打不开的几条只给一次", () {
      var round = LineRound()..open(_urls, 0);
      round.onBuffering(true);
      round.onError(failed(_urls[0]));
      round.onError(failed(_urls[1]));
      expect(round.current, 2);
      expect(round.onBuffering(false), isTrue);
      expect(round.takeSkipped(), [0, 1]);
      expect(round.takeSkipped(), isEmpty);
    });

    test("重新打开、重置：前面的都不算", () {
      var round = LineRound()..open(_urls, 0);
      round.onError(failed(_urls[0]));
      round.open(_urls, 0);
      expect(round.onError(failed(_urls[0])).action, LineAction.next);
      round.reset();
      expect(round.current, -1);
      expect(round.onError(failed(_urls[0])).action, LineAction.recover);
      expect(round.onError("tcp: x").action, LineAction.recover);
    });
  });

  group("LineMemory：断流重连选哪条", () {
    test("什么都不知道：0、1、2…，和原来一样", () {
      var memory = LineMemory();
      expect(memory.order(3), [0, 1, 2]);
      expect([for (var a = 1; a <= 4; a++) memory.pick(a, 3)], [0, 1, 2, 0]);
    });

    test("从上次播起来的那条开始依次往后，打不开过的排在最后", () {
      var memory = LineMemory()
        ..failed(0)
        ..played(1);
      expect(memory.order(3), [1, 2, 0]);
      // 打不开过的几条之间也按从上次那条往后的顺序
      memory.failed(2);
      expect(memory.order(3), [1, 2, 0]);
      expect(memory.order(4), [1, 3, 2, 0]);
      expect([for (var a = 1; a <= 4; a++) memory.pick(a, 3)], [1, 2, 0, 1]);
    });

    test("后来的为准：打不开过的又播起来不再排最后，播起来过的又打不开排到最后", () {
      var memory = LineMemory()
        ..failed(0)
        ..played(0);
      expect(memory.bad, isEmpty);
      expect(memory.order(2), [0, 1]);
      memory.failed(0);
      expect(memory.lastPlayed, isNull);
      expect(memory.order(2), [1, 0]);
    });

    test("线路变少了：上次播的那条已经没有，从头开始", () {
      var memory = LineMemory()..played(3);
      expect(memory.order(2), [0, 1]);
    });

    test("换了清晰度、直播间（key 不同）时忘掉；同一个 key 接着记", () {
      var memory = LineMemory()..useFor("bili|1|原画");
      memory
        ..failed(0)
        ..played(1);
      memory.useFor("bili|1|原画");
      expect(memory.order(2), [1, 0]);
      memory.useFor("bili|1|高清");
      expect(memory.order(2), [0, 1]);
      memory
        ..failed(0)
        ..clear();
      expect(memory.bad, isEmpty);
      expect(memory.lastPlayed, isNull);
    });
  });
}
