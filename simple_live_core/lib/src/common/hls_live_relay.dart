import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io' as io;
import 'dart:math';
import 'dart:typed_data';

import 'package:simple_live_core/src/common/core_log.dart';
import 'package:simple_live_core/src/common/smart_dns.dart';

/// HLS 直播的本机中转（Kick 用）：边下边给、卡住时续传
///
/// 直接把地址交给 libmpv 时，每一段都要新建一次 HTTPS 连接、一段下完再下一段；连接中途不动时
/// 要等播放器的超时（15 秒），之后这一段剩下的部分直接跳过，画面和声音都会断一下。
///
/// 这里给播放器一个本机地址 `http://127.0.0.1:端口/hlsl/<编号>/index.m3u8`：
/// - 列表由这里按上游出新分段的节奏去取，播放器来读时马上给；还没有新分段时先不回，
///   等到有了再回（最多 [HlsLiveRelayTimings.hold]），播放器不用自己隔几秒再问一次；
/// - 分段用长连接下载，新分段一出现就开始，同时最多 [maxParallel] 段；
/// - 下到多少给播放器多少，不等整段下完；同一段只下载一次；
/// - 连接不动了（[HlsLiveRelayTimings.stall]）就换一个连接从断的位置接着下（Range），
///   播放器那边只是慢一下，分段是完整的；迟迟没有响应时再发一个请求，用先回来的；
/// - 连接没断但一直很慢（跟不上播放）时再开一个连接一起下，哪边先给出后面的字节就接哪边的，
///   慢的那个连接随后关掉。长连接会一直复用，慢的那一个不关掉的话，之后每隔一段都慢；
/// - 播放器落后到上游列表以外时，它接下来要读的分段照样列着，不让它整段整段地跳过去
///   （落后超过 [maxLag] 时除外）；
/// - 403、404 的分段不重试；列表里同一段换了地址时用新的；
/// - 给播放器的列表用自己的连续序号，上游的序号跳了就标上 `EXT-X-DISCONTINUITY`。
///
/// 只支持不加密的 MPEG-TS 直播列表。加密、fMP4（EXT-X-MAP）、BYTERANGE、LL-HLS、主列表、
/// 点播列表都不接：[register] 返回 null，调用方照旧用原地址。
///
/// 只监听 127.0.0.1；转给上游的请求头里去掉 Cookie、Authorization；日志里不写完整地址。
class HlsLiveRelay {
  HlsLiveRelay._();

  static final HlsLiveRelay instance = HlsLiveRelay._();

  /// 各种等待时间（测试里调短）
  static HlsLiveRelayTimings timings = const HlsLiveRelayTimings();

  /// 同一路同时下载的分段数。播放器正在等的分段不受这个限制
  static const int maxParallel = 3;

  /// ffmpeg 从列表的倒数第 3 段开始播
  static const int startSegments = 3;

  /// 播放器新打开时，最新的这几段先不列出来：它从更早的位置开始播，缓冲多这几段。
  /// 这里起播比直接播快两三秒，不这样做的话缓冲反而比直接播少一段（实测中位数 4.2 秒对 6.2 秒）
  static int startHold = 1;

  /// 播放器读到第 n 段时，提前下载到第 n + [ahead] 段
  static const int ahead = 3;

  /// 播放器读过的分段再留几段（它重试时不用重新下载）
  static const int keepBehind = 2;

  /// 一路在内存里最多留这么多字节，多了先丢最早的
  static const int maxBytes = 48 * 1024 * 1024;

  /// 播放器落后最新的分段这么久以内，它要读的分段滑出上游列表后照样列着；再久就让它跳到
  /// 上游列表的开头
  static Duration maxLag = const Duration(seconds: 45);

  /// 分段主机的地址用 [SmartDns] 挑（几家解析的结果里连得最快的）。关着时照系统解析
  static bool smartDns = false;

  /// 登记最多留几路
  static const int maxStreams = 6;

  /// 播放器多久没来读就丢掉这一路的登记
  static const Duration disposeAfter = Duration(minutes: 2);

  io.HttpServer? _server;
  Future<io.HttpServer>? _starting;
  final Map<String, _LiveStream> _byUrl = {};
  final Map<String, _LiveStream> _byId = {};
  io.HttpClient? _client;
  Timer? _sweeper;
  final Random _random = Random.secure();

  /// 是否是这里的本机地址
  static bool isRelayUrl(String url) =>
      url.startsWith("http://127.0.0.1:") && url.contains("/hlsl/");

  /// 登记一路直播，返回给播放器的本机地址。先取一次上游列表（最多等
  /// [HlsLiveRelayTimings.firstFetch]）：取不到或者不是支持的格式时返回 null。
  /// [headers] 是请求原地址时带的请求头
  Future<String?> register(String url, {Map<String, String>? headers}) async {
    var uri = Uri.tryParse(url);
    if (uri == null ||
        !(uri.isScheme("http") || uri.isScheme("https")) ||
        uri.host.isEmpty) {
      return null;
    }
    io.HttpServer server;
    try {
      server = await _ensureServer();
    } catch (e) {
      CoreLog.w("HLS 直播中转：本机服务没启动（${_brief(e)}），用原地址");
      return null;
    }
    var cleaned = _cleanHeaders(headers);
    var stream = _byUrl[url];
    if (stream != null) {
      // 同一个地址再登记（重新打开）：接着用，列表先取一次新的
      stream.headers = cleaned;
      if (stream.usable && await stream.reopen()) {
        return stream.localUrl(server.port);
      }
      _remove(stream);
    }
    stream = _LiveStream(
      id: _newId(),
      url: url,
      upstream: uri,
      headers: cleaned,
    );
    if (!await stream.start()) {
      stream.dispose();
      return null;
    }
    _byUrl[url] = stream;
    _byId[stream.id] = stream;
    _trim();
    _sweeper ??= Timer.periodic(const Duration(seconds: 15), (_) => _sweep());
    return stream.localUrl(server.port);
  }

  /// 不再播这一路（关掉直播间、换了地址）：马上停下，登记丢掉
  void release(String localUrl) {
    var stream = _find(localUrl);
    if (stream != null) {
      _remove(stream);
    }
  }

  /// 这一路最近几秒从上游下载的速度（字节/秒）；不是这里的地址时为 null
  double? speedOf(String localUrl) => _find(localUrl)?.speed.rate();

  /// 这一路累计的统计；不是这里的地址时为 null
  HlsLiveRelayStats? statsOf(String localUrl) =>
      _find(localUrl)?.stats.snapshot();

  /// 这一路最近几段下载得有多快（相对播放速度）；还没下完过分段、不是这里的地址时为 null
  HlsLiveRelaySupply? supplyOf(String localUrl) => _find(localUrl)?.supply();

  /// 测试用：丢掉全部登记，关掉连接
  Future<void> debugReset() async {
    for (var stream in _byId.values.toList()) {
      stream.dispose();
    }
    _byUrl.clear();
    _byId.clear();
    _sweeper?.cancel();
    _sweeper = null;
    _client?.close(force: true);
    _client = null;
  }

  _LiveStream? _find(String localUrl) {
    if (!isRelayUrl(localUrl)) return null;
    var parts = Uri.tryParse(localUrl)?.pathSegments ?? const <String>[];
    return parts.length >= 2 ? _byId[parts[1]] : null;
  }

  /// 分段所在的主机（[smartDns] 只管这些；列表的主机照系统解析）
  final Set<String> _segmentHosts = {};

  /// 各路共用的 HttpClient（连接留着接着用）
  io.HttpClient get _shared => _client ??= _newClient();

  /// 另开的连接明显更快：以后都用它那个 HttpClient。原来那个留着的长连接里有慢的，
  /// 空着的马上关掉，正在下的照常下完
  void _adopt(io.HttpClient client) {
    var old = _client;
    if (identical(old, client)) return;
    _client = client;
    old?.close();
  }

  io.HttpClient _newClient() => io.HttpClient()
    ..connectionTimeout = const Duration(seconds: 5)
    ..idleTimeout = const Duration(seconds: 20)
    ..maxConnectionsPerHost = 8
    ..connectionFactory = (uri, proxyHost, proxyPort) => SmartDns.connect(
      uri,
      proxyHost: proxyHost,
      proxyPort: proxyPort,
      smart: smartDns && _segmentHosts.contains(uri.host),
    );

  String _newId() {
    var bytes = List<int>.generate(8, (_) => _random.nextInt(256));
    return bytes.map((e) => e.toRadixString(16).padLeft(2, "0")).join();
  }

  /// 转给上游的请求头：账号相关的、由连接自己决定的都不带
  static Map<String, String> _cleanHeaders(Map<String, String>? headers) {
    const dropped = {
      "cookie",
      "authorization",
      "proxy-authorization",
      "host",
      "range",
      "accept-encoding",
      "connection",
      "content-length",
    };
    return {
      for (var entry in (headers ?? const <String, String>{}).entries)
        if (!dropped.contains(entry.key.toLowerCase())) entry.key: entry.value,
    };
  }

  Future<io.HttpServer> _ensureServer() {
    var server = _server;
    if (server != null) return Future.value(server);
    return _starting ??= io.HttpServer.bind(io.InternetAddress.loopbackIPv4, 0)
        .then((s) {
          _server = s;
          s.listen(_handle, onError: (e) => CoreLog.error(e));
          return s;
        })
        .whenComplete(() => _starting = null);
  }

  void _remove(_LiveStream stream) {
    stream.dispose();
    _byId.remove(stream.id);
    if (identical(_byUrl[stream.url], stream)) {
      _byUrl.remove(stream.url);
    }
  }

  void _trim() {
    if (_byId.length <= maxStreams) return;
    var oldest = _byId.values.toList()
      ..sort((a, b) => a.lastRequest.compareTo(b.lastRequest));
    for (var stream in oldest.take(_byId.length - maxStreams)) {
      _remove(stream);
    }
  }

