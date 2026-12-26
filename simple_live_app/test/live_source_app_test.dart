import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/settings/live_source/live_source_permission_dialog.dart';
import 'package:simple_live_app/modules/settings/live_source/live_source_settings_controller.dart';
import 'package:simple_live_app/modules/settings/live_source/live_source_settings_page.dart';
import 'package:simple_live_app/services/live_source_service.dart';
import 'package:simple_live_app/services/sync_backup_format.dart';
import 'package:simple_live_core/simple_live_core.dart';

Site fakeSite(String id) =>
    Site(id: id, name: id, logo: "", liveSite: LiveSite());

void main() {
  group("平台排序", () {
    var all = {
      "bilibili": fakeSite("bilibili"),
      "douyu": fakeSite("douyu"),
      "js:acfun": fakeSite("js:acfun"),
      "js:new": fakeSite("js:new"),
    };

    test("keeps the user's order, appends new sources, skips removed ones", () {
      var sorted = Sites.sortSites(
        ["js:acfun", "douyu", "js:removed", "bilibili", "douyu"],
        all,
      );
      expect(
          sorted.map((e) => e.id), ["js:acfun", "douyu", "bilibili", "js:new"]);
    });

    test("an empty or stale order still lists every installed platform", () {
      expect(Sites.sortSites(const [], all), hasLength(4));
      expect(Sites.sortSites(const ["js:gone"], all), hasLength(4));
    });

    test("script ids and the missing-platform text", () {
      expect(Sites.isScriptSiteId("js:acfun"), isTrue);
      expect(Sites.isScriptSiteId("douyu"), isFalse);
      expect(Sites.missingSiteText("js:acfun"), "平台未安装（js:acfun）");
      // 自带平台不受影响
      expect(Sites.allSites["bilibili"], isNotNull);
      expect(Sites.allSites["js:acfun"], isNull);
      expect(Sites.builtInSites["youtube"]!.hasRecommend, isTrue);
      expect(Sites.builtInSites["youtube"]!.isScript, isFalse);
    });
  });

  group("直播源同步数据", () {
    test("round trips and ignores broken entries", () {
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

    test("subscription names are optional display labels", () {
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

    test("is an extra key of the settings file, invisible to data/ext", () {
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
      expect(backup.extMap(settings, "settings"),
          {"SiteSort": "bilibili,js:acfun"});
      var live = backup.extraMap(settings, SyncBackupFormat.liveSourcesKey);
      expect(live, isNotNull);
      expect(LiveSourceSyncData.fromJson(live!).subscriptions, hasLength(1));
      expect(backup.liveSources(settings), isNotNull);
      // 旧版的备份没有这一项
      var old = SyncBackupFormat({
        settings: SyncBackupFormat.pack({"DanmuSize": 16.0}, {}),
      });
      expect(old.liveSources(settings), isNull);
      // 旧版本的备份用的是旧名字，同样认
      var r14 = SyncBackupFormat({
        settings: SyncBackupFormat.pack({}, {}, {
          SyncBackupFormat.liveSourcesKeyR14: const LiveSourceSyncData(
            subscriptions: ["https://example.com/index.json"],
          ).toJson(),
        }),
      });
      expect(r14.liveSources(settings), isNotNull);
      // 新格式不用旧名字：旧版本看到旧名字会清掉本机直播源关注再从 ext 恢复
      expect(backup.extraMap(settings, SyncBackupFormat.liveSourcesKeyR14),
          isNull);
    });

    test("only remote addresses are restored", () {
      expect(LiveSourceService.isRemoteUrl("https://a.com/x.live.js"), isTrue);
      expect(LiveSourceService.isRemoteUrl("file:///C:/x.live.js"), isFalse);
      expect(LiveSourceService.isValidUrl("file:///C:/x.live.js"), isTrue);
      expect(LiveSourceService.isValidUrl("ftp://a.com/x.js"), isFalse);
    });

    test("restore summary", () {
      var result = LiveSourceRestoreResult()
        ..subscriptions = 1
        ..installed = 2;
      result.failed.add("AcFun");
      expect(result.summary, "直播源：添加了 1 个订阅，安装了 2 个直播源，1 个安装失败");
      expect(LiveSourceRestoreResult().summary, "");
      // 同步收到的源、订阅不自动安装、添加
      expect((LiveSourceRestoreResult()..pending = 2).summary,
          "直播源：2 个待确认，可在“我的 → 直播源订阅”中安装");
      expect((LiveSourceRestoreResult()..pendingSubscriptions = 1).summary,
          "直播源：1 个订阅待确认，可在“我的 → 直播源订阅”中添加");
      expect(
        (LiveSourceRestoreResult()
              ..pendingSubscriptions = 1
              ..pending = 2)
            .summary,
        "直播源：1 个订阅、2 个直播源待确认，可在“我的 → 直播源订阅”中确认",
      );
    });

    test("skeleton errors read as 'not supported'", () {
      expect(LiveSourceService.errorText(UnimplementedError()), "当前版本还不支持直播源");
      expect(LiveSourceService.errorText(Exception("网络错误")), "网络错误");
      expect(LiveSourceService.errorText(CoreError("脚本出错")), "脚本出错");
    });
  });

  // 局域网、WebDAV 收到的订阅和直播源（两条路径都走 restoreSyncData）：
  // 不自动添加、安装，先列为待确认
  group("同步收到的订阅和直播源先待确认", () {
    const sub = "https://example.com/index.json";
    const acfunUrl = "https://example.com/acfun.live.js";
    final publisher = "A" * 43 + "=";
    late Directory root;
    late LiveSourceManager manager;
    late LiveSourceService service;
    late List<String> fetched;

    setUp(() async {
      root = Directory.systemTemp.createTempSync("live_source_pending");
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

    Map<String, dynamic> data({
      String acfunVersion = "1.0.0",
      String subName = "对方的订阅",
    }) =>
        LiveSourceSyncData(
          subscriptions: const [sub, "file:///C:/index.json"],
          subscriptionNames: {sub: subName},
          sources: [
            LiveSourceSyncEntry(
              key: "acfun",
              name: "AcFun 直播",
              version: acfunVersion,
              url: acfunUrl,
            ),
            const LiveSourceSyncEntry(
              key: "steam",
              name: "",
              version: "2.0.0",
              url: "https://example.com/steam.live.js",
            ),
            const LiveSourceSyncEntry(
              key: "local",
              name: "本机",
              version: "1.0.0",
              url: "file:///C:/local.live.js",
            ),
          ],
        ).toJson();

    LiveSourcePlan planFor(String key, String origin) => LiveSourcePlan(
          next: LiveSourceInfo(
            key: key,
            name: key,
            version: "1.0.0",
            apiVersion: 1,
            file: "${root.path}/live_sources/sources/$key.live.js",
          ),
          current: null,
          publicKey: null,
          origin: origin,
          code: "// $key",
        );

    test(
        "missing subscriptions and sources wait; nothing is requested, added or installed",
        () async {
      var result = await service.restoreSyncData(data());
      expect(result.subscriptions, 0);
      expect(result.pendingSubscriptions, 1);
      expect(service.subscriptions, isEmpty);
      expect(manager.subscriptions, isEmpty);
      expect(service.subscriptionPublicKey(sub), isNull);
      // 本机文件的订阅没有意义，不列出
      expect(service.pendingSubscriptions.map((e) => e.url), [sub]);
      expect(service.pendingSubscriptions.single.name, "对方的订阅");
      expect(result.pending, 2);
      expect(result.installed, 0);
      expect(result.skipped, ["本机"]);
      expect(service.pendingSources.map((e) => e.key), ["acfun", "steam"]);
      expect(service.pendingSources[1].displayName, "steam");
      expect(manager.sites, isEmpty);
      expect(fetched, isEmpty);
      expect(
        result.summary,
        "直播源：1 个订阅、2 个直播源待确认，可在“我的 → 直播源订阅”中确认，"
        "1 个是本机文件安装的，需要手动安装",
      );

      // 再收到一次：不重复列出，同一项换成最近收到的版本、名称
      var again = await service
          .restoreSyncData(data(acfunVersion: "1.1.0", subName: "新名字"));
      expect(again.pendingSubscriptions, 1);
      expect(again.pending, 2);
      expect(service.pendingSubscriptions.single.name, "新名字");
      expect(service.pendingSources.map((e) => e.key), ["acfun", "steam"]);
      expect(service.pendingSources.first.version, "1.1.0");
      expect(fetched, isEmpty);
      expect(manager.sites, isEmpty);
    });

    test(
        "confirming a subscription adds it the manual way; ignoring drops it; known ones are skipped",
        () async {
      await service.restoreSyncData(data());
      // 确认：和手动添加一样读取 index.json，记下公钥
      await service.addSubscription(sub);
      expect(fetched, [sub]);
      expect(service.subscriptions, [sub]);
      expect(service.subscriptionName(sub), "测试订阅");
      expect(service.subscriptionPublicKey(sub), publisher);
      expect(service.pendingSubscriptions, isEmpty);

      // 本机已有的订阅照旧跳过
      var again = await service.restoreSyncData(data());
      expect(again.pendingSubscriptions, 0);
      expect(service.pendingSubscriptions, isEmpty);
      expect(fetched, [sub]);

      // 忽略：从列表去掉，不添加
      await service.restoreSyncData(const LiveSourceSyncData(
        subscriptions: ["https://example.com/other.json"],
      ).toJson());
      expect(service.pendingSubscriptions.single.name, "");
      service.removePendingSubscription("https://example.com/other.json");
      expect(service.pendingSubscriptions, isEmpty);
      expect(service.subscriptions, [sub]);
      expect(fetched, [sub]);
    });

    test(
        "export carries subscription names for the pending list on the other side",
        () async {
      await service.addSubscription(sub);
      var exported = LiveSourceSyncData.fromJson(service.exportSyncData());
      expect(exported.subscriptions, [sub]);
      expect(exported.subscriptionNames, {sub: "测试订阅"});
    });

    test("confirmed installs leave the list; installed keys never enter it",
        () async {
      await service.restoreSyncData(data());
      // 用户看过权限、确认后安装
      var info =
          await service.applyPlan(planFor("acfun", acfunUrl), confirmed: true);
      expect(info.key, "acfun");
      expect(service.siteOf("acfun"), isNotNull);
      expect(service.pendingSources.map((e) => e.key), ["steam"]);

      // 本机已装的不进待确认（更新照旧走检查更新）
      var again = await service.restoreSyncData(data());
      expect(again.pending, 1);
      expect(service.pendingSources.map((e) => e.key), ["steam"]);

      // 从别处装上的（订阅、链接）也移出待确认
      await manager.applyPlan(
        planFor("steam", "https://example.com/steam.live.js"),
        confirmed: true,
      );
      service.reload();
      expect(service.pendingSources, isEmpty);

      // 忽略：从列表去掉，不安装
      await service.restoreSyncData({
        "sources": [
          {"key": "kuaishou", "url": "https://example.com/kuaishou.live.js"},
        ],
      });
      expect(service.pendingSources.single.key, "kuaishou");
      service.removePending("kuaishou");
      expect(service.pendingSources, isEmpty);
      expect(service.siteOf("kuaishou"), isNull);
    });

    test("nothing is recorded when live sources are unavailable", () async {
      service.available.value = false;
      var result = await service.restoreSyncData(data());
      expect(result.unavailable, isTrue);
      expect(result.summary, "");
      expect(service.pendingSources, isEmpty);
      expect(service.pendingSubscriptions, isEmpty);
      expect(fetched, isEmpty);
    });
  });

  group("直播源订阅页的待确认", () {
    setUp(() => Get.testMode = true);
    tearDown(Get.reset);

    testWidgets(
        "lists subscriptions and sources; add and install go through the normal flow; ignore removes them",
        (tester) async {
      // 没有 manager（功能不可用）：点添加、安装时走和手动操作一样的流程，失败提示，不移出
      var service = Get.put(LiveSourceService());
      service.pendingSubscriptions.assignAll(const [
        LiveSourcePendingSubscription(
          url: "https://example.com/index.json",
          name: "对方的订阅",
        ),
        LiveSourcePendingSubscription(url: "https://example.com/other.json"),
      ]);
      service.pendingSources.assignAll(const [
        LiveSourceSyncEntry(
          key: "acfun",
          name: "AcFun 直播",
          version: "1.0.0",
          url: "https://example.com/acfun.live.js",
        ),
        LiveSourceSyncEntry(
          key: "steam",
          name: "",
          version: "",
          url: "https://example.com/steam.live.js",
        ),
      ]);
      Get.put(LiveSourceSettingsController());
      tester.view.physicalSize = const Size(800, 2400);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(GetMaterialApp(
        navigatorObservers: [FlutterSmartDialog.observer],
        builder: FlutterSmartDialog.init(),
        home: const LiveSourceSettingsPage(),
      ));
      await tester.pump();

      expect(find.text("待确认（4）"), findsOneWidget);
      expect(find.text("同步收到的订阅和直播源需要确认，不会自动添加"), findsOneWidget);
      // 订阅：有名称时名称 + 地址，没有时只显示地址
      expect(find.text("对方的订阅"), findsOneWidget);
      expect(find.text("https://example.com/index.json"), findsOneWidget);
      expect(find.text("https://example.com/other.json"), findsOneWidget);
      expect(find.byIcon(Icons.rss_feed), findsNWidgets(2));
      expect(find.text("AcFun 直播"), findsOneWidget);
      expect(find.text("1.0.0 · acfun"), findsOneWidget);
      expect(find.text("https://example.com/acfun.live.js"), findsOneWidget);
      // 没有名称、版本时显示 key
      expect(find.text("steam"), findsNWidgets(2));

      Future<void> showToast() async {
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 500));
      }

      Future<void> waitToast() async {
        // 等提示走完（消失时还有一个短的计时器）
        for (var i = 0; i < 20; i++) {
          await tester.pump(const Duration(milliseconds: 500));
        }
      }

      await tester.tap(find.widgetWithText(FilledButton, "添加").first);
      await showToast();
      expect(find.text("添加失败：直播源功能不可用"), findsOneWidget);
      expect(service.pendingSubscriptions, hasLength(2));
      await waitToast();

      await tester.tap(find.widgetWithText(FilledButton, "安装").first);
      await showToast();
      expect(find.text("安装失败：直播源功能不可用"), findsOneWidget);
      expect(service.pendingSources, hasLength(2));
      await waitToast();

      // 忽略：先列的是订阅
      await tester.tap(find.byTooltip("忽略").first);
      await tester.pump();
      expect(service.pendingSubscriptions.single.url,
          "https://example.com/other.json");
      expect(find.text("待确认（3）"), findsOneWidget);
      expect(find.text("对方的订阅"), findsNothing);
      await tester.tap(find.byTooltip("忽略").first);
      await tester.pump();
      expect(service.pendingSubscriptions, isEmpty);
      expect(find.byIcon(Icons.rss_feed), findsNothing);

      await tester.tap(find.byTooltip("忽略").first);
      await tester.pump();
      expect(service.pendingSources.single.key, "steam");
      expect(find.text("待确认（1）"), findsOneWidget);
      expect(find.text("AcFun 直播"), findsNothing);

      await tester.tap(find.byTooltip("忽略"));
      await tester.pump();
      expect(service.pendingSources, isEmpty);
      expect(find.textContaining("待确认"), findsNothing);

      await tester.pumpWidget(const SizedBox());
      await tester.pump(const Duration(seconds: 1));
    });
  });

  group("直播源权限确认", () {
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

    test("new install lists domains and sensitive features", () {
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

    test("updates show only what changed; expansion and lost signature warn",
        () {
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
  });
}
