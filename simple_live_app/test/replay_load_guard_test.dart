import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/modules/replay/replay_load_guard.dart';

// 回放地址打不开、播放中断流时换备用地址：轮换的顺序和看护的判断（不加载 mpv）

const _video = "https://upos-sz-mirrorcosov.bilivideo.com/v.m4s?sig=1";
const _audio = "https://upos-hz-mirrorakam.akamaized.net/a.m4s?sig=2";
String _edl(String video, String audio) =>
    "edl://!no_chapters;%${video.length}%$video;"
    "!new_stream;!no_chapters;%${audio.length}%$audio";

/// 假的播放器状态：流由测试推送，属性由测试设置
class _Fake {
  final durations = StreamController<Duration>.broadcast(sync: true);
  final positions = StreamController<Duration>.broadcast(sync: true);
  final bufferings = StreamController<bool>.broadcast(sync: true);
  final logs = StreamController<PlayerLog>.broadcast(sync: true);
  bool idle = false;
  bool playing = true;
  bool buffering = false;
  Duration duration = Duration.zero;
  Duration position = Duration.zero;
  Duration cached = Duration.zero;
  int idleQueries = 0;
  int loaded = 0;
  final failures = <ReplayLoadFailure>[];

  late final guard = ReplayLoadGuard(
    durations: durations.stream,
    positions: positions.stream,
    bufferings: bufferings.stream,
    logs: logs.stream,
    isIdle: () async {
      idleQueries++;
      return idle;
    },
    isPlaying: () => playing,
    isBuffering: () => buffering,
    duration: () => duration,
    position: () => position,
    cachedTo: () => cached,
    onLoaded: () => loaded++,
    onFailed: failures.add,
    // 下面的用例按 12 秒写；默认值另有一个用例
    stallTimeout: const Duration(seconds: 12),
  );

  void setBuffering(bool value) {
    buffering = value;
    bufferings.add(value);
  }

  void log(String prefix, String level, String text) =>
      logs.add(PlayerLog(prefix: prefix, level: level, text: text));

  /// 打开并读出来（全长 30 分钟）
  void load() {
    guard.opening();
    guard.opened(timeout: const Duration(seconds: 12));
    duration = const Duration(minutes: 30);
    durations.add(duration);
  }

  /// 播放到 [at] 秒、缓存到 [to] 秒
  void at(int at, int to) {
    position = Duration(seconds: at);
    cached = Duration(seconds: to);
  }
}