  void _sweep([DateTime? now]) {
    now ??= DateTime.now();
    for (var stream in _byId.values.toList()) {
      var deadAt = stream.deadAt;
      if ((deadAt != null &&
              now.difference(deadAt) > const Duration(seconds: 30)) ||
          now.difference(stream.lastRequest) > disposeAfter) {
        _remove(stream);
      }
    }
    if (_byId.isEmpty) {
      _sweeper?.cancel();
      _sweeper = null;
    }
  }

  /// 测试用：按 [now] 的时间清一次
  void debugSweep(DateTime now) => _sweep(now);

  Future<void> _handle(io.HttpRequest request) async {
    var response = request.response;
    try {
      var parts = request.uri.pathSegments;
      var stream = parts.length >= 3 && parts[0] == "hlsl"
          ? _byId[parts[1]]
          : null;
      if (stream == null || request.method != "GET") {
        response.statusCode = io.HttpStatus.notFound;
        await response.close();
        return;
      }
      if (parts.length == 3 && parts[2] == "index.m3u8") {
        await stream.servePlaylist(request);
        return;
      }
      var seq = parts.length == 4 && parts[2] == "seg"
          ? int.tryParse(parts[3].split(".").first)
          : null;
      if (seq == null) {
        response.statusCode = io.HttpStatus.notFound;
        await response.close();
        return;
      }
      await stream.serveSegment(request, seq);
    } catch (e) {
      CoreLog.w("HLS 直播中转：${request.uri.path} ${_brief(e)}");
      try {
        response.statusCode = io.HttpStatus.badGateway;
        await response.close();
      } catch (_) {}
    }
  }
}

/// [HlsLiveRelay] 的各种等待时间
class HlsLiveRelayTimings {
  const HlsLiveRelayTimings({
    this.firstFetch = const Duration(seconds: 4),
    this.playlistTimeout = const Duration(seconds: 4),
    this.pollLead = const Duration(milliseconds: 350),
    this.pollMin = const Duration(milliseconds: 400),
    this.pollMax = const Duration(seconds: 6),
    this.hold = const Duration(seconds: 4),
    this.holdAfter = const Duration(milliseconds: 800),
    this.hedge = const Duration(milliseconds: 1500),
    this.headerTimeout = const Duration(seconds: 4),
    this.stall = const Duration(milliseconds: 2500),
    this.raceAfter = const Duration(milliseconds: 1500),
    this.raceCheck = const Duration(milliseconds: 400),
    this.raceHold = const Duration(seconds: 30),
    this.retryGap = const Duration(milliseconds: 200),
    this.segmentBudget = const Duration(seconds: 10),
    this.responseDeadline = const Duration(seconds: 11),
    this.idle = const Duration(seconds: 12),
    this.playlistGone = const Duration(seconds: 2),
    this.playlistDead = const Duration(seconds: 12),
    this.report = const Duration(minutes: 1),
  });

  /// 登记时第一次取列表最多等多久
  final Duration firstFetch;

  /// 之后每次取列表最多等多久
  final Duration playlistTimeout;

  /// 列表有了新分段以后，比“一段的时长”提前这么久去取下一次
  final Duration pollLead;

  /// 列表没变时隔多久再取
  final Duration pollMin;

  /// 两次取列表最多隔多久
  final Duration pollMax;

  /// 播放器来读列表而还没有新分段时，最多让它等多久
  final Duration hold;

  /// 播放器新打开后这么久之内又来读列表的，马上给和上一次一样的（正常刷新要隔一段的时长）
  final Duration holdAfter;

  /// 分段请求这么久没有响应就再发一个，用先回来的
  final Duration hedge;

  /// 分段请求最多等多久的响应
  final Duration headerTimeout;

  /// 分段下载中这么久没有数据就换连接接着下
  final Duration stall;

  /// 分段开始收到数据这么久以后还是跟不上播放，就再开一个连接一起下
  final Duration raceAfter;

  /// 隔多久看一次各段下载得快不快（连着两次都慢，再开连接）
  final Duration raceCheck;

  /// 再开的连接没有更快时，这么久之内不再开（连着没用时加倍，最多 4 倍）：
  /// 各个连接都慢说明是整条线路慢，多开只会更挤
  final Duration raceHold;

  /// 分段重试前等多久（连着失败时加倍，最多 2 秒）
  final Duration retryGap;

  /// 一个分段这么久没有任何进展就放弃
  final Duration segmentBudget;

  /// 播放器请求分段后最多等多久的第一个字节（要比播放器的超时短）
  final Duration responseDeadline;

  /// 播放器这么久没来读，就先不取列表、不下载，下载好的分段清掉
  final Duration idle;

  /// 上游列表连着 403、404 这么久，当作这一路已经结束
  final Duration playlistGone;

  /// 上游列表连着取不到这么久，让播放器结束（由 App 重新取地址）
  final Duration playlistDead;

  /// 隔多久在日志里写一行统计
  final Duration report;
}

/// 一路的统计
class HlsLiveRelayStats {
  const HlsLiveRelayStats({
    required this.segments,
    required this.bytes,
    required this.retries,
    required this.stalls,
    required this.hedges,
    required this.failed,
    required this.gaps,
    required this.playlistFetches,
    required this.playlistFails,
    required this.served,
    required this.cut,
    this.races = 0,
    this.raceWins = 0,
    this.late = 0,
  });

  /// 下载完的分段数、字节数
  final int segments;
  final int bytes;

  /// 下得太慢而再开一个连接的次数，其中新连接接上了（比原来的快）的次数
  final int races;
  final int raceWins;

  /// 下载用的时间比分段本身的时长还长的分段数
  final int late;

  /// 分段重试的次数，其中下载中途不动而换连接的次数
  final int retries;
  final int stalls;

  /// 迟迟没有响应而多发的请求数
  final int hedges;

  /// 放弃的分段数
  final int failed;

  /// 上游序号跳变的次数
  final int gaps;

  /// 取上游列表的次数、失败的次数
  final int playlistFetches;
  final int playlistFails;

  /// 完整交给播放器的分段数、给到一半断开的分段数
  final int served;
  final int cut;

  @override
  String toString() =>
      "$segments 段 ${(bytes / 1024 / 1024).toStringAsFixed(1)} MB，"
      "重试 $retries 次（其中连接停住 $stalls 次），多发请求 $hedges 次，"
      "太慢另开连接 $races 次（接上 $raceWins 次），下得比播放慢 $late 段，"
      "放弃 $failed 段，给播放器 $served 段（中断 $cut 段），"
      "列表 $playlistFetches 次（失败 $playlistFails 次），序号跳变 $gaps 次";
}

/// 一路最近的下载情况（App 按它决定要不要追帧）
class HlsLiveRelaySupply {
  const HlsLiveRelaySupply({required this.ratio, required this.segmentSeconds});

  /// 最近几段的下载速度是播放速度的几倍：1 表示刚好跟得上，2 表示一段 4 秒的分段 2 秒下完
  final double ratio;

  /// 一段的时长（秒）
  final double segmentSeconds;
}

/// 上游媒体列表里的一段
class HlsLiveEntry {
  const HlsLiveEntry({
    required this.sequence,
    required this.uri,
    required this.duration,
    required this.seconds,
    required this.discontinuity,
    this.dateTime,
  });

  /// 上游的序号
  final int sequence;
  final Uri uri;

  /// EXTINF 里的时长，原样
  final String duration;
  final double seconds;
  final bool discontinuity;

  /// EXT-X-PROGRAM-DATE-TIME 的值
  final String? dateTime;
}

/// 解析出来的上游媒体列表
class HlsLivePlaylist {
  const HlsLivePlaylist({
    required this.targetDuration,
    required this.entries,
    required this.ended,
    this.unsupported,
  });

  final int targetDuration;
  final List<HlsLiveEntry> entries;

  /// 有 EXT-X-ENDLIST，或者是点播列表
  final bool ended;

  /// 不支持的原因；支持时为 null
  final String? unsupported;
}

final RegExp _durationText = RegExp(r"^\d+(\.\d+)?$");
final RegExp _dateText = RegExp(r"^[0-9TZ:.+\-]+$");
final RegExp _keyNone = RegExp(r"(^|,)METHOD=NONE(,|$)");

/// 解析上游的媒体列表，[base] 是列表自己的地址（相对地址按它补全）
HlsLivePlaylist parseHlsLivePlaylist(String text, Uri base) {
  var lines = const LineSplitter().convert(text);
  HlsLivePlaylist bad(String reason) => HlsLivePlaylist(
    targetDuration: 0,
    entries: const [],
    ended: false,
    unsupported: reason,
  );
  if (lines.isEmpty || !lines.first.trim().startsWith("#EXTM3U")) {
    return bad("不是 HLS 列表");
  }
  var target = 0;
  var sequence = 0;
  var ended = false;
  String? unsupported;
  String? duration;
  var seconds = 0.0;
  var discontinuity = false;
  String? dateTime;
  var entries = <HlsLiveEntry>[];
  for (var raw in lines) {
    var line = raw.trim();
    if (line.isEmpty) continue;
    if (line.startsWith("#")) {
      var colon = line.indexOf(":");
      var tag = colon < 0 ? line : line.substring(0, colon);
      var value = colon < 0 ? "" : line.substring(colon + 1).trim();
      switch (tag) {
        case "#EXTINF":
          var first = value.split(",").first.trim();
          seconds = double.tryParse(first) ?? 0;
          duration = _durationText.hasMatch(first)
              ? first
              : seconds.toStringAsFixed(3);
        case "#EXT-X-TARGETDURATION":
          target = int.tryParse(value) ?? 0;
        case "#EXT-X-MEDIA-SEQUENCE":
          sequence = int.tryParse(value) ?? 0;
        case "#EXT-X-DISCONTINUITY":
          discontinuity = true;
        case "#EXT-X-PROGRAM-DATE-TIME":
          dateTime = _dateText.hasMatch(value) ? value : null;
        case "#EXT-X-ENDLIST":
          ended = true;
        case "#EXT-X-PLAYLIST-TYPE":
          if (value.toUpperCase() == "VOD") ended = true;
        case "#EXT-X-STREAM-INF" || "#EXT-X-I-FRAME-STREAM-INF":
          unsupported ??= "主列表";
        case "#EXT-X-KEY":
          if (!_keyNone.hasMatch(value.toUpperCase())) unsupported ??= "加密";
        case "#EXT-X-MAP":
          unsupported ??= "fMP4";
        case "#EXT-X-BYTERANGE":
          unsupported ??= "BYTERANGE";
        case "#EXT-X-PART" || "#EXT-X-PART-INF" || "#EXT-X-PRELOAD-HINT":
          unsupported ??= "LL-HLS";
        case "#EXT-X-I-FRAMES-ONLY":
          unsupported ??= "只有关键帧";
      }
      continue;
    }
    if (duration == null) continue;
    Uri uri;
    try {
      uri = base.resolve(line);
    } catch (_) {
      return bad("分段地址不对");
    }
    if (!(uri.isScheme("http") || uri.isScheme("https")) || uri.host.isEmpty) {
      return bad("分段地址不是 http");
    }
    entries.add(
      HlsLiveEntry(
        sequence: sequence + entries.length,
        uri: uri,
        duration: duration,
        seconds: seconds,
        discontinuity: discontinuity,
        dateTime: dateTime,
      ),
    );
    duration = null;
    discontinuity = false;
    dateTime = null;
  }
  return HlsLivePlaylist(
    targetDuration: target,
    entries: entries,
    ended: ended,
    unsupported: unsupported,
  );
}

