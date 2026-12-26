import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_app/app/constant.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/services/bilibili_account_service.dart';
import 'package:simple_live_app/services/device_secrets.dart';
import 'package:simple_live_app/services/local_storage_service.dart';
import 'package:simple_live_app/services/sync_vault.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 所有账号、令牌、Cookie 和 WebDAV 密码：设置里只存密文，原版留下的明文照样读、启动时加密；
/// 同步时和别的账号一起加密，到了别的设备用那台的密钥重新加密
void main() {
  const token = "kick-token-0123456789abcdefghijklmn";
  const tokenKey = LocalStorageService.kKickToken;
  var secrets = DeviceSecrets.instance;

  setUp(() => secrets.useKeyForTest(Uint8List.fromList(List.filled(32, 7))));
  tearDown(() => secrets.useKeyForTest(null));

  test('加密后解得开，每次密文不一样，里面看不到明文', () {
    var a = secrets.protect(token);
    var b = secrets.protect(token);
    expect(a, startsWith(DeviceSecrets.prefix));
    expect(a, isNot(b));
    expect(a, isNot(contains(token)));
    expect(secrets.reveal(a), token);
  });

  test('改过的密文、换了密钥都解不开；旧版本的明文原样读出', () {
    var sealed = secrets.protect(token);
    var tampered =
        "${sealed.substring(0, sealed.length - 3)}${sealed.endsWith("A") ? "B" : "A"}==";
    expect(secrets.reveal(tampered), isNull);
    secrets.useKeyForTest(Uint8List.fromList(List.filled(32, 9)));
    expect(secrets.reveal(sealed), isNull);
    expect(secrets.reveal(token), token);
  });

  test('没有设备密钥：不能加密保存，写设置时宁可去掉也不存明文', () {
    secrets.useKeyForTest(null);
    expect(() => secrets.protect(token), throwsStateError);
    expect(secrets.protectSettings({tokenKey: token, "a": 1}), {"a": 1});
  });

  test('写设置前：明文加密，已经是密文的不动', () {
    var sealed = secrets.protect("other");
    var out = secrets.protectSettings({tokenKey: token});
    expect(DeviceSecrets.isProtected(out[tokenKey]), isTrue);
    expect(secrets.reveal(out[tokenKey]), token);
    expect(secrets.protectSettings({tokenKey: sealed})[tokenKey], sealed);
  });

  test('同步存档：令牌解开后和账号一起加密，存档里没有本机的密文，别的设备解开后重新加密', () async {
    var key = await SyncVault.keyFor("user", "password");
    var settings = {tokenKey: secrets.protect(token), "DouyuCookie": "c=1"};
    var (_, accounts) = SyncVault.split(settings);
    expect(accounts.containsKey(tokenKey), isTrue, reason: "要同步");
    var vault = SyncVault.seal(accounts, key!, "webdav|1");
    expect(vault.toString(), isNot(contains(token)));
    expect(vault.toString(), isNot(contains(DeviceSecrets.prefix)));
    var opened = await SyncVault.open(vault,
        user: "user", password: "password", context: "webdav|1");
    expect(opened![tokenKey], token);
    // 另一台设备：自己的密钥
    secrets.useKeyForTest(Uint8List.fromList(List.filled(32, 3)));
    var written = secrets.protectSettings(opened);
    expect(DeviceSecrets.isProtected(written[tokenKey]), isTrue);
    expect(secrets.reveal(written[tokenKey]), token);
  });


  group('设置的读写', () {
    late Directory dir;
    late Box box;
    late LocalStorageService storage;
    setUp(() async {
      Get.testMode = true;
      dir = Directory.systemTemp.createTempSync("sl_secret_box_");
      Hive.init(dir.path);
      box = await Hive.openBox("settings");
      var shield = await Hive.openBox<String>("shield");
      storage = Get.put(LocalStorageService()
        ..settingsBox = box
        ..shieldBox = shield);
    });
    tearDown(() async {
      await Hive.close();
      Get.reset();
      dir.deleteSync(recursive: true);
    });

    test('Cookie、令牌、别的账号、WebDAV 密码都存密文，读出来是明文；普通设置不变', () async {
      const cookie = "SESSDATA=abc; bili_jct=def";
      await storage.setValue(LocalStorageService.kBilibiliCookie, cookie);
      await storage.setValue(LocalStorageService.kTwitchToken, "tw-token");
      await storage.setValue(LocalStorageService.kWebDAVPassword, "dav-pass");
      await storage.setValue(tokenKey, token);
      await storage.setValue(LocalStorageService.kWebDAVUser, "me");
      for (var key in [
        LocalStorageService.kBilibiliCookie,
        LocalStorageService.kTwitchToken,
        LocalStorageService.kWebDAVPassword,
        tokenKey,
      ]) {
        expect(DeviceSecrets.isProtected(box.get(key)), isTrue, reason: key);
      }
      expect(box.get(LocalStorageService.kWebDAVUser), "me");
      expect(storage.getValue(LocalStorageService.kBilibiliCookie, ""), cookie);
      expect(storage.getValue(tokenKey, ""), token);
      expect(storage.plainSettings()[LocalStorageService.kTwitchToken], "tw-token");
      expect(box.toMap().toString(), isNot(contains("SESSDATA")));
    });

    test('平台发的 LIVE_BUVID：存密文，有它时不用自己生成的，自己生成的留着', () async {
      var site = Sites.allSites[Constant.kBiliBili]!.liveSite as BiliBiliSite;
      addTearDown(() => site
        ..savedLiveBuvid = ""
        ..liveBuvidIssued = false
        ..onLiveBuvidIssued = null);
      var account = Get.put(BiliBiliAccountService());
      var own = storage.getValue(LocalStorageService.kBiliLiveBuvid, "");
      expect(own, matches(RegExp(r"^AUTO\d{16}$")));
      expect(site.savedLiveBuvid, own);
      expect(site.liveBuvidIssued, isFalse);

      site.onLiveBuvidIssued!("AUTO1234567890123456");
      await pumpEventQueue();
      const key = LocalStorageService.kBiliLiveBuvidCookie;
      expect(DeviceSecrets.isProtected(box.get(key)), isTrue);
      expect(LocalStorageService.isAccountKey(key), isTrue);
      account.setSite();
      expect(site.savedLiveBuvid, "AUTO1234567890123456");
      expect(site.liveBuvidIssued, isTrue);
      expect(storage.getValue(LocalStorageService.kBiliLiveBuvid, ""), own);
    });

    test('原版、旧版本留下的明文照样读；启动时改成密文', () async {
      await box.put(LocalStorageService.kBilibiliCookie, "SESSDATA=old");
      await box.put(LocalStorageService.kDouyuCookie, "acf=1");
      expect(storage.getValue(LocalStorageService.kBilibiliCookie, ""),
          "SESSDATA=old");
      await secrets.initAt(dir.path, migrate: true);
      expect(DeviceSecrets.isProtected(box.get(LocalStorageService.kBilibiliCookie)),
          isTrue);
      expect(DeviceSecrets.isProtected(box.get(LocalStorageService.kDouyuCookie)),
          isTrue);
      expect(storage.getValue(LocalStorageService.kBilibiliCookie, ""),
          "SESSDATA=old");
    });

    test('设置没变时不算改动（不会因为密文每次不同而触发同步）', () async {
      var changes = <String>[];
      storage.onSettingChanged = changes.add;
      await storage.setValue(LocalStorageService.kKickToken, "k");
      await storage.setValue(LocalStorageService.kKickToken, "k");
      expect(changes, [LocalStorageService.kKickToken]);
    });
  });

  group('设备密钥坏了：坏文件留着，换一把新密钥', () {
    late Directory dir;
    late _Store store;
    File keyFile() => File("${dir.path}${Platform.pathSeparator}device.key");
    File badFile() =>
        File("${dir.path}${Platform.pathSeparator}device.key.bad");

    setUp(() async {
      dir = await Directory.systemTemp.createTemp("sl_secret_bad_");
      store = _Store();
      secrets.useKeyForTest(null);
    });
    tearDown(() async {
      DeviceSecrets.debugStore = null;
      await dir.delete(recursive: true);
    });

    /// 换了新密钥：能加密保存，下次打开读出同一把
    Future<void> expectFreshKey() async {
      expect(secrets.ready, isTrue);
      var sealed = secrets.protect(token);
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path);
      expect(secrets.reveal(sealed), token);
    }

    for (var (name, content) in [
      ("内容不认识", "garbage".codeUnits),
      ("空文件", <int>[]),
      ("不是 UTF-8", [0xff, 0xfe, 0x00, 0x80]),
      ("raw1: 长度不对", "raw1:${base64Encode(List.filled(16, 1))}".codeUnits),
      ("raw1: 不是 Base64", "raw1:@@@".codeUnits),
    ]) {
      test(name, () async {
        await keyFile().writeAsBytes(content);
        await secrets.initAt(dir.path);
        expect(badFile().readAsBytesSync(), content);
        expect(keyFile().readAsStringSync(),
            startsWith(Platform.isWindows ? "dpapi1:" : "raw1:"));
        await expectFreshKey();
      });
    }

    test('Windows：DPAPI 解不开（被改过、从别的电脑拷来）', () async {
      if (!Platform.isWindows) return;
      var broken = "dpapi1:${base64Encode(List.filled(64, 5))}";
      await keyFile().writeAsString(broken);
      await secrets.initAt(dir.path);
      expect(badFile().readAsStringSync(), broken);
      expect(keyFile().readAsStringSync(), startsWith("dpapi1:"));
      await expectFreshKey();
    });

    test('密钥服务里存的不是密钥：换新密钥，那一项不删', () async {
      DeviceSecrets.debugStore = store;
      store.items["old"] = "c2hvcnQ=";
      await keyFile().writeAsString("store1:old");
      await secrets.initAt(dir.path, moveToStore: true);
      expect(badFile().readAsStringSync(), "store1:old");
      expect(store.items["old"], "c2hvcnQ=");
      expect(store.deleted, isEmpty);
      if (!Platform.isWindows) {
        // 新密钥照样改存到密钥服务
        expect(keyFile().readAsStringSync(), startsWith("store1:"));
        expect(keyFile().readAsStringSync(), isNot("store1:old"));
      }
      await expectFreshKey();
    });

    test('密钥服务里存的不是 Base64：一样换新密钥', () async {
      DeviceSecrets.debugStore = store;
      store.items["old"] = "not base64!";
      await keyFile().writeAsString("store1:old");
      await secrets.initAt(dir.path);
      expect(secrets.ready, isTrue);
      expect(store.reads, 1, reason: "坏的值再试也一样，不重试");
      expect(badFile().readAsStringSync(), "store1:old");
      expect(store.items["old"], "not base64!");
    });

    test('密钥服务一时读不到不算坏：device.key 不动，不换密钥', () async {
      DeviceSecrets.debugStore = store;
      await keyFile().writeAsString("store1:missing");
      await secrets.initAt(dir.path);
      expect(secrets.ready, isFalse);
      expect(keyFile().readAsStringSync(), "store1:missing");
      expect(badFile().existsSync(), isFalse);
    });

    test('新密钥建不成：坏文件放回去，下次打开再试', () async {
      await keyFile().writeAsString("garbage");
      // 临时文件的位置被文件夹占着，新密钥写不进去
      Directory("${keyFile().path}.tmp").createSync();
      await secrets.initAt(dir.path);
      expect(secrets.ready, isFalse);
      expect(keyFile().readAsStringSync(), "garbage");
      expect(badFile().existsSync(), isFalse);

      Directory("${keyFile().path}.tmp").deleteSync();
      await secrets.initAt(dir.path);
      expect(badFile().readAsStringSync(), "garbage");
      await expectFreshKey();
    });

    test('正常的密钥文件不受影响', () async {
      await secrets.initAt(dir.path);
      var saved = keyFile().readAsStringSync();
      var sealed = secrets.protect(token);
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path);
      expect(secrets.reveal(sealed), token);
      expect(keyFile().readAsStringSync(), saved);
      expect(badFile().existsSync(), isFalse);
    });
  });

  test('Windows：设备密钥用 DPAPI 加密保存，重新读出来是同一把', () async {
    if (!Platform.isWindows) return;
    var dir = await Directory.systemTemp.createTemp("sl_secret_");
    addTearDown(() => dir.delete(recursive: true));
    secrets.useKeyForTest(null);
    await secrets.initAt(dir.path);
    expect(secrets.ready, isTrue);
    var file = File("${dir.path}${Platform.pathSeparator}device.key");
    expect(file.readAsStringSync(), startsWith("dpapi1:"));
    var sealed = secrets.protect(token);
    secrets.useKeyForTest(null);
    await secrets.initAt(dir.path);
    expect(secrets.reveal(sealed), token);
  });
}

/// 代替钥匙串、Secret Service：存的是 Base64 文字，读的时候和真的一样解码
/// （不是 Base64 时抛 FormatException）
class _Store implements DeviceKeyStore {
  final Map<String, String> items = {};
  final deleted = <String>[];
  var reads = 0;

  @override
  Future<Uint8List?> read(String id) async {
    reads++;
    var text = items[id];
    if (text == null) return null;
    return Uint8List.fromList(base64Decode(text));
  }

  @override
  Future<bool> write(String id, Uint8List key) async {
    items[id] = base64Encode(key);
    return true;
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    items.remove(id);
  }
}
