// 电视端的同步兼容：按平台过滤关注、历史、标签和 ext 的规则和手机一样
// （照手机的 sync_compat_test）；设置用电视自己的键表。
//   flutter test --no-pub test/sync_compat_test.dart
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/sync_compat.dart';

FollowUser follow(String siteId, String roomId) => FollowUser(
      id: "${siteId}_$roomId",
      roomId: roomId,
      siteId: siteId,
      userName: roomId,
      face: "",
      addTime: DateTime(2026),
    );

History history(String siteId, String roomId) => History(
      id: "${siteId}_$roomId",
      roomId: roomId,
      siteId: siteId,
      userName: roomId,
      face: "",
      updateTime: DateTime(2026),
    );

void main() {
  test('only official sites go to the standard files', () {
    var follows = [
      follow("douyu", "1"),
      follow("twitch", "xqc"),
      follow("kick", "abc"),
    ];
    expect(SyncCompat.upstreamFollows(follows).map((e) => e.siteId), ["douyu"]);
    expect(SyncCompat.extFollows(follows).map((e) => e.siteId),
        ["twitch", "kick"]);
    var histories = [history("bilibili", "2"), history("kick", "x")];
    expect(SyncCompat.upstreamHistories(histories).map((e) => e.siteId),
        ["bilibili"]);
  });

  test('tags drop members from new platforms', () {
    var tags = [
      FollowUserTag(
        id: "t1",
        tag: "常看",
        userId: ["douyu_1", "twitch_xqc", "kick_a_b", "youtube_UC_a-b"],
      ),
    ];
    expect(SyncCompat.upstreamTags(tags).single.userId, ["douyu_1"]);
    // 原标签不被修改
    expect(tags.single.userId.length, 4);
  });

  test('LAN sync sends only the platforms the peer declares', () {
    var follows = [
      follow("douyu", "1"),
      follow("twitch", "xqc"),
      follow("youtube", "UC1"),
      follow("js:acfun", "123"),
    ];
    var tags = [
      FollowUserTag(
        id: "t1",
        tag: "常看",
        userId: ["douyu_1", "twitch_xqc", "youtube_UC1", "js:acfun_123"],
      ),
    ];
    expect(SyncCompat.followsForPeer(follows, const []).map((e) => e.siteId),
        ["douyu"]);
    const oldFork = ["twitch", "kick"];
    expect(SyncCompat.followsForPeer(follows, oldFork).map((e) => e.siteId),
        ["douyu", "twitch"]);
    expect(SyncCompat.tagsForPeer(tags, oldFork).single.userId,
        ["douyu_1", "twitch_xqc"]);
    const newFork = ["twitch", "kick", "youtube", "js:*"];
    expect(SyncCompat.followsForPeer(follows, newFork), hasLength(4));
    expect(SyncCompat.historiesForPeer([history("js:x", "1")], newFork),
        hasLength(1));
  });

  test('the TV declares the fork sites; js:* only once live sources work', () {
    var sites = SyncCompat.localExtSites([
      "bilibili",
      "douyu",
      "huya",
      "douyin",
      ...SyncCompat.forkExtraSites,
      // 平台注册以后会重复出现，只算一次
      "twitch",
    ]);
    expect(sites, ["twitch", "kick", "youtube"]);
    expect(SyncCompat.peerSupportsScripts(sites), isFalse);
    expect(
      SyncCompat.localExtSites(["bilibili", "kick", "js:acfun"],
          scripts: true),
      ["kick", "js:*"],
    );
  });

  group('live sources (js:*)', () {
    test('never go to official builds or ext', () {
      var follows = [
        follow("douyu", "1"),
        follow("js:acfun", "123"),
        follow("js:acfun_live", "a_b"),
      ];
      expect(
          SyncCompat.upstreamFollows(follows).map((e) => e.siteId), ["douyu"]);
      expect(SyncCompat.extFollows(follows), isEmpty);
      expect(SyncCompat.scriptFollows(follows), hasLength(2));
      var histories = [history("js:acfun", "123"), history("huya", "2")];
      expect(SyncCompat.extHistories(histories), isEmpty);
      expect(SyncCompat.scriptHistories(histories).map((e) => e.siteId),
          ["js:acfun"]);
      var tags = [
        FollowUserTag(
          id: "t1",
          tag: "常看",
          userId: ["douyu_1", "js:acfun_123", "js:acfun_live_a_b"],
        ),
      ];
      expect(SyncCompat.extTags(tags).single.userId, ["douyu_1"]);
      expect(SyncCompat.scriptTagMembers(tags), {
        "t1": ["js:acfun_123", "js:acfun_live_a_b"],
      });
      var ext = jsonEncode([
        SyncCompat.extFollows(follows).map((e) => e.toJson()).toList(),
        SyncCompat.extTags(tags).map((e) => e.toJson()).toList(),
      ]);
      expect(ext, isNot(contains("js:")));
    });

    test('overwriting keeps local script data unless the sender has it', () {
      bool clear(String siteId, {required bool ext, bool js = true}) =>
          SyncCompat.shouldClearSite(siteId,
              includeExt: ext, includeScripts: js);
      expect(clear("douyu", ext: false), isTrue);
      expect(clear("twitch", ext: false), isFalse);
      expect(clear("js:acfun", ext: false), isFalse);
      expect(clear("twitch", ext: true, js: false), isTrue);
      expect(clear("js:acfun", ext: true, js: false), isFalse);
      expect(clear("js:acfun", ext: true), isTrue);
    });
  });

  group('settings (TV key table)', () {
    test('only keys the TV has, with values among the TV options', () {
      expect(SyncCompat.acceptsSetting(LocalStorageService.kQualityLevel, 2),
          isTrue);
      expect(SyncCompat.acceptsSetting(LocalStorageService.kQualityLevel, 5),
          isFalse);
      // 手机的弹幕大小、显示区域和电视取值不同，不收
      expect(SyncCompat.acceptsSetting(LocalStorageService.kDanmuSize, 40.0),
          isFalse);
      expect(SyncCompat.acceptsSetting(LocalStorageService.kDanmuArea, 0.25),
          isFalse);
      expect(SyncCompat.acceptsSetting(LocalStorageService.kDanmuSpeed, 10.0),
          isTrue);
      expect(SyncCompat.acceptsSetting(LocalStorageService.kDanmuSpeed, 9.5),
          isFalse);
      expect(
          SyncCompat.acceptsSetting(LocalStorageService.kPlayWithLogin, "1"),
          isFalse);
      // 账号只在同步账号时收
      expect(
          SyncCompat.acceptsSetting(LocalStorageService.kHuyaCookie, "yyuid=1"),
          isFalse);
      expect(
          SyncCompat.acceptsSetting(LocalStorageService.kHuyaCookie, "yyuid=1",
              syncAccounts: true),
          isTrue);
      expect(SyncCompat.acceptsSetting("ObsBridgePort", 1), isFalse);
    });

    test('restore keeps every local key and takes the accepted ones', () {
      var local = {
        LocalStorageService.kDanmuSize: 48.0,
        LocalStorageService.kQualityLevel: 1,
        LocalStorageService.kTwitchToken: "local-token",
        LocalStorageService.kDouyuCookie: "local-douyu",
      };
      var main = <String, dynamic>{
        LocalStorageService.kDanmuSize: 16.0,
        LocalStorageService.kQualityLevel: 2,
        LocalStorageService.kUpdateFollowDuration: 7,
        "SomethingNew": 1,
      };
      var ext = <String, dynamic>{
        LocalStorageService.kTwitchToken: "backup-token",
        LocalStorageService.kDouyuCookie: "",
        LocalStorageService.kPlayWithLogin: false,
      };
      var r = SyncCompat.mergeRestoredSettings(local, main, ext);
      expect(r[LocalStorageService.kDanmuSize], 48.0);
      expect(r[LocalStorageService.kQualityLevel], 2);
      expect(r.containsKey(LocalStorageService.kUpdateFollowDuration), isFalse);
      expect(r.containsKey("SomethingNew"), isFalse);
      expect(r[LocalStorageService.kTwitchToken], "backup-token");
      // 备份里没登录的不让本机退出登录
      expect(r[LocalStorageService.kDouyuCookie], "local-douyu");
      expect(r[LocalStorageService.kPlayWithLogin], false);

      r = SyncCompat.mergeRestoredSettings(local, main, ext,
          syncAccounts: false);
      expect(r[LocalStorageService.kTwitchToken], "local-token");
      expect(r[LocalStorageService.kQualityLevel], 2);
    });

    test('upload keeps the cloud settings and writes none of the TV\'s', () {
      var (main, ext) = SyncCompat.settingsForUpload(
        {"DanmuSize": 16.0, "QualityLevel": 0, "PhoneOnly": "x"},
        {"ChatShowFace": false, "PlayWithLogin": true},
      );
      expect(main, {"DanmuSize": 16.0, "QualityLevel": 0, "PhoneOnly": "x"});
      expect(ext, {"ChatShowFace": false, "PlayWithLogin": true});
      // 云端还没有设置：不写（手机恢复时跳过设置，不会被当成全部恢复默认）
      var (fresh, freshExt) = SyncCompat.settingsForUpload(null, null);
      expect(fresh, isNull);
      expect(freshExt, isNull);
    });
  });

  group('with the local database', () {
    late Directory dir;
    setUp(() async {
      DeviceSecrets.instance
          .useKeyForTest(Uint8List.fromList(List.filled(32, 5)));
      dir = Directory.systemTemp.createTempSync("tv_sync_compat_");
      Hive.init(dir.path);
      Hive.registerAdapter(FollowUserAdapter(), override: true);
      Hive.registerAdapter(HistoryAdapter(), override: true);
      Hive.registerAdapter(FollowUserTagAdapter(), override: true);
      await Get.put(DBService()).init();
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

    test('overwrite from an official build keeps the new-platform follows',
        () async {
      var db = DBService.instance;
      for (var f in [
        follow("douyu", "1"),
        follow("twitch", "x"),
        follow("js:acfun", "2"),
      ]) {
        await db.addFollow(f);
      }
      await SyncCompat.clearFollows(includeExt: false);
      expect(db.followBox.keys.toSet(), {"twitch_x", "js:acfun_2"});
      await SyncCompat.clearFollows(includeExt: true, includeScripts: false);
      expect(db.followBox.keys.toSet(), {"js:acfun_2"});
      await SyncCompat.clearFollows(includeExt: true);
      expect(db.followBox.isEmpty, isTrue);
    });

    test('tags from an official build get their new-platform members back',
        () async {
      var box = DBService.instance.tagBox;
      await box.put(
          "t1",
          FollowUserTag(
              id: "t1", tag: "常看", userId: ["douyu_1", "twitch_x", "js:a_1"]));
      var saved = SyncCompat.snapshotExtTagMembers();
      expect(saved, {
        "t1": ["twitch_x", "js:a_1"],
      });
      await box.clear();
      await box.put(
          "t1", FollowUserTag(id: "t1", tag: "常看", userId: ["douyu_2"]));
      await SyncCompat.restoreExtTagMembers(saved);
      expect(box.get("t1")!.userId, ["douyu_2", "twitch_x", "js:a_1"]);
      expect(SyncCompat.snapshotExtTagMembers(scriptsOnly: true), {
        "t1": ["js:a_1"],
      });
    });

    test('restored accounts are stored encrypted', () async {
      var changed = await SyncCompat.restoreSettings(
        {LocalStorageService.kQualityLevel: 0},
        {LocalStorageService.kKickToken: "kick-token"},
      );
      expect(changed, isTrue);
      var box = LocalStorageService.instance.settingsBox;
      expect(DeviceSecrets.isProtected(box.get(LocalStorageService.kKickToken)),
          isTrue);
      expect(
          LocalStorageService.instance
              .getValue(LocalStorageService.kKickToken, ""),
          "kick-token");
      expect(box.get(LocalStorageService.kQualityLevel), 0);
      // 没变化时不算账号变了
      expect(
          await SyncCompat.restoreSettings(
              {}, {LocalStorageService.kKickToken: "kick-token"}),
          isFalse);
    });
  });
}