String _brief(Object e) {
  var text = e.toString().split("\n").first;
  // 报错里可能带着地址：问号后面的签名不写进日志
  text = text.replaceAll(RegExp(r"\?[^\s,)']*"), "?…");
  return text.length > 160 ? "${text.substring(0, 160)}…" : text;
}

class _UpstreamStatus implements Exception {
  _UpstreamStatus(this.status);
  final int status;
  bool get gone => status == 403 || status == 404 || status == 410;
  @override
  String toString() => "HTTP $status";
}

enum _SegState { idle, loading, done, failed }

class _Seg {
  _Seg({
    required this.seq,
    required this.upSeq,
    required this.uri,
    required this.duration,
    required this.seconds,
    required this.discontinuity,
    required this.dateTime,
  });

  /// 给播放器的序号
  final int seq;

  /// 上游的序号
  final int upSeq;
  Uri uri;
  final String duration;
  final double seconds;
  final bool discontinuity;
  final String? dateTime;

  /// 还在上游的列表里
  bool listed = true;

  _SegState state = _SegState.idle;
  final List<Uint8List> chunks = [];
  int length = 0;

  /// 整段的字节数，上游没说时为 null
  int? total;

  /// 失败时上游的状态码（超时等为 504）
  int failStatus = 0;

  /// 上游不认 Range：续传时整段重下，前面已有的丢掉
  bool noRange = false;

  /// 正在读这一段的播放器连接数
  int waiters = 0;

  /// 数据清掉一次加一：正在给播放器发的那一边就停
  int gen = 0;

  /// 开始一次下载加一：之前那次下载回来的不要
  int run = 0;

  /// 停掉正在进行的那次请求
  void Function()? cancel;

  /// 这一次下载开始的时间
  DateTime? startedAt;

  /// 正在下这一段的请求：平时一个，太慢时再加一个
  final List<_Feed> feeds = [];

  /// 再开一个连接一起下，开了返回 true；不在下载时为 null
  bool Function()? race;

  /// 这一轮下载已经再开过连接
  bool racing = false;

  /// 连着几次看到它下得慢
  int slowChecks = 0;

  Completer<void>? _changed;

  /// 有新数据、下载完、失败、清掉时完成
  Future<void> get changed => (_changed ??= Completer<void>()).future;

  void notify() {
    var c = _changed;
    _changed = null;
    c?.complete();
  }

  void add(Uint8List chunk) {
    chunks.add(chunk);
    length += chunk.length;
    notify();
  }

  /// 清掉数据（正在下载的停下），之后有人读时重新下载
  void drop() {
    if (state == _SegState.idle && length == 0) return;
    run++;
    gen++;
    var c = cancel;
    cancel = null;
    race = null;
    c?.call();
    chunks.clear();
    length = 0;
    total = null;
    startedAt = null;
    racing = false;
    slowChecks = 0;
    if (state != _SegState.failed) state = _SegState.idle;
    notify();
  }

  void fail(int status) {
    state = _SegState.failed;
    failStatus = status;
    cancel = null;
    notify();
  }

  String get ext {
    var name = uri.pathSegments.isEmpty ? "" : uri.pathSegments.last;
    var dot = name.lastIndexOf(".");
    var value = dot < 0 ? "" : name.substring(dot + 1).toLowerCase();
    return RegExp(r"^[a-z0-9]{1,5}$").hasMatch(value) ? value : "ts";
  }
}

class _Stats {
  int segments = 0;
  int bytes = 0;
  int retries = 0;
  int stalls = 0;
  int hedges = 0;
  int failed = 0;
  int gaps = 0;
  int playlistFetches = 0;
  int playlistFails = 0;
  int served = 0;
  int cut = 0;
  int races = 0;
  int raceWins = 0;
  int late = 0;

  HlsLiveRelayStats snapshot() => HlsLiveRelayStats(
    segments: segments,
    bytes: bytes,
    retries: retries,
    stalls: stalls,
    hedges: hedges,
    failed: failed,
    gaps: gaps,
    playlistFetches: playlistFetches,
    playlistFails: playlistFails,
    served: served,
    cut: cut,
    races: races,
    raceWins: raceWins,
    late: late,
  );
}

/// 分段的一个请求。同一段可以有两个请求一起下：各自记着自己下到了哪个位置，
/// 收到的字节里分段还没有的部分接到分段后面，已经有的丢掉
class _Feed {
  _Feed({required this.racer, required this.pos});

  /// 太慢时另开的那一个
  final bool racer;

  /// 这个响应的下一个字节在分段里的位置
  int pos;

  /// 响应说的整段字节数，没说时为 null
  int? total;

  /// 接到分段上的字节数
  int added = 0;

  DateTime? firstByteAt;
  StreamSubscription<List<int>>? sub;
  Timer? stall;
  bool closed = false;

  /// 响应头里的 CDN 节点标识、连的地址
  String edge = "";
  io.InternetAddress? remote;

  /// 最近收到的字节（时间、字节数），算速度用
  final Queue<(int, int)> _recent = Queue();
  static const int _window = 1000;

  void note(int bytes, int now) {
    if (_recent.isNotEmpty && now - _recent.last.$1 < 100) {
      var last = _recent.removeLast();
      _recent.addLast((last.$1, last.$2 + bytes));
    } else {
      _recent.addLast((now, bytes));
    }
    while (_recent.isNotEmpty && now - _recent.first.$1 > _window) {
      _recent.removeFirst();
    }
  }

  /// 最近一秒的速度（字节/秒）。开始收数据还不到一秒时按实际收了多久算，最短按 0.3 秒
  double rate(int now) {
    var sum = 0;
    for (var sample in _recent) {
      if (now - sample.$1 <= _window) sum += sample.$2;
    }
    var first = firstByteAt?.millisecondsSinceEpoch;
    var span = first == null ? _window : (now - first).clamp(300, _window);
    return sum * 1000 / span;
  }

  void close() {
    if (closed) return;
    closed = true;
    stall?.cancel();
    unawaited(sub?.cancel());
  }
}

/// 最近 [window] 的下载速度
class _SpeedMeter {
  static const Duration window = Duration(seconds: 3);
  final Queue<(int, int)> _samples = Queue();

  void add(int bytes) {
    var now = DateTime.now().millisecondsSinceEpoch;
    if (_samples.isNotEmpty && now - _samples.last.$1 < 200) {
      var last = _samples.removeLast();
      _samples.addLast((last.$1, last.$2 + bytes));
    } else {
      _samples.addLast((now, bytes));
    }
    _trim(now);
  }

  double rate() {
    _trim(DateTime.now().millisecondsSinceEpoch);
    var sum = 0;
    for (var sample in _samples) {
      sum += sample.$2;
    }
    return sum * 1000 / window.inMilliseconds;
  }

  void _trim(int now) {
    while (_samples.isNotEmpty &&
        now - _samples.first.$1 > window.inMilliseconds) {
      _samples.removeFirst();
    }
  }
}

/// 一次分段请求（可能同时有两个，用先回来的）
class _Try {
  io.HttpClientRequest? request;
  bool cancelled = false;

  void cancel() {
    cancelled = true;
    try {
      request?.abort();
    } catch (_) {}
  }
}

enum _Outcome { done, retry, gone }

class _LiveStream {
  _LiveStream({
    required this.id,
    required this.url,
    required this.upstream,
    required this.headers,
  });

  final String id;
  final String url;
  final Uri upstream;
  Map<String, String> headers;

  /// 每次用的时候取：另开的连接更快以后会换一个（[HlsLiveRelay._adopt]）
  io.HttpClient get client => HlsLiveRelay.instance._shared;
  final _Stats stats = _Stats();
  final _SpeedMeter speed = _SpeedMeter();

  HlsLiveRelayTimings get _t => HlsLiveRelay.timings;

  final SplayTreeMap<int, _Seg> _segs = SplayTreeMap();
  final Map<int, _Seg> _byUp = {};
  int _nextSeq = 0;
  int? _upLast;
  bool _ended = false;
  int _discBase = 0;

  /// 结束了：播放器再来读列表时回这个状态码
  int? _dead;
  DateTime? deadAt;
  bool _disposed = false;

  DateTime lastRequest = DateTime.now();

  /// 上一次给播放器的列表里最后一段的序号
  int _servedSeq = -1;
  DateTime? _servedAt;

  /// 播放器新打开时给列表的时间
  DateTime? _openedAt;

