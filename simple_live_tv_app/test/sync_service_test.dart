// 电视的局域网同步接口：照手机客户端（sync_client_request.dart、
// sync_device_controller.dart）的发法发请求，内容用电视 /info 里的公钥加密。
// 不开端口、不联网：直接调用接口的处理函数；账号接口用 AccountFollowHttp 的假传输。
//   flutter test --no-pub test/sync_service_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_user.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/chat_users/user_block_store.dart';
import 'package:simple_live_tv_app/services/chat_users/user_remark_store.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_data.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_form.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_service.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/sync_lan_crypto.dart';
import 'package:simple_live_tv_app/services/sync_service.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_data.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';

Map<String, dynamic> followJson(String siteId, String roomId,
        {String tag = "全部"}) =>
    {
      "id": "${siteId}_$roomId",
      "roomId": roomId,
      "siteId": siteId,
      "userName": "主播$roomId",
      "face": "",
      "addTime": "2026-11-08 19:14:05.000",
      "addTimeMs": DateTime(2026, 11, 8, 19, 14, 5).millisecondsSinceEpoch,
      "tag": tag,
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory dir;
  late SyncService service;
  late shelf.Handler handler;
  late String tvKey;
  var toasts = <String>[];

  setUp(() async {
    DeviceSecrets.instance
        .useKeyForTest(Uint8List.fromList(List.filled(32, 3)));
    dir = Directory.systemTemp.createTempSync("tv_sync_service_");
    Hive.init(dir.path);
    Hive.registerAdapter(FollowUserAdapter(), override: true);
    Hive.registerAdapter(HistoryAdapter(), override: true);
    Hive.registerAdapter(FollowUserTagAdapter(), override: true);
    await Get.put(LocalStorageService()).init();
    await Get.put(DBService()).init();
    Get.put(AppSettingsController());
    await Get.put(FollowMetaService()).init();
    await Get.put(WatchTimeService()).init();
    await Get.put(ChatUsersService(
      storage: MemoryChatUsersStorage(),
      purgeInterval: null,
    )).init();
    toasts.clear();
    SyncService.toast = toasts.add;
    // 不调用 onInit：不开端口
    service = SyncService();
    handler = service.buildHandler();
    tvKey = service.infoExtras()[LanSyncCrypto.infoKey];
  });

  tearDown(() async {
    DeviceSecrets.instance.useKeyForTest(null);
    AccountFollowHttp.transport = null;
    Get.reset();
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  /// 和手机的 SyncClientRequest 一样：有公钥时加密，查询参数照它写
  Future<Map<String, dynamic>> post(
    String path,
    Object body, {
    Map<String, String> query = const {},
    String? key,
    bool encrypt = true,
  }) async {
    var text = body is String ? body : jsonEncode(body);
    var wire = encrypt
        ? jsonEncode(LanSyncCrypto.seal(key ?? tvKey, path, text))
        : text;
    var response = await handler(shelf.Request(
      "POST",
      Uri.http("192.168.1.9:23234", path, query),
      body: wire,
    ));
    expect(response.statusCode, 200, reason: path);
    return Map<String, dynamic>.from(
        jsonDecode(await response.readAsString()) as Map);
  }

  test("/info 和手机一样声明新平台、附加内容和公钥（没有直播源服务时不声明直播源）", () {
    var info = service.infoExtras();
    expect(info["extSites"], containsAll(["twitch", "kick", "youtube"]));
    expect(info["extSites"], isNot(contains("bilibili")));
    expect(info["extSites"], isNot(contains("js:*")));
    expect(
      info["features"],
      unorderedEquals([
        kSyncFeatureChatUsers,
        kSyncFeatureWatchTime,
        kSyncFeatureFollowMeta,
        LanSyncCrypto.feature,
      ]),
    );
    expect(info["features"], isNot(contains("live_sources")));
    // 手机的 SyncClientInfoModel：features 里有 enc1 时才用公钥
    expect(base64.decode(info[LanSyncCrypto.infoKey]), hasLength(65));
  });

  test("同步关注和标签（加密）：两个接口都成功，标签收下", () async {
    var follows = [
      followJson("douyu", "1", tag: "常看"),
      followJson("twitch", "xqc"),
    ];
    var tags = [
      FollowUserTag(id: "t1", tag: "常看", userId: ["douyu_1", "twitch_xqc"])
          .toJson(),
    ];
    var query = {"overlay": "1", "ext": "1", "js": "1"};
    var a = await post("/sync/follow", follows, query: query);
    var b = await post("/sync/tag", tags, query: query);
    expect(a, {"status": true, "message": "success"});
    expect(b, {"status": true, "message": "success"});
    var db = DBService.instance;
    expect(db.followBox.keys.toSet(), {"douyu_1", "twitch_xqc"});
    expect(db.followBox.get("douyu_1")!.tag, "常看");
    expect(db.getFollowTagList().single.userId, ["douyu_1", "twitch_xqc"]);
    expect(toasts, contains("已同步标签"));
  });

  test("官方版发来的覆盖（明文、没有 ext）：保留本机新平台的关注和标签成员", () async {
    var db = DBService.instance;
    await db.addFollow(FollowUser.fromJson(followJson("kick", "abc")));
    await db.addFollow(FollowUser.fromJson(followJson("huya", "9")));
    await db.tagBox.put(
        "t1", FollowUserTag(id: "t1", tag: "常看", userId: ["huya_9", "kick_abc"]));
    var r = await post(
      "/sync/follow",
      [followJson("douyu", "1")],
      query: {"overlay": "1"},
      encrypt: false,
    );
    expect(r["status"], isTrue);
    expect(db.followBox.keys.toSet(), {"kick_abc", "douyu_1"});
    r = await post(
      "/sync/tag",
      [
        FollowUserTag(id: "t1", tag: "常看", userId: ["douyu_1"]).toJson()
      ],
      query: {"overlay": "1"},
      encrypt: false,
    );
    expect(r["status"], isTrue);
    expect(db.tagBox.get("t1")!.userId, ["douyu_1", "kick_abc"]);
  });

  test("观看记录：本机较新的不被盖掉；覆盖时官方版不清新平台的", () async {
    var db = DBService.instance;
    await db.addOrUpdateHistory(History(
      id: "douyu_1",
      roomId: "1",
      siteId: "douyu",
      userName: "a",
      face: "",
      updateTime: DateTime(2026, 12, 1),
      area: "主机游戏",
    ));
    await db.addOrUpdateHistory(History(
      id: "youtube_UC1",
      roomId: "UC1",
      siteId: "youtube",
      userName: "y",
      face: "",
      updateTime: DateTime(2026, 12, 1),
    ));
    var older = History(
      id: "douyu_1",
      roomId: "1",
      siteId: "douyu",
      userName: "旧",
      face: "",
      updateTime: DateTime(2026, 11, 1),
    ).toJson();
    var r = await post("/sync/history", [older], query: {"overlay": "0"});
    expect(r["status"], isTrue);
    expect(db.getHistory("douyu_1")!.userName, "a");
    var newer = {...older, "userName": "新"}..remove("updateTimeMs");
    newer["updateTime"] = DateTime(2026, 12, 20).toString();
    r = await post("/sync/history", [newer],
        query: {"overlay": "0"}, encrypt: false);
    expect(r["status"], isTrue);
    expect(db.getHistory("douyu_1")!.userName, "新");
    // 官方版发来的记录没有分区：留着本机的
    expect(db.getHistory("douyu_1")!.area, "主机游戏");
    r = await post("/sync/history", [newer],
        query: {"overlay": "1"}, encrypt: false);
    expect(r["status"], isTrue);
    expect(db.historyBox.keys.toSet(), {"douyu_1", "youtube_UC1"});
  });

  test("关注的备注置顶：合并；覆盖时换成对方的", () async {
    var meta = FollowMetaService.instance;
    await meta.setRemark("douyu_1", "本机");
    var remote = const FollowMetaData({
      "huya_2": FollowMeta("huya_2", pinned: true, pinnedAt: 1),
    });
    var r = await post("/sync/follow_meta", remote.toJson(),
        query: {"overlay": "0"});
    expect(r["status"], isTrue);
    expect(meta.remarkOf("douyu_1"), "本机");
    expect(meta.isPinned("huya_2"), isTrue);
    r = await post("/sync/follow_meta", remote.toJson(),
        query: {"overlay": "1"});
    expect(meta.remarkOf("douyu_1"), isNull);
    // 格式不对
    r = await post("/sync/follow_meta", [1, 2]);
    expect(r["status"], isFalse);
  });

  test("观看时长：合并（同一时间只算一次）", () async {
    const t = 1800000000;
    var watch = WatchTimeService.instance;
    await watch.record(
      const WatchTimeRoomInfo(id: "douyu_1", siteId: "douyu", roomId: "1"),
      t,
      t + 100,
    );
    var remote = const WatchTimeData(rooms: {
      "douyu_1": WatchTimeRoom(
        id: "douyu_1",
        siteId: "douyu",
        roomId: "1",
        runs: [t + 50, t + 200],
      ),
    });
    var r = await post("/sync/watch_time", remote.toJson(),
        query: {"overlay": "0"});
    expect(r["status"], isTrue);
    expect(watch.room("douyu_1")!.runs, [t, t + 200]);
  });

  test("屏蔽的人和备注：合并收下永久的", () async {
    var r = await post(
      "/sync/chat_users",
      {
        "blocks": [
          UserBlock(siteId: "douyu", userId: "7", name: "刷屏的").toJson(),
        ],
        "remarks": [
          UserRemark(siteId: "douyu", userId: "8", name: "x", remark: "老朋友")
              .toJson(),
        ],
      },
      query: {"overlay": "0"},
    );
    expect(r["status"], isTrue);
    var users = ChatUsersService.instance;
    expect(users.blocks.items.single.name, "刷屏的");
    expect(
        users.remarkOf(const ChatUser("douyu", userId: "8", name: "改名")), "老朋友");
  });

  test("弹幕屏蔽词照旧收（加密的也行）", () async {
    var r = await post("/sync/blocked_word", ["abc ", "广告"],
        query: {"overlay": "1"});
    expect(r["status"], isTrue);
    expect(AppSettingsController.instance.shieldList.toSet(), {"abc", "广告"});
  });

  test("哔哩哔哩账号（加密）：收下、加密保存、交给站点", () async {
    var pending = Completer<AccountFollowHttpResponse>();
    AccountFollowHttp.transport =
        (channel, method, url, headers, body) => pending.future;
    var site = Sites.allSites[Constant.kBiliBili]!.liveSite as BiliBiliSite;
    addTearDown(() => site
      ..cookie = ""
      ..userId = 0);
    Get.put(BiliBiliAccountService());
    const cookie = "SESSDATA=s; bili_jct=j; DedeUserID=42";
    var r = await post("/sync/account/bilibili", {"cookie": cookie});
    expect(r["status"], isTrue);
    expect(BiliBiliAccountService.instance.logined.value, isTrue);
    expect(site.cookie, cookie);
    expect(site.userId, 42);
    var stored = LocalStorageService.instance.settingsBox
        .get(LocalStorageService.kBilibiliCookie);
    expect(DeviceSecrets.isProtected(stored), isTrue);
    expect(stored.toString(), isNot(contains("SESSDATA")));
  });

  test("用旧公钥加密的（电视重启过同步服务）：回复解不开，不写入", () async {
    var oldKey = tvKey;
    handler = service.buildHandler();
    var r = await post("/sync/follow", [followJson("douyu", "1")],
        key: oldKey, query: {"overlay": "1", "ext": "1", "js": "1"});
    expect(r["status"], isFalse);
    expect(r["message"], "对方没能解开内容，请刷新设备列表后重试");
    expect(DBService.instance.followBox.isEmpty, isTrue);
  });

  test("加密的内容换到别的接口：解不开", () async {
    var sealed = LanSyncCrypto.seal(tvKey, "/sync/history", "[]");
    var response = await handler(shelf.Request(
      "POST",
      Uri.parse("http://192.168.1.9:23234/sync/follow"),
      body: jsonEncode(sealed),
    ));
    var r = jsonDecode(await response.readAsString());
    expect(r["status"], isFalse);
  });

  group("直播源", () {
    late FakeLiveSourceService live;
    setUp(() {
      live = FakeLiveSourceService();
      Get.put<LiveSourceService>(live);
    });

    test("/info：和手机一样声明 js:* 和 live_sources", () {
      var info = service.infoExtras();
      expect(info["extSites"], contains("js:*"));
      expect(info["features"], contains(kSyncFeatureLiveSources));
      expect(kSyncFeatureLiveSources, "live_sources");
    });

    test("/sync/live_sources：和手机一样的请求，收到后在后台列为待确认", () async {
      var body = {
        "subscriptions": ["https://example.com/index.json"],
        "sources": [
          {
            "key": "acfun",
            "name": "AcFun",
            "version": "1.0.0",
            "url": "https://example.com/acfun.live.js",
          },
        ],
      };
      var r = await post("/sync/live_sources", body);
      expect(r, {"status": true, "message": "success"});
      expect(live.received.single["subscriptions"],
          ["https://example.com/index.json"]);
      expect(toasts, contains("正在同步直播源"));
      // 空的：直接成功，不处理
      r = await post("/sync/live_sources",
          {"subscriptions": [], "sources": []});
      expect(r["status"], isTrue);
      expect(live.received, hasLength(1));
    });

    test("/sync/live_sources：功能不可用、格式不对时说明", () async {
      live.available.value = false;
      var r = await post("/sync/live_sources", {"subscriptions": []});
      expect(r["status"], isFalse);
      expect(r["message"], "对方设备的直播源功能不可用");
      r = await post("/sync/live_sources", [1]);
      expect(r["status"], isFalse);
      expect(r["message"], "数据格式不对");
      expect(live.received, isEmpty);
    });
  });

  test("没有直播源服务：/sync/live_sources 说明不可用", () async {
    var r = await post("/sync/live_sources", {"subscriptions": []});
    expect(r["status"], isFalse);
    expect(r["message"], "对方设备的直播源功能不可用");
  });

  test("/setup 经过同步服务：表单是明文，不当作加密内容；没有令牌 403", () async {
    var setup = LanSetupService();
    var got = <LanSetupSubmission>[];
    setup.apply = (s, session) async {
      got.add(s);
      return LanSetupResult(session.token, ok: true, lines: const ["好"]);
    };
    LanSetupService.reset(setup);
    addTearDown(LanSetupService.reset);
    var session = setup.open({LanSetupScope.liveSources});
    var page = await handler(shelf.Request(
      "GET",
      Uri.parse("http://192.168.1.9:23234/setup?token=${session.token}"),
    ));
    expect(page.statusCode, 200);
    expect(await page.readAsString(), contains('name="subscriptions"'));
    var body = "token=${session.token}"
        "&subscriptions=${Uri.encodeQueryComponent("https://a/index.json")}";
    var response = await handler(shelf.Request(
      "POST",
      Uri.parse("http://192.168.1.9:23234/setup?token=${session.token}"),
      headers: {"content-type": "application/x-www-form-urlencoded"},
      body: body,
    ));
    expect(response.statusCode, 200);
    expect(got.single.subscriptions, ["https://a/index.json"]);
    var again = await handler(shelf.Request(
      "POST",
      Uri.parse("http://192.168.1.9:23234/setup?token=${session.token}"),
      body: body,
    ));
    expect(again.statusCode, 403);
    var none = await handler(shelf.Request(
      "GET",
      Uri.parse("http://192.168.1.9:23234/setup"),
    ));
    expect(none.statusCode, 403);
  });
}

/// 直播源服务的替身：功能可用，收到的同步数据记下来，不下载
class FakeLiveSourceService extends LiveSourceService {
  final List<Map> received = [];
  FakeLiveSourceService() {
    available.value = true;
  }

  @override
  void restoreSyncDataInBackground(Map data) => received.add(data);
}
