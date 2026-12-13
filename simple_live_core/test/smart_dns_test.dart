import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:simple_live_core/src/common/smart_dns.dart';
import 'package:test/test.dart';

InternetAddress _ip(String text) => InternetAddress(text);

/// 假的解析和测速：各路回什么地址、各个地址连接要多久都由测试定
class _World {
  List<String> system = ["1.0.0.1", "1.0.0.2"];
  final Map<String, List<String>> answers = {};
  final Map<String, int?> rtt = {};
  int systemCalls = 0;
  int sourceCalls = 0;
  final List<String> probed = [];
  DateTime now = DateTime(2026, 12, 14, 10);

  SmartDns build() => SmartDns(
    system: (host) async {
      systemCalls++;
      return system.map(_ip).toList();
    },
    sources: [
      for (var name in ["本机", "日本", "美国"])
        SmartDnsSource(name, (host) async {
          sourceCalls++;
          return (answers[name] ?? const <String>[]).map(_ip).toList();
        }, region: name == "本机" ? null : name),
    ],
    probe: (address, port) async {
      probed.add(address.address);
      var ms = rtt[address.address];
      return ms == null ? null : Duration(milliseconds: ms);
    },
    clock: () => now,
  );
}

void main() {
  late _World world;

  setUp(() {
    world = _World();
  });

  List<String> now(SmartDns dns) =>
      dns.lookup("video.example", 443).map((e) => e.address).toList();

  /// 等后台解析完以后的结果
  Future<List<String>> lookup(SmartDns dns) async {
    dns.lookup("video.example", 443);
    await dns.debugSettle();
    return now(dns);
  }

  group('挑地址', () {
    test('别的地区的节点明显更快：先用它，第二是另一路的，系统解析的留在最后', () async {
      world
        ..answers.addAll({
          "本机": ["1.0.0.1", "1.0.0.3"],
          "日本": ["2.0.0.1", "2.0.0.2"],
          "美国": ["3.0.0.1", "3.0.0.2"],
        })
        ..rtt.addAll({
          "1.0.0.1": 230,
          "1.0.0.2": 235,
          "1.0.0.3": 232,
          "2.0.0.1": 160,
          "2.0.0.2": 165,
          "3.0.0.1": 172,
          "3.0.0.2": 174,
        });
      expect(await lookup(world.build()), [
        "2.0.0.1",
        "3.0.0.1",
        "2.0.0.2",
        "1.0.0.1",
        "1.0.0.2",
      ]);
    });

    test('没有明显更快的：照系统解析', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
          "美国": ["3.0.0.1"],
        })
        ..rtt.addAll({
          "1.0.0.1": 100,
          "1.0.0.2": 100,
          "2.0.0.1": 90,
          "3.0.0.1": 150,
        });
      expect(await lookup(world.build()), isEmpty);
    });

    test('快出的比例够、但只快十几毫秒：照系统解析', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
        })
        ..rtt.addAll({"1.0.0.1": 30, "1.0.0.2": 30, "2.0.0.1": 15});
      expect(await lookup(world.build()), isEmpty);
    });

    test('一路里有一个地址连得慢（丢包重发）：这一路按慢的算', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1", "2.0.0.2"],
          "美国": ["3.0.0.1", "3.0.0.2"],
        })
        ..rtt.addAll({
          "1.0.0.1": 230,
          "1.0.0.2": 230,
          "2.0.0.1": 150,
          "2.0.0.2": 1150,
          "3.0.0.1": 172,
          "3.0.0.2": 172,
        });
      expect((await lookup(world.build())).first, "3.0.0.1");
    });

    test('有连不上的地址的那一路不用', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1", "2.0.0.2"],
          "美国": ["3.0.0.1"],
        })
        ..rtt.addAll({
          "1.0.0.1": 230,
          "1.0.0.2": 230,
          "2.0.0.1": 150,
          "2.0.0.2": null,
          "3.0.0.1": 172,
        });
      var list = await lookup(world.build());
      expect(list.first, "3.0.0.1");
      expect(list, isNot(contains("2.0.0.1")));
    });

    test('系统解析的连不上：用别的', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
        })
        ..rtt.addAll({"1.0.0.1": null, "1.0.0.2": null, "2.0.0.1": 300});
      expect(await lookup(world.build()), ["2.0.0.1"]);
    });

    test('系统解析的有一个连不上：别的比连得上的那个慢，不换', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
        })
        ..rtt.addAll({"1.0.0.1": 100, "1.0.0.2": null, "2.0.0.1": 150});
      expect(await lookup(world.build()), isEmpty);
    });

    test('系统解析的有一个连不上：别的不比连得上的那个慢，换', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
        })
        ..rtt.addAll({"1.0.0.1": 100, "1.0.0.2": null, "2.0.0.1": 95});
      expect((await lookup(world.build())).first, "2.0.0.1");
    });
  });

  group('不改的情况', () {
    test('系统解析给的是代理的假地址：不问 DoH、不测速', () async {
      world.system = ["198.18.0.12"];
      expect(await lookup(world.build()), isEmpty);
      expect(world.sourceCalls, 0);
      expect(world.probed, isEmpty);
    });

    test('相隔很远的两个地区都是十几毫秒就连上：有透明代理，不改', () async {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
          "美国": ["3.0.0.1"],
        })
        ..rtt.addAll({
          "1.0.0.1": 18,
          "1.0.0.2": 17,
          "2.0.0.1": 9,
          "3.0.0.1": 12,
        });
      expect(await lookup(world.build()), isEmpty);
    });

    test('DoH 都问不到：照系统解析', () async {
      world.rtt.addAll({"1.0.0.1": 200, "1.0.0.2": 200});
      expect(await lookup(world.build()), isEmpty);
      expect(world.probed, isEmpty);
    });

    test('DoH 回的保留地址不要', () async {
      world
        ..answers.addAll({
          "日本": ["10.0.0.1", "127.0.0.1"],
        })
        ..rtt.addAll({"1.0.0.1": 200, "1.0.0.2": 200, "10.0.0.1": 1});
      expect(await lookup(world.build()), isEmpty);
      expect(world.probed, isNot(contains("10.0.0.1")));
    });

    test('保留地址', () {
      for (var text in [
        "10.1.2.3",
        "100.64.0.1",
        "127.0.0.1",
        "169.254.1.1",
        "172.16.0.1",
        "192.168.50.1",
        "198.18.0.1",
        "198.19.255.1",
        "224.0.0.1",
        "0.0.0.0",
      ]) {
        expect(SmartDns.isReserved(_ip(text)), isTrue, reason: text);
      }
      for (var text in ["1.1.1.1", "18.65.14.51", "100.63.0.1", "172.32.0.1"]) {
        expect(SmartDns.isReserved(_ip(text)), isFalse, reason: text);
      }
    });
  });

  group('留着用', () {
    void fast() {
      world
        ..answers.addAll({
          "日本": ["2.0.0.1"],
          "美国": ["3.0.0.1"],
        })
        ..rtt.addAll({
          "1.0.0.1": 230,
          "1.0.0.2": 230,
          "2.0.0.1": 160,
          "3.0.0.1": 172,
        });
    }

    test('还没有结果时不等：先照系统解析连，后台解析完以后用挑出来的', () async {
      fast();
      var dns = world.build();
      expect(now(dns), isEmpty);
      await dns.debugSettle();
      expect(now(dns).first, "2.0.0.1");
    });

    test('5 分钟内不重新解析；过期以后先给旧的，后台刷新', () async {
      fast();
      var dns = world.build();
      expect((await lookup(dns)).first, "2.0.0.1");
      expect(world.systemCalls, 1);
      world.now = world.now.add(const Duration(minutes: 4));
      await lookup(dns);
      expect(world.systemCalls, 1);
      // 过期：美国的变成最快的
      world
        ..now = world.now.add(const Duration(minutes: 2))
        ..rtt["3.0.0.1"] = 120;
      expect(now(dns).first, "2.0.0.1");
      await dns.debugSettle();
      expect(world.systemCalls, 2);
      expect(now(dns).first, "3.0.0.1");
    });

    test('半小时以前的结果不用：照系统解析连，后台重新解析', () async {
      fast();
      var dns = world.build();
      expect((await lookup(dns)).first, "2.0.0.1");
      world.now = world.now.add(const Duration(minutes: 31));
      expect(now(dns), isEmpty);
      await dns.debugSettle();
      expect(world.systemCalls, 2);
      expect(now(dns).first, "2.0.0.1");
    });

    test('下得慢的地址排到最后，刷新以后也排在后面', () async {
      fast();
      var dns = world.build();
      await lookup(dns);
      dns.demote("video.example", _ip("2.0.0.1"));
      expect(now(dns), ["3.0.0.1", "1.0.0.1", "1.0.0.2", "2.0.0.1"]);
      world.now = world.now.add(const Duration(minutes: 6));
      expect((await lookup(dns)).first, "3.0.0.1");
      // 过了 15 分钟不再记着
      world.now = world.now.add(const Duration(minutes: 16));
      expect((await lookup(dns)).first, "2.0.0.1");
    });

    test('换一个节点试：下一次不先给慢的那个地址，只一次', () async {
      fast();
      var dns = world.build();
      await lookup(dns);
      dns.avoidNext("video.example", _ip("2.0.0.1"));
      expect(now(dns).first, "3.0.0.1");
      expect(now(dns).first, "2.0.0.1");
      // 慢的是系统解析的地址：排第一的本来就不是它
      dns.avoidNext("video.example", _ip("1.0.0.1"));
      expect(now(dns).first, "2.0.0.1");
      dns
        ..avoidNext("video.example", _ip("2.0.0.1"))
        ..avoidDone("video.example");
      expect(now(dns).first, "2.0.0.1");
    });

    test('给出去的是一份新的表：之后重新排过也不影响它', () async {
      fast();
      var dns = world.build();
      await lookup(dns);
      var list = dns.lookup("video.example", 443);
      dns.demote("video.example", _ip("2.0.0.1"));
      expect(list.first.address, "2.0.0.1");
      expect(now(dns).first, "3.0.0.1");
    });

    test('握手不成的地址：去掉，15 分钟内重新解析也不选', () async {
      fast();
      var dns = world.build();
      await lookup(dns);
      dns.reject("video.example", _ip("2.0.0.1"));
      expect(now(dns), ["3.0.0.1", "1.0.0.1", "1.0.0.2"]);
      world.now = world.now.add(const Duration(minutes: 6));
      expect(await lookup(dns), isNot(contains("2.0.0.1")));
      world.now = world.now.add(const Duration(minutes: 16));
      expect((await lookup(dns)).first, "2.0.0.1");
    });

    test('挑出来的都没连成：这份结果不用了，重新解析', () async {
      fast();
      var dns = world.build();
      await lookup(dns);
      dns.forget("video.example");
      expect(now(dns), isEmpty);
      await dns.debugSettle();
      expect(world.systemCalls, 2);
      expect(now(dns).first, "2.0.0.1");
    });

    test('同时来的几次解析只做一次', () async {
      fast();
      var dns = world.build();
      now(dns);
      now(dns);
      await lookup(dns);
      expect(world.systemCalls, 1);
    });
  });

  test('DoH 的 JSON 回答：只要 A 记录', () {
    var text = jsonEncode({
      "Status": 0,
      "Answer": [
        {"name": "a.example.", "type": 5, "data": "b.example."},
        {"name": "b.example.", "type": 1, "data": "18.65.14.51"},
        {"name": "b.example.", "type": 1, "data": "18.65.14.60"},
        {"name": "b.example.", "type": 28, "data": "2600::1"},
        {"name": "b.example.", "type": 1, "data": "bad"},
      ],
    });
    expect(SmartDns.parseDohJson(text).map((e) => e.address), [
      "18.65.14.51",
      "18.65.14.60",
    ]);
    expect(SmartDns.parseDohJson('{"Status":3}'), isEmpty);
    expect(SmartDns.parseDohJson("<html>"), isEmpty);
  });

  group('连接', () {
    late HttpServer server;
    late SmartDns saved;

    setUp(() async {
      saved = SmartDns.instance;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) {
        request.response.write("host=${request.headers.host}");
        unawaited(request.response.close());
      });
    });

    tearDown(() async {
      SmartDns.instance = saved;
      await server.close(force: true);
    });

    Future<String> fetch(String host, {required bool smart}) async {
      var client = HttpClient()
        ..connectionFactory = (uri, proxyHost, proxyPort) => SmartDns.connect(
          uri,
          proxyHost: proxyHost,
          proxyPort: proxyPort,
          smart: smart,
        );
      try {
        var request = await client.getUrl(
          Uri.parse("http://$host:${server.port}/"),
        );
        var response = await request.close();
        return await utf8.decodeStream(response);
      } finally {
        client.close(force: true);
      }
    }

    test('不挑地址时和平常一样连', () async {
      expect(await fetch("127.0.0.1", smart: false), "host=127.0.0.1");
      expect(await fetch("127.0.0.1", smart: true), "host=127.0.0.1");
    });

    test('连挑出来的地址，主机名还是原来的', () async {
      // smart.test 这个域名解析不了：连得上说明用的是挑出来的地址
      SmartDns.instance = _Fixed(["127.0.0.1"]);
      expect(await fetch("smart.test", smart: true), "host=smart.test");
    });

    test('挑出来的地址连不上：照系统解析连', () async {
      // 服务只听 127.0.0.1，127.0.0.2 上同一个端口没有人听
      var dns = _Fixed(["127.0.0.2"]);
      SmartDns.instance = dns;
      expect(await fetch("localhost", smart: true), "host=localhost");
      expect(dns.forgotten, ["localhost"]);
    });

    test('挑出来的地址连上了但握手不成：不再选它，接着照系统解析连', () async {
      // 两个服务都是一连上就断开（握手不成）：127.0.0.2 上的是挑出来的地址，
      // 127.0.0.1 上的是照系统解析（localhost）连到的。这里看的是两边都去连了
      var system = await ServerSocket.bind("127.0.0.1", 0);
      var picked = await ServerSocket.bind("127.0.0.2", system.port);
      addTearDown(system.close);
      addTearDown(picked.close);
      var hits = <String>[];
      system.listen((socket) {
        hits.add("system");
        socket.destroy();
      });
      picked.listen((socket) {
        hits.add("picked");
        socket.destroy();
      });
      var dns = _Fixed(["127.0.0.2"]);
      SmartDns.instance = dns;
      var task = await SmartDns.connect(
        Uri.parse("https://localhost:${system.port}/"),
        smart: true,
      );
      await expectLater(task.socket, throwsA(anything));
      expect(hits, ["picked", "system"]);
      expect(dns.rejected, ["127.0.0.2"]);
      expect(dns.forgotten, ["localhost"]);
    });
  });
}

/// 固定给这几个地址
class _Fixed extends SmartDns {
  _Fixed(this.addresses);

  final List<String> addresses;
  final List<String> rejected = [];
  final List<String> forgotten = [];

  @override
  List<InternetAddress> lookup(String host, int port) =>
      addresses.map(_ip).toList();

  @override
  void reject(String host, InternetAddress address) =>
      rejected.add(address.address);

  @override
  void forget(String host) => forgotten.add(host);
}