  /// 播放器读到的最大序号；还没读过分段时为 -1
  int _playerSeq = -1;

  /// 播放器发来的分段请求里，还没给完数据的有几个
  int _reading = 0;

  /// 播放器没在读，先不取列表
  bool _paused = false;
  Future<void>? _waking;
  Timer? _pollTimer;
  Future<void>? _pollRun;
  bool _lastChanged = false;
  int _unchanged = 0;
  int _fails = 0;
  DateTime? _failSince;
  DateTime? _goneSince;
  int _goneCount = 0;
  final List<Completer<void>> _newWaiters = [];
  int _running = 0;
  Timer? _reportTimer;
  int _reportedSegments = 0;
  int _reportedBytes = 0;

  /// 一秒的内容有多少字节（从下完的分段估）：下载比它慢就是跟不上播放。还没下完过时为 null
  double? _need;

  /// 最近下完的几段：分段的时长、下载用的时间（秒）
  final Queue<(double, double)> _took = Queue();

  /// 最近下完的一段的速度（字节/秒）、下完的时间
  double? _lastRate;
  DateTime? _lastRateAt;

  /// 再开的连接没有更快：到这个时间之前不再开
  DateTime? _raceHoldUntil;
  int _raceMisses = 0;
  Timer? _watchTimer;

  // 以下只写日志用
  final Stopwatch _age = Stopwatch()..start();
  double _playlistSeconds = 0;
  final List<double> _firstTook = [];
  double? _playerCameAt;
  double? _firstServedAt;
  bool _openingReported = false;
  double _winSlowest = 0;
  double _winTook = 0;
  int _winCount = 0;
  String _edge = "";
  String _remote = "";

  bool get usable => !_disposed && _dead == null && !_ended;

  String localUrl(int port) => "http://127.0.0.1:$port/hlsl/$id/index.m3u8";

  bool get _playerActive => DateTime.now().difference(lastRequest) < _t.idle;

  int get _bytes {
    var sum = 0;
    for (var seg in _segs.values) {
      sum += seg.length;
    }
    return sum;
  }

  /// 第一次取列表；不支持或取不到时返回 false
  Future<bool> start() async {
    try {
      var list = parseHlsLivePlaylist(
        await _fetchPlaylist(_t.firstFetch),
        upstream,
      );
      _playlistSeconds = _age.elapsedMilliseconds / 1000;
      var reason =
          list.unsupported ??
          (list.ended ? "不是直播列表" : (list.entries.isEmpty ? "列表里没有分段" : null));
      if (reason != null) {
        CoreLog.i("HLS 直播中转：$reason，用原地址");
        return false;
      }
      _merge(list);
    } catch (e) {
      CoreLog.w("HLS 直播中转：第一次取列表失败（${_brief(e)}），用原地址");
      return false;
    }
    if (_disposed) return false;
    lastRequest = DateTime.now();
    _lastChanged = true;
    _pump();
    _schedulePoll(_nextDelay());
    _reportTimer = Timer.periodic(_t.report, (_) => _report());
    CoreLog.i("HLS 直播中转：开始，${upstream.host}，列表里 ${_segs.length} 段");
    return true;
  }

  /// 同一个地址重新打开：当作播放器重新开始读，列表不新时先取一次
  Future<bool> reopen() async {
    lastRequest = DateTime.now();
    _servedAt = null;
    _servedSeq = -1;
    _playerSeq = -1;
    if (_paused) {
      await _wake();
    } else {
      await _pollOnce(_t.firstFetch);
    }
    lastRequest = DateTime.now();
    _pump();
    return usable;
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _pollTimer?.cancel();
    _reportTimer?.cancel();
    _watchTimer?.cancel();
    _watchTimer = null;
    _reportOpening();
    if (stats.segments > 0) {
      CoreLog.i("HLS 直播中转：结束，共 ${stats.snapshot()}");
    }
    for (var seg in _segs.values) {
      seg.drop();
    }
    _segs.clear();
    _byUp.clear();
    _wakeWaiters();
  }

  void _report() {
    if (_paused || _disposed) return;
    var segments = stats.segments - _reportedSegments;
    var bytes = stats.bytes - _reportedBytes;
    _reportedSegments = stats.segments;
    _reportedBytes = stats.bytes;
    _reportOpening();
    if (segments == 0) return;
    var pace = _winCount == 0
        ? ""
        : "，每段下载平均 ${(_winTook / _winCount).toStringAsFixed(1)} 秒、"
              "最慢 ${_winSlowest.toStringAsFixed(1)} 秒"
              "（一段时长 ${_segmentSeconds.toStringAsFixed(1)} 秒）";
    _winSlowest = 0;
    _winTook = 0;
    _winCount = 0;
    var behind = _playerSeq < 0 ? 0 : _nextSeq - 1 - _playerSeq;
    CoreLog.i(
      "HLS 直播中转：这一段时间 $segments 段 "
      "${(bytes / 1024 / 1024).toStringAsFixed(1)} MB$pace"
      "${behind > 1 ? "，播放器落后 $behind 段" : ""}"
      "${_edge.isEmpty ? "" : "，节点 $_edge"}"
      "${_remote.isEmpty ? "" : "（$_remote）"}"
      "；累计 ${stats.snapshot()}",
    );
  }

  /// 刚打开那一会儿的情况，写一次
  void _reportOpening() {
    if (_openingReported || _firstTook.isEmpty) return;
    _openingReported = true;
    var came = _playerCameAt;
    var served = _firstServedAt;
    var player = came == null
        ? "播放器还没来读"
        : "播放器第 ${came.toStringAsFixed(1)} 秒来读"
              "${served == null ? "" : "、第 ${served.toStringAsFixed(1)} 秒读完第一段"}";
    CoreLog.i(
      "HLS 直播中转：开头，取列表 ${_playlistSeconds.toStringAsFixed(1)} 秒；"
      "前 ${_firstTook.length} 段下载各用 "
      "${_firstTook.map((e) => e.toStringAsFixed(1)).join("、")} 秒"
      "（一段时长 ${_segmentSeconds.toStringAsFixed(1)} 秒）；$player"
      "${_edge.isEmpty ? "" : "；节点 $_edge"}",
    );
  }

  /// 一段的时长（秒），取最新的一段
  double get _segmentSeconds => _segs.isEmpty ? 0 : _segs.values.last.seconds;

  /// 最近几段下载得有多快。正在下的分段已经比它的时长还久时也算进去，不等它下完
  HlsLiveRelaySupply? supply() {
    var seconds = 0.0;
    var spent = 0.0;
    for (var item in _took) {
      seconds += item.$1;
      spent += item.$2;
    }
    var ratio = spent > 0 ? seconds / spent : null;
    var now = DateTime.now();
    for (var seg in _segs.values) {
      var startedAt = seg.startedAt;
      if (seg.state != _SegState.loading ||
          startedAt == null ||
          seg.seconds <= 0) {
        continue;
      }
      var elapsed = now.difference(startedAt).inMilliseconds / 1000;
      if (elapsed <= seg.seconds) continue;
      var current = seg.seconds / elapsed;
      if (ratio == null || current < ratio) ratio = current;
    }
    if (ratio == null) return null;
    return HlsLiveRelaySupply(ratio: ratio, segmentSeconds: _segmentSeconds);
  }

  // ---- 上游列表 ----

  /// 取上游列表。[HlsLiveRelayTimings.hedge] 内没回来就再发一个请求，用先回来的：
  /// 列表卡住和分段卡住一样会让播放器没东西可读
  Future<String> _fetchPlaylist(Duration timeout) {
    var result = Completer<String>();
    var pending = 0;
    Object? error;
    Timer? hedge;
    void launch() {
      pending++;
      _requestPlaylist(timeout)
          .then(
            (text) {
              if (!result.isCompleted) result.complete(text);
            },
            onError: (Object e) {
              error = e;
            },
          )
          .whenComplete(() {
            pending--;
            if (pending == 0 && !result.isCompleted) {
              result.completeError(error ?? TimeoutException("playlist"));
            }
          });
    }

    launch();
    hedge = Timer(_t.hedge, () {
      if (!result.isCompleted && !_disposed) launch();
    });
    return result.future.whenComplete(() => hedge?.cancel());
  }

  Future<String> _requestPlaylist(Duration timeout) {
    stats.playlistFetches++;
    io.HttpClientRequest? request;
    var aborted = false;
    Future<String> run() async {
      var req = await client.getUrl(upstream);
      request = req;
      if (aborted) {
        req.abort();
        throw TimeoutException("playlist");
      }
      _applyHeaders(req, segment: false);
      var res = await req.close();
      if (res.statusCode != 200) {
        unawaited(res.drain<void>().catchError((_) {}));
        throw _UpstreamStatus(res.statusCode);
      }
      var builder = BytesBuilder(copy: false);
      await for (var data in res) {
        builder.add(data);
        if (builder.length > 1024 * 1024) {
          throw const FormatException("playlist too large");
        }
      }
      return utf8.decode(builder.takeBytes(), allowMalformed: true);
    }

    return run().timeout(
      timeout,
      onTimeout: () {
        aborted = true;
        try {
          request?.abort();
        } catch (_) {}
        throw TimeoutException("playlist");
      },
    );
  }

  void _applyHeaders(io.HttpClientRequest request, {required bool segment}) {
    headers.forEach((key, value) {
      try {
        request.headers.set(key, value);
      } catch (_) {}
    });
    if (segment) {
      // 续传按字节位置接，不能让上游压缩
      request.headers.set(io.HttpHeaders.acceptEncodingHeader, "identity");
    }
  }

  void _schedulePoll(Duration delay) {
    _pollTimer?.cancel();
    if (_disposed || _dead != null || _ended || _paused) return;
    _pollTimer = Timer(delay, _loop);
  }

  Future<void> _loop() async {
    if (_disposed || _dead != null || _ended || _paused) return;
    if (!_playerActive) {
      _pause();
      return;
    }
    await _pollOnce(_t.playlistTimeout);
    _schedulePoll(_nextDelay());
  }

