// 斗鱼账号的续期凭据 LTP0：续期时斗鱼重新下发的要存下来，同步来的旧凭据不盖掉本机新的。
// 不联网：换登录 Cookie 的请求换成假的
import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/services/douyu_account_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

import 'fakes/memory_storage.dart';

/// 只有 exp 的 JWT（签名部分随便写），exp 是现在往后 [days] 天
String _jwt(int days) {
  var exp =
      DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch ~/ 1000;
  var payload = base64Url.encode(utf8.encode(jsonEncode({"exp": exp})));
  return "eyJhbGciOiJIUzI1NiJ9.${payload.replaceAll("=", "")}.sig";
}

String _cookie(int days, {String uid = "42"}) =>
    "acf_uid=$uid; acf_jwt_token=${_jwt(days)}";

void main() {
  late MemoryStorage storage;
  var calls = <String>[];

  setUp(() {
    Get.testMode = true;
    storage = MemoryStorage.install();
    calls = [];
  });

  tearDown(() {
    DouyuAccountService.renewRequest = renewDouyuCookie;
    Get.reset();
  });

  /// 存着一份登录（Cookie 已过期），返回账号服务
  DouyuAccountService signedIn({
    String cookie = "acf_uid=42",
    String ltp0 = "L1",
    String did = "D",
  }) {
    storage.values[LocalStorageService.kDouyuCookie] = cookie;
    storage.values[LocalStorageService.kDouyuLtp0] = ltp0;
    storage.values[LocalStorageService.kDouyuPassportDid] = did;
    return Get.put(DouyuAccountService());
  }

  /// 续期时斗鱼回的 Cookie
  void renewWith(String Function(String ltp0) reply) {
    DouyuAccountService.renewRequest =
        ({required String deviceId, required String ltp0}) async {
      calls.add("$deviceId/$ltp0");
      return reply(ltp0);
    };
  }

  group("续期", () {
    test("斗鱼重新下发了 LTP0：存下新的，不夹在登录 Cookie 里，下次用新的续", () async {
      var service = signedIn();
      renewWith((_) => "${_cookie(7)}; LTP0=L2");
      expect(await service.renewCookie(), isNotNull);
      expect(service.ltp0, "L2");
      expect(storage.values[LocalStorageService.kDouyuLtp0], "L2");
      var saved = storage.values[LocalStorageService.kDouyuCookie] as String;
      expect(DouyuCookie.read(saved, "LTP0"), isEmpty);
      expect(DouyuCookie.read(service.site.cookie, "LTP0"), isEmpty);
      expect(DouyuCookie.expired(saved), isFalse);

      renewWith((_) => _cookie(8));
      await service.renewCookie();
      expect(calls, ["D/L1", "D/L2"]);
      expect(service.ltp0, "L2", reason: "这次没有下发，照旧");
    });

    test("扫码登录后的第一次续期也一样", () async {
      Get.put(DouyuAccountService());
      var service = DouyuAccountService.instance;
      renewWith((_) => "${_cookie(7)}; ltp0=L2");
      await service.signIn(const DouyuCredentials(
        deviceId: "D",
        ltp0: "L1",
        cookie: "acf_uid=42; acf_dmjwt_token=dm",
      ));
      expect(service.ltp0, "L2");
      expect(DouyuCookie.read(service.cookie, "acf_dmjwt_token"), "dm");
      expect(DouyuCookie.read(service.cookie, "ltp0"), isEmpty);
    });

    test("以前的版本把新 LTP0 合进了登录 Cookie：读出来用它续期", () async {
      var service = signedIn(cookie: "acf_uid=42; LTP0=L2; acf_stk=s");
      expect(service.ltp0, "L2");
      expect(service.cookie, "acf_uid=42; acf_stk=s");
      renewWith((_) => _cookie(7));
      await service.renewCookie();
      expect(calls, ["D/L2"]);
      expect(storage.values[LocalStorageService.kDouyuLtp0], "L2");
      expect(
        DouyuCookie.read(
            storage.values[LocalStorageService.kDouyuCookie], "LTP0"),
        isEmpty,
      );
    });

    test("续期失败后等 5 分钟；同步来了新的 LTP0 时不用等", () async {
      var service = signedIn();
      renewWith((_) => throw CoreError("失效"));
      expect(await service.renewCookie(), isNull);
      expect(await service.renewCookie(), isNull);
      expect(calls, ["D/L1"]);

      storage.values[LocalStorageService.kDouyuLtp0] = "L2";
      service.reload();
      renewWith((_) => _cookie(7));
      expect(await service.renewCookie(), isNotNull);
      expect(calls, ["D/L1", "D/L2"]);
    });
  });

  group("同步来的凭据", () {
    test("同一次登录但比本机的旧：保留本机的并写回去", () {
      var newer = _cookie(7);
      var service = signedIn(cookie: newer, ltp0: "L2");
      // 别的设备还是续期前的那份
      storage.values[LocalStorageService.kDouyuCookie] = _cookie(1);
      storage.values[LocalStorageService.kDouyuLtp0] = "L1";
      service.reload();
      expect(service.ltp0, "L2");
      expect(service.cookie, newer);
      expect(storage.values[LocalStorageService.kDouyuLtp0], "L2");
      expect(storage.values[LocalStorageService.kDouyuCookie], newer);
    });

    test("比本机的新、换了设备号（重新扫码）、退出登录：照收", () {
      var service = signedIn(cookie: _cookie(3), ltp0: "L2");
      var newer = _cookie(7);
      storage.values[LocalStorageService.kDouyuCookie] = newer;
      storage.values[LocalStorageService.kDouyuLtp0] = "L3";
      service.reload();
      expect((service.cookie, service.ltp0), (newer, "L3"));

      var other = _cookie(1, uid: "7");
      storage.values[LocalStorageService.kDouyuCookie] = other;
      storage.values[LocalStorageService.kDouyuLtp0] = "M1";
      storage.values[LocalStorageService.kDouyuPassportDid] = "E";
      service.reload();
      expect((service.cookie, service.ltp0, service.dyDid), (other, "M1", "E"));

      storage.values[LocalStorageService.kDouyuCookie] = "";
      storage.values[LocalStorageService.kDouyuLtp0] = "";
      storage.values[LocalStorageService.kDouyuPassportDid] = "";
      service.reload();
      expect(service.logined.value, isFalse);
    });

    test("新旧只看同一次登录、两边都有 exp 的", () {
      bool newer(String mine, String myDid, String theirs, String theirDid) =>
          DouyuAccountService.isNewerLogin(mine, myDid, theirs, theirDid);
      expect(newer(_cookie(7), "D", _cookie(1), "D"), isTrue);
      expect(newer(_cookie(1), "D", _cookie(7), "D"), isFalse);
      expect(newer(_cookie(7), "D", _cookie(1), "E"), isFalse);
      expect(newer(_cookie(7), "", _cookie(1), ""), isFalse);
      expect(newer(_cookie(7), "D", "acf_uid=42", "D"), isFalse);
      expect(newer("acf_uid=42", "D", _cookie(1), "D"), isFalse);
    });
  });
}
