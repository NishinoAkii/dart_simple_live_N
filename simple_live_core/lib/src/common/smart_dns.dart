import 'dart:async';
import 'dart:convert';
import 'dart:io' as io;

import 'package:simple_live_core/src/common/core_log.dart';

/// 解析一个主机名，返回 IPv4 地址
typedef SmartDnsResolve =
    Future<List<io.InternetAddress>> Function(String host);

/// 测到一个地址的连接耗时；连不上时返回 null
typedef SmartDnsProbe =
    Future<Duration?> Function(io.InternetAddress address, int port);

/// 一路解析
class SmartDnsSource {
  const SmartDnsSource(this.name, this.resolve, {this.region});

  final String name;
  final SmartDnsResolve resolve;

  /// 按哪个地区问的（带了那个地区的网段去问）；按本机位置问的为 null
  final String? region;
}

/// 解析优选（Kick 的视频分段用，见 HlsLiveRelay.smartDns）。
///
/// CDN 按解析请求从哪里来分配节点，分到的不一定连得最快：国内直连 Kick 的 CloudFront 时，
/// 有的线路被分到又远丢包又多的节点。这里把几路解析的结果放在一起：系统解析，加上公共
/// DoH 按本机、日本、美国西部问到的。各测一次到目标端口的连接耗时，有明显比系统解析快的
/// 就用它，系统解析的留作后备。
///
/// 做法参考 QuinKick（OpenKick 的分支）的 SmartDns：多家 DoH、测连接耗时、留最快的、
/// 结果留 5 分钟、过期时先用旧的并在后台刷新。它只用在接口上；这里用在视频分段上，所以多了
/// “按别的地区问”和下面几条不改的情况。
///
/// 解析在后台做，连接不等它：一路直播刚打开时的连接照系统解析，结果出来以后新开的连接
/// （下得慢时另开的、断了重连的、之后再打开直播的）用挑出来的地址。
///
/// 以下情况照系统解析，什么都不改：
/// - 系统解析给的是保留地址（198.18.x.x 的假地址、内网地址）：本机有代理在接管解析；
/// - 按两个相隔很远的地区问到的地址都在 [proxyRtt] 内连上：中间有透明代理替本机去连，
///   选哪个地址都一样；
/// - 没有哪个地址比系统解析的快出 [margin]、并且至少快 [minGain]；
/// - DoH 都问不到。
///
/// 连接时 TLS 的主机名还是原来的域名，证书照常校验。挑出来的地址连不上、或者连上了
/// 握手不成时，换下一个，都不成就照系统解析连（见 [connect]）。
class SmartDns {
  SmartDns({
    SmartDnsResolve? system,
    List<SmartDnsSource>? sources,
    SmartDnsProbe? probe,
    DateTime Function()? clock,
  }) : _system = system ?? _systemResolve,
       _sources = sources ?? defaultSources,
       _probe = probe ?? _tcpProbe,
       _clock = clock ?? DateTime.now;

  static SmartDns instance = SmartDns();

  /// 结果留多久；过期以后先用旧的，后台刷新
  static const Duration ttl = Duration(minutes: 5);

  /// 旧的结果最多用到多久以前的：换了网络以后，旧地址可能又远又连不上
  static const Duration maxStale = Duration(minutes: 30);

  /// 每一路 DoH 最多等多久
  static const Duration sourceTimeout = Duration(milliseconds: 2500);

  /// 测连接耗时最多等多久
  static const Duration probeTimeout = Duration(seconds: 2);

  /// 至少比系统解析的地址快这么多（比例）时换
  static const double margin = 0.2;

  /// 并且至少快这么多
  static const Duration minGain = Duration(milliseconds: 20);

  /// 两个相隔很远的地区都在这么短的时间里连上：当作有透明代理
  static const Duration proxyRtt = Duration(milliseconds: 30);

  /// 下得慢而被排到后面的地址，这么久以内刷新时也排在后面
  static const Duration demoteFor = Duration(minutes: 15);

  /// 每一路解析取前几个地址去测
  static const int perSource = 2;

  /// 连挑出来的地址最多等多久。测的时候它很快就连上了；等久了，两个都连不上时
  /// 轮到照系统解析连就超过了中转等响应头的时间
  static const Duration pinTimeout = Duration(seconds: 1);

  final SmartDnsResolve _system;
  final List<SmartDnsSource> _sources;
  final SmartDnsProbe _probe;
  final DateTime Function() _clock;

