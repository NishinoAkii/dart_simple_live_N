import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:simple_live_core/src/common/hls_live_relay.dart';
import 'package:test/test.dart';

/// 假的上游：一个往前滑的直播列表和它的分段，可以让某一段慢、卡住、断开、报错
class _Upstream {
  late HttpServer server;

  /// 列表里第一段的序号、有几段
  int first = 100;
  int count = 6;

  /// 整个换成这段文字（测试不支持的格式）
  String? playlistText;

  /// 加在列表头上的行
  List<String> extraHeader = [];
  bool ended = false;
  int playlistStatus = 200;
  int playlistRequests = 0;

  /// 下一次列表请求迟这么久再回（只一次）
  Duration? playlistDelayOnce;

  /// 分段地址后面带的签名
  final Map<int, String> sign = {};

  /// 分段的字节数
  int size = 40000;

  /// 各段被请求了几次、每次请求带的 Range 和请求头
  final Map<int, int> requests = {};
  final Map<int, List<String?>> ranges = {};
  final List<HttpHeaders> seen = [];

  /// 各段的每次请求是从哪个连接来的（对方的端口）
  final Map<int, List<int>> ports = {};

  /// 这些段回这个状态码（[statusFor] 的优先）
  final Map<int, int> status = {};

  /// 按请求决定状态码（看签名）
  int? Function(int n, Uri uri)? statusFor;

  /// 这些段的头几次请求：发了这么多字节以后不动
  final Map<int, int> stallAt = {};
  final Map<int, int> stallTimes = {};

  /// 这些段的头几次请求：发了这么多字节以后断开连接
  final Map<int, int> cutAt = {};
  final Map<int, int> cutTimes = {};

  /// 这些段的头几次请求（默认第一次）迟迟不回响应头
  final Map<int, Duration> headerDelay = {};
  final Map<int, int> headerDelayTimes = {};

  /// 这些段发一半以后停这么久再发剩下的
  final Map<int, Duration> pauseHalf = {};

  /// 这些段的头几次请求（默认第一次）发得很慢：每 20 毫秒发这么多字节
  final Map<int, int> dripBytes = {};
  final Map<int, int> dripTimes = {};

  /// 这些段的头几次请求（默认第一次）：响应自己写，状态行和响应头照这里的写
  /// （HttpResponse 写不出重复的响应头），后面接长度和整段内容
  final Map<int, List<String>> rawHead = {};
  final Map<int, int> rawHeadTimes = {};

  /// 不认 Range（总是整段给）
  bool ignoreRange = false;

  /// 不写 Content-Length（分块传输）
  bool chunked = false;

  String get url => "http://127.0.0.1:${server.port}/live/index.m3u8";

  static Uint8List body(int n, int size) {
    var out = Uint8List(size);
    for (var i = 0; i < size; i++) {
      out[i] = (n * 31 + i * 7 + (i >> 8)) & 0xff;
    }
    return out;
  }

  String playlist() {
    if (playlistText != null) return playlistText!;
    var out = StringBuffer()
      ..writeln("#EXTM3U")
      ..writeln("#EXT-X-VERSION:3")
      ..writeln("#EXT-X-TARGETDURATION:6")
      ..writeln("#EXT-X-MEDIA-SEQUENCE:$first");
    for (var line in extraHeader) {
      out.writeln(line);
    }
    for (var n = first; n < first + count; n++) {
      var signature = sign[n];
      out
        ..writeln("#EXT-X-PROGRAM-DATE-TIME:2026-12-13T08:00:${n % 60}.000Z")
        ..writeln("#EXTINF:2.000,live")
        ..writeln("seg/$n.ts${signature == null ? "" : "?sig=$signature"}");
    }
    out
      ..writeln("#EXT-X-PREFETCH:seg/${first + count}.ts")
      ..writeln("#EXT-X-PREFETCH:seg/${first + count + 1}.ts");
    if (ended) out.writeln("#EXT-X-ENDLIST");
    return out.toString();
  }

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) {
      unawaited(_handle(request).catchError((_) {}));
    });
  }

  Future<void> _handle(HttpRequest request) async {
    var response = request.response;
    var path = request.uri.path;
    if (path.endsWith("index.m3u8")) {
      playlistRequests++;
      var late = playlistDelayOnce;
      if (late != null) {
        playlistDelayOnce = null;
        await Future<void>.delayed(late);
      }
      if (playlistStatus != 200) {
        response.statusCode = playlistStatus;
        await response.close();
        return;
      }
      response.headers.contentType = ContentType(
        "application",
        "vnd.apple.mpegurl",
      );
      response.write(playlist());
      await response.close();
      return;
    }
    var n = int.parse(path.split("/").last.split(".").first);
    var time = requests[n] = (requests[n] ?? 0) + 1;
    var range = request.headers.value("range");
    (ranges[n] ??= []).add(range);
    (ports[n] ??= []).add(request.connectionInfo?.remotePort ?? 0);
    seen.add(request.headers);
    var delay = headerDelay[n];
    if (delay != null && time <= (headerDelayTimes[n] ?? 1)) {
      await Future<void>.delayed(delay);
    }
    var code = statusFor?.call(n, request.uri) ?? status[n];
    if (code != null) {
      response.statusCode = code;
      await response.close();
      return;
    }
    var data = body(n, size);
    var raw = rawHead[n];
    if (raw != null && time <= (rawHeadTimes[n] ?? 1)) {
      var socket = await response.detachSocket(writeHeaders: false);
      socket.add(
        ascii.encode(
          "${raw.join("\r\n")}\r\n"
          "content-length: ${data.length}\r\nconnection: close\r\n\r\n",
        ),
      );
      socket.add(data);
      try {
        await socket.close();
      } catch (_) {
        // 中转那边先断开了
      }
      socket.destroy();
      return;
    }
    var from = 0;
    if (range != null && !ignoreRange) {
      from = int.parse(RegExp(r"bytes=(\d+)-").firstMatch(range)!.group(1)!);
      response.statusCode = 206;
      response.headers.set("content-range", "bytes $from-${size - 1}/*");
    }
    var part = Uint8List.sublistView(data, from);
    if (!chunked) response.contentLength = part.length;
    var stall = stallAt[n];
    if (stall != null && time <= (stallTimes[n] ?? 1)) {
      response.add(Uint8List.sublistView(part, 0, stall));
      await response.flush();
      // 不再发，也不关
      return;
    }
    var cut = cutAt[n];
    if (cut != null && time <= (cutTimes[n] ?? 1)) {
      // 响应自己写：发到一半把连接断开（分块传输时不写结束块）
      var socket = await response.detachSocket(writeHeaders: false);
      var head = StringBuffer(
        from > 0 || (range != null && !ignoreRange)
            ? "HTTP/1.1 206 Partial Content\r\n"
                  "content-range: bytes $from-${size - 1}/*\r\n"
            : "HTTP/1.1 200 OK\r\n",
      );
      head.write(
        chunked
            ? "transfer-encoding: chunked\r\n\r\n"
            : "content-length: ${part.length}\r\n\r\n",
      );
      socket.add(ascii.encode(head.toString()));
      var sent = Uint8List.sublistView(part, 0, cut);
      if (chunked) {
        socket.add(ascii.encode("${sent.length.toRadixString(16)}\r\n"));
        socket.add(sent);
        socket.add(ascii.encode("\r\n"));
      } else {
        socket.add(sent);
      }
      await socket.flush();
      socket.destroy();
      return;
    }
    var drip = dripBytes[n];
    if (drip != null && time <= (dripTimes[n] ?? 1)) {
      // HttpResponse 攒够 8 KB 再往外发；这里要一点一点发，响应自己写
      var socket = await response.detachSocket(writeHeaders: false);
      var partial = range != null && !ignoreRange;
      socket.add(
        ascii.encode(
          "${partial ? "HTTP/1.1 206 Partial Content\r\n"
                    "content-range: bytes $from-${size - 1}/*\r\n" : "HTTP/1.1 200 OK\r\n"}"
          "content-length: ${part.length}\r\nconnection: close\r\n\r\n",
        ),
      );
      try {
        for (var at = 0; at < part.length; at += drip) {
          var end = at + drip > part.length ? part.length : at + drip;
          socket.add(Uint8List.sublistView(part, at, end));
          await socket.flush();
          await Future<void>.delayed(const Duration(milliseconds: 20));
        }
        await socket.close();
      } catch (_) {
        // 中转那边先断开了
      }
      socket.destroy();
      return;
    }
    var pause = pauseHalf[n];
    if (pause != null) {
      var half = part.length ~/ 2;
      response.add(Uint8List.sublistView(part, 0, half));
      await response.flush();
      await Future<void>.delayed(pause);
      response.add(Uint8List.sublistView(part, half));
      await response.close();
      return;
    }
    response.add(part);
    await response.close();
  }

  Future<void> stop() => server.close(force: true);
}

