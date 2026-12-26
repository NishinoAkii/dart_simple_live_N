// 电视端的账号、令牌、Cookie：设置里只存密文；旧版本留下的明文照样读，
// 启动时改成密文，已登录的不会掉。不联网：账号接口用 AccountFollowHttp 的假传输。
//   flutter test --no-pub test/device_secrets_test.dart
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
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

  test('写设置前：明文加密，已经是密文的不动；读整份设置时解开', () {
    var sealed = secrets.protect("other");
    var out = secrets.protectSettings({tokenKey: token, "QualityLevel": 2});
    expect(DeviceSecrets.isProtected(out[tokenKey]), isTrue);
    expect(out["QualityLevel"], 2);
    expect(secrets.reveal(out[tokenKey]), token);
    expect(secrets.protectSettings({tokenKey: sealed})[tokenKey], sealed);
    expect(secrets.revealSettings(out), {tokenKey: token, "QualityLevel": 2});
  });

  test('算账号的设置：各平台的 Cookie、令牌，名字里带 Cookie、Token 的也算', () {
    for (var key in [
      LocalStorageService.kBilibiliCookie,
      LocalStorageService.kDouyuLtp0,
      LocalStorageService.kHuyaCookie,
      LocalStorageService.kYouTubeClientSecret,
      LocalStorageService.kWebDAVPassword,
      "SomeNewCookie",
    ]) {
      expect(DeviceSecrets.isSecretKey(key), isTrue, reason: key);
    }
    expect(DeviceSecrets.isSecretKey(LocalStorageService.kQualityLevel),
        isFalse);
    expect(DeviceSecrets.isSecretKey(LocalStorageService.kWebDAVUser), isFalse);
  });

  group('设置的读写', () {
    late Directory dir;
    late Box box;
    late LocalStorageService storage;
    setUp(() async {
      dir = Directory.systemTemp.createTempSync("tv_secret_box_");
      Hive.init(dir.path);
      storage = Get.put(LocalStorageService());
      await storage.init();
      box = storage.settingsBox;
    });
    tearDown(() async {
      AccountFollowHttp.transport = null;
      Get.reset();
      await Hive.close();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test('Cookie、令牌、WebDAV 密码都存密文，读出来是明文；普通设置不变', () async {
      const cookie = "SESSDATA=abc; bili_jct=def";
      await storage.setValue(LocalStorageService.kBilibiliCookie, cookie);
      await storage.setValue(LocalStorageService.kTwitchToken, "tw-token");
      await storage.setValue(LocalStorageService.kWebDAVPassword, "dav-pass");
      await storage.setValue(tokenKey, token);
      await storage.setValue(LocalStorageService.kQualityLevel, 2);
      for (var key in [
        LocalStorageService.kBilibiliCookie,
        LocalStorageService.kTwitchToken,
        LocalStorageService.kWebDAVPassword,
        tokenKey,
      ]) {
        expect(DeviceSecrets.isProtected(box.get(key)), isTrue, reason: key);
      }
      expect(box.get(LocalStorageService.kQualityLevel), 2);
      expect(storage.getValue(LocalStorageService.kBilibiliCookie, ""), cookie);
      expect(storage.getValue(tokenKey, ""), token);
      expect(storage.plainSettings()[LocalStorageService.kTwitchToken],
          "tw-token");
      expect(box.toMap().toString(), isNot(contains("SESSDATA")));
      // 退出登录写的空串照常保存
      await storage.setValue(LocalStorageService.kBilibiliCookie, "");
      expect(box.get(LocalStorageService.kBilibiliCookie), "");
    });

    test('密钥不可用：账号不保存（不写明文），普通设置照常', () async {
      secrets.useKeyForTest(null);
      await storage.setValue(LocalStorageService.kDouyuCookie, "acf_uid=1");
      await storage.setValue(LocalStorageService.kQualityLevel, 0);
      expect(box.containsKey(LocalStorageService.kDouyuCookie), isFalse);
      expect(box.get(LocalStorageService.kQualityLevel), 0);
    });

    test('密文解不开（换了设备密钥）：当作没有', () async {
      await storage.setValue(LocalStorageService.kHuyaCookie, "yyuid=1");
      secrets.useKeyForTest(Uint8List.fromList(List.filled(32, 1)));
      expect(storage.getValue(LocalStorageService.kHuyaCookie, ""), "");
    });

    test('旧版本留下的明文哔哩哔哩 Cookie：启动时改成密文，登录不掉', () async {
      const old = "SESSDATA=old; bili_jct=j; DedeUserID=41";
      await box.put(LocalStorageService.kBilibiliCookie, old);
      await box.put(LocalStorageService.kQualityLevel, 2);
      // 迁移之前照样读得到
      expect(storage.getValue(LocalStorageService.kBilibiliCookie, ""), old);
      await secrets.initAt(dir.path, migrate: true);
      expect(
          DeviceSecrets.isProtected(
              box.get(LocalStorageService.kBilibiliCookie)),
          isTrue);
      expect(box.toMap().toString(), isNot(contains("SESSDATA")));
      expect(box.get(LocalStorageService.kQualityLevel), 2);
      expect(storage.getValue(LocalStorageService.kBilibiliCookie, ""), old);
      // 再迁移一次不变
      var sealed = box.get(LocalStorageService.kBilibiliCookie);
      await secrets.initAt(dir.path, migrate: true);
      expect(box.get(LocalStorageService.kBilibiliCookie), sealed);

      // 账号服务读到的是明文，交给站点，仍然是登录状态
      var pending = Completer<AccountFollowHttpResponse>();
      AccountFollowHttp.transport =
          (channel, method, url, headers, body) => pending.future;
      var site = Sites.allSites[Constant.kBiliBili]!.liveSite as BiliBiliSite;
      addTearDown(() => site
        ..cookie = ""
        ..userId = 0);
      var service = Get.put(BiliBiliAccountService());
      expect(service.logined.value, isTrue);
      expect(service.cookie, old);
      expect(site.cookie, old);
      expect(site.userId, 41);
    });

    test('设备密钥存在数据目录里，重新读出来是同一把', () async {
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path);
      expect(secrets.ready, isTrue);
      var sealed = secrets.protect(token);
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path);
      expect(secrets.reveal(sealed), token);
      var file = File("${dir.path}${Platform.pathSeparator}device.key");
      expect(file.existsSync(), isTrue);
      expect(file.readAsStringSync(), isNot(contains(token)));
    });
  });
}