  /// 取一次上游列表。已经在取时等那一次
  Future<void> _pollOnce(Duration timeout) =>
      _pollRun ??= _poll(timeout).whenComplete(() => _pollRun = null);

  Future<void> _poll(Duration timeout) async {
    var changed = false;
    try {
      var text = await _fetchPlaylist(timeout);
      if (_disposed) return;
      var list = parseHlsLivePlaylist(text, upstream);
      if (list.unsupported != null) {
        _die(io.HttpStatus.badGateway, "列表变成了不支持的格式（${list.unsupported}）");
        return;
      }
      changed = _merge(list);
      _fails = 0;
      _failSince = null;
      _goneSince = null;
      _goneCount = 0;
    } catch (e) {
      if (_disposed) return;
      stats.playlistFails++;
      _fails++;
      var now = DateTime.now();
      _failSince ??= now;
      if (e is _UpstreamStatus && e.gone) {
        _goneSince ??= now;
        _goneCount++;
        if (_goneCount >= 2 && now.difference(_goneSince!) >= _t.playlistGone) {
          _die(io.HttpStatus.notFound, "上游列表连着 ${e.status}");
          return;
        }
      } else {
        _goneSince = null;
        _goneCount = 0;
      }
      if (now.difference(_failSince!) >= _t.playlistDead) {
        _die(io.HttpStatus.badGateway, "上游列表连着取不到（${_brief(e)}）");
        return;
      }
    }
    _lastChanged = changed;
  }

  Duration _nextDelay() {
    var min = _t.pollMin;
    if (_fails > 0) {
      var wait = min * (_fails > 5 ? 5 : _fails);
      return wait > _t.pollMax ? _t.pollMax : wait;
    }
    if (_lastChanged) {
      _unchanged = 0;
      var last = _segs.isEmpty ? 0.0 : _segs.values.last.seconds;
      var wait = Duration(milliseconds: (last * 1000).round()) - _t.pollLead;
      if (wait < min) return min;
      return wait > _t.pollMax ? _t.pollMax : wait;
    }
    _unchanged++;
    // 很久没有新分段（主播卡了、快下播了）：问得慢一点
    var wait = _unchanged > 20 ? min * 5 : (_unchanged > 6 ? min * 2.5 : min);
    return wait > _t.pollMax ? _t.pollMax : wait;
  }

  void _pause() {
    if (_paused) return;
    _paused = true;
    _pollTimer?.cancel();
    for (var seg in _segs.values) {
      if (seg.waiters == 0) seg.drop();
    }
    CoreLog.d("HLS 直播中转：播放器没在读，先停下");
  }

  Future<void> _wake() => _waking ??= () async {
    _paused = false;
    _servedAt = null;
    _servedSeq = -1;
    _playerSeq = -1;
    lastRequest = DateTime.now();
    await _pollOnce(_t.firstFetch);
    _pump();
    _schedulePoll(_nextDelay());
  }().whenComplete(() => _waking = null);

  void _die(int status, String reason) {
    if (_dead != null || _disposed) return;
    _dead = status;
    deadAt = DateTime.now();
    _pollTimer?.cancel();
    CoreLog.w("HLS 直播中转：$reason，这一路结束");
    _wakeWaiters();
  }

  void _wakeWaiters() {
    var waiters = List.of(_newWaiters);
    _newWaiters.clear();
    for (var waiter in waiters) {
      if (!waiter.isCompleted) waiter.complete();
    }
  }

  /// 把新取的列表并进来，返回有没有新的内容（新分段、结束）
  bool _merge(HlsLivePlaylist list) {
    var entries = list.entries;
    var appended = false;
    if (entries.isNotEmpty) {
      var last = entries.last;
      var known = _upLast;
      if (known == null) {
        // 本机序号从上游的序号开始，之后自己往下数
        _nextSeq = entries.first.sequence;
        for (var entry in entries) {
          _append(entry, entry.discontinuity);
        }
        appended = true;
      } else if (last.sequence < known) {
        var same = _byUp[last.sequence];
        if (same != null && same.uri.path == last.uri.path) {
          // 比已有的还旧的列表（CDN 上不同节点的进度不一样）：不用
          return false;
        }
        // 序号倒退了：主播重新推流。只接最后几段，前面的不补
        stats.gaps++;
        _byUp.clear();
        var from = entries.length > HlsLiveRelay.startSegments
            ? entries.length - HlsLiveRelay.startSegments
            : 0;
        for (var i = from; i < entries.length; i++) {
          _append(entries[i], i == from || entries[i].discontinuity);
        }
        appended = true;
      } else {
        for (var entry in entries) {
          var seg = _byUp[entry.sequence];
          if (seg != null) {
            _updateUri(seg, entry.uri);
            continue;
          }
          if (entry.sequence <= _upLast!) continue;
          var gap = entry.sequence > _upLast! + 1;
          if (gap) stats.gaps++;
          _append(entry, gap || entry.discontinuity);
          appended = true;
        }
      }
      var listed = {for (var entry in entries) entry.sequence};
      for (var seg in _segs.values) {
        var now =
            identical(_byUp[seg.upSeq], seg) && listed.contains(seg.upSeq);
        if (seg.listed && !now && seg.discontinuity) _discBase++;
        seg.listed = now;
      }
    }
    if (list.ended && !_ended) {
      _ended = true;
      appended = true;
      _pollTimer?.cancel();
    }
    if (appended) {
      _wakeWaiters();
      _pump();
    }
    _evict();
    return appended;
  }

  void _append(HlsLiveEntry entry, bool discontinuity) {
    var seg = _Seg(
      seq: _nextSeq++,
      upSeq: entry.sequence,
      uri: entry.uri,
      duration: entry.duration,
      seconds: entry.seconds,
      discontinuity: discontinuity,
      dateTime: entry.dateTime,
    );
    _segs[seg.seq] = seg;
    _byUp[entry.sequence] = seg;
    _upLast = entry.sequence;
    _noteHost(entry.uri);
  }

  /// 记下分段所在的主机（[HlsLiveRelay.smartDns] 只管分段的主机）。第一次见到的主机
  /// 马上在后台解析，结果早一点出来；不是直接连的（见 [_direct]）不解析也不测
  void _noteHost(Uri uri) {
    var hosts = HlsLiveRelay.instance._segmentHosts;
    if (hosts.length > 64) hosts.clear();
    if (hosts.add(uri.host) &&
        HlsLiveRelay.smartDns &&
        io.InternetAddress.tryParse(uri.host) == null &&
        _direct(uri)) {
      SmartDns.instance.lookup(uri.host, uri.port);
    }
  }

  /// HttpClient 连这个地址是不是直接连（环境变量没有让它经别的主机转发）
  static bool _direct(Uri uri) {
    try {
      return io.HttpClient.findProxyFromEnvironment(uri) == "DIRECT";
    } catch (_) {
      return true;
    }
  }

  /// 列表里同一段换了地址（签名换了）：没下完的用新地址，失败过的可以再下
  void _updateUri(_Seg seg, Uri uri) {
    if (seg.uri == uri) return;
    seg.uri = uri;
    _noteHost(uri);
    if (seg.state == _SegState.failed) {
      seg.state = _SegState.idle;
      seg.failStatus = 0;
      seg.chunks.clear();
      seg.length = 0;
      seg.total = null;
      seg.gen++;
      seg.notify();
    }
  }

  /// 给播放器的列表；[upTo] 不为空时只列到这一段
  String _render({int? upTo}) {
    var keep = upTo == null ? _keepFrom() : null;
    var listed = [
      for (var seg in _segs.values)
        if ((seg.listed || (keep != null && seg.seq >= keep)) &&
            (upTo == null || seg.seq <= upTo))
          seg,
    ];
    // 上游的 TARGETDURATION 常常比分段长得多（Kick：6 秒，分段 2 秒）。播放器读到没变的列表时
    // 隔这个值的一半再问，所以按分段实际的时长写
    var longest = 1;
    for (var seg in listed) {
      var value = seg.seconds.ceil();
      if (value > longest) longest = value;
    }
    var out = StringBuffer()
      ..writeln("#EXTM3U")
      ..writeln("#EXT-X-VERSION:3")
      ..writeln("#EXT-X-TARGETDURATION:$longest")
      ..writeln(
        "#EXT-X-MEDIA-SEQUENCE:${listed.isEmpty ? _nextSeq : listed.first.seq}",
      );
    // 滑出上游列表时已经记过一次的断点，还列着的要减回来
    var disc = _discBase;
    for (var seg in listed) {
      if (!seg.listed && seg.discontinuity) disc--;
    }
    if (disc > 0) {
      out.writeln("#EXT-X-DISCONTINUITY-SEQUENCE:$disc");
    }
    for (var seg in listed) {
      if (seg.discontinuity) out.writeln("#EXT-X-DISCONTINUITY");
      if (seg.dateTime != null) {
        out.writeln("#EXT-X-PROGRAM-DATE-TIME:${seg.dateTime}");
      }
      out
        ..writeln("#EXTINF:${seg.duration},")
        ..writeln("seg/${seg.seq}.${seg.ext}");
    }
    if (_ended && (upTo == null || upTo >= _nextSeq - 1)) {
      out.writeln("#EXT-X-ENDLIST");
    }
    return out.toString();
  }

  /// 播放器落后到上游列表以外时，列表从哪一段开始；不用多列时为 null。
  ///
  /// 列表只照上游的写的话，播放器要读的下一段一滑出去，ffmpeg 就直接跳到列表的开头
  /// （skipping N segments ahead），中间几段画面没了，声音的时间也跳一下；这几段中转
  /// 多半已经提前下好，等于白下。所以落后不太多时照样列着，让它接着读。
  /// 其中有上游已经删掉的分段时，播放器读它得到 404，自己跳到下一段
  int? _keepFrom() {
    if (_playerSeq < 0) return null;
    var behind = 0.0;
    int? firstListed;
    for (var seg in _segs.values) {
      if (seg.listed) firstListed ??= seg.seq;
      if (seg.seq > _playerSeq) behind += seg.seconds;
    }
    if (firstListed == null || firstListed <= _playerSeq) return null;
    if (behind > HlsLiveRelay.maxLag.inMilliseconds / 1000) return null;
    return _playerSeq;
  }