  final Map<String, _Entry> _cache = {};
  final Map<String, Future<_Entry>> _pending = {};
  final Map<String, Map<String, DateTime>> _demoted = {};
  final Map<String, Map<String, DateTime>> _rejected = {};
  final Map<String, String> _avoid = {};

  /// 这个主机该连哪些地址，按先后顺序；返回空表表示照系统解析连。
  ///
  /// 不等解析：还没有结果（或者结果太旧）时返回空表，同时在后台解析，之后新开的连接用得上。
  /// 起播不会因此变慢
  List<io.InternetAddress> lookup(String host, int port) {
    var entry = _cache[host];
    var age = entry == null ? null : _clock().difference(entry.at);
    if (age == null || age >= ttl) {
      unawaited(
        _refresh(host, port).then<void>((_) {}, onError: (Object _) {}),
      );
    }
    if (entry == null || age! >= maxStale) return const [];
    var addresses = entry.addresses;
    var avoid = _avoid.remove(host);
    if (avoid != null &&
        addresses.length > 1 &&
        addresses.first.address == avoid) {
      return [...addresses.skip(1), addresses.first];
    }
    // 给一份新的：连接照着它一个个试的时候，记着的那份可能被重新排过
    return List.of(addresses);
  }

  /// 下一个新连接不要先用 [address]（用它的连接下得慢，换一个节点试）
  void avoidNext(String host, io.InternetAddress? address) {
    if (address != null) _avoid[host] = address.address;
  }

  /// 不用再避开了
  void avoidDone(String host) => _avoid.remove(host);

  /// 测试用：等后台的解析做完
  Future<void> debugSettle() => Future.wait(
    _pending.values.toList(),
  ).then<void>((_) {}, onError: (Object _) {});

  /// 这个地址的连接明显比别的慢：排到最后
  void demote(String host, io.InternetAddress address) {
    var entry = _cache[host];
    if (entry == null || !entry.addresses.contains(address)) return;
    (_demoted[host] ??= {})[address.address] = _clock();
    entry.addresses
      ..remove(address)
      ..add(address);
  }

  /// 这个地址连上了但 TLS 握手不成（不是这个域名的节点）：从结果里去掉，
  /// [demoteFor] 内重新解析时也不选它
  void reject(String host, io.InternetAddress address) {
    (_rejected[host] ??= {})[address.address] = _clock();
    _cache[host]?.addresses.remove(address);
  }

  /// 挑出来的地址都没连成：这份结果不用了。之后照系统解析连，下一次来查时重新解析
  void forget(String host) {
    _cache.remove(host);
  }

  /// 测试用：清掉记下的结果
  void debugReset() {
    _cache.clear();
    _pending.clear();
    _demoted.clear();
    _rejected.clear();
    _avoid.clear();
  }

  Future<_Entry> _refresh(String host, int port) =>
      _pending[host] ??= _resolve(host, port)
          .then((entry) {
            _cache[host] = entry;
            return entry;
          })
          .whenComplete(() {
            // 不能写成 => _pending.remove(host)：它返回的就是这个 Future 自己，会一直等下去
            _pending.remove(host);
          });

