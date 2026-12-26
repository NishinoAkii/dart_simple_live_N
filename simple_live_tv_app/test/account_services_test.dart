// 电视端各平台账号：同步来的 Cookie、令牌存密文，启动时读出、交给站点；
// Twitch、Kick、YouTube 平台还没注册时只记账号，不出错。不联网。
//   flutter test --no-pub test/account_services_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/douyin_account_service.dart';
import 'package:simple_live_tv_app/services/douyu_account_service.dart';
import 'package:simple_live_tv_app/services/huya_account_service.dart';
import 'package:simple_live_tv_app/services/kick_account_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/twitch_account_service.dart';
import 'package:simple_live_tv_app/services/youtube_account_service.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late LocalStorageService storage;

  setUp(() async {
    DeviceSecrets.instance
        .useKeyForTest(Uint8List.fromList(List.filled(32, 9)));
    dir = Directory.systemTemp.createTempSync("tv_accounts_");
    Hive.init(dir.path);
    storage = Get.put(LocalStorageService());
    await storage.init();
  });

  tearDown(() async {
    HuyaAccountService.toast = (_) {};
    Get.reset();
    await Hive.close();
    DeviceSecrets.instance.useKeyForTest(null);
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  test('虎牙：同步来的 Cookie 存密文，启动后已登录并交给站点；退出清掉', () async {
    const cookie = "yyuid=123456; nickname=%E5%B0%8F%E6%98%8E; udb_biztoken=x";
    await storage.setValue(LocalStorageService.kHuyaCookie, cookie);
    expect(storage.settingsBox.get(LocalStorageService.kHuyaCookie),
        startsWith(DeviceSecrets.prefix));

    var service = Get.put(HuyaAccountService());
    var site = Sites.allSites[Constant.kHuya]!.liveSite as HuyaSite;
    expect(service.logined.value, isTrue);
    expect(service.name.value, "小明");
    expect(site.cookie, cookie);

    service.logout();
    expect(service.logined.value, isFalse);
    expect(site.cookie, "");
    expect(storage.getValue(LocalStorageService.kHuyaCookie, "x"), "");
  });

  test('虎牙：没有 yyuid 的 Cookie 不算登录，也不交给站点', () async {
    await storage.setValue(LocalStorageService.kHuyaCookie, "foo=bar");
    var service = Get.put(HuyaAccountService());
    expect(service.logined.value, isFalse);
    expect((Sites.allSites[Constant.kHuya]!.liveSite as HuyaSite).cookie, "");
  });

  test('斗鱼：同步来的 Cookie 读出昵称，交给站点；退出清掉三项', () async {
    const cookie = "acf_uid=1; acf_nickname=%E9%B1%BC%E5%84%BF; acf_auth=a";
    await storage.setValue(LocalStorageService.kDouyuCookie, cookie);
    await storage.setValue(LocalStorageService.kDouyuLtp0, "ltp0-value");
    await storage.setValue(LocalStorageService.kDouyuPassportDid, "did-1");

    var service = Get.put(DouyuAccountService());
    var site = Sites.allSites[Constant.kDouyu]!.liveSite as DouyuSite;
    expect(service.logined.value, isTrue);
    expect(service.name.value, "鱼儿");
    expect(site.cookie, cookie);
    expect(site.deviceId, "did-1");

    service.logout();
    expect(service.logined.value, isFalse);
    expect(site.cookie, "");
    for (var key in [
      LocalStorageService.kDouyuCookie,
      LocalStorageService.kDouyuLtp0,
      LocalStorageService.kDouyuPassportDid,
    ]) {
      expect(storage.getValue(key, "x"), "", reason: key);
    }
  });

  test('抖音：同步恢复设置后 reload 换上新的 Cookie', () async {
    var service = Get.put(DouyinAccountService());
    var site = Sites.allSites[Constant.kDouyin]!.liveSite as DouyinSite;
    await storage.setValue(LocalStorageService.kDouyinCookie, "ttwid=abc");
    service.reload();
    expect(service.cookie, "ttwid=abc");
    expect(site.cookie, "ttwid=abc");
    service.clearCookie();
    expect(storage.getValue(LocalStorageService.kDouyinCookie, "x"), "");
  });

  test('Twitch、Kick、YouTube：账号交给平台，登录、退出都不出错', () async {
    expect(Sites.allSites.containsKey(TwitchAccountService.siteId), isTrue);
    expect(Sites.allSites.containsKey(KickAccountService.siteId), isTrue);
    expect(Sites.allSites.containsKey(YouTubeAccountService.siteId), isTrue);

    await storage.setValue(LocalStorageService.kTwitchToken, "tw-token");
    await storage.setValue(LocalStorageService.kTwitchLogin, "someone");
    await storage.setValue(LocalStorageService.kKickToken, "kick-token");
    await storage.setValue(LocalStorageService.kKickUserName, "kicker");
    await storage.setValue(LocalStorageService.kYouTubeClientId, "id.apps");
    await storage.setValue(LocalStorageService.kYouTubeClientSecret, "secret");
    await storage.setValue(
      LocalStorageService.kYouTubeOAuthToken,
      jsonEncode(YouTubeOAuthToken(
        accessToken: "access",
        refreshToken: "refresh",
        expiresAt: DateTime.utc(2030),
      ).toJson()),
    );

    var twitch = Get.put(TwitchAccountService());
    var kick = Get.put(KickAccountService());
    var youtube = Get.put(YouTubeAccountService());
    expect(twitch.logined.value, isTrue);
    expect(twitch.name.value, "someone");
    expect(twitch.site?.token, "tw-token");
    expect(kick.logined.value, isTrue);
    expect(youtube.oauthConfig.isValid, isTrue);
    expect(youtube.hasOAuth, isTrue);
    expect(youtube.name.value, "已登录");

    twitch.logout();
    kick.logout();
    youtube.logoutOAuth();
    expect(twitch.logined.value, isFalse);
    expect(kick.logined.value, isFalse);
    expect(youtube.logined.value, isFalse);
    expect(storage.getValue(LocalStorageService.kTwitchToken, "x"), "");
    expect(storage.getValue(LocalStorageService.kKickToken, "x"), "");
    expect(storage.getValue(LocalStorageService.kYouTubeOAuthToken, "x"), "");
    // 客户端 ID、Secret 退出授权后还留着，可以再授权
    expect(youtube.oauthConfig.isValid, isTrue);
  });
}