  // ---- 给播放器 ----

  Future<void> servePlaylist(io.HttpRequest request) async {
    var response = request.response;
    var now = DateTime.now();
    _playerCameAt ??= _age.elapsedMilliseconds / 1000;
    var servedAt = _servedAt;
    // 第一次来读，或者隔了很久又来读：播放器新打开
    var opened = servedAt == null || now.difference(lastRequest) >= _t.idle;
    // 刚打开马上又来读：不是正常的刷新（那要隔一段的时长），给和上次一样的。
    // 只从打开时算起：从每次给列表算起的话，分段很短时播放器隔不到这么久就来读，一直拿到旧的
    var openedAt = _openedAt;
    var again =
        !opened && openedAt != null && now.difference(openedAt) < _t.holdAfter;
    lastRequest = now;
    if (_paused) {
      await _wake();
      opened = true;
      again = false;
    }
    int? upTo;
    if (opened) {
      upTo = _startLimit();
      _openedAt = DateTime.now();
    } else if (again) {
      upTo = _servedSeq;
    } else if (_dead == null &&
        !_ended &&
        _nextSeq - 1 <= _servedSeq &&
        _reading == 0) {
      // 没有新分段，给过的分段它也读完了：等到有了再回，播放器不用自己隔一会儿再问。
      // 它还有分段没读完时不等：ffmpeg 在两段之间刷新列表，等着会耽误它读后面已经列出的分段
      var waiter = Completer<void>();
      _newWaiters.add(waiter);
      await waiter.future.timeout(_t.hold, onTimeout: () {});
      _newWaiters.remove(waiter);
      lastRequest = DateTime.now();
    }
    if (_dead != null || _disposed) {
      response.statusCode = _dead ?? io.HttpStatus.notFound;
      await response.close();
      return;
    }
    _servedAt = DateTime.now();
    _servedSeq = upTo ?? _nextSeq - 1;
    response.headers.contentType = io.ContentType(
      "application",
      "vnd.apple.mpegurl",
    );
    response.headers.set("cache-control", "no-store");
    response.write(_render(upTo: upTo));
    await response.close();
  }

  /// 播放器新打开时列表列到哪一段（见 [HlsLiveRelay.startHold]）；不用少列时为 null
  int? _startLimit() {
    var hold = HlsLiveRelay.startHold;
    if (hold <= 0 || _ended) return null;
    var listed = [
      for (var seg in _segs.values)
        if (seg.listed) seg.seq,
    ];
    if (listed.length < HlsLiveRelay.startSegments + hold) return null;
    return listed[listed.length - 1 - hold];
  }

  static final Uint8List _crlf = ascii.encode("\r\n");
  static final Uint8List _lastChunk = ascii.encode("0\r\n\r\n");

  static io.ContentType _contentType(String ext) => switch (ext) {
    "ts" => io.ContentType("video", "mp2t"),
    "aac" => io.ContentType("audio", "aac"),
    _ => io.ContentType("application", "octet-stream"),
  };

  /// 请求头里 `Range: bytes=N-` 的 N；没有或者看不懂时为 0
  static int _rangeFrom(io.HttpRequest request) {
    var value = request.headers.value(io.HttpHeaders.rangeHeader);
    var match = value == null
        ? null
        : RegExp(r"^bytes=(\d+)-").firstMatch(value);
    return match == null ? 0 : int.parse(match.group(1)!);
  }

  Future<void> serveSegment(io.HttpRequest request, int seq) async {
    var response = request.response;
    lastRequest = DateTime.now();
    var seg = _segs[seq];
    if (seg == null || _disposed) {
      response.statusCode = io.HttpStatus.notFound;
      await response.close();
      return;
    }
    if (_paused) {
      // 停下以后播放器先来读分段（它暂停过，接着读暂停前的位置）：列表接着取
      unawaited(_wake());
    }
    if (seq > _playerSeq) _playerSeq = seq;
    var from = _rangeFrom(request);
    seg.waiters++;
    _reading++;
    var counted = true;
    void written() {
      if (!counted) return;
      counted = false;
      _reading--;
    }

    try {
      if (seg.state == _SegState.idle) {
        // 播放器正在等的分段马上下，不排在提前下载的后面
        _startDownload(seg);
      }
      _pump();
      // 等到有数据（或者有结果）再回响应头；从中间读（播放器自己续传）的要等整段下完
      var deadline = DateTime.now().add(_t.responseDeadline);
      while (!_disposed &&
          seg.state == _SegState.loading &&
          (seg.length == 0 || from > 0)) {
        var left = deadline.difference(DateTime.now());
        if (left <= Duration.zero) break;
        await seg.changed.timeout(left, onTimeout: () {});
      }
      lastRequest = DateTime.now();
      var ready =
          seg.state == _SegState.done ||
          (seg.state == _SegState.loading && seg.length > 0 && from == 0);
      if (_disposed || !ready || (from > 0 && from >= seg.length)) {
        var gone =
            seg.state == _SegState.failed &&
            (seg.failStatus == 403 ||
                seg.failStatus == 404 ||
                seg.failStatus == 410);
        response.statusCode = _disposed || gone
            ? io.HttpStatus.notFound
            : (from >= seg.length && seg.state == _SegState.done
                  ? io.HttpStatus.requestedRangeNotSatisfiable
                  : io.HttpStatus.gatewayTimeout);
        await response.close();
        return;
      }
      await _send(
        response,
        seg,
        from,
        written,
        http11: request.protocolVersion == "1.1",
      );
    } finally {
      written();
      seg.waiters--;
      _evict();
      _pump();
    }
  }

  /// 把分段发给播放器：已有的马上发，还在下载的下到多少发多少。
  ///
  /// dart:io 的 HttpResponse 不报对方断开，也没法把响应断在一半，所以发完响应头把连接
  /// 拿过来自己写（和 YouTube 的中转一样）。整段给完时正常关闭；上游那边放弃了就直接断开，
  /// 播放器当成这一段到此为止，接着读下一段。数据给完（或者给不下去）时调用 [written]，
  /// 之后等播放器断开的那一会儿不算它还在读。
  ///
  /// 整段多长还不知道时（上游是分块传输）也按分块传输给播放器，结束块自己写：只靠断开连接
  /// 表示结束的话，ffmpeg 分不清给完了还是断在一半，每一段都报一次 Stream ends prematurely
  Future<void> _send(
    io.HttpResponse response,
    _Seg seg,
    int from,
    void Function() written, {
    required bool http11,
  }) async {
    var done = seg.state == _SegState.done;
    var total = done ? seg.length : seg.total;
    var chunked = total == null && http11;
    response.headers
      ..contentType = _contentType(seg.ext)
      ..set("cache-control", "no-store")
      ..chunkedTransferEncoding = chunked;
    if (from > 0) {
      response.statusCode = io.HttpStatus.partialContent;
      response.headers.set(
        io.HttpHeaders.contentRangeHeader,
        "bytes $from-${seg.length - 1}/${seg.length}",
      );
    }
    if (!chunked) {
      response.contentLength = total == null ? -1 : total - from;
    }
    response.persistentConnection = false;
    var socket = await response.detachSocket();
    var left = Completer<void>();
    socket.listen(
      (_) {},
      onDone: () {
        if (!left.isCompleted) left.complete();
      },
      onError: (_) {
        if (!left.isCompleted) left.complete();
      },
      cancelOnError: true,
    );
    var gen = seg.gen;
    var index = 0;
    var skip = from;
    var complete = false;
    try {
      while (!left.isCompleted && !_disposed && seg.gen == gen) {
        while (index < seg.chunks.length) {
          var chunk = seg.chunks[index++];
          if (skip >= chunk.length) {
            skip -= chunk.length;
            continue;
          }
          var data = skip > 0 ? Uint8List.sublistView(chunk, skip) : chunk;
          skip = 0;
          if (chunked) {
            socket.add(ascii.encode("${data.length.toRadixString(16)}\r\n"));
            socket.add(data);
            socket.add(_crlf);
          } else {
            socket.add(data);
          }
        }
        await socket.flush();
        lastRequest = DateTime.now();
        if (left.isCompleted || seg.gen != gen) break;
        if (index < seg.chunks.length) continue;
        if (seg.state == _SegState.done) {
          if (chunked) {
            socket.add(_lastChunk);
            await socket.flush();
          }
          complete = true;
          break;
        }
        if (seg.state != _SegState.loading) break;
        await Future.any([seg.changed, left.future]);
      }
    } catch (_) {
      // 写不进去：播放器断开了
    }
    written();
    if (complete) {
      stats.served++;
      _firstServedAt ??= _age.elapsedMilliseconds / 1000;
      if (stats.served == 3) _reportOpening();
      try {
        // 写完了：先关掉写的这一边，等播放器读完自己断开
        unawaited(socket.close().catchError((_) {}));
        await left.future.timeout(const Duration(seconds: 3), onTimeout: () {});
      } catch (_) {}
    } else if (!left.isCompleted) {
      stats.cut++;
    }
    socket.destroy();
  }

  // ---- 下载 ----

  /// 提前下载：播放器接下来要读的几段
  void _pump() {
    if (_disposed || _paused || _dead != null || !_playerActive) return;
    if (_bytes >= HlsLiveRelay.maxBytes) return;
    Iterable<_Seg> targets;
    if (_playerSeq < 0) {
      var listed = [
        for (var seg in _segs.values)
          if (seg.listed) seg,
      ];
      // 还没来读分段：它会从倒数第 3 段（少列了几段时再往前几段）开始
      var count =
          HlsLiveRelay.startSegments +
          (HlsLiveRelay.startHold > 0 ? HlsLiveRelay.startHold : 0);
      targets = listed.skip(listed.length > count ? listed.length - count : 0);
    } else {
      // 播放器落后时，它接下来要读的可能已经滑出上游的列表：照样提前下载
      targets = _segs.values.where(
        (s) => s.seq > _playerSeq && s.seq <= _playerSeq + HlsLiveRelay.ahead,
      );
    }
    for (var seg in targets) {
      if (_running >= HlsLiveRelay.maxParallel) break;
      if (seg.state == _SegState.idle) _startDownload(seg);
    }
  }