  Future<_Entry> _resolve(String host, int port) async {
    var now = _clock();
    _Entry keep() => _Entry([], now);
    List<io.InternetAddress> system;
    try {
      system = await _system(host).timeout(probeTimeout);
    } catch (_) {
      system = const [];
    }
    if (system.isEmpty || system.any(isReserved)) return keep();

    var answers = await Future.wait([
      for (var source in _sources)
        source
            .resolve(host)
            .timeout(sourceTimeout)
            .catchError((Object _) => const <io.InternetAddress>[]),
    ]);
    var seen = <String>{};
    var groups = <_Group>[];
    // 握手不成的地址这段时间不选
    var rejected = _rejected[host];
    rejected?.removeWhere((_, at) => now.difference(at) >= demoteFor);
    void add(String name, String? region, List<io.InternetAddress> list) {
      var fresh = [
        for (var address in list)
          if (!isReserved(address) &&
              !(rejected?.containsKey(address.address) ?? false) &&
              seen.add(address.address))
            address,
      ];
      if (fresh.isNotEmpty) {
        groups.add(_Group(name, region, fresh.take(perSource).toList()));
      }
    }

    add("系统解析", null, system);
    var mine = groups.isEmpty ? null : groups.first;
    for (var i = 0; i < _sources.length; i++) {
      add(_sources[i].name, _sources[i].region, answers[i]);
    }
    if (mine == null || groups.length < 2) return keep();

    await Future.wait([
      for (var group in groups)
        for (var address in group.addresses)
          _probe(address, port)
              .timeout(probeTimeout + const Duration(milliseconds: 500))
              .then<Duration?>((value) => value, onError: (Object _) => null)
              .then((value) {
                // 一路里有一个地址慢（丢了包、重发后连上）就按慢的算
                if (value == null) {
                  group.failed++;
                } else if (group.time == null || value > group.time!) {
                  group.time = value;
                }
              }),
    ]);

    var near = <String>{
      for (var group in groups)
        if (group.region != null &&
            group.failed == 0 &&
            group.time != null &&
            group.time! < proxyRtt)
          group.region!,
    };
    if (near.length >= 2) return keep();

    // 最近下得慢的地址排在后面
    var slow = _demoted[host];
    slow?.removeWhere((_, at) => now.difference(at) >= demoteFor);
    bool usable(_Group group) => group.time != null && group.failed == 0;
    int penalty(_Group group) =>
        slow != null &&
            group.addresses.any((address) => slow.containsKey(address.address))
        ? 1
        : 0;
    var others =
        [
          for (var group in groups)
            if (!identical(group, mine) && usable(group)) group,
        ]..sort((a, b) {
          var order = penalty(a).compareTo(penalty(b));
          return order != 0 ? order : a.time!.compareTo(b.time!);
        });
    if (others.isEmpty) return keep();
    var best = others.first;
    // 系统解析的地址里连得上的那些的耗时；一个都连不上时为 null
    var base = mine.time;
    if (base != null) {
      // 系统解析的都连得上：明显更快时换。有连不上的：不比连得上的慢就换
      var better = mine.failed == 0
          ? best.time! <= base * (1 - margin) && base - best.time! >= minGain
          : best.time! <= base;
      if (!better) return keep();
    }
    // 最快的排第一，第二是另一路里最快的，系统解析的留在最后
    var addresses = <io.InternetAddress>[
      best.addresses.first,
      if (others.length > 1) others[1].addresses.first,
      ...best.addresses.skip(1),
      if (base != null) ...mine.addresses,
    ];
    CoreLog.i(
      "解析优选：$host 用 ${best.name} 的地址（连接 ${best.time!.inMilliseconds} 毫秒），"
      "${base == null ? "系统解析的连不上" : "系统解析的 ${base.inMilliseconds} 毫秒"}"
      "${base != null && mine.failed > 0 ? "（有地址连不上）" : ""}",
    );
    return _Entry(addresses, now);
  }

  /// 保留地址：内网、本机、代理用的假地址（198.18.0.0/15）等
  static bool isReserved(io.InternetAddress address) {
    if (address.type != io.InternetAddressType.IPv4) return true;
    var b = address.rawAddress;
    return b[0] == 0 ||
        b[0] == 10 ||
        b[0] == 127 ||
        (b[0] == 100 && b[1] >= 64 && b[1] <= 127) ||
        (b[0] == 169 && b[1] == 254) ||
        (b[0] == 172 && b[1] >= 16 && b[1] <= 31) ||
        (b[0] == 192 && b[1] == 168) ||
        (b[0] == 198 && (b[1] == 18 || b[1] == 19)) ||
        b[0] >= 224;
  }

  static Future<List<io.InternetAddress>> _systemResolve(String host) =>
      io.InternetAddress.lookup(host, type: io.InternetAddressType.IPv4);

  static Future<Duration?> _tcpProbe(
    io.InternetAddress address,
    int port,
  ) async {
    var watch = Stopwatch()..start();
    try {
      var socket = await io.Socket.connect(
        address,
        port,
        timeout: probeTimeout,
      );
      var took = watch.elapsed;
      socket.destroy();
      return took;
    } catch (_) {
      return null;
    }
  }

  static io.HttpClient? _dohClient;

  /// 用 DoH 的 JSON 接口问一次。[endpoint] 用地址写（https://223.5.5.5/resolve），不用先解析
  /// DoH 自己的域名；[subnet] 不为空时带上这个网段，问到的是那个地区的节点
  static SmartDnsResolve doh(String endpoint, {String? subnet}) =>
      (host) async {
        var client = _dohClient ??= (io.HttpClient()
          ..connectionTimeout = const Duration(seconds: 2)
          ..idleTimeout = const Duration(seconds: 5));
        var uri = Uri.parse(endpoint).replace(
          queryParameters: {
            "name": host,
            "type": "A",
            if (subnet != null) "edns_client_subnet": subnet,
          },
        );
        var request = await client.getUrl(uri);
        request.headers.set("accept", "application/dns-json");
        var response = await request.close();
        if (response.statusCode != 200) {
          unawaited(response.drain<void>().catchError((_) {}));
          return const [];
        }
        var text = await utf8.decodeStream(response);
        return parseDohJson(text);
      };

