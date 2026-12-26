// 用手机填写（/setup）：一次性令牌、表单解析和检查、填写页、提交处理。
// 不开端口、不联网：直接调用处理函数。
//   flutter test --no-pub test/lan_setup_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:simple_live_tv_app/services/app_update/update_settings.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_form.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_service.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

const all = {
  LanSetupScope.webdav,
  LanSetupScope.accounts,
  LanSetupScope.liveSources,
};

String form(Map<String, String> fields) => fields.entries
    .map((e) =>
        "${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}")
    .join("&");

void main() {
  group("一次性令牌", () {
    late DateTime now;
    late LanSetupTokens tokens;
    setUp(() {
      now = DateTime(2026, 12, 1, 20);
      tokens = LanSetupTokens(now: () => now);
    });

    test("随机、32 位十六进制，每次不同", () {
      var a = tokens.issue({LanSetupScope.webdav});
      var b = tokens.issue({LanSetupScope.webdav});
      expect(a.token, matches(RegExp(r"^[0-9a-f]{32}$")));
      expect(a.token, isNot(b.token));
      expect(a.expires, now.add(LanSetupTokens.ttl));
      // 用安全随机数（默认）；测试里给的随机数也照用
      var fixed = LanSetupTokens(random: Random(1)).issue(const {});
      expect(fixed.token, hasLength(32));
    });

    test("十分钟后失效；空的、不认识的令牌无效", () {
      var s = tokens.issue({LanSetupScope.liveSources});
      expect(tokens.check(s.token)?.scopes, {LanSetupScope.liveSources});
      expect(tokens.check(null), isNull);
      expect(tokens.check(""), isNull);
      expect(tokens.check("0" * 32), isNull);
      now = now.add(const Duration(minutes: 9, seconds: 59));
      expect(tokens.check(s.token), isNotNull);
      now = now.add(const Duration(seconds: 1));
      expect(tokens.check(s.token), isNull);
    });

    test("只能用一次；关掉二维码时作废", () {
      var s = tokens.issue({LanSetupScope.webdav});
      expect(tokens.consume(s.token), isTrue);
      expect(tokens.consume(s.token), isFalse);
      expect(tokens.check(s.token), isNull);
      var t = tokens.issue({LanSetupScope.webdav});
      expect(tokens.revoke(t.token), isTrue);
      expect(tokens.check(t.token), isNull);
      var u = tokens.issue({LanSetupScope.webdav});
      tokens.revokeAll();
      expect(tokens.check(u.token), isNull);
    });

    test("二维码里的地址", () {
      var s = tokens.issue({LanSetupScope.webdav});
      expect(
        LanSetupService.urlFor("192.168.1.20", 23234, s),
        "http://192.168.1.20:23234/setup?token=${s.token}",
      );
    });
  });

  group("表单解析和检查", () {
    test("取出各项；密码不去空格；每行一个地址，重复的去掉", () {
      var s = LanSetupSubmission.parse(
        form({
          "token": " abc ",
          "webdav_uri": " https://dav.example.com/dav ",
          "webdav_user": " u ",
          "webdav_password": " p w ",
          "yt_client_id": "id",
          "yt_client_secret": "secret",
          "subscriptions": "https://a/index.json\r\n\r\n https://a/index.json \nhttps://b/index.json",
          "sources": "https://a/x.live.js",
          "cookie_acfun": " a=1; b=2 ",
          "cookie_empty": "  ",
          "cookie_": "x",
        }),
        all,
      );
      expect(s.token, "abc");
      expect(s.webdavUri, "https://dav.example.com/dav");
      expect(s.webdavUser, "u");
      expect(s.webdavPassword, " p w ");
      expect(s.youtubeClientId, "id");
      expect(s.youtubeClientSecret, "secret");
      expect(s.subscriptions, ["https://a/index.json", "https://b/index.json"]);
      expect(s.sources, ["https://a/x.live.js"]);
      expect(s.sourceCookies, {"acfun": "a=1; b=2"});
      expect(s.isEmpty, isFalse);
    });

    test("这次不能填的部分忽略", () {
      var body = form({
        "token": "t",
        "webdav_uri": "https://dav.example.com",
        "yt_client_id": "id",
        "subscriptions": "https://a/index.json",
        "cookie_acfun": "a=1",
      });
      var webdav = LanSetupSubmission.parse(body, {LanSetupScope.webdav});
      expect(webdav.webdavUri, "https://dav.example.com");
      expect(webdav.youtubeClientId, "");
      expect(webdav.subscriptions, isEmpty);
      expect(webdav.sourceCookies, isEmpty);
      var live = LanSetupSubmission.parse(body, {LanSetupScope.liveSources});
      expect(live.webdavUri, "");
      expect(live.youtubeClientId, "");
      expect(live.subscriptions, ["https://a/index.json"]);
      expect(live.sourceCookies, {"acfun": "a=1"});
    });

    test("检查：什么都没填、地址格式不对", () {
      expect(
        LanSetupService.validate(const LanSetupSubmission(token: "t")),
        ["没有填写任何内容"],
      );
      expect(
        LanSetupService.validate(
            const LanSetupSubmission(webdavUri: "dav.example.com")),
        ["WebDAV 地址需以 http:// 或 https:// 开头"],
      );
      expect(
        LanSetupService.validate(const LanSetupSubmission(
          subscriptions: ["https://a/index.json", "ftp://a/x"],
          sources: ["file:///C:/x.live.js"],
        )),
        ["不是 http(s) 地址：ftp://a/x", "不是 http(s) 地址：file:///C:/x.live.js"],
      );
      expect(
        LanSetupService.validate(const LanSetupSubmission(
          webdavUri: "http://192.168.1.2:8090",
          sources: ["https://a/x.live.js"],
        )),
        isEmpty,
      );
    });
  });

  group("翻译源", () {
    test("只在这次能填时读；地址要是 http(s)，留空不改", () {
      var body = form({
        "token": "t",
        "translation_source": " https://example.com/list.json ",
      });
      expect(
        LanSetupSubmission.parse(body, {LanSetupScope.translations})
            .translationSource,
        "https://example.com/list.json",
      );
      expect(
        LanSetupSubmission.parse(body, {LanSetupScope.webdav}).translationSource,
        "",
      );
      expect(
        LanSetupService.validate(
            const LanSetupSubmission(translationSource: "ftp://a/list.json")),
        ["不是 http(s) 地址：ftp://a/list.json"],
      );
      expect(
        LanSetupService.validate(const LanSetupSubmission(
            translationSource: "https://example.com/list.json")),
        isEmpty,
      );
      expect(
        LanSetupService.validate(const LanSetupSubmission(token: "t")),
        ["没有填写任何内容"],
      );
    });

    test("填写页：只有翻译源一项，预填现在的地址", () {
      var s = LanSetupTokens().issue({LanSetupScope.translations});
      var html = LanSetupForm.page(
        s,
        const LanSetupPrefill(
          translationSource: "https://example.com/list.json",
          defaultTranslationSource: "https://example.com/default.json",
        ),
      );
      expect(html, contains('name="translation_source"'));
      // 预填的值转义过（/ 写成 &#47;）
      expect(html, contains("example.com&#47;list.json"));
      expect(html, isNot(contains('name="webdav_uri"')));
      expect(html, isNot(contains('name="subscriptions"')));
    });
  });

  group("填写页", () {
    var tokens = LanSetupTokens();

    test("只有这次能填的部分；令牌在地址和隐藏项里；不回填密码", () {
      var s = tokens.issue({LanSetupScope.webdav});
      var html = LanSetupForm.page(
        s,
        const LanSetupPrefill(
          webdavUri: "https://dav.example.com",
          webdavUser: "arc",
          hasPassword: true,
          youtubeClientId: "yt-id",
        ),
      );
      expect(html, contains('action="/setup?token=${s.token}"'));
      expect(html, contains('name="token" value="${s.token}"'));
      expect(html, contains('name="webdav_uri"'));
      expect(html, contains('value="arc"'));
      expect(html, contains("密码留空则沿用电视上已保存的密码"));
      expect(html, isNot(contains("yt_client_id")));
      expect(html, isNot(contains('name="subscriptions"')));
      expect(html, isNot(contains("yt-id")));
      // 自带样式，没有脚本，不引用外部文件
      expect(html, isNot(contains("<script")));
      expect(html, isNot(contains("src=")));
      expect(html, isNot(contains("<link")));
    });

    test("直播源部分：订阅、链接和各个能登录的源的 Cookie；预填内容转义", () {
      var s = tokens.issue({LanSetupScope.liveSources, LanSetupScope.accounts});
      var html = LanSetupForm.page(
        s,
        const LanSetupPrefill(
          youtubeClientId: '"><b>x',
          loginSources: [
            LanSetupLoginSource("acfun", "AcFun", loggedIn: true),
            LanSetupLoginSource("steam", "<Steam>"),
          ],
        ),
      );
      expect(html, contains('name="subscriptions"'));
      expect(html, contains('name="sources"'));
      expect(html, contains('name="cookie_acfun"'));
      expect(html, contains("AcFun 的 Cookie（已登录，填写则替换）"));
      expect(html, contains("&lt;Steam&gt; 的 Cookie"));
      expect(html, isNot(contains('"><b>x')));
      expect(html, contains('name="yt_client_secret" type="password"'));
      expect(html, isNot(contains('name="webdav_uri"')));
    });

    test("结果页和失效页", () {
      var ok = LanSetupForm.result(["已添加订阅：<x>"], ok: true);
      expect(ok, contains("已提交到电视"));
      expect(ok, contains("已添加订阅：&lt;x&gt;"));
      var bad = LanSetupForm.result(["没有填写任何内容"], ok: false);
      expect(bad, contains("没有保存"));
      expect(bad, contains("用浏览器的返回键回到上一页修改"));
      expect(LanSetupForm.expired(), contains("链接已失效"));
    });
  });

  group("提交处理", () {
    late LanSetupService service;
    late List<LanSetupSubmission> applied;
    late List<LanSetupResult> results;
    late StreamSubscription sub;
    Completer<void>? gate;
    var applyOk = true;

    setUp(() {
      service = LanSetupService();
      applied = [];
      results = [];
      gate = null;
      applyOk = true;
      service.prefill = (_) => const LanSetupPrefill(webdavUser: "arc");
      service.apply = (s, session) async {
        applied.add(s);
        await gate?.future;
        return LanSetupResult(
          session.token,
          ok: applyOk,
          lines: [applyOk ? "WebDAV 已保存，连接正常" : "连不上这个 WebDAV，请检查地址、账号和密码"],
          pendingSources: s.sources,
        );
      };
      sub = service.results.listen(results.add);
    });
    tearDown(() => sub.cancel());

    shelf.Request get(String? token) => shelf.Request(
          "GET",
          Uri.http("192.168.1.20:23234", "/setup",
              {if (token != null) "token": token}),
        );

    shelf.Request post(String? token, Map<String, String> fields,
            {String? body}) =>
        shelf.Request(
          "POST",
          Uri.http("192.168.1.20:23234", "/setup",
              {if (token != null) "token": token}),
          headers: {"content-type": "application/x-www-form-urlencoded"},
          body: body ?? form(fields),
        );

    test("没有令牌、令牌不对：403", () async {
      expect((await service.handleGet(get(null))).statusCode, 403);
      expect((await service.handleGet(get("0" * 32))).statusCode, 403);
      expect(
        (await service.handlePost(post(null, {"webdav_uri": "https://a"})))
            .statusCode,
        403,
      );
      expect(applied, isEmpty);
    });

    test("打开填写页", () async {
      var s = service.open({LanSetupScope.webdav});
      var response = await service.handleGet(get(s.token));
      expect(response.statusCode, 200);
      expect(response.headers["content-type"], startsWith("text/html"));
      expect(response.headers["cache-control"], "no-store");
      var html = await response.readAsString();
      expect(html, contains('name="webdav_uri"'));
      expect(html, contains('value="arc"'));
    });

    test("地址里和表单里的令牌要一致", () async {
      var s = service.open({LanSetupScope.webdav});
      var other = service.open({LanSetupScope.webdav});
      var response = await service.handlePost(post(s.token, {
        "token": other.token,
        "webdav_uri": "https://dav.example.com",
      }));
      expect(response.statusCode, 403);
      expect(applied, isEmpty);
    });

    test("格式不对：说明问题，令牌还能用", () async {
      var s = service.open({LanSetupScope.webdav});
      var response = await service.handlePost(post(s.token, {
        "token": s.token,
        "webdav_uri": "dav.example.com",
      }));
      expect(response.statusCode, 200);
      // 转义后斜杠写成 &#47;，浏览器里显示照常
      expect(await response.readAsString(),
          contains("WebDAV 地址需以 http:&#47;&#47; 或 https:&#47;&#47; 开头"));
      expect(applied, isEmpty);
      expect(service.tokens.check(s.token), isNotNull);
    });

    test("保存成功：电视收到结果，令牌作废，再提交 403", () async {
      var s = service.open({LanSetupScope.webdav, LanSetupScope.liveSources});
      var fields = {
        "token": s.token,
        "webdav_uri": "https://dav.example.com",
        "webdav_user": "u",
        "webdav_password": "p",
        "sources": "https://a/x.live.js",
        "yt_client_id": "不在这次的范围里",
      };
      var response = await service.handlePost(post(s.token, fields));
      expect(response.statusCode, 200);
      expect(await response.readAsString(), contains("已提交到电视"));
      expect(applied.single.webdavPassword, "p");
      expect(applied.single.youtubeClientId, "");
      await Future.delayed(Duration.zero);
      expect(results.single.token, s.token);
      expect(results.single.pendingSources, ["https://a/x.live.js"]);
      expect(service.tokens.check(s.token), isNull);
      expect((await service.handlePost(post(s.token, fields))).statusCode, 403);
      expect((await service.handleGet(get(s.token))).statusCode, 403);
      expect(applied, hasLength(1));
    });

    test("没保存成（比如连不上 WebDAV）：令牌还能用，改了再提交", () async {
      applyOk = false;
      var s = service.open({LanSetupScope.webdav});
      var fields = {"token": s.token, "webdav_uri": "https://dav.example.com"};
      var response = await service.handlePost(post(s.token, fields));
      expect(response.statusCode, 200);
      expect(await response.readAsString(), contains("没有保存"));
      await Future.delayed(Duration.zero);
      expect(results, isEmpty);
      expect(service.tokens.check(s.token), isNotNull);
      applyOk = true;
      await service.handlePost(post(s.token, fields));
      await Future.delayed(Duration.zero);
      expect(results, hasLength(1));
    });

    test("同一个令牌同时提交两次：只保存一次", () async {
      gate = Completer();
      var s = service.open({LanSetupScope.webdav});
      var fields = {"token": s.token, "webdav_uri": "https://dav.example.com"};
      var first = service.handlePost(post(s.token, fields));
      await Future.delayed(Duration.zero);
      var second = await service.handlePost(post(s.token, fields));
      expect(second.statusCode, 409);
      gate!.complete();
      expect((await first).statusCode, 200);
      expect(applied, hasLength(1));
    });

    test("电视上关掉二维码后提交：403", () async {
      var s = service.open({LanSetupScope.webdav});
      service.close(s);
      var response = await service.handlePost(post(s.token, {
        "token": s.token,
        "webdav_uri": "https://dav.example.com",
      }));
      expect(response.statusCode, 403);
    });

    test("内容太长：413", () async {
      var s = service.open({LanSetupScope.liveSources});
      var body = form({
        "token": s.token,
        "cookie_acfun": "a" * (LanSetupService.maxBody + 1),
      });
      var response = await service.handlePost(post(s.token, {}, body: body));
      expect(response.statusCode, 413);
      expect(applied, isEmpty);
    });
  });

  group("默认的保存", () {
    late Directory dir;
    setUp(() async {
      DeviceSecrets.instance
          .useKeyForTest(Uint8List.fromList(List.filled(32, 3)));
      dir = Directory.systemTemp.createTempSync("tv_lan_setup_");
      Hive.init(dir.path);
      await Get.put(LocalStorageService()).init();
    });
    tearDown(() async {
      DeviceSecrets.instance.useKeyForTest(null);
      Get.reset();
      await Hive.close();
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {}
    });

    test("YouTube 授权信息加密保存；直播源功能不可用时说明", () async {
      var session = LanSetupTokens().issue(all);
      var result = await LanSetupService.defaultApply(
        const LanSetupSubmission(
          youtubeClientId: "id-1",
          youtubeClientSecret: "secret-2",
          subscriptions: ["https://a/index.json"],
        ),
        session,
      );
      expect(result.ok, isTrue);
      expect(result.lines, ["已保存 YouTube 授权信息", "电视的直播源功能不可用"]);
      var storage = LocalStorageService.instance;
      expect(storage.getValue(LocalStorageService.kYouTubeClientId, ""), "id-1");
      expect(storage.getValue(LocalStorageService.kYouTubeClientSecret, ""),
          "secret-2");
      // 盒子里存的是密文
      var raw = jsonEncode(storage.settingsBox.toMap());
      expect(raw, isNot(contains("secret-2")));
    });

    test("翻译源：没有更新服务时直接存进设置", () async {
      var session = LanSetupTokens().issue({LanSetupScope.translations});
      var result = await LanSetupService.defaultApply(
        const LanSetupSubmission(
            translationSource: "https://example.com/list.json"),
        session,
      );
      expect(result.ok, isTrue);
      expect(result.lines, ["已保存翻译源"]);
      expect(
        LocalStorageService.instance
            .getValue(UpdateSettings.kTranslationSource, ""),
        "https://example.com/list.json",
      );
    });

    test("只填了用不了的直播源：没有保存，令牌留着", () async {
      var session = LanSetupTokens().issue(all);
      var result = await LanSetupService.defaultApply(
        const LanSetupSubmission(sources: ["https://a/x.live.js"]),
        session,
      );
      expect(result.ok, isFalse);
      expect(result.lines, ["电视的直播源功能不可用"]);
      expect(result.pendingSources, isEmpty);
    });
  });
}
