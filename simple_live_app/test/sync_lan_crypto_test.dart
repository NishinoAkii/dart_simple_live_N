import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/models/db/follow_user_tag.dart';
import 'package:simple_live_app/models/db/history.dart';
import 'package:simple_live_app/models/sync_client_info_model.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/sync_lan_crypto.dart';
import 'package:simple_live_app/services/sync_service.dart';

void main() {
  const path = "/sync/follow";
  const plain = '[{"id":"bilibili_1","roomId":"1"}]';

  test("加密以后收方能解开，网上看到的只有密文", () {
    var receiver = LanSyncCrypto();
    var sealed = LanSyncCrypto.seal(receiver.publicKey, path, plain);
    var wire = jsonEncode(sealed);
    expect(wire, isNot(contains("bilibili_1")));
    expect(receiver.open(path, wire), plain);
  });

  test("每次发送的密文都不一样", () {
    var receiver = LanSyncCrypto();
    var a = LanSyncCrypto.seal(receiver.publicKey, path, plain);
    var b = LanSyncCrypto.seal(receiver.publicKey, path, plain);
    expect(a["data"], isNot(b["data"]));
    expect(a["key"], isNot(b["key"]));
  });

  test("明文（官方版发来的）不处理，返回 null", () {
    var receiver = LanSyncCrypto();
    expect(receiver.open(path, plain), isNull);
    expect(receiver.open(path, '{"cookie":"x"}'), isNull);
    expect(receiver.open(path, "not json"), isNull);
  });

  test("改过的密文、换了接口、用旧公钥加密的都解不开", () {
    var receiver = LanSyncCrypto();
    var sealed = LanSyncCrypto.seal(receiver.publicKey, path, plain);

    var tampered = Map<String, dynamic>.from(sealed);
    var bytes = base64.decode(tampered["data"]);
    bytes[0] ^= 1;
    tampered["data"] = base64.encode(bytes);
    expect(() => receiver.open(path, jsonEncode(tampered)), throwsA(anything));

    expect(() => receiver.open("/sync/history", jsonEncode(sealed)),
        throwsA(anything));

    // 收方重启过同步服务（换了密钥）
    var restarted = LanSyncCrypto();
    expect(() => restarted.open(path, jsonEncode(sealed)), throwsA(anything));
  });

  group("收到的内容最多 32 MB", () {
    shelf.Request post(Object body, {Map<String, String>? headers}) =>
        shelf.Request(
          "POST",
          Uri.parse("http://127.0.0.1$path"),
          body: body,
          headers: headers,
        );

    // 声明的长度超过上限，内容不用真的发
    shelf.Request tooLarge() => post(
          const Stream<List<int>>.empty(),
          headers: {"content-length": "${SyncService.kMaxBodyBytes + 1}"},
        );

    test("不超过上限照常读出；超过的不读完就停", () async {
      expect(await SyncService.readLimitedBody(post(plain)), plain);
      expect(await SyncService.readLimitedBody(tooLarge()), isNull);
      // 带长度的
      expect(
        await SyncService.readLimitedBody(post(List.filled(11, 65)),
            maxBytes: 10),
        isNull,
      );
      // 没写长度、一块一块发来的
      var chunks =
          Stream.fromIterable([List.filled(6, 65), List.filled(6, 65)]);
      expect(
        await SyncService.readLimitedBody(post(chunks), maxBytes: 10),
        isNull,
      );
      expect(
        await SyncService.readLimitedBody(
          post(Stream.fromIterable([List.filled(5, 65), List.filled(5, 65)])),
          maxBytes: 10,
        ),
        "A" * 10,
      );
    });

    test("过大的 POST 回 413，不交给后面的接口；正常的照常交过去", () async {
      var received = <String>[];
      var handler = SyncService().decryptBodies((request) async {
        received.add(await request.readAsString());
        return shelf.Response.ok("ok");
      });
      var rejected = await handler(tooLarge());
      expect(rejected.statusCode, 413);
      expect(received, isEmpty);
      var accepted = await handler(post(plain));
      expect(accepted.statusCode, 200);
      expect(received, [plain]);
    });
  });

  // 不监听端口，直接调用各接口
  group("覆盖模式：全部解析成功再清空", () {
    late Directory temp;
    late shelf.Handler handler;
    final time = DateTime(2026, 1, 1);
    // 解析不了的一条（id 应为文字）
    const bad = {"id": 1};

    setUp(() async {
      TestWidgetsFlutterBinding.ensureInitialized();
      temp = await Directory.systemTemp.createTemp('sync_lan_overlay');
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (call) async => temp.path,
      );
      Hive.init(temp.path);
      if (!Hive.isAdapterRegistered(FollowUserAdapter().typeId)) {
        Hive.registerAdapter(FollowUserAdapter());
        Hive.registerAdapter(HistoryAdapter());
        Hive.registerAdapter(FollowUserTagAdapter());
      }
      await Get.put(LocalStorageService()).init();
      await Get.put(DBService()).init();
      handler = SyncService().buildHandler();
    });

    tearDown(() async {
      Get.reset();
      await Hive.close();
      await temp.delete(recursive: true);
    });

    // 返回对方回复的 status
    Future<bool> send(String path, Object body) async {
      var response = await handler(shelf.Request(
        "POST",
        Uri.parse("http://127.0.0.1$path?overlay=1&ext=1&js=1"),
        body: jsonEncode(body),
      ));
      return jsonDecode(await response.readAsString())["status"] == true;
    }

    Map<String, dynamic> follow(String id) => {
          "id": id,
          "roomId": id,
          "siteId": "bilibili",
          "userName": id,
          "face": "",
          "addTime": time.toIso8601String(),
        };

    Map<String, dynamic> history(String id) => {
          ...follow(id),
          "updateTime": time.toIso8601String(),
        };

    test("关注：有一条解析不了时本机不动，返回错误", () async {
      var db = DBService.instance;
      await db.followBox.put("old", FollowUser.fromJson(follow("old")));

      expect(await send("/sync/follow", [follow("new"), bad]), isFalse);
      expect(await send("/sync/follow", {"id": "new"}), isFalse);
      expect(db.followBox.keys, ["old"]);

      expect(await send("/sync/follow", [follow("new")]), isTrue);
      expect(db.followBox.keys, ["new"]);
    });

    test("观看记录、标签同样先解析", () async {
      var db = DBService.instance;
      await db.historyBox.put("old", History.fromJson(history("old")));
      var tag = {"id": "t", "tag": "t", "userId": <String>[]};
      await db.tagBox.put("t", FollowUserTag.fromJson(tag));

      expect(await send("/sync/history", [history("new"), bad]), isFalse);
      expect(await send("/sync/tag", [bad]), isFalse);
      expect(db.historyBox.keys, ["old"]);
      expect(db.tagBox.keys, ["t"]);

      expect(await send("/sync/history", [history("new")]), isTrue);
      expect(db.historyBox.keys, ["new"]);
    });
  });

  test("只有声明了加密的设备才给公钥", () {
    var key = LanSyncCrypto().publicKey;
    var ours = SyncClientInfoModel.fromJson({
      "type": "windows",
      "name": "pc",
      "version": "1.24.0",
      "address": "1.2.3.4",
      "port": 23234,
      "features": [LanSyncCrypto.feature],
      LanSyncCrypto.infoKey: key,
    });
    expect(ours.encKey, key);
    var official = SyncClientInfoModel.fromJson({
      "type": "windows",
      "name": "pc",
      "version": "1.11.7",
      "address": "1.2.3.4",
      "port": 23234,
    });
    expect(official.encKey, isNull);
  });
}