  /// 解析 DoH 的 JSON 回答里的 A 记录
  static List<io.InternetAddress> parseDohJson(String text) {
    Object? json;
    try {
      json = jsonDecode(text);
    } catch (_) {
      return const [];
    }
    var answer = json is Map ? json["Answer"] : null;
    if (answer is! List) return const [];
    var out = <io.InternetAddress>[];
    for (var item in answer) {
      if (item is! Map || item["type"] != 1) continue;
      var address = io.InternetAddress.tryParse(item["data"]?.toString() ?? "");
      if (address != null && address.type == io.InternetAddressType.IPv4) {
        out.add(address);
      }
    }
    return out;
  }

  /// 默认的几路：阿里（国内外都连得上）按本机、日本、美国西部各问一次，Google 按本机问一次。
  /// 带的两个网段分别是日本和美国西部的家用宽带网段，CloudFront 对它们回的是东京和旧金山的节点
  static final List<SmartDnsSource> defaultSources = [
    SmartDnsSource("阿里", doh("https://223.5.5.5/resolve")),
    SmartDnsSource(
      "阿里（日本）",
      doh("https://223.5.5.5/resolve", subnet: "126.0.0.0/24"),
      region: "jp",
    ),
    SmartDnsSource(
      "阿里（美国西部）",
      doh("https://223.5.5.5/resolve", subnet: "73.92.0.0/24"),
      region: "us",
    ),
    SmartDnsSource("Google", doh("https://8.8.8.8/resolve")),
  ];

  /// 给 HttpClient.connectionFactory 用。[smart] 为 false、走代理、主机名本身是地址时，
  /// 和不设 connectionFactory 一样连
  static Future<io.ConnectionTask<io.Socket>> connect(
    Uri uri, {
    String? proxyHost,
    int? proxyPort,
    required bool smart,
  }) {
    if (proxyHost != null && proxyPort != null) {
      return io.Socket.startConnect(proxyHost, proxyPort);
    }
    var secure = uri.isScheme("https");
    var host = uri.host;
    var port = uri.port;
    if (!smart || io.InternetAddress.tryParse(host) != null) {
      return secure
          ? io.SecureSocket.startConnect(host, port)
          : io.Socket.startConnect(host, port);
    }
    var cancelled = false;
    io.Socket? raw;
    Future<io.Socket> run() async {
      var tried = 0;
      for (var address in instance.lookup(host, port).take(2)) {
        if (cancelled) break;
        tried++;
        io.Socket socket;
        try {
          socket = await io.Socket.connect(address, port, timeout: pinTimeout);
        } catch (_) {
          instance.demote(host, address);
          continue;
        }
        raw = socket;
        if (cancelled) break;
        if (!secure) return socket;
        try {
          return await io.SecureSocket.secure(socket, host: host);
        } catch (_) {
          // 连上了但握手不成：换下一个地址，这个不再选
          socket.destroy();
          raw = null;
          if (cancelled) break;
          instance.reject(host, address);
        }
      }
      if (cancelled) {
        raw?.destroy();
        throw const io.SocketException("cancelled");
      }
      // 挑出来的地址都没连成（或者不用挑）：照系统解析连
      if (tried > 0) instance.forget(host);
      var socket = await io.Socket.connect(host, port);
      raw = socket;
      if (cancelled) {
        socket.destroy();
        throw const io.SocketException("cancelled");
      }
      return secure ? await io.SecureSocket.secure(socket, host: host) : socket;
    }

    return Future.value(
      io.ConnectionTask.fromSocket(run(), () {
        cancelled = true;
        raw?.destroy();
      }),
    );
  }
}

class _Entry {
  _Entry(this.addresses, this.at);

  /// 按先后顺序；空表表示照系统解析
  final List<io.InternetAddress> addresses;
  final DateTime at;
}

class _Group {
  _Group(this.name, this.region, this.addresses);

  final String name;
  final String? region;
  final List<io.InternetAddress> addresses;

  /// 这一路的地址里最慢的连接耗时；都连不上时为 null
  Duration? time;
  int failed = 0;
}