  void _evict() {
    if (_disposed) return;
    var floor = _playerSeq < 0 ? null : _playerSeq - HlsLiveRelay.keepBehind;
    var remove = <int>[];
    for (var seg in _segs.values) {
      if (seg.waiters > 0) continue;
      var passed = floor != null && seg.seq < floor;
      if (passed) seg.drop();
      if (!seg.listed && (floor == null || passed)) {
        seg.drop();
        remove.add(seg.seq);
      }
    }
    for (var seq in remove) {
      var seg = _segs.remove(seq);
      if (seg != null && identical(_byUp[seg.upSeq], seg)) {
        _byUp.remove(seg.upSeq);
      }
    }
    var bytes = _bytes;
    if (bytes > HlsLiveRelay.maxBytes) {
      for (var seg in _segs.values) {
        if (seg.waiters > 0 || seg.state != _SegState.done) continue;
        bytes -= seg.length;
        seg.drop();
        if (bytes <= HlsLiveRelay.maxBytes) break;
      }
    }
  }

  void _startDownload(_Seg seg) {
    if (seg.state != _SegState.idle || _disposed) return;
    seg.state = _SegState.loading;
    seg.startedAt = DateTime.now();
    seg.slowChecks = 0;
    var run = ++seg.run;
    _running++;
    _watchTimer ??= Timer.periodic(_t.raceCheck, (_) => _watch());
    unawaited(
      _download(seg, run)
          .catchError((Object e) {
            CoreLog.w("HLS 直播中转：分段 ${seg.seq} ${_brief(e)}");
            if (seg.run == run && seg.state == _SegState.loading) {
              stats.failed++;
              seg.fail(io.HttpStatus.gatewayTimeout);
            }
          })
          .whenComplete(() {
            _running--;
            seg.notify();
            _pump();
          }),
    );
  }

  Future<void> _download(_Seg seg, int run) async {
    bool current() =>
        !_disposed && seg.run == run && seg.state == _SegState.loading;
    var progressAt = DateTime.now();
    var idleTries = 0;
    while (current()) {
      var before = seg.length;
      var outcome = await _attempt(seg, run);
      if (!current()) return;
      if (seg.length > before) {
        progressAt = DateTime.now();
        idleTries = 0;
      }
      switch (outcome.$1) {
        case _Outcome.done:
          seg.state = _SegState.done;
          seg.total = seg.length;
          seg.cancel = null;
          stats.segments++;
          _noteDone(seg);
          seg.notify();
          return;
        case _Outcome.gone:
          // 上游明确说没有（或者签名过期）：不重试，等列表给新地址
          stats.failed++;
          CoreLog.w("HLS 直播中转：分段 ${seg.seq} 上游 ${outcome.$2}，不重试");
          seg.fail(outcome.$2);
          return;
        case _Outcome.retry:
          break;
      }
      if (DateTime.now().difference(progressAt) >= _t.segmentBudget) {
        stats.failed++;
        CoreLog.w(
          "HLS 直播中转：分段 ${seg.seq} "
          "${_t.segmentBudget.inSeconds} 秒没有进展，放弃",
        );
        seg.fail(io.HttpStatus.gatewayTimeout);
        return;
      }
      stats.retries++;
      idleTries++;
      var gap = _t.retryGap * (1 << (idleTries > 4 ? 4 : idleTries - 1));
      const cap = Duration(seconds: 2);
      await Future<void>.delayed(gap > cap ? cap : gap);
    }
  }

  /// 一段下完：记下用了多久、一秒的内容有多少字节
  void _noteDone(_Seg seg) {
    var startedAt = seg.startedAt;
    if (startedAt == null || seg.seconds <= 0 || seg.length == 0) return;
    var now = DateTime.now();
    var took = now.difference(startedAt).inMilliseconds / 1000;
    if (took < 0.001) took = 0.001;
    var need = seg.length / seg.seconds;
    var known = _need;
    _need = known == null ? need : known * 0.7 + need * 0.3;
    _lastRate = seg.length / took;
    _lastRateAt = now;
    _took.addLast((seg.seconds, took));
    while (_took.length > 3) {
      _took.removeFirst();
    }
    if (took > seg.seconds) stats.late++;
    if (_firstTook.length < 4) _firstTook.add(took);
    _winCount++;
    _winTook += took;
    if (took > _winSlowest) _winSlowest = took;
  }

  static String _mbps(double bytesPerSecond) =>
      (bytesPerSecond * 8 / 1000000).toStringAsFixed(1);

  /// 隔一会儿看一次各段下得快不快（[HlsLiveRelayTimings.raceCheck]）。
  ///
  /// 连接没断、只是慢的时候，“不动了就换连接”那一条管不到：实测同一时间别的连接有
  /// 10～19 Mbps，慢的那个长连接只有 3～4 Mbps（1080p60 要 8 Mbps），而且会一直被复用，
  /// 播放器越落越多。所以一段开始收数据 [HlsLiveRelayTimings.raceAfter] 以后连着两次
  /// 都慢，就给它再开一个连接（[_Seg.race]）。算慢的条件：
  /// - 比播放要的速度（[_need]）慢；
  /// - 或者不到别的连接的一半，同时没有播放速度的 1.5 倍（刚打开、还不知道播放速度时只看前一半）。
  /// 一次只给一段开，先顾序号小的（播放器先读到）
  void _watch() {
    if (_disposed || _running == 0) {
      _watchTimer?.cancel();
      _watchTimer = null;
      return;
    }
    var now = DateTime.now();
    var nowMs = now.millisecondsSinceEpoch;
    var loading = [
      for (var seg in _segs.values)
        if (seg.state == _SegState.loading) seg,
    ];
    if (loading.any((seg) => seg.racing)) return;
    var hold = _raceHoldUntil;
    var held = hold != null && now.isBefore(hold);
    var need = _need;
    for (var seg in loading) {
      var race = seg.race;
      var feed = seg.feeds.length == 1 ? seg.feeds.first : null;
      var first = feed?.firstByteAt;
      if (race == null ||
          feed == null ||
          first == null ||
          now.difference(first) < _t.raceAfter) {
        seg.slowChecks = 0;
        continue;
      }
      var rate = feed.rate(nowMs);
      // 别的连接当前的速度、最近下完的一段的速度里最快的
      double? best;
      var lastAt = _lastRateAt;
      if (lastAt != null &&
          now.difference(lastAt) < const Duration(seconds: 20)) {
        best = _lastRate;
      }
      for (var other in loading) {
        if (identical(other, seg)) continue;
        for (var item in other.feeds) {
          if (item.firstByteAt == null) continue;
          var value = item.rate(nowMs);
          if (best == null || value > best) best = value;
        }
      }
      var slow =
          (need != null && rate < need) ||
          (best != null &&
              rate < best * 0.5 &&
              (need == null || rate < need * 1.5));
      // 剩下的不到一秒就能下完：不用再开
      if (slow && need != null && need * seg.seconds - seg.length < rate) {
        slow = false;
      }
      if (!slow) {
        seg.slowChecks = 0;
        continue;
      }
      seg.slowChecks++;
      if (seg.slowChecks < 2 || held) continue;
      seg.slowChecks = 0;
      if (!race()) continue;
      CoreLog.i(
        "HLS 直播中转：分段 ${seg.seq} 下得慢（${_mbps(rate)} Mbps"
        "${need == null ? "" : "，播放要 ${_mbps(need)} Mbps"}"
        "${feed.edge.isEmpty ? "" : "，节点 ${feed.edge}"}），再开一个连接",
      );
      return;
    }
  }

  /// 响应头的第一个值。同一个头出现两次时 HttpHeaders.value 会抛错，这里不用它
  static String? _header(io.HttpHeaders headers, String name) {
    var values = headers[name];
    return values == null || values.isEmpty ? null : values.first;
  }

  static final RegExp _edgeText = RegExp(r"^[A-Za-z0-9._\-]{1,24}$");

  /// 响应头里的 CDN 节点标识（CloudFront、Fastly、Cloudflare），写日志用
  static String _edgeOf(io.HttpHeaders headers) {
    var value =
        _header(headers, "x-amz-cf-pop") ??
        _header(headers, "x-served-by") ??
        "";
    if (value.isEmpty) {
      var ray = _header(headers, "cf-ray") ?? "";
      var dash = ray.lastIndexOf("-");
      if (dash >= 0) value = ray.substring(dash + 1);
    }
    return _edgeText.hasMatch(value) ? value : "";
  }