void main() {
  group('replaySourceHosts / replayHideUrls', () {
    test('hosts of a plain address and of an EDL pair', () {
      expect(replaySourceHosts(_video), ["upos-sz-mirrorcosov.bilivideo.com"]);
      expect(replaySourceHosts(_edl(_video, _audio)), [
        "upos-sz-mirrorcosov.bilivideo.com",
        "upos-hz-mirrorakam.akamaized.net",
      ]);
      expect(replaySourceHosts(_edl(_video, _video)), hasLength(1));
      expect(replaySourceHosts("http://127.0.0.1:8080/x"), ["127.0.0.1:8080"]);
      expect(replaySourceHosts("not an address"), isEmpty);
    });

    test('addresses in a message keep only the host', () {
      expect(
        replayHideUrls("Failed to open $_video."),
        "Failed to open https://upos-sz-mirrorcosov.bilivideo.com/…",
      );
      expect(
        replayHideUrls("EDL: Could not open source file '$_audio'."),
        "EDL: Could not open source file "
        "'https://upos-hz-mirrorakam.akamaized.net/…'.",
      );
      expect(replayHideUrls("no address here"), "no address here");
    });
  });

  group('replayProblemKind', () {
    test('refused, no answer, no connection, other', () {
      expect(replayProblemKind(""), ReplayProblem.none);
      var refused = "http: HTTP error 403 Forbidden";
      expect(replayProblemKind(refused), ReplayProblem.refused);
      expect(replayProblemStatus(refused), 403);
      expect(replayProblemStatus("http: something else"), isNull);
      expect(
        replayProblemKind(
          "http: Error reading HTTP response: Error number -138 occurred",
        ),
        ReplayProblem.noAnswer,
      );
      expect(
        replayProblemKind(
          "http: Will reconnect at 4007798 in 0 second(s), error=Error number "
          "-138 occurred.",
        ),
        ReplayProblem.noAnswer,
      );
      expect(
        replayProblemKind("tcp: Connection to tcp://h:443 failed: refused"),
        ReplayProblem.noConnection,
      );
      expect(
        replayProblemKind("tcp: Connection to tcp://h:443 timed out"),
        ReplayProblem.noAnswer,
      );
      expect(replayProblemKind("http: odd"), ReplayProblem.other);
    });

    test('mpv gave a reason: the kind follows it', () {
      expect(
        replayFailureKind(
          ReplayLoadFailure.gaveUp,
          "http: Error reading HTTP response: Error number -138 occurred",
          const Duration(seconds: 1),
        ),
        ReplayProblem.noAnswer,
      );
      expect(
        replayFailureKind(
          ReplayLoadFailure.timeout,
          "http: HTTP error 404 Not Found",
          const Duration(seconds: 12),
        ),
        ReplayProblem.refused,
      );
    });

    test('no reason: refused when mpv gave up within 3 s, else no answer', () {
      ReplayProblem kind(ReplayLoadFailure failure, int ms) =>
          replayFailureKind(failure, "", Duration(milliseconds: ms));
      expect(kind(ReplayLoadFailure.gaveUp, 1000), ReplayProblem.refused);
      expect(kind(ReplayLoadFailure.gaveUp, 2500), ReplayProblem.refused);
      expect(kind(ReplayLoadFailure.gaveUp, 3000), ReplayProblem.noAnswer);
      expect(kind(ReplayLoadFailure.gaveUp, 6000), ReplayProblem.noAnswer);
      expect(kind(ReplayLoadFailure.timeout, 1000), ReplayProblem.noAnswer);
      expect(kind(ReplayLoadFailure.stalled, 0), ReplayProblem.noAnswer);
    });
  });

  group('ReplaySourcePlan', () {
    test('backups in order, then one refetch, then give up', () {
      var plan = ReplaySourcePlan()..begin(["a", "b"]);
      expect(plan.current, "a");
      expect(plan.isLast, isFalse);
      expect(plan.failed(), ReplayNextStep.nextSource);
      expect(plan.current, "b");
      expect(plan.index, 1);
      expect(plan.isLast, isFalse, reason: "一次重新取流还没用");
      expect(plan.failed(), ReplayNextStep.refetch);
      plan.begin(["c", "d"]);
      expect(plan.current, "c");
      expect(plan.isLast, isFalse);
      expect(plan.failed(), ReplayNextStep.nextSource);
      expect(plan.isLast, isTrue);
      expect(plan.failed(), ReplayNextStep.giveUp);
    });

    test('a single address: refetch once, then give up', () {
      var plan = ReplaySourcePlan()..begin(["a"]);
      expect(plan.isLast, isFalse);
      expect(plan.failed(), ReplayNextStep.refetch);
      plan.begin(["a2"]);
      expect(plan.isLast, isTrue);
      expect(plan.failed(), ReplayNextStep.giveUp);
    });

    test('reset and progressed count again', () {
      var plan = ReplaySourcePlan()..begin(["a"]);
      expect(plan.failed(), ReplayNextStep.refetch);
      plan
        ..begin(["a"])
        ..progressed();
      expect(plan.failed(), ReplayNextStep.refetch);
      plan
        ..begin(["a"])
        ..reset();
      expect(plan.failed(), ReplayNextStep.refetch);
      plan.begin(["a"]);
      expect(plan.failed(), ReplayNextStep.giveUp);
    });

    test('the host mpv named is remembered, later batches put it last', () {
      const good = "https://good.example/v.m4s";
      const bad = "https://bad.example/v.m4s";
      var plan = ReplaySourcePlan()..begin([_edl(bad, good), _edl(good, good)]);
      expect(plan.failed(host: "bad.example"), ReplayNextStep.nextSource);
      expect(plan.badHosts, {"bad.example"});
      // 新取到的一批：用到 bad 的排到后面，同类保持原来的顺序
      plan.begin([
        _edl(bad, bad),
        _edl(good, bad),
        _edl(good, good),
        "https://other.example/x",
      ]);
      expect(plan.sources, [
        _edl(good, good),
        "https://other.example/x",
        _edl(bad, bad),
        _edl(good, bad),
      ]);
      expect(plan.index, 0);
    });

    test('unknown host: remembered only when the address uses one host', () {
      const one = "https://one.example/v.m4s";
      const two = "https://two.example/a.m4s";
      var plan = ReplaySourcePlan()..begin([_edl(one, two), _edl(one, one)]);
      expect(plan.failed(), ReplayNextStep.nextSource);
      expect(plan.badHosts, isEmpty, reason: "两个主机，分不清是哪个");
      expect(plan.failed(), ReplayNextStep.refetch);
      expect(plan.badHosts, {"one.example"});
    });

    test('every address uses a failed host: the order is kept', () {
      var plan = ReplaySourcePlan()..begin(["https://h.example/1"]);
      plan.failed();
      plan.begin(["https://h.example/2", "https://h.example/3"]);
      expect(plan.sources, ["https://h.example/2", "https://h.example/3"]);
    });

    test('forgetHosts tries the failed hosts again', () {
      var plan = ReplaySourcePlan()..begin(["https://h.example/1"]);
      plan.failed();
      plan.reset(forgetHosts: true);
      expect(plan.badHosts, isEmpty);
      plan.begin(["https://h.example/2", "https://k.example/2"]);
      expect(plan.current, "https://h.example/2");
    });
  });

  group('ReplayLoadGuard: opening', () {
    testWidgets('a duration means loaded; nothing fails later', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 2));
      expect(f.loaded, 0);
      f.durations.add(Duration.zero);
      expect(f.loaded, 0, reason: "0 不是时长");
      f.durations.add(const Duration(minutes: 30));
      expect(f.loaded, 1);
      f.durations.add(const Duration(minutes: 30));
      expect(f.loaded, 1);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('no duration: a moving position also means loaded',
        (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      f.positions.add(Duration.zero);
      expect(f.loaded, 0);
      f.positions.add(const Duration(milliseconds: 40));
      expect(f.loaded, 1);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('the duration is already there when open returns',
        (tester) async {
      var f = _Fake()..duration = const Duration(minutes: 5);
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      expect(f.loaded, 1);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      expect(f.idleQueries, 0);
      f.guard.dispose();
    });

    testWidgets('events before open returned belong to the old content',
        (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.durations.add(const Duration(minutes: 30));
      f.positions.add(const Duration(minutes: 3));
      expect(f.loaded, 0);
      f.guard.opened(timeout: const Duration(seconds: 12));
      expect(f.loaded, 0);
      f.guard.dispose();
    });

    testWidgets('mpv idle on two checks in a row: gave up', (tester) async {
      var f = _Fake()..idle = true;
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(f.failures, isEmpty, reason: "刚打开时可能还没开始加载");
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      expect(f.failures, [ReplayLoadFailure.gaveUp]);
      expect(f.guard.elapsed, const Duration(seconds: 1));
      // 之后不再看着
      var queries = f.idleQueries;
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, hasLength(1));
      expect(f.idleQueries, queries);
      f.durations.add(const Duration(minutes: 30));
      expect(f.loaded, 0);
      f.guard.dispose();
    });

    testWidgets('idle once, then loading: no failure until the time is up',
        (tester) async {
      var f = _Fake()..idle = true;
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump();
      f.idle = false;
      await tester.pump(const Duration(seconds: 11));
      await tester.pump();
      expect(f.failures, isEmpty);
      await tester.pump(const Duration(milliseconds: 500));
      expect(f.failures, [ReplayLoadFailure.timeout]);
      expect(f.guard.elapsed, greaterThanOrEqualTo(const Duration(seconds: 11)));
      f.guard.dispose();
    });

    testWidgets('elapsed starts again with every open', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 5));
      expect(f.guard.elapsed, const Duration(seconds: 5));
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      expect(f.guard.elapsed, Duration.zero);
      await tester.pump(const Duration(seconds: 2));
      expect(f.guard.elapsed, const Duration(seconds: 2));
      f.guard.dispose();
    });

    testWidgets('the time limit is the one given', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 45));
      await tester.pump(const Duration(seconds: 44));
      expect(f.failures, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(f.failures, [ReplayLoadFailure.timeout]);
      f.guard.dispose();
    });

    testWidgets('cancel and a new opening drop the old watch', (tester) async {
      var f = _Fake()..idle = true;
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      f.guard.cancel();
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      // 重新打开：从头计时
      f.idle = false;
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 11));
      expect(f.failures, isEmpty);
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 11));
      expect(f.failures, isEmpty, reason: "上一次的定时器已作废");
      await tester.pump(const Duration(seconds: 1));
      expect(f.failures, [ReplayLoadFailure.timeout]);
      f.guard.dispose();
    });

    testWidgets('a failing idle query (player released) is not a failure',
        (tester) async {
      var failures = <ReplayLoadFailure>[];
      var guard = ReplayLoadGuard(
        durations: const Stream.empty(),
        positions: const Stream.empty(),
        bufferings: const Stream.empty(),
        logs: const Stream.empty(),
        isIdle: () async => throw AssertionError("disposed"),
        isPlaying: () => true,
        isBuffering: () => false,
        duration: () => Duration.zero,
        position: () => Duration.zero,
        cachedTo: () => Duration.zero,
        onLoaded: () {},
        onFailed: failures.add,
      );
      guard.opening();
      guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 5));
      expect(failures, isEmpty);
      guard.dispose();
    });
  });

  group('ReplayLoadGuard: stall while playing', () {
    testWidgets('buffering with no new data for the whole limit: stalled',
        (tester) async {
      var f = _Fake()..load();
      f.cached = const Duration(seconds: 21);
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 11));
      expect(f.failures, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, hasLength(1));
      f.guard.dispose();
    });

    testWidgets('buffering ends in time: fine', (tester) async {
      var f = _Fake()..load();
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 8));
      f.setBuffering(false);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      // 之后再缓冲：重新计时
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 11));
      expect(f.failures, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      f.guard.dispose();
    });

    testWidgets('the cache keeps growing: slow, not stalled', (tester) async {
      var f = _Fake()..load();
      f.cached = const Duration(seconds: 20);
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 6));
      f.cached = const Duration(seconds: 22);
      await tester.pump(const Duration(seconds: 6));
      expect(f.failures, isEmpty);
      f.cached = const Duration(seconds: 23);
      await tester.pump(const Duration(seconds: 12));
      expect(f.failures, isEmpty);
      // 之后的一整段都没有新数据
      await tester.pump(const Duration(seconds: 12));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      f.guard.dispose();
    });

    testWidgets('a seek back moves the cache position: counted from there',
        (tester) async {
      var f = _Fake()..load();
      f.cached = const Duration(minutes: 20);
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 6));
      // 往回拖：缓存位置变小
      f.cached = const Duration(minutes: 5);
      await tester.pump(const Duration(seconds: 6));
      expect(f.failures, isEmpty);
      await tester.pump(const Duration(seconds: 12));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      f.guard.dispose();
    });

    testWidgets('paused by the user: not stalled', (tester) async {
      var f = _Fake()..load();
      f.playing = false;
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 120));
      expect(f.failures, isEmpty);
      f.playing = true;
      await tester.pump(const Duration(seconds: 12));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      f.guard.dispose();
    });

    testWidgets('still buffering when loaded: the watch starts at once',
        (tester) async {
      var f = _Fake()..buffering = true;
      f.load();
      await tester.pump(const Duration(seconds: 12));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      f.guard.dispose();
    });

    testWidgets('buffering before loading does not count', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 45));
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 30));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('a new opening ends the stall watch', (tester) async {
      var f = _Fake()..load();
      f.setBuffering(true);
      await tester.pump(const Duration(seconds: 6));
      f.guard.opening();
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });
  });

  group('ReplayLoadGuard: one stream ended early', () {
    testWidgets('the position runs ahead of the cache for three checks',
        (tester) async {
      var f = _Fake()..load();
      f.at(100, 130);
      await tester.pump(const Duration(seconds: 10));
      expect(f.failures, isEmpty);
      // 画面那一路停在 130 秒，声音接着放
      f.at(134, 130);
      await tester.pump(const Duration(seconds: 2));
      f.at(136, 130);
      await tester.pump(const Duration(seconds: 2));
      expect(f.failures, isEmpty, reason: "要连续三次");
      f.at(138, 130);
      await tester.pump(const Duration(seconds: 2));
      expect(f.failures, [ReplayLoadFailure.stalled]);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, hasLength(1));
      f.guard.dispose();
    });

    testWidgets('a seek puts the position ahead for a moment: fine',
        (tester) async {
      var f = _Fake()..load();
      f.at(100, 130);
      await tester.pump(const Duration(seconds: 4));
      // 往后拖到 20 分钟：缓存位置晚一点更新
      f.at(1200, 130);
      await tester.pump(const Duration(seconds: 4));
      f.at(1204, 1230);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('buffering, paused, or within 3 s of the cache: not this rule',
        (tester) async {
      var f = _Fake()..load();
      f.at(100, 130);
      await tester.pump(const Duration(seconds: 2));
      f.at(132, 130);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty, reason: "只差 2 秒");
      f.at(140, 130);
      f.playing = false;
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty, reason: "暂停着");
      f.playing = true;
      f.buffering = true;
      await tester.pump(const Duration(seconds: 6));
      expect(f.failures, isEmpty, reason: "在缓冲，由断流的规则管");
      f.guard.dispose();
    });

    testWidgets('near the real end the cache stops: that is the end',
        (tester) async {
      var f = _Fake()..load();
      f.at(1700, 1790);
      await tester.pump(const Duration(seconds: 2));
      // 全长 1800 秒，缓存到 1797 秒后不再增加
      f.at(1797, 1797);
      await tester.pump(const Duration(seconds: 2));
      f.at(1801, 1797);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('content that never reports a cache position is left alone',
        (tester) async {
      var f = _Fake()..load();
      f.at(100, 0);
      await tester.pump(const Duration(seconds: 2));
      f.at(200, 0);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('no duration: not judged', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.guard.opened(timeout: const Duration(seconds: 12));
      f.positions.add(const Duration(seconds: 1));
      expect(f.loaded, 1);
      f.at(100, 130);
      await tester.pump(const Duration(seconds: 2));
      f.at(140, 130);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });

    testWidgets('a new opening starts the count again', (tester) async {
      var f = _Fake()..load();
      f.at(100, 130);
      await tester.pump(const Duration(seconds: 2));
      f.at(140, 130);
      await tester.pump(const Duration(seconds: 4));
      f.guard.opening();
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      // 新内容：先要见过正常的情形
      f.guard.opened(timeout: const Duration(seconds: 12));
      f.durations.add(f.duration);
      f.at(140, 130);
      await tester.pump(const Duration(seconds: 60));
      expect(f.failures, isEmpty);
      f.guard.dispose();
    });
  });

  group('ReplayLoadGuard: defaults', () {
    testWidgets('stall limit 10 s (shorter than one mpv reconnect round)',
        (tester) async {
      var failures = <ReplayLoadFailure>[];
      var durations = StreamController<Duration>.broadcast(sync: true);
      var guard = ReplayLoadGuard(
        durations: durations.stream,
        positions: const Stream.empty(),
        bufferings: const Stream.empty(),
        logs: const Stream.empty(),
        isIdle: () async => false,
        isPlaying: () => true,
        isBuffering: () => true,
        duration: () => const Duration(minutes: 30),
        position: () => const Duration(seconds: 20),
        cachedTo: () => const Duration(seconds: 20),
        onLoaded: () {},
        onFailed: failures.add,
      );
      expect(guard.stallTimeout, const Duration(seconds: 10));
      expect(guard.stallTimeout, lessThan(const Duration(seconds: 11)));
      guard.opening();
      guard.opened(timeout: const Duration(seconds: 12));
      await tester.pump(const Duration(seconds: 9));
      expect(failures, isEmpty);
      await tester.pump(const Duration(seconds: 1));
      expect(failures, [ReplayLoadFailure.stalled]);
      guard.dispose();
    });
  });

  group('ReplayLoadGuard: what mpv said', () {
    testWidgets('refused: the status line and the host that failed',
        (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.log("ffmpeg", "warn", "http: HTTP error 403 Forbidden");
      f.log("stream", "error", "Failed to open $_audio.");
      f.log("demux", "error", "EDL: Could not open source file '$_audio'.");
      f.log("cplayer", "fatal", "No video or audio streams selected.");
      expect(f.guard.problem, "http: HTTP error 403 Forbidden");
      expect(f.guard.failedHost, "upos-hz-mirrorakam.akamaized.net");
      // 下一次打开：重新记
      f.guard.opening();
      expect(f.guard.problem, isEmpty);
      expect(f.guard.failedHost, isNull);
      f.guard.dispose();
    });

    testWidgets('addresses never stay in the problem text', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.log("ffmpeg", "error", "tcp: Connection to $_video failed: refused");
      expect(f.guard.problem, isNot(contains("sig=")));
      expect(f.guard.problem, contains("upos-sz-mirrorcosov.bilivideo.com"));
      f.guard.dispose();
    });

    testWidgets('info lines and other senders are ignored', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.log("ffmpeg", "info", "http: HTTP error 403 Forbidden");
      f.log("vd", "error", "http: looks like a network line");
      f.log("ffmpeg/video", "error", "h264: Invalid NAL unit size");
      expect(f.guard.problem, isEmpty);
      expect(f.guard.failedHost, isNull);
      f.guard.dispose();
    });

    testWidgets('once loaded, earlier lines are dropped', (tester) async {
      var f = _Fake();
      f.guard.opening();
      f.log("ffmpeg", "warn", "http: HTTP error 503 Service Unavailable");
      f.guard.opened(timeout: const Duration(seconds: 12));
      f.durations.add(const Duration(minutes: 30));
      expect(f.guard.problem, isEmpty);
      f.log(
        "ffmpeg",
        "warn",
        "http: Will reconnect at 4007798 in 0 second(s), error=Error number "
            "-138 occurred.",
      );
      expect(replayProblemKind(f.guard.problem), ReplayProblem.noAnswer);
      f.guard.dispose();
    });
  });
}
