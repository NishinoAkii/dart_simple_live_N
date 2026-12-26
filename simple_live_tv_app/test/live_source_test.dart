// 电视的直播源：同步数据（和手机一样的格式）、同步收到的订阅先待确认、平台表、内置平台修正、
// 安装确认的文字、每天检查一次。不装真的脚本，不联网。
//   flutter test --no-pub test/live_source_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_permission_dialog.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/sync_backup_format.dart';

LiveSourceInfo fixInfo({bool useAccount = false}) => LiveSourceInfo(
      key: "fix",
      name: "修正",
      version: "1.0.0",
      apiVersion: 1,
      file: "fix.live.js",
      domains: const ["api.live.bilibili.com"],
      capabilities: {
        "liveStatus",
        "playUrls",
        "overrides",
        if (useAccount) "useAccount",
      },
      overrides: "bilibili",
      useAccount: useAccount,
    );

ScriptLiveSite script(String key, {String name = "AcFun", String? icon}) =>
    ScriptLiveSite(LiveSourceInfo(
      key: key,
      name: name,
      version: "1.0.0",
      apiVersion: 1,
      file: "$key.live.js",
      icon: icon,
    ));

void main() {
  group("平台表", () {
    tearDown(() => Sites.setScriptSites([]));

    test("直播源的 id 和没装时的文字", () {
      expect(Sites.isScriptSiteId("js:acfun"), isTrue);
      expect(Sites.isScriptSiteId("douyu"), isFalse);
      expect(Sites.missingSiteText("js:acfun"), "平台未安装（js:acfun）");
      expect(Sites.allSites["bilibili"], isNotNull);
      expect(Sites.allSites["js:acfun"], isNull);
      expect(Sites.builtInSiteIds, containsAll(["bilibili", "douyu"]));
    });

    test("自带平台换成能修正的版本，类型和接口都不变", () {
      for (var id in Sites.builtInSiteIds) {
        var site = Sites.allSites[id]!;
        expect(site.liveSite, isA<OverridableLiveSite>(), reason: id);
        expect(site.activeOverride, isNull);
        expect(site.isScript, isFalse);
      }
      expect(Sites.allSites["bilibili"]!.liveSite, isA<BiliBiliSite>());
      expect(Sites.allSites["douyu"]!.liveSite, isA<DouyuSite>());
      expect(Sites.allSites["huya"]!.liveSite, isA<HuyaSite>());
      expect(Sites.allSites["douyin"]!.liveSite, isA<DouyinSite>());
    });

    test("装上的直播源进平台表，修正不算单独的平台；删掉后查不到", () {
      var version = Sites.version.value;
      Sites.setScriptSites([script("acfun"), ScriptLiveSite(fixInfo())]);
      expect(Sites.scriptSites.map((e) => e.id), ["js:acfun"]);
      expect(Sites.allSites.containsKey("js:fix"), isFalse);
      var site = Sites.allSites["js:acfun"]!;
      expect(site.isScript, isTrue);
      expect(site.name, "AcFun");
      // 页面上用 assets 图标的地方有图可用
      expect(site.logo, startsWith("assets/"));
      expect(Sites.supportSites.map((e) => e.id), contains("js:acfun"));
      expect(Sites.version.value, version + 1);

      // 更新：同一个 Site 对象，名字和内容换掉
      var updated = script("acfun", name: "AcFun 直播", icon: "https://a/i.png");
      Sites.setScriptSites([updated]);
      expect(identical(Sites.allSites["js:acfun"], site), isTrue);
      expect(site.name, "AcFun 直播");
      expect(site.logoUrl, "https://a/i.png");
      expect(identical(site.liveSite, updated), isTrue);

      // 没变化时不加一
      var now = Sites.version.value;
      Sites.setScriptSites([updated]);
      expect(Sites.version.value, now);

      Sites.setScriptSites([]);
      expect(Sites.allSites["js:acfun"], isNull);
      expect(Sites.scriptSites, isEmpty);
    });

    test("修正查询交给自带平台", () {
      var asked = <String>[];
      Sites.bindOverrides((id) {
        asked.add(id);
        return null;
      });
      expect(Sites.allSites["bilibili"]!.activeOverride, isNull);
      expect(asked, contains("bilibili"));
      Sites.bindOverrides(null);
    });
  });

  group("直播源同步数据", () {
    test("能来回转换，坏的条目跳过", () {
      var data = LiveSourceSyncData.fromJson({
        "subscriptions": [
          "https://example.com/index.json",
          " https://example.com/index.json ",
          "",
        ],
        "sources": [
          {
            "key": "acfun",
            "name": "AcFun 直播",
            "version": "1.0.0",
            "url": "https://example.com/acfun.live.js",
          },
          {"name": "没有 key"},
          "bad",
        ],
      });
      expect(data.subscriptions, ["https://example.com/index.json"]);
      expect(data.sources.single.key, "acfun");
      var again = LiveSourceSyncData.fromJson(data.toJson());
      expect(again.sources.single.url, "https://example.com/acfun.live.js");
      expect(const LiveSourceSyncData().isEmpty, isTrue);
      expect(LiveSourceSyncData.fromJson(const {}).isEmpty, isTrue);
      // 没有订阅名称时和旧格式一样，不多写一项
      expect(data.toJson().containsKey("subscriptionNames"), isFalse);
    });

    test("订阅名称可有可无，只用来显示", () {
      var data = LiveSourceSyncData.fromJson({
        "subscriptions": ["https://example.com/index.json"],
        "subscriptionNames": {
          "https://example.com/index.json": " 测试订阅 ",
          "https://example.com/other.json": "",
          "https://example.com/bad.json": 3,
        },
      });
      expect(
          data.subscriptionNames, {"https://example.com/index.json": "测试订阅"});
      var again = LiveSourceSyncData.fromJson(data.toJson());
      expect(again.subscriptionNames, data.subscriptionNames);
      // 格式不对时当作没有
      expect(
        LiveSourceSyncData.fromJson(const {"subscriptionNames": "x"})
            .subscriptionNames,
        isEmpty,
      );
    });

    test("电视上传时合并订阅名称：电视的优先，云端多的订阅的名称留着", () {
      var remote = LiveSourceSyncData.fromJson({
        "subscriptions": ["https://a/index.json", "https://b/index.json"],
        "subscriptionNames": {
          "https://a/index.json": "手机 A",
          "https://b/index.json": "手机 B",
          // 不在订阅里的名称没有用
          "https://gone/index.json": "删掉的",
        },
      });
      var local = LiveSourceSyncData.fromJson({
        "subscriptions": ["https://c/index.json", "https://a/index.json"],
        "subscriptionNames": {
          "https://a/index.json": "电视 A",
          "https://c/index.json": "电视 C",
        },
      });
      var merged = LiveSourceSyncData.merge(remote, local);
      expect(merged.subscriptionNames, {
        "https://a/index.json": "电视 A",
        "https://b/index.json": "手机 B",
        "https://c/index.json": "电视 C",
      });
      // 上传写的是 toJson：名称不能丢
      var uploaded = LiveSourceSyncData.fromJson(merged.toJson());
      expect(uploaded.subscriptionNames, merged.subscriptionNames);
      // 只有云端有名称（电视没读过 index.json）时也留着
      var plain = LiveSourceSyncData.merge(
        remote,
        const LiveSourceSyncData(subscriptions: ["https://a/index.json"]),
      );
      expect(plain.subscriptionNames, {
        "https://a/index.json": "手机 A",
        "https://b/index.json": "手机 B",
      });
      // 两边都没有名称：和原来一样不写这一项
      var none = LiveSourceSyncData.merge(
        const LiveSourceSyncData(subscriptions: ["https://a/index.json"]),
        const LiveSourceSyncData(subscriptions: ["https://c/index.json"]),
      );
      expect(none.toJson().containsKey("subscriptionNames"), isFalse);
    });

    test("电视上传时和云端的合并：订阅取并集，同一个源用电视的，云端多的留着", () {
      var remote = LiveSourceSyncData.fromJson({
        "subscriptions": ["https://a/index.json", "https://b/index.json"],
        "sources": [
          {"key": "acfun", "name": "旧", "version": "0.9.0", "url": "https://a/1"},
          {"key": "phone", "name": "手机才有", "url": "https://a/2"},
        ],
      });
      var local = LiveSourceSyncData.fromJson({
        "subscriptions": ["https://c/index.json", "https://a/index.json"],
        "sources": [
          {"key": "acfun", "name": "新", "version": "1.0.0", "url": "https://a/1"},
        ],
      });
      var merged = LiveSourceSyncData.merge(remote, local);
      expect(merged.subscriptions.toSet(), {
        "https://a/index.json",
        "https://b/index.json",
        "https://c/index.json",
      });
      expect(merged.subscriptions, hasLength(3));
      expect(merged.sources.map((e) => e.key), ["acfun", "phone"]);
      expect(merged.sources.first.name, "新");
      expect(identical(LiveSourceSyncData.merge(null, local), local), isTrue);
    });

    test("放在设置文件的附加项里，官方版读的 data/ext 看不到", () {
      const settings = "SimpleLive_Settings.json";
      var file = SyncBackupFormat.pack(
        {"DanmuSize": 16.0},
        {"SiteSort": "bilibili,js:acfun"},
        {
          SyncBackupFormat.liveSourcesKey: const LiveSourceSyncData(
            subscriptions: ["https://example.com/index.json"],
          ).toJson(),
        },
      );
      var backup = SyncBackupFormat({settings: file});
      expect(backup.main(settings), {"DanmuSize": 16.0});
      expect(backup.liveSources(settings), isNotNull);
      var old = SyncBackupFormat({
        settings: SyncBackupFormat.pack({"DanmuSize": 16.0}, {}),
      });
      expect(old.liveSources(settings), isNull);
      var r14 = SyncBackupFormat({
        settings: SyncBackupFormat.pack({}, {}, {
          SyncBackupFormat.liveSourcesKeyR14: const LiveSourceSyncData(
            subscriptions: ["https://example.com/index.json"],
          ).toJson(),
        }),
      });
      expect(r14.liveSources(settings), isNotNull);
    });

    test("只恢复网上的地址", () {
      expect(LiveSourceService.isRemoteUrl("https://a.com/x.live.js"), isTrue);
      expect(LiveSourceService.isRemoteUrl("file:///C:/x.live.js"), isFalse);
      expect(LiveSourceService.isValidUrl("file:///C:/x.live.js"), isTrue);
      expect(LiveSourceService.isValidUrl("ftp://a.com/x.js"), isFalse);
      expect(LiveSourceService.isFetchableUrl("https://a.com/x"), isTrue);
      expect(LiveSourceService.isFetchableUrl("github:a/b/c"), isFalse);
    });

    test("恢复结果的提示", () {
      var result = LiveSourceRestoreResult()
        ..subscriptions = 1
        ..installed = 2;
      result.failed.add("AcFun");
      expect(result.summary, "直播源：添加了 1 个订阅，安装了 2 个直播源，1 个安装失败");
      expect(LiveSourceRestoreResult().summary, "");
      var restore = LiveSourceRestoreResult()..overrides.add("修正");
      expect(restore.summary, "直播源：1 个会替换内置平台，需要手动安装");
      // 同步收到的源、订阅不自动安装、添加
      expect((LiveSourceRestoreResult()..pending = 2).summary,
          "直播源：2 个待确认，可在“设置 → 直播源”中安装");
      expect((LiveSourceRestoreResult()..pendingSubscriptions = 1).summary,
          "直播源：1 个订阅待确认，可在“设置 → 直播源”中添加");
      expect(
        (LiveSourceRestoreResult()
              ..pendingSubscriptions = 1
              ..pending = 2)
            .summary,
        "直播源：1 个订阅、2 个直播源待确认，可在“设置 → 直播源”中确认",
      );
    });

    test("出错的文字", () {
      expect(LiveSourceService.errorText(UnimplementedError()), "当前版本还不支持直播源");
      expect(LiveSourceService.errorText(Exception("网络错误")), "网络错误");
      expect(LiveSourceService.errorText(CoreError("脚本出错")), "脚本出错");
    });
  });

  // 局域网、WebDAV 收到的订阅（两条路径都走 restoreSyncData）：不自动添加，先列为待确认
  group("同步收到的订阅先待确认", () {
    const sub = "https://example.com/index.json";
    const unnamed = "https://example.com/other.json";
    const acfunUrl = "https://example.com/acfun.live.js";
    final publisher = "A" * 43 + "=";
    late Directory root;
    late LiveSourceManager manager;
    late LiveSourceService service;
    late List<String> fetched;

    setUp(() async {
      root = Directory.systemTemp.createTempSync("tv_live_source_pending");
      fetched = [];
      manager = LiveSourceManager(
        directory: "${root.path}/live_sources",
        appVersion: "1.0.0",
        // 不联网：确认添加订阅时读这里的 index.json；恢复时什么都不该请求
        fetchOverride: (url) async {
          fetched.add(url);
          if (url == sub) {
            return utf8.encode(jsonEncode({
              "name": "测试订阅",
              "publicKey": publisher,
              "sources": [],
            }));
          }
          if (url == unnamed) {
            return utf8.encode(jsonEncode({"sources": []}));
          }
          throw StateError("不该下载：$url");
        },
      );
      await manager.init();
      service = LiveSourceService()
        ..manager = manager
        ..available.value = true;
    });

    tearDown(() async {
      await manager.dispose();
      Sites.setScriptSites([]);
      root.deleteSync(recursive: true);
    });

    Map<String, dynamic> data({String subName = "手机上的订阅"}) =>
        LiveSourceSyncData(
          subscriptions: const [sub, "file:///C:/index.json"],
          subscriptionNames: {sub: subName},
          sources: const [
            LiveSourceSyncEntry(
              key: "acfun",
              name: "AcFun 直播",
              version: "1.0.0",
              url: acfunUrl,
            ),
          ],
        ).toJson();

    test("恢复时只列为待确认：不请求、不添加、不记公钥", () async {
      var result = await service.restoreSyncData(data());
      expect(result.subscriptions, 0);
      expect(result.pendingSubscriptions, 1);
      expect(service.subscriptions, isEmpty);
      expect(manager.subscriptions, isEmpty);
      expect(manager.subscriptionPublicKey(sub), isNull);
      // 本机文件的订阅没有意义，不列出
      expect(service.pendingSubscriptions.map((e) => e.url), [sub]);
      expect(service.pendingSubscriptions.single.name, "手机上的订阅");
      // 源照旧列为待确认
      expect(result.pending, 1);
      expect(service.pendingSources.map((e) => e.key), ["acfun"]);
      expect(fetched, isEmpty);
      expect(
        result.summary,
        "直播源：1 个订阅、1 个直播源待确认，可在“设置 → 直播源”中确认",
      );

      // 再收到一次：同一个订阅只列一次，名称用最近收到的
      var again = await service.restoreSyncData(data(subName: "新名字"));
      expect(again.pendingSubscriptions, 1);
      expect(service.pendingSubscriptions.single.name, "新名字");
      expect(fetched, isEmpty);
      expect(manager.subscriptions, isEmpty);
    });

    test("确认后和用手机添加一样：读取 index.json、记下公钥，移出待确认；已有的不再列出",
        () async {
      await service.restoreSyncData(data());
      await service.addSubscription(sub);
      expect(fetched, [sub]);
      expect(service.subscriptions, [sub]);
      expect(service.subscriptionName(sub), "测试订阅");
      expect(manager.subscriptionPublicKey(sub), publisher);
      expect(service.pendingSubscriptions, isEmpty);

      // 本机已有的订阅照旧跳过
      var again = await service.restoreSyncData(data());
      expect(again.pendingSubscriptions, 0);
      expect(service.pendingSubscriptions, isEmpty);
      expect(fetched, [sub]);
    });

    test("忽略：移出待确认，不添加、不请求", () async {
      await service.restoreSyncData(
          const LiveSourceSyncData(subscriptions: [unnamed]).toJson());
      // 没有名称时为空，页面上显示地址
      expect(service.pendingSubscriptions.single.name, "");
      service.removePendingSubscription(unnamed);
      expect(service.pendingSubscriptions, isEmpty);
      expect(service.subscriptions, isEmpty);
      expect(fetched, isEmpty);
    });

    test("从别处添加的订阅：重新读取时移出待确认", () async {
      await service.restoreSyncData(data());
      // 不经过 service 添加（如另一处入口），只有 reload 能发现
      await manager.addSubscription(sub);
      expect(service.pendingSubscriptions, hasLength(1));
      service.reload();
      expect(service.subscriptions, [sub]);
      expect(service.pendingSubscriptions, isEmpty);
    });

    test("导出：有名称时带上名称，没有名称时和原来一样", () async {
      expect(service.exportSyncData().containsKey("subscriptionNames"), isFalse);
      // index.json 没写名称
      await service.addSubscription(unnamed);
      var exported = service.exportSyncData();
      expect(exported["subscriptions"], [unnamed]);
      expect(exported.containsKey("subscriptionNames"), isFalse);

      await service.addSubscription(sub);
      var named = LiveSourceSyncData.fromJson(service.exportSyncData());
      expect(named.subscriptions.toSet(), {unnamed, sub});
      expect(named.subscriptionNames, {sub: "测试订阅"});
    });

    test("功能不可用时什么都不记", () async {
      service.available.value = false;
      var result = await service.restoreSyncData(data());
      expect(result.unavailable, isTrue);
      expect(result.summary, "");
      expect(service.pendingSubscriptions, isEmpty);
      expect(service.pendingSources, isEmpty);
      expect(fetched, isEmpty);
    });
  });

  group("每天检查一次更新", () {
    const day = 24 * 3600 * 1000;
    test("满一天才检查；设备时间往回调过也检查", () {
      expect(LiveSourceService.dueForCheck(0, day), isTrue);
      expect(LiveSourceService.dueForCheck(day, day + day - 1), isFalse);
      expect(LiveSourceService.dueForCheck(day, day * 2), isTrue);
      expect(LiveSourceService.dueForCheck(day * 3, day), isTrue);
    });

    test("提示写明在哪里更新", () {
      var toasts = <String>[];
      var old = LiveSourceService.toast;
      LiveSourceService.toast = toasts.add;
      addTearDown(() => LiveSourceService.toast = old);
      LiveSourceService.showUpdateNotice(2);
      expect(toasts.single, "有 2 个直播源可以更新，可在 设置 → 直播源 里更新");
    });
  });

  group("安装确认", () {
    LiveSourceInfo info(
            String version, List<String> domains, Set<String> caps) =>
        LiveSourceInfo(
          key: "a",
          name: "A",
          version: version,
          apiVersion: 1,
          file: "a.live.js",
          domains: domains,
          capabilities: caps,
        );
    LiveSourcePlan plan(LiveSourceInfo next, LiveSourceInfo? current,
            {String? key, String? currentKey}) =>
        LiveSourcePlan(
          next: next,
          current: current,
          publicKey: key,
          currentPublicKey: currentKey,
          origin: "https://example.com/a.live.js",
          code: "",
        );
    var pk = "A" * 43 + "=";

    test("新装时列出域名和敏感功能", () {
      var fresh = plan(info("1.0.0", ["a.com"], {"room", "login"}), null);
      expect(fresh.needsConfirmation, isTrue);
      var lines = LiveSourcePermissionDialog.lines(fresh).map((e) => e.text);
      expect(lines.first, startsWith("未签名"));
      expect(lines, contains("可以访问的域名：a.com"));
      expect(lines, contains(liveSourceCapabilityLabel("login")));
      var signed = plan(info("1.0.0", ["a.com"], {}), null, key: pk);
      expect(LiveSourcePermissionDialog.lines(signed).first.text,
          startsWith("已签名"));
    });

    test("更新只说变了什么；多了域名、没了签名要提醒", () {
      var v1 = info("1.0.0", ["a.com"], {"room"});
      var same = plan(info("1.1.0", ["a.com"], {"room", "search"}), v1);
      expect(same.needsConfirmation, isFalse);
      var more = plan(info("1.1.0", ["a.com", "b.com"], {"room"}), v1);
      expect(more.needsConfirmation, isTrue);
      expect(
          LiveSourcePermissionDialog.lines(more)
              .where((e) => e.warn)
              .map((e) => e.text),
          ["新增可访问的域名：b.com"]);
      var lost = plan(info("1.1.0", ["a.com"], {"room"}), v1, currentKey: pk);
      expect(lost.needsConfirmation, isTrue);
      expect(LiveSourcePermissionDialog.lines(lost).first.warn, isTrue);
    });

    test("修正写清楚替换哪个平台的哪些功能、用不用帐号", () {
      var fix = LiveSourcePlan(
        next: fixInfo(useAccount: true),
        current: null,
        publicKey: null,
        origin: "https://example.com/fix.live.js",
        code: "",
      );
      var warn = LiveSourcePermissionDialog.lines(fix)
          .where((e) => e.warn)
          .map((e) => e.text)
          .toList();
      expect(warn[0], "这个直播源会替换内置的 哔哩哔哩 的：开播状态、播放地址");
      expect(warn[1], contains("会用你在 App 里登录的 哔哩哔哩 帐号"));
      expect(warn[1], contains("脚本读不到 Cookie"));
      expect(warn.length, 2);
    });
  });
}
