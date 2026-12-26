import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/sync_compat.dart';
import 'package:simple_live_tv_app/services/sync_vault.dart';
import 'package:simple_live_tv_app/services/webdav_addresses.dart';
import 'package:simple_live_tv_app/services/webdav_sync_service.dart';

import 'fakes/memory_storage.dart';
import 'webdav_auto_sync_test.dart' show fakeWebDav;

/// 切换 WebDAV 地址（和手机一样）：用过的地址和备注、只有一个正在用、先测连接再保存、
/// 随存档同步时两边合并。电视没有输入框和下拉菜单，界面部分不测
void main() {
  late MemoryStorage storage;
  const day = 24 * 3600 * 1000;
  const t0 = 1800000000000;

  setUp(() {
    Get.testMode = true;
    storage = MemoryStorage.install();
  });
  tearDown(Get.reset);

  String uri() => storage.getValue(LocalStorageService.kWebDAVUri, "");

  WebDavAddress? entry(String address) => WebDavAddressBook.load()
      .firstWhereOrNull((e) => e.key == WebDavAddressBook.keyOf(address));

  group("地址表", () {
    test("用过的地址记下来，末尾斜杠不同算同一个，最近用的在前", () async {
      await WebDavAddressBook.use("http://192.168.1.2:8090/", now: t0);
      await WebDavAddressBook.use("https://dav.example.com/dav", now: t0 + 1);
      await WebDavAddressBook.use(" http://192.168.1.2:8090 ", now: t0 + 2);
      var list = WebDavAddressBook.visible();
      expect(list.map((e) => e.uri), [
        "http://192.168.1.2:8090/",
        "https://dav.example.com/dav",
      ]);
      expect(list.first.used, t0 + 2);
    });

    test("正在用的地址还没进表也在列表里", () {
      expect(
        WebDavAddressBook.visible(active: "http://localhost:8090").map((e) => e.uri),
        ["http://localhost:8090"],
      );
    });

    test("备注、删除；删掉的不显示，再用时重新加上（备注不带回来）", () async {
      await WebDavAddressBook.use("http://a", now: t0);
      await WebDavAddressBook.setNote("http://a/", " 家里 ", now: t0 + 1);
      expect(entry("http://a")!.note, "家里");
      expect(WebDavAddressBook.visible().single.label, "家里");
      await WebDavAddressBook.remove("http://a", now: t0 + 2);
      expect(WebDavAddressBook.visible(), isEmpty);
      expect(entry("http://a")!.deleted, isTrue);
      await WebDavAddressBook.use("http://a", now: t0 + 3);
      expect(entry("http://a")!.deleted, isFalse);
      expect(entry("http://a")!.note, "");
    });

    test("给还没进表的正在用的地址写备注：加进表", () async {
      await WebDavAddressBook.setNote("http://localhost:8090", "本机", now: t0);
      expect(
        WebDavAddressBook.visible(active: "http://localhost:8090").single.label,
        "本机",
      );
    });

    test("ensure 只在表里没有时加", () async {
      await WebDavAddressBook.setNote("http://a", "家里", now: t0);
      await WebDavAddressBook.ensure("http://a", now: t0 + 5);
      expect(entry("http://a")!.used, 0);
      await WebDavAddressBook.ensure("http://b", now: t0 + 5);
      expect(entry("http://b")!.used, t0 + 5);
      await WebDavAddressBook.ensure("", now: t0 + 5);
      expect(WebDavAddressBook.load(), hasLength(2));
    });

    test("设置里的值坏了：当作空表", () {
      expect(WebDavAddressBook.parse("not json"), isEmpty);
      expect(WebDavAddressBook.parse('{"uri": "x"}'), isEmpty);
      expect(WebDavAddressBook.parse('[1, {"uri": ""}, {"uri": "http://a"}]').single.uri,
          "http://a");
      expect(WebDavAddressBook.parse(null), isEmpty);
    });

    test("地址格式：要 http:// 或 https:// 开头，有主机名", () {
      expect(WebDavAddressBook.isValidUri("http://192.168.1.2:8090"), isTrue);
      expect(WebDavAddressBook.isValidUri(" https://dav.jianguoyun.com/dav/ "), isTrue);
      expect(WebDavAddressBook.isValidUri("192.168.1.2:8090"), isFalse);
      expect(WebDavAddressBook.isValidUri("ftp://a"), isFalse);
      expect(WebDavAddressBook.isValidUri("http://"), isFalse);
      expect(WebDavAddressBook.isValidUri(""), isFalse);
    });
  });

  group("两台设备合并", () {
    String book(List<WebDavAddress> list) =>
        WebDavAddressBook.encode(list, now: t0);

    test("各自的地址都留着；同一个地址的备注以改得晚的为准，用过的时间取晚的", () {
      var local = book([
        const WebDavAddress(uri: "http://a", note: "旧备注", time: t0, used: t0 + 50),
        const WebDavAddress(uri: "http://b", time: t0),
      ]);
      var remote = book([
        const WebDavAddress(uri: "http://a/", note: "家里", time: t0 + 10, used: t0 + 5),
        const WebDavAddress(uri: "http://c", note: "外网", time: t0),
      ]);
      var merged = WebDavAddressBook.parse(
        WebDavAddressBook.mergeRaw(local, remote, now: t0),
      );
      var a = merged.firstWhere((e) => e.key == "http://a");
      expect(a.note, "家里");
      expect(a.used, t0 + 50);
      expect(merged.map((e) => e.key).toSet(), {"http://a", "http://b", "http://c"});
    });

    test("别的设备删掉的跟着删；删了以后本机又用过的留着", () {
      var local = book([
        const WebDavAddress(uri: "http://a", time: t0),
        const WebDavAddress(uri: "http://b", time: t0 + 20, used: t0 + 20),
      ]);
      var remote = book([
        const WebDavAddress(uri: "http://a", time: t0 + 10, deleted: true),
        const WebDavAddress(uri: "http://b", time: t0 + 10, deleted: true),
      ]);
      var merged = WebDavAddressBook.parse(
        WebDavAddressBook.mergeRaw(local, remote, now: t0),
      );
      expect(merged.firstWhere((e) => e.key == "http://a").deleted, isTrue);
      expect(merged.firstWhere((e) => e.key == "http://b").deleted, isFalse);
    });

    test("删除记录留半年，之后不再写", () {
      var list = [
        const WebDavAddress(uri: "http://old", time: t0, deleted: true),
        const WebDavAddress(uri: "http://new", time: t0 + 100 * day, deleted: true),
      ];
      var text = WebDavAddressBook.encode(list, now: t0 + 200 * day);
      expect(WebDavAddressBook.parse(text).map((e) => e.uri), ["http://new"]);
    });

    test("恢复存档：电视的设置合并不动正在用的地址、账号密码和地址表（地址表另外合并）", () {
      var local = {
        LocalStorageService.kWebDAVUri: "http://localhost:8090",
        LocalStorageService.kWebDAVUser: "u",
        WebDavAddressBook.kKey: book([
          const WebDavAddress(uri: "http://localhost:8090", note: "本机", time: t0),
        ]),
      };
      var remoteBook = book([
        const WebDavAddress(uri: "http://192.168.1.2:8090", note: "局域网", time: t0),
      ]);
      var merged = SyncCompat.mergeRestoredSettings(
        local,
        {
          LocalStorageService.kWebDAVUri: "http://other",
          LocalStorageService.kWebDAVUser: "other",
        },
        {WebDavAddressBook.kKey: remoteBook},
      );
      expect(merged[LocalStorageService.kWebDAVUri], "http://localhost:8090");
      expect(merged[LocalStorageService.kWebDAVUser], "u");
      expect(merged[WebDavAddressBook.kKey], local[WebDavAddressBook.kKey]);
      expect(
        WebDavAddressBook.parse(
          WebDavAddressBook.mergeRaw(local[WebDavAddressBook.kKey], remoteBook, now: t0),
        ).map((e) => e.label).toSet(),
        {"本机", "局域网"},
      );
      // 存档来自官方版或旧版（没有地址表）：本机的不变
      expect(
        WebDavAddressBook.mergeRaw(local[WebDavAddressBook.kKey], null, now: t0),
        local[WebDavAddressBook.kKey],
      );
    });

    test("改了地址表算本机有改动，正在用的地址不算", () {
      expect(
        WebDavSyncService.isSyncedSetting(WebDavAddressBook.kKey, syncSettings: false),
        isTrue,
      );
      expect(
        WebDavSyncService.isSyncedSetting(LocalStorageService.kWebDAVUri, syncSettings: true),
        isFalse,
      );
    });

    test("存档和导出的配置里，地址表单独加密：不在明文部分，也不在旧版会解开的账号那一项里", () async {
      var value = book([const WebDavAddress(uri: "http://192.168.1.2", time: t0)]);
      var settings = {
        WebDavAddressBook.kKey: value,
        LocalStorageService.kWebDAVUri: "http://192.168.1.2",
        LocalStorageService.kTwitchToken: "token",
        "kStyleColor": 1,
      };
      var (plain, accounts) = SyncVault.split(settings);
      expect(plain.keys, ["kStyleColor"]);
      expect(accounts.keys, [LocalStorageService.kTwitchToken]);

      var key = await SyncVault.keyFor("u", "p", iterations: 1000);
      var sealed = SyncVault.sealAddresses(settings, key, SyncVault.webDavContext(1))!;
      expect(jsonEncode(sealed), isNot(contains("192.168.1.2")));
      Future<String?> open(String password, String context) => SyncVault.openAddresses(
            sealed,
            user: " U ",
            password: password,
            context: context,
          );
      expect(await open("p", SyncVault.webDavContext(1)), value);
      // 密码不对、换到别的文件（时间戳不同）都解不开
      expect(await open("x", SyncVault.webDavContext(1)), isNull);
      expect(await open("p", SyncVault.webDavContext(2)), isNull);
      // 没有密钥（没登录 WebDAV）、地址表是空的：不写进文件
      expect(SyncVault.sealAddresses(settings, null, "c"), isNull);
      expect(SyncVault.sealAddresses({WebDavAddressBook.kKey: ""}, key, "c"), isNull);
    });
  });

  group("切换地址（真的 WebDAV 客户端，服务器是本机的假服务器）", () {
    late HttpServer a;
    late HttpServer b;
    late Map<String, List<int>> files;
    String at(HttpServer server) => "http://127.0.0.1:${server.port}";

    setUp(() async {
      HttpOverrides.global = null;
      // 同一个服务器的两条路线（比如局域网和外网），文件是同一份
      files = {};
      a = await fakeWebDav(files);
      b = await fakeWebDav(files);
      await storage.setValue(LocalStorageService.kWebDAVUri, at(a));
      await storage.setValue(LocalStorageService.kWebDAVUser, "u");
      await storage.setValue(LocalStorageService.kWebDAVPassword, "p");
    });
    tearDown(() async {
      await a.close(force: true);
      await b.close(force: true);
    });

    test("连得上：换过去，账号密码不变，原来的地址留在列表里，新的排在前面", () async {
      var (result, client) = await WebDavAddressBook.switchTo(" ${at(b)} ");
      expect(result, WebDavSwitchResult.switched);
      expect(uri(), at(b));
      expect(storage.getValue(LocalStorageService.kWebDAVUser, ""), "u");
      expect(storage.getValue(LocalStorageService.kWebDAVPassword, ""), "p");
      expect(WebDavAddressBook.visible(active: uri()).map((e) => e.uri), [at(b), at(a)]);
      // 返回的客户端连的是新地址，能直接用
      await client!.backup(Uint8List.fromList(utf8.encode("zip")));
      expect(utf8.decode(files["/simple_live_app/backup.zip"]!), "zip");
    });

    test("连不上：不保存，还是原来的地址", () async {
      var port = b.port;
      await b.close(force: true);
      var (result, client) = await WebDavAddressBook.switchTo("http://127.0.0.1:$port");
      expect(result, WebDavSwitchResult.offline);
      expect(client, isNull);
      expect(uri(), at(a));
      expect(WebDavAddressBook.load(), isEmpty);
    });

    test("账号密码在新地址不对：不保存", () async {
      await storage.setValue(LocalStorageService.kWebDAVPassword, "wrong");
      var (result, _) = await WebDavAddressBook.switchTo(at(b));
      expect(result, WebDavSwitchResult.offline);
      expect(uri(), at(a));
    });

    test("地址格式不对：不连，不保存", () async {
      for (var input in ["127.0.0.1:${b.port}", "ftp://127.0.0.1", ""]) {
        var (result, _) = await WebDavAddressBook.switchTo(input);
        expect(result, WebDavSwitchResult.invalid);
      }
      expect(uri(), at(a));
    });

    test("就是正在用的地址：测一下，不算切换", () async {
      var (result, _) = await WebDavAddressBook.switchTo("${at(a)}/");
      expect(result, WebDavSwitchResult.same);
      expect(WebDavAddressBook.visible(active: uri()).map((e) => e.key), [at(a)]);
    });
  });
}