  /// 下一轮：从已有的位置接着下，返回结果和上游的状态码。
  ///
  /// 先发一个请求。[_watch] 看到它太慢时再加一个（[_Seg.race]），从当时的位置要
  /// （Range；上游不认时它整段从头给，已有的部分丢掉）。两个响应各自记着自己的位置，
  /// 收到的字节里分段还没有的部分接上去：
  /// - 新开的追上来而且明显更快（速度是原来的 1.3 倍以上）：原来的连接关掉，慢的长连接不再被复用；
  /// - 两边差不多快：都留着下完，一段时间内不再开（[HlsLiveRelayTimings.raceHold]）
  Future<(_Outcome, int)> _attempt(_Seg seg, int run) async {
    bool current() =>
        !_disposed && seg.run == run && seg.state == _SegState.loading;
    var result = Completer<(_Outcome, int)>();
    var feeds = seg.feeds..clear();
    var opening = 0;
    var raced = false;
    var won = false;
    // 另开的连接用的 HttpClient：新建的，里面没有留着的连接，发出去的一定是新连接。
    // 用共用的那个的话，可能拿到另一个同样慢的长连接
    io.HttpClient? spare;

    void finish(_Outcome outcome, int status) {
      if (result.isCompleted) return;
      for (var feed in feeds) {
        feed.close();
      }
      feeds.clear();
      seg.racing = false;
      spare?.close(force: true);
      spare = null;
      if (raced && !won) {
        _raceMisses++;
        var wait = _t.raceHold * (1 << (_raceMisses > 3 ? 2 : _raceMisses - 1));
        _raceHoldUntil = DateTime.now().add(wait);
        CoreLog.i(
          "HLS 直播中转：分段 ${seg.seq} 新开的连接没有更快，"
          "${wait.inSeconds} 秒内不再开",
        );
      }
      result.complete((outcome, status));
    }

    // 没有请求在下、也没有在等响应头：这一轮没下完，回去重试
    void settle() {
      if (feeds.isEmpty && opening == 0) finish(_Outcome.retry, 0);
    }

    void drop(_Feed feed) {
      feed.close();
      feeds.remove(feed);
    }

    // 新开的连接给出了分段还没有的字节（追上了原来的）。它明显更快时原来的连接关掉；
    // 两边差不多快时都留着，谁先给出后面的字节就接谁的
    void overtook(_Feed racer) {
      if (won) return;
      var now = DateTime.now().millisecondsSinceEpoch;
      var mine = racer.rate(now);
      for (var other in feeds) {
        if (!identical(other, racer) && mine < other.rate(now) * 1.3) return;
      }
      won = true;
      stats.raceWins++;
      _raceMisses = 0;
      _raceHoldUntil = null;
      // 以后的分段都用新连接这一个 HttpClient，原来留着的连接不再用
      var fresh = spare;
      spare = null;
      if (fresh != null) HlsLiveRelay.instance._adopt(fresh);
      var from = "";
      for (var other in List.of(feeds)) {
        if (identical(other, racer)) continue;
        from = other.edge;
        var remote = other.remote;
        if (remote != null && HlsLiveRelay.smartDns) {
          SmartDns.instance.demote(seg.uri.host, remote);
        }
        drop(other);
      }
      CoreLog.i(
        "HLS 直播中转：分段 ${seg.seq} 新开的连接接上了，慢的连接关掉"
        "${racer.edge.isEmpty ? "" : "（节点 ${from.isEmpty ? "?" : from} → ${racer.edge}）"}",
      );
    }

    // [take] 正在处理的响应做出的下载；处理到一半出错时据此收尾
    _Feed? taking;

    // 响应头回来了：按状态码处理，能用的接到分段后面
    void take(io.HttpClientResponse res, int offset, bool racer) {
      if (result.isCompleted) {
        _discard(res);
        return;
      }
      if (!current()) {
        _discard(res);
        finish(_Outcome.retry, 0);
        return;
      }
      var status = res.statusCode;
      // 新开的那个请求不成不算数：原来的还在下
      void bad(_Outcome outcome) {
        if (racer) {
          settle();
        } else {
          finish(outcome, status);
        }
      }

      if (status == 403 || status == 404 || status == 410) {
        unawaited(res.drain<void>().catchError((_) {}));
        bad(_Outcome.gone);
        return;
      }
      if (status == io.HttpStatus.requestedRangeNotSatisfiable && offset > 0) {
        // 续传的位置已经是末尾：上一次其实下完了
        unawaited(res.drain<void>().catchError((_) {}));
        bad(_Outcome.done);
        return;
      }
      var pos = 0;
      if (status == io.HttpStatus.partialContent) {
        var start = _rangeStart(_header(res.headers, "content-range"));
        if (offset == 0 || start != offset) {
          _discard(res);
          seg.noRange = true;
          bad(_Outcome.retry);
          return;
        }
        pos = offset;
      } else if (status != io.HttpStatus.ok) {
        unawaited(res.drain<void>().catchError((_) {}));
        bad(_Outcome.retry);
        return;
      }
      // 200 是上游没按 Range 给：位置从 0 算，分段已有的部分丢掉
      var feed = _Feed(racer: racer, pos: pos)
        ..edge = _edgeOf(res.headers)
        ..remote = res.connectionInfo?.remoteAddress;
      taking = feed;
      var length = res.contentLength;
      if (length >= 0) {
        feed.total = pos + length;
        seg.total = feed.total;
      }

      void arm() {
        feed.stall?.cancel();
        feed.stall = Timer(_t.stall, () {
          // 连接不动了：断开。另一个请求还在下就靠它，没有就换一个连接接着下
          stats.stalls++;
          drop(feed);
          settle();
        });
      }

      feeds.add(feed);
      arm();
      feed.sub = res.listen(
        (data) {
          if (feed.closed) return;
          arm();
          var now = DateTime.now();
          feed.firstByteAt ??= now;
          feed.note(data.length, now.millisecondsSinceEpoch);
          var skip = seg.length - feed.pos;
          if (skip < 0) {
            // 位置对不上（不该发生）：这个响应不用了
            drop(feed);
            settle();
            return;
          }
          feed.pos += data.length;
          if (skip >= data.length) return;
          var chunk = data is Uint8List ? data : Uint8List.fromList(data);
          if (skip > 0) chunk = Uint8List.sublistView(chunk, skip);
          feed.added += chunk.length;
          stats.bytes += chunk.length;
          speed.add(chunk.length);
          seg.add(chunk);
          if (racer) overtook(feed);
        },
        onError: (Object _) {
          drop(feed);
          settle();
        },
        onDone: () {
          if (feed.closed) return;
          feed.closed = true;
          feed.stall?.cancel();
          feeds.remove(feed);
          var total = feed.total;
          if ((total == null || feed.pos >= total) && feed.pos >= seg.length) {
            _edge = feed.edge;
            _remote = feed.remote?.address ?? "";
            finish(_Outcome.done, status);
          } else {
            settle();
          }
        },
        cancelOnError: true,
      );
    }

    Future<void> launch({required bool racer}) async {
      opening++;
      var offset = seg.length;
      io.HttpClientResponse? res;
      try {
        res = await _open(seg, offset, via: racer ? spare : null);
      } catch (_) {
        // 当作没有响应
      } finally {
        opening--;
      }
      if (res == null) {
        settle();
        return;
      }
      taking = null;
      try {
        take(res, offset, racer);
      } catch (e) {
        // 意料之外的错（比如响应头不合规）：这个响应不用了，这一轮照常收尾。
        // 不接住的话这一轮永远不结束，分段一直停在下载中
        CoreLog.w("HLS 直播中转：分段 ${seg.seq} 的响应处理出错，${_brief(e)}");
        var feed = taking;
        if (feed != null) drop(feed);
        if (feed?.sub == null) {
          try {
            _discard(res);
          } catch (_) {
            // 已经有人在读了
          }
        }
        settle();
      }
    }

    seg.cancel = () => finish(_Outcome.retry, 0);
    seg.race = () {
      if (result.isCompleted || raced || opening > 0 || feeds.length != 1) {
        return false;
      }
      raced = true;
      seg.racing = true;
      stats.races++;
      spare = HlsLiveRelay.instance._newClient();
      // 挑过地址的主机：新开的连接不要再连慢的这个地址，换一个节点试
      var host = seg.uri.host;
      if (HlsLiveRelay.smartDns) {
        SmartDns.instance.avoidNext(host, feeds.first.remote);
      }
      unawaited(
        launch(racer: true).whenComplete(() {
          SmartDns.instance.avoidDone(host);
        }),
      );
      return true;
    };
    unawaited(launch(racer: false));
    var outcome = await result.future;
    if (seg.run == run) {
      seg.cancel = null;
      seg.race = null;
    }
    return outcome;
  }

  static int _rangeStart(String? contentRange) {
    var match = contentRange == null
        ? null
        : RegExp(r"bytes\s+(\d+)-").firstMatch(contentRange);
    return match == null ? -1 : int.tryParse(match.group(1)!) ?? -1;
  }

  static void _discard(io.HttpClientResponse response) {
    unawaited(response.listen((_) {}).cancel().catchError((_) {}));
  }

  /// 发分段请求，等到响应头。[HlsLiveRelayTimings.hedge] 内没回来就再发一个，用先回来的；
  /// [HlsLiveRelayTimings.headerTimeout] 内都没回来返回 null。[via] 不为空时用它发
  Future<io.HttpClientResponse?> _open(
    _Seg seg,
    int offset, {
    io.HttpClient? via,
  }) {
    var result = Completer<io.HttpClientResponse?>();
    var tries = <_Try>[];
    var pending = 0;
    Timer? hedge;
    Timer? deadline;
    void finish(io.HttpClientResponse? value) {
      hedge?.cancel();
      deadline?.cancel();
      if (!result.isCompleted) result.complete(value);
    }

    void launch() {
      var attempt = _Try();
      tries.add(attempt);
      pending++;
      () async {
        try {
          var request = await (via ?? client).getUrl(seg.uri);
          attempt.request = request;
          if (attempt.cancelled || result.isCompleted) {
            request.abort();
            return;
          }
          _applyHeaders(request, segment: true);
          if (offset > 0 && !seg.noRange) {
            request.headers.set(io.HttpHeaders.rangeHeader, "bytes=$offset-");
          }
          var response = await request.close();
          if (attempt.cancelled || result.isCompleted) {
            _discard(response);
            return;
          }
          for (var other in tries) {
            if (!identical(other, attempt)) other.cancel();
          }
          finish(response);
        } catch (_) {
          // 这一个没成；另一个还在就等它
        } finally {
          pending--;
          if (pending == 0) finish(null);
        }
      }();
    }

    launch();
    hedge = Timer(_t.hedge, () {
      if (result.isCompleted || _disposed) return;
      stats.hedges++;
      launch();
    });
    deadline = Timer(_t.headerTimeout, () {
      for (var attempt in tries) {
        attempt.cancel();
      }
      finish(null);
    });
    return result.future;
  }
}