final _client = HttpClient();

Future<({int status, Uint8List body, HttpHeaders headers})> _get(
  String url,
) async {
  var request = await _client.getUrl(Uri.parse(url));
  var response = await request.close();
  var builder = BytesBuilder(copy: false);
  try {
    await for (var data in response) {
      builder.add(data);
    }
  } catch (_) {
    // 中转把连接断在一半：读到多少算多少
  }
  return (
    status: response.statusCode,
    body: builder.takeBytes(),
    headers: response.headers,
  );
}

Future<String> _text(String url) async => utf8.decode((await _get(url)).body);

/// 本机列表里的分段行
List<String> _segments(String playlist) => [
  for (var line in const LineSplitter().convert(playlist))
    if (line.isNotEmpty && !line.startsWith("#")) line,
];

String _segUrl(String local, String line) =>
    Uri.parse(local).resolve(line).toString();

Future<void> _until(bool Function() test, {int ms = 3000}) async {
  var end = DateTime.now().add(Duration(milliseconds: ms));
  while (!test()) {
    if (DateTime.now().isAfter(end)) {
      fail("等了 $ms 毫秒还没等到");
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

const _fast = HlsLiveRelayTimings(
  firstFetch: Duration(seconds: 2),
  playlistTimeout: Duration(seconds: 2),
  pollLead: Duration.zero,
  pollMin: Duration(milliseconds: 30),
  pollMax: Duration(milliseconds: 30),
  hold: Duration(milliseconds: 600),
  holdAfter: Duration.zero,
  hedge: Duration(milliseconds: 400),
  headerTimeout: Duration(milliseconds: 900),
  stall: Duration(milliseconds: 250),
  retryGap: Duration(milliseconds: 20),
  segmentBudget: Duration(milliseconds: 1500),
  responseDeadline: Duration(milliseconds: 2500),
  idle: Duration(seconds: 30),
  playlistGone: Duration(milliseconds: 100),
  playlistDead: Duration(milliseconds: 400),
);

/// 看“下得慢”的测试用：“不动了换连接”的时间调长，免得先被它接走
const _racing = HlsLiveRelayTimings(
  firstFetch: Duration(seconds: 2),
  playlistTimeout: Duration(seconds: 2),
  pollLead: Duration.zero,
  pollMin: Duration(milliseconds: 30),
  pollMax: Duration(milliseconds: 30),
  hold: Duration(milliseconds: 600),
  holdAfter: Duration.zero,
  hedge: Duration(milliseconds: 400),
  headerTimeout: Duration(milliseconds: 900),
  stall: Duration(seconds: 2),
  raceAfter: Duration(milliseconds: 200),
  raceCheck: Duration(milliseconds: 40),
  raceHold: Duration(seconds: 20),
  retryGap: Duration(milliseconds: 20),
  segmentBudget: Duration(seconds: 6),
  responseDeadline: Duration(seconds: 6),
  idle: Duration(seconds: 30),
);

void main() {
  late _Upstream upstream;
  var relay = HlsLiveRelay.instance;

  setUp(() async {
    HlsLiveRelay.timings = _fast;
    // 多数测试看的是列表本身：新打开时不少列（少列的单独测）
    HlsLiveRelay.startHold = 0;
    upstream = _Upstream();
    await upstream.start();
  });

  tearDown(() async {
    await relay.debugReset();
    await upstream.stop();
    HlsLiveRelay.timings = const HlsLiveRelayTimings();
    HlsLiveRelay.startHold = 1;
    HlsLiveRelay.maxLag = const Duration(seconds: 45);
  });

  group('解析上游列表', () {
    var base = Uri.parse("https://a.example/live/index.m3u8?token=1");

    test('直播列表：序号、时长、时间、绝对地址', () {
      var list = parseHlsLivePlaylist(
        "#EXTM3U\n#EXT-X-TARGETDURATION:6\n#EXT-X-MEDIA-SEQUENCE:7\n"
        "#EXT-X-PROGRAM-DATE-TIME:2026-12-13T08:00:00.000Z\n"
        "#EXTINF:2.000,live\nseg/7.ts?x=1\n"
        "#EXT-X-DISCONTINUITY\n#EXTINF:4.170,live\n"
        "https://b.example/8.ts\n#EXT-X-PREFETCH:https://b.example/9.ts\n",
        base,
      );
      expect(list.unsupported, isNull);
      expect(list.ended, isFalse);
      expect(list.targetDuration, 6);
      expect(list.entries.map((e) => e.sequence), [7, 8]);
      expect(
        list.entries[0].uri.toString(),
        "https://a.example/live/seg/7.ts?x=1",
      );
      expect(list.entries[0].dateTime, "2026-12-13T08:00:00.000Z");
      expect(list.entries[0].duration, "2.000");
      expect(list.entries[1].discontinuity, isTrue);
      expect(list.entries[1].seconds, closeTo(4.17, 0.001));
      expect(list.entries[1].dateTime, isNull);
    });

    test('不支持的格式都说得出原因', () {
      String? why(String body) =>
          parseHlsLivePlaylist("#EXTM3U\n$body", base).unsupported;
      expect(why("#EXT-X-STREAM-INF:BANDWIDTH=1\nlow.m3u8\n"), "主列表");
      expect(
        why('#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXTINF:2,\n1.ts\n'),
        "加密",
      );
      expect(why("#EXT-X-KEY:METHOD=NONE\n#EXTINF:2,\n1.ts\n"), isNull);
      expect(why('#EXT-X-MAP:URI="init.mp4"\n#EXTINF:2,\n1.m4s\n'), "fMP4");
      expect(why("#EXTINF:2,\n#EXT-X-BYTERANGE:100@0\nall.ts\n"), "BYTERANGE");
      expect(
        why('#EXT-X-PART:DURATION=0.3,URI="p.ts"\n#EXTINF:2,\n1.ts\n'),
        "LL-HLS",
      );
      expect(why("#EXTINF:2,\nfile:///c:/x.ts\n"), "分段地址不是 http");
      expect(parseHlsLivePlaylist("<html>", base).unsupported, "不是 HLS 列表");
    });

    test('点播列表算已结束', () {
      var list = parseHlsLivePlaylist(
        "#EXTM3U\n#EXT-X-PLAYLIST-TYPE:VOD\n#EXTINF:2,\n1.ts\n",
        base,
      );
      expect(list.ended, isTrue);
    });
  });

  group('登记', () {
    test('不支持的列表返回 null，用原地址', () async {
      for (var text in [
        "#EXTM3U\n#EXT-X-STREAM-INF:BANDWIDTH=1\nlow.m3u8\n",
        '#EXTM3U\n#EXT-X-KEY:METHOD=AES-128,URI="k"\n#EXTINF:2,\n1.ts\n',
        '#EXTM3U\n#EXT-X-MAP:URI="i.mp4"\n#EXTINF:2,\n1.m4s\n',
        "#EXTM3U\n#EXTINF:2,\n#EXT-X-BYTERANGE:9@0\na.ts\n",
        // 1000 段的点播：不接，也不去下载它的最后几段
        "#EXTM3U\n${[for (var i = 0; i < 1000; i++) "#EXTINF:2,\nseg/$i.ts"].join("\n")}\n#EXT-X-ENDLIST\n",
      ]) {
        upstream.playlistText = text;
        expect(
          await relay.register("${upstream.url}?t=${text.hashCode}"),
          isNull,
        );
      }
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(upstream.requests, isEmpty);
    });

    test('上游取不到列表返回 null', () async {
      upstream.playlistStatus = 500;
      expect(await relay.register(upstream.url), isNull);
      expect(await relay.register("not a url"), isNull);
      expect(await relay.register("file:///c:/a.m3u8"), isNull);
    });

    test('列表用本机地址和自己的序号，时间留着，预告的分段不写', () async {
      var local = (await relay.register(upstream.url))!;
      expect(HlsLiveRelay.isRelayUrl(local), isTrue);
      var response = await _get(local);
      expect(
        response.headers.contentType?.mimeType,
        "application/vnd.apple.mpegurl",
      );
      var text = utf8.decode(response.body);
      expect(text, contains("#EXT-X-MEDIA-SEQUENCE:100"));
      // 上游写 6 秒、分段只有 2 秒：按分段的时长写
      expect(text, contains("#EXT-X-TARGETDURATION:2"));
      expect(
        text,
        contains("#EXT-X-PROGRAM-DATE-TIME:2026-12-13T08:00:40.000Z"),
      );
      expect(text, isNot(contains("PREFETCH")));
      expect(text, isNot(contains("127.0.0.1:${upstream.server.port}")));
      expect(_segments(text), [for (var n = 100; n < 106; n++) "seg/$n.ts"]);
    });

    test('账号相关的请求头不转给上游', () async {
      var local = (await relay.register(
        upstream.url,
        headers: {
          "User-Agent": "UA/1",
          "Referer": "https://kick.com/",
          "Cookie": "session=secret",
          "Authorization": "Bearer secret",
        },
      ))!;
      var text = await _text(local);
      await _get(_segUrl(local, _segments(text).first));
      expect(upstream.seen, isNotEmpty);
      for (var headers in upstream.seen) {
        expect(headers.value("user-agent"), "UA/1");
        expect(headers.value("referer"), "https://kick.com/");
        expect(headers.value("cookie"), isNull);
        expect(headers.value("authorization"), isNull);
        expect(headers.value("accept-encoding"), "identity");
      }
    });
  });

  group('下载和交给播放器', () {
    test('登记后先下载最后 3 段；播放器来读时不再下载一次', () async {
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      expect(upstream.requests.keys.toSet(), {103, 104, 105});
      var response = await _get(_segUrl(local, "seg/103.ts"));
      expect(response.status, 200);
      expect(response.headers.contentType?.mimeType, "video/mp2t");
      expect(response.body, _Upstream.body(103, upstream.size));
      expect(upstream.requests[103], 1);
      // 更早的分段没人读就不下载；有人读时现下
      expect(upstream.requests[100], isNull);
      var early = await _get(_segUrl(local, "seg/100.ts"));
      expect(early.body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 1);
    });

    test('同一段两个连接同时读，上游只请求一次', () async {
      upstream.pauseHalf[100] = const Duration(milliseconds: 100);
      var local = (await relay.register(upstream.url))!;
      var both = await Future.wait([
        _get(_segUrl(local, "seg/100.ts")),
        _get(_segUrl(local, "seg/100.ts")),
      ]);
      expect(both[0].body, _Upstream.body(100, upstream.size));
      expect(both[1].body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 1);
    });

    test('边下边给：上游还没发完，播放器已经收到前一半', () async {
      // 上游中间停 0.8 秒，比“不动了就换连接”的时间短
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        stall: Duration(seconds: 3),
      );
      upstream.pauseHalf[100] = const Duration(milliseconds: 800);
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var request = await _client.getUrl(
        Uri.parse(_segUrl(local, "seg/100.ts")),
      );
      var response = await request.close();
      var received = 0;
      int? halfAt;
      await for (var data in response) {
        received += data.length;
        if (halfAt == null && received >= upstream.size ~/ 2) {
          halfAt = watch.elapsedMilliseconds;
        }
      }
      expect(received, upstream.size);
      expect(halfAt, isNotNull);
      expect(halfAt!, lessThan(500));
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(700));
    });

    test('播放器读到哪，提前下载到后面 3 段', () async {
      upstream.count = 10;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      await _get(_segUrl(local, "seg/102.ts"));
      await _until(
        () => upstream.requests.keys.toSet().containsAll({103, 104, 105}),
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      // 登记时下了最后 3 段（107~109），读 102 以后提前下 103~105；106 还轮不到
      expect(upstream.requests.keys.toSet(), {
        102,
        103,
        104,
        105,
        107,
        108,
        109,
      });
    });

    test('上游没说长度的分段：按分块传输给播放器，断在一半时不写结束块', () async {
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        hedge: Duration(milliseconds: 400),
        headerTimeout: Duration(milliseconds: 600),
        stall: Duration(milliseconds: 600),
        retryGap: Duration(milliseconds: 20),
        segmentBudget: Duration(milliseconds: 1500),
      );
      upstream
        ..chunked = true
        // 登记时只提前下载最后 3 段（103 到 105）：100、101 在播放器来读时才开始下，
        // 给响应头时一定还没下完，长度不知道
        ..count = 6
        // 第 100 段发一半停一会儿；第 101 段每次都发到一半就不动，最后放弃
        ..pauseHalf[100] = const Duration(milliseconds: 200)
        ..stallAt[101] = 20000
        ..stallTimes[101] = 1000;
      var local = (await relay.register(upstream.url))!;
      Future<String> raw(int n) async {
        var uri = Uri.parse(_segUrl(local, "seg/$n.ts"));
        var socket = await Socket.connect(uri.host, uri.port);
        socket.write("GET ${uri.path} HTTP/1.1\r\nHost: ${uri.host}\r\n\r\n");
        var bytes = await socket.fold<List<int>>(
          [],
          (all, data) => all..addAll(data),
        );
        socket.destroy();
        return latin1.decode(bytes);
      }

      var whole = await raw(100);
      expect(whole.toLowerCase(), contains("transfer-encoding: chunked"));
      expect(whole, endsWith("\r\n0\r\n\r\n"));
      var half = await raw(101);
      expect(half.toLowerCase(), contains("transfer-encoding: chunked"));
      expect(half, isNot(endsWith("0\r\n\r\n")));
    });

    test('分块传输（没有长度）的分段也完整', () async {
      upstream.chunked = true;
      var local = (await relay.register(upstream.url))!;
      var response = await _get(_segUrl(local, "seg/104.ts"));
      expect(response.body, _Upstream.body(104, upstream.size));
    });

    test('有速度和统计', () async {
      upstream.size = 400000;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      expect(relay.speedOf(local), greaterThan(0));
      expect(relay.statsOf(local)!.bytes, 1200000);
      expect(relay.speedOf("https://a.example/x.m3u8"), isNull);
      await _get(_segUrl(local, "seg/105.ts"));
      await _until(() => relay.statsOf(local)!.served == 1);
      expect(relay.statsOf(local).toString(), contains("3 段"));
    });
  });

  group('上游出问题', () {
    test('上游是分块传输、连接断在一半：接着下，不把半段当成整段', () async {
      upstream
        ..chunked = true
        ..cutAt[100] = 15000;
      var local = (await relay.register(upstream.url))!;
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 2);
      expect(upstream.ranges[100], [null, "bytes=15000-"]);
    });

    test('下载中途不动：换连接从断的位置接着下，分段完整', () async {
      upstream.stallAt[100] = 15000;
      var local = (await relay.register(upstream.url))!;
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 200);
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 2);
      expect(upstream.ranges[100], [null, "bytes=15000-"]);
      var stats = relay.statsOf(local)!;
      expect(stats.stalls, 1);
      expect(stats.failed, 0);
      expect(stats.cut, 0);
    });

    test('上游不认 Range：整段重下，前面已有的不重复给', () async {
      upstream
        ..stallAt[100] = 15000
        ..ignoreRange = true;
      var local = (await relay.register(upstream.url))!;
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 2);
    });

    test('上游把连接断在一半：接着下，不把半段当成整段', () async {
      upstream.cutAt[100] = 9000;
      var local = (await relay.register(upstream.url))!;
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(upstream.ranges[100], [null, "bytes=9000-"]);
      // 再读一次用的是留着的整段
      var again = await _get(_segUrl(local, "seg/100.ts"));
      expect(again.body.length, upstream.size);
      expect(upstream.requests[100], 2);
    });

    test('迟迟没有响应：再发一个请求，用先回来的', () async {
      upstream.headerDelay[100] = const Duration(milliseconds: 800);
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(watch.elapsedMilliseconds, lessThan(750));
      expect(upstream.requests[100], 2);
      expect(relay.statsOf(local)!.hedges, 1);
    });

    test('404 的分段只请求一次，后面的分段照常下载', () async {
      upstream
        ..count = 4
        ..status.addAll({100: 404, 101: 404, 102: 404});
      var local = (await relay.register(upstream.url))!;
      // 登记时下最后 3 段：101、102 是 404，103 正常
      await _until(() => relay.statsOf(local)!.segments == 1);
      var watch = Stopwatch()..start();
      for (var n in [100, 101, 102]) {
        for (var i = 0; i < 3; i++) {
          expect((await _get(_segUrl(local, "seg/$n.ts"))).status, 404);
        }
      }
      expect(watch.elapsedMilliseconds, lessThan(500));
      expect(upstream.requests[100], 1);
      expect(upstream.requests[101], 1);
      expect(upstream.requests[102], 1);
      var ok = await _get(_segUrl(local, "seg/103.ts"));
      expect(ok.body, _Upstream.body(103, upstream.size));
      expect(upstream.requests[103], 1);
      expect(relay.statsOf(local)!.failed, 3);
    });

    test('签名过期（403）的分段，列表给了新地址就用新的', () async {
      upstream
        ..count = 4
        ..sign[100] = "old"
        ..statusFor = (n, uri) =>
            n == 100 && uri.queryParameters["sig"] != "new" ? 403 : null;
      var local = (await relay.register(upstream.url))!;
      expect((await _get(_segUrl(local, "seg/100.ts"))).status, 404);
      expect(upstream.requests[100], 1);
      upstream.sign[100] = "new";
      var before = upstream.playlistRequests;
      await _until(() => upstream.playlistRequests >= before + 2);
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 200);
      expect(response.body, _Upstream.body(100, upstream.size));
      // 旧地址只请求过一次
      expect(upstream.requests[100], 2);
    });

    test('上游一直报错（500）的分段：重试到时间放弃，之后马上回错误', () async {
      upstream.status[100] = 500;
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 504);
      expect(watch.elapsedMilliseconds, inInclusiveRange(1400, 2600));
      // 重试的间隔越来越长，不是连着请求
      expect(upstream.requests[100]!, inInclusiveRange(4, 12));
      watch.reset();
      expect((await _get(_segUrl(local, "seg/100.ts"))).status, 504);
      expect(watch.elapsedMilliseconds, lessThan(200));
      expect(relay.statsOf(local)!.failed, 1);
      // 别的分段不受影响
      expect((await _get(_segUrl(local, "seg/101.ts"))).status, 200);
    });

    test('一直没有响应的分段：播放器等到时间收到错误', () async {
      upstream
        ..headerDelay[100] = const Duration(seconds: 30)
        ..headerDelayTimes[100] = 1000;
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 504);
      expect(watch.elapsedMilliseconds, lessThan(3000));
      // 每一轮发两个请求（迟迟没有响应时多发的那个）
      expect(upstream.requests[100]!, greaterThanOrEqualTo(2));
      expect(relay.statsOf(local)!.hedges, greaterThanOrEqualTo(1));
    });

    test('下到一半上游再也接不上：把连接断开，不让播放器一直等', () async {
      upstream
        ..stallAt[100] = 15000
        ..stallTimes[100] = 1000;
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 200);
      expect(response.body.length, lessThan(upstream.size));
      expect(
        response.body,
        Uint8List.sublistView(
          _Upstream.body(100, upstream.size),
          0,
          response.body.length,
        ),
      );
      expect(watch.elapsedMilliseconds, lessThan(4000));
      expect(relay.statsOf(local)!.cut, 1);
    });

    test('同一个响应头出现两次：照常下载，不让分段一直挂着', () async {
      upstream
        ..rawHead[100] = [
          "HTTP/1.1 200 OK",
          "x-amz-cf-pop: NRT57-P2",
          "x-amz-cf-pop: NRT57-P2",
          "x-served-by: a",
          "x-served-by: b",
        ]
        ..rawHeadTimes[100] = 1000;
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 200);
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(upstream.requests[100], 1);
      var stats = relay.statsOf(local)!;
      expect(stats.retries, 0);
      expect(stats.failed, 0);
    });

    test('Content-Range 写得不合规：这个响应不用，重试后分段完整', () async {
      upstream.rawHead[100] = [
        "HTTP/1.1 206 Partial Content",
        "content-range: bytes 99999999999999999999999999-1/*",
        "content-range: bytes 0-1/*",
      ];
      var local = (await relay.register(upstream.url))!;
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.status, 200);
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(watch.elapsedMilliseconds, lessThan(1000));
      expect(upstream.requests[100], 2);
      var stats = relay.statsOf(local)!;
      expect(stats.retries, 1);
      expect(stats.failed, 0);
    });
  });

  group('列表', () {
    test('上游往前滑：新分段接在后面，滑出去的不再列', () async {
      var local = (await relay.register(upstream.url))!;
      upstream.first = 102;
      await _until(() => upstream.playlistRequests >= 3);
      var text = await _text(local);
      expect(text, contains("#EXT-X-MEDIA-SEQUENCE:102"));
      expect(_segments(text), [for (var n = 102; n < 108; n++) "seg/$n.ts"]);
      expect(text, isNot(contains("DISCONTINUITY")));
    });

    test('上游的序号跳了：本机序号照样连续，跳的地方标出来', () async {
      upstream.count = 3;
      var local = (await relay.register(upstream.url))!;
      expect(_segments(await _text(local)), [
        "seg/100.ts",
        "seg/101.ts",
        "seg/102.ts",
      ]);
      // 100~102 之后直接是 105~107
      upstream.first = 105;
      await _until(() => relay.statsOf(local)!.gaps == 1);
      var text = await _text(local);
      expect(text, contains("#EXT-X-MEDIA-SEQUENCE:103"));
      expect(_segments(text), ["seg/103.ts", "seg/104.ts", "seg/105.ts"]);
      var lines = const LineSplitter().convert(text);
      var mark = lines.indexOf("#EXT-X-DISCONTINUITY");
      expect(mark, greaterThan(0));
      expect(
        lines.sublist(mark).firstWhere((e) => e.startsWith("seg/")),
        "seg/103.ts",
      );
      expect("#EXT-X-DISCONTINUITY".allMatches(text).length, 1);
      // 本机的 103 是上游的 105
      var response = await _get(_segUrl(local, "seg/103.ts"));
      expect(response.body, _Upstream.body(105, upstream.size));
    });

    test('序号倒退（重新推流）：只接最后 3 段', () async {
      var local = (await relay.register(upstream.url))!;
      upstream
        ..first = 0
        ..count = 8
        ..sign.addAll({for (var n = 0; n < 8; n++) n: "restart"});
      await _until(() => relay.statsOf(local)!.gaps == 1);
      var text = await _text(local);
      expect(_segments(text), ["seg/106.ts", "seg/107.ts", "seg/108.ts"]);
      expect(text, contains("#EXT-X-DISCONTINUITY\n"));
      var response = await _get(_segUrl(local, "seg/106.ts"));
      expect(response.body, _Upstream.body(5, upstream.size));
    });

    test('比已有的还旧的列表不用', () async {
      var local = (await relay.register(upstream.url))!;
      upstream.first = 103;
      await _until(() => upstream.playlistRequests >= 3);
      var before = _segments(await _text(local));
      upstream.first = 101;
      var requests = upstream.playlistRequests;
      await _until(() => upstream.playlistRequests >= requests + 2);
      expect(_segments(await _text(local)), before);
      expect(relay.statsOf(local)!.gaps, 0);
    });

    test('没有新分段时先不回，有了马上回', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      var watch = Stopwatch()..start();
      Timer(const Duration(milliseconds: 250), () => upstream.first = 101);
      var text = await _text(local);
      expect(_segments(text).last, "seg/106.ts");
      expect(watch.elapsedMilliseconds, inInclusiveRange(200, 550));
    });

    test('一直没有新分段：等到时间回原来的', () async {
      var local = (await relay.register(upstream.url))!;
      var first = await _text(local);
      var watch = Stopwatch()..start();
      expect(await _text(local), first);
      expect(watch.elapsedMilliseconds, inInclusiveRange(550, 1500));
    });

    test('刚给过列表马上又来读的不用等', () async {
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        hold: Duration(seconds: 2),
        holdAfter: Duration(milliseconds: 500),
      );
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      var watch = Stopwatch()..start();
      await _text(local);
      expect(watch.elapsedMilliseconds, lessThan(300));
    });

    test('播放器还有分段没读完时来读列表：不用等', () async {
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        hold: Duration(seconds: 2),
        holdAfter: Duration.zero,
        stall: Duration(seconds: 3),
      );
      // 第 105 段上游发到一半停 0.9 秒：播放器的这个请求一直没读完
      upstream.pauseHalf[105] = const Duration(milliseconds: 900);
      var local = (await relay.register(upstream.url))!;
      var first = await _text(local);
      var reading = _get(_segUrl(local, "seg/105.ts"));
      await Future<void>.delayed(const Duration(milliseconds: 150));
      var watch = Stopwatch()..start();
      expect(await _text(local), first);
      expect(watch.elapsedMilliseconds, lessThan(400));
      expect((await reading).body, _Upstream.body(105, upstream.size));
      // 读完以后再来读列表：照常等新分段
      watch.reset();
      expect(await _text(local), first);
      expect(watch.elapsedMilliseconds, greaterThanOrEqualTo(1800));
    });

    test('播放器隔很短又来读（分段很短时）：新分段照样会列出来', () async {
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        hold: Duration(milliseconds: 200),
        holdAfter: Duration(milliseconds: 500),
      );
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      Timer(const Duration(milliseconds: 700), () => upstream.first = 101);
      var last = "";
      for (var i = 0; i < 10 && last != "seg/106.ts"; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 300));
        last = _segments(await _text(local)).last;
      }
      expect(last, "seg/106.ts");
    });

    test('新打开时最新的一段先不列，下一次刷新再给；先下载最后 4 段', () async {
      HlsLiveRelay.startHold = 1;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 4);
      expect(upstream.requests.keys.toSet(), {102, 103, 104, 105});
      var watch = Stopwatch()..start();
      var first = await _text(local);
      expect(_segments(first).last, "seg/104.ts");
      expect(_segments(first).length, 5);
      // 下一次刷新：没列的那一段算新的，不用等
      var second = await _text(local);
      expect(_segments(second).last, "seg/105.ts");
      expect(watch.elapsedMilliseconds, lessThan(400));
    });

    test('新打开后马上又读一次：和上一次给的一样', () async {
      HlsLiveRelay.startHold = 1;
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        holdAfter: Duration(milliseconds: 500),
      );
      var local = (await relay.register(upstream.url))!;
      var first = await _text(local);
      expect(await _text(local), first);
      expect(_segments(first).last, "seg/104.ts");
    });

    test('列表很短时不少列', () async {
      HlsLiveRelay.startHold = 1;
      upstream.count = 3;
      var local = (await relay.register(upstream.url))!;
      expect(_segments(await _text(local)).length, 3);
    });

    test('上游结束：列表带上 EXT-X-ENDLIST', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      upstream.ended = true;
      var text = await _text(local);
      expect(text, contains("#EXT-X-ENDLIST"));
    });

    test('上游列表一直 404：播放器读列表时回错误，由 App 重新取地址', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      upstream.playlistStatus = 404;
      await _until(() => relay.statsOf(local)!.playlistFails >= 2);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect((await _get(local)).status, 404);
      // 再登记同一个地址：重新来，这时上游还是 404，返回 null
      expect(await relay.register(upstream.url), isNull);
      upstream.playlistStatus = 200;
      var again = await relay.register(upstream.url);
      expect(again, isNotNull);
      expect(again, isNot(local));
    });

    test('上游列表偶尔取不到：先用已有的，恢复后接着来', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      upstream.playlistStatus = 500;
      await _until(() => relay.statsOf(local)!.playlistFails >= 2);
      upstream
        ..playlistStatus = 200
        ..first = 101;
      var text = await _text(local);
      expect(_segments(text).last, "seg/106.ts");
    });

    test('列表请求迟迟不回：再发一个，新分段照样及时拿到', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      upstream
        ..playlistDelayOnce = const Duration(seconds: 2)
        ..first = 101;
      var watch = Stopwatch()..start();
      var text = await _text(local);
      expect(_segments(text).last, "seg/106.ts");
      // 多发的请求在 0.4 秒后发出，不用等迟回的那个（2 秒）
      expect(watch.elapsedMilliseconds, inInclusiveRange(350, 1200));
    });

    test('列表中途变成不支持的格式：这一路结束', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      upstream.extraHeader = ['#EXT-X-KEY:METHOD=AES-128,URI="k"'];
      await _until(() => relay.statsOf(local) != null, ms: 100);
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect((await _get(local)).status, 502);
    });
  });

  group('下得慢', () {
    test('连接没断但很慢：再开一个连接从当时的位置接着下，分段完整', () async {
      HlsLiveRelay.timings = _racing;
      // 每秒约 1 万字节；4 万字节的分段时长 2 秒，播放要每秒 2 万
      upstream.dripBytes[100] = 200;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      // 只靠原来的连接要 4 秒
      expect(watch.elapsedMilliseconds, lessThan(1500));
      expect(upstream.requests[100], 2);
      expect(upstream.ranges[100]!.first, isNull);
      expect(upstream.ranges[100]!.last, startsWith("bytes="));
      var stats = relay.statsOf(local)!;
      expect(stats.races, 1);
      expect(stats.raceWins, 1);
      expect(stats.stalls, 0);
      expect(stats.retries, 0);
      expect(stats.failed, 0);
    });

    test('另开的一定是新连接，接上以后留着的旧连接不再用', () async {
      HlsLiveRelay.timings = _racing;
      upstream.dripBytes[100] = 200;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      // 开头下载的几段用过的连接都还留着
      var old = {for (var list in upstream.ports.values) ...list};
      await _get(_segUrl(local, "seg/100.ts"));
      expect(relay.statsOf(local)!.raceWins, 1);
      var racer = upstream.ports[100]!.last;
      expect(old, isNot(contains(racer)));
      // 之后下载的分段也不走旧连接
      upstream.first = 104;
      await _get(_segUrl(local, "seg/105.ts"));
      await _until(() => upstream.requests[108] == 1);
      for (var n = 106; n < 109; n++) {
        expect(old, isNot(contains(upstream.ports[n]!.single)), reason: "$n");
      }
    });

    test('上游不认 Range：新开的连接整段从头下，已有的部分不重复给', () async {
      HlsLiveRelay.timings = _racing;
      upstream
        ..dripBytes[100] = 200
        ..ignoreRange = true;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      var watch = Stopwatch()..start();
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(watch.elapsedMilliseconds, lessThan(1500));
      expect(upstream.requests[100], 2);
      expect(relay.statsOf(local)!.raceWins, 1);
    });

    test('新开的连接没有更快：用原来的下完，一段时间内不再开', () async {
      HlsLiveRelay.timings = _racing;
      // 两次请求都慢：每秒不到 3000 字节，播放要每秒 4000
      upstream
        ..size = 8000
        ..dripBytes.addAll({100: 60, 101: 60})
        ..dripTimes.addAll({100: 2, 101: 2});
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 2);
      var stats = relay.statsOf(local)!;
      expect(stats.races, 1);
      expect(stats.raceWins, 0);
      expect(stats.late, greaterThanOrEqualTo(1));
      // 下一段也慢：还在“不再开”的时间里
      var next = await _get(_segUrl(local, "seg/101.ts"));
      expect(next.body, _Upstream.body(101, upstream.size));
      expect(upstream.requests[101], 1);
      expect(relay.statsOf(local)!.races, 1);
    });

    test('新开的请求报错：不算数，原来的照常下完', () async {
      HlsLiveRelay.timings = _racing;
      upstream
        ..size = 8000
        ..dripBytes[100] = 60
        ..statusFor = (n, uri) =>
            n == 100 && upstream.requests[100] == 2 ? 500 : null;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      var response = await _get(_segUrl(local, "seg/100.ts"));
      expect(response.body, _Upstream.body(100, upstream.size));
      expect(upstream.requests[100], 2);
      var stats = relay.statsOf(local)!;
      expect(stats.races, 1);
      expect(stats.raceWins, 0);
      expect(stats.retries, 0);
      expect(stats.failed, 0);
    });

    test('刚打开时有一个连接特别慢：那一段再开连接，不拖住开头', () async {
      HlsLiveRelay.timings = _racing;
      upstream.dripBytes[103] = 200;
      var watch = Stopwatch()..start();
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3, ms: 2500);
      expect(watch.elapsedMilliseconds, lessThan(1800));
      expect(upstream.requests[103], 2);
      expect(relay.statsOf(local)!.raceWins, 1);
      var response = await _get(_segUrl(local, "seg/103.ts"));
      expect(response.body, _Upstream.body(103, upstream.size));
    });

    test('最近几段下载得有多快', () async {
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      var supply = relay.supplyOf(local)!;
      expect(supply.segmentSeconds, 2.0);
      expect(supply.ratio, greaterThan(2));
      expect(relay.supplyOf("http://127.0.0.1:1/hlsl/none/index.m3u8"), isNull);
    });

    test('正在下的分段已经比它的时长还久：不等下完就算慢', () async {
      // 不让它另开连接、也不当成不动：就看这一段慢慢下
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        stall: Duration(seconds: 5),
        raceAfter: Duration(seconds: 30),
      );
      upstream
        ..size = 8000
        ..dripBytes[100] = 40;
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      var reading = _get(_segUrl(local, "seg/100.ts"));
      await Future<void>.delayed(const Duration(milliseconds: 2600));
      expect(relay.supplyOf(local)!.ratio, lessThan(1));
      expect((await reading).body, _Upstream.body(100, upstream.size));
      expect(relay.statsOf(local)!.late, 1);
    });
  });

  group('播放器落后', () {
    test('它要读的分段滑出上游列表：照样列着，接着读得到', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      await _get(_segUrl(local, "seg/100.ts"));
      var before = upstream.playlistRequests;
      upstream.first = 104;
      await _until(() => upstream.playlistRequests >= before + 2);
      var text = await _text(local);
      expect(text, contains("#EXT-X-MEDIA-SEQUENCE:100"));
      expect(_segments(text), [for (var n = 100; n < 110; n++) "seg/$n.ts"]);
      var response = await _get(_segUrl(local, "seg/101.ts"));
      expect(response.body, _Upstream.body(101, upstream.size));
      // 读过去以后，前面的不再列
      await _get(_segUrl(local, "seg/107.ts"));
      expect(_segments(await _text(local)).first, "seg/104.ts");
    });

    test('落后太多：照上游的列，让它跳到列表开头', () async {
      HlsLiveRelay.maxLag = const Duration(seconds: 10);
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      await _get(_segUrl(local, "seg/100.ts"));
      var before = upstream.playlistRequests;
      upstream.first = 104;
      await _until(() => upstream.playlistRequests >= before + 2);
      var text = await _text(local);
      expect(text, contains("#EXT-X-MEDIA-SEQUENCE:104"));
      expect(_segments(text), [for (var n = 104; n < 110; n++) "seg/$n.ts"]);
    });

    test('照样列着的分段上游已经删了：读它得到 404，后面的照常', () async {
      upstream.status[102] = 404;
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      await _get(_segUrl(local, "seg/100.ts"));
      await _until(() => upstream.requests[102] == 1);
      var before = upstream.playlistRequests;
      upstream.first = 104;
      await _until(() => upstream.playlistRequests >= before + 2);
      expect(_segments(await _text(local)).first, "seg/100.ts");
      expect((await _get(_segUrl(local, "seg/102.ts"))).status, 404);
      var response = await _get(_segUrl(local, "seg/103.ts"));
      expect(response.body, _Upstream.body(103, upstream.size));
      expect(upstream.requests[102], 1);
    });
  });

  group('播放器没在读', () {
    test('没人读就不再取列表，再来读时先取一次新的', () async {
      HlsLiveRelay.timings = const HlsLiveRelayTimings(
        pollLead: Duration.zero,
        pollMin: Duration(milliseconds: 30),
        pollMax: Duration(milliseconds: 30),
        holdAfter: Duration.zero,
        idle: Duration(milliseconds: 300),
      );
      var local = (await relay.register(upstream.url))!;
      await _until(() => relay.statsOf(local)!.segments == 3);
      await Future<void>.delayed(const Duration(milliseconds: 500));
      var quiet = upstream.playlistRequests;
      await Future<void>.delayed(const Duration(milliseconds: 300));
      expect(upstream.playlistRequests, quiet);
      upstream.first = 110;
      var text = await _text(local);
      expect(upstream.playlistRequests, quiet + 1);
      // 中间隔了 4 段：接在后面，标上不连续
      expect(_segments(text).length, 6);
      expect(text, contains("#EXT-X-DISCONTINUITY"));
      // 停下的时候下载好的清掉了，再读时重新下载
      expect((await _get(_segUrl(local, _segments(text).last))).status, 200);
    });

    test('release：马上丢掉这一路', () async {
      var local = (await relay.register(upstream.url))!;
      relay.release(local);
      expect((await _get(local)).status, 404);
      expect(relay.statsOf(local), isNull);
      var requests = upstream.playlistRequests;
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(upstream.playlistRequests, requests);
    });

    test('同一个地址再登记：还是原来那个本机地址，当作重新打开', () async {
      var local = (await relay.register(upstream.url))!;
      await _text(local);
      await _get(_segUrl(local, "seg/100.ts"));
      upstream.first = 101;
      expect(await relay.register(upstream.url), local);
      // 重新打开后第一次读列表马上给，而且是新的
      var watch = Stopwatch()..start();
      var text = await _text(local);
      expect(watch.elapsedMilliseconds, lessThan(300));
      expect(_segments(text).last, "seg/106.ts");
    });

    test('很久没人读的登记清掉', () async {
      var local = (await relay.register(upstream.url))!;
      relay.debugSweep(DateTime.now().add(const Duration(minutes: 3)));
      expect(relay.statsOf(local), isNull);
    });
  });

  test('不是本机中转的地址', () {
    expect(
      HlsLiveRelay.isRelayUrl("http://127.0.0.1:1/hlsl/ab/index.m3u8"),
      isTrue,
    );
    expect(
      HlsLiveRelay.isRelayUrl("http://127.0.0.1:1/hlsr/1/index.m3u8"),
      isFalse,
    );
    expect(
      HlsLiveRelay.isRelayUrl("https://a.example/hlsl/1/index.m3u8"),
      isFalse,
    );
  });
}
