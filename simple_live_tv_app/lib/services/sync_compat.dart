import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// 与官方版、手机之间的同步兼容（照手机的 sync_compat.dart）
///
/// 官方版对平台 id 直接做非空断言，收到 Twitch、Kick、YouTube 的数据会出错。因此：
/// - 发往官方版的数据只保留官方支持的平台；
/// - 新平台的关注、历史、账号等放在官方版会忽略的扩展部分（ext）；
/// - 接收官方版的数据时，保留本地新平台的数据，不被覆盖清空。
///
/// 直播源（平台 id 为 js:xxx）同样只在扩展部分，只发给声明了 [kScriptSitesWildcard] 的设备。
///
/// 按平台过滤关注、历史、标签和合并 ext 的部分和手机一样；设置的键表是电视自己的：
/// 手机的设置里只取电视也有、取值也合适的项（电视的弹幕大小按 .w 缩放，和手机不同），
/// 见 [tvSettingRules]
class SyncCompat {
  /// 官方版支持的平台
  static const Set<String> upstreamSiteIds = {
    Constant.kBiliBili,
    Constant.kDouyu,
    Constant.kHuya,
    Constant.kDouyin,
  };

  /// 本版本自带的外网平台（手机的 Constant.kForkExtraSites），局域网同步的 /info 里声明
  static const List<String> forkExtraSites = ["twitch", "kick", "youtube"];

  /// LAN 同步 /info 中声明支持扩展数据的字段；官方版没有这个字段
  static const String kInfoExtKey = "extSites";

  /// 直播源平台 id 的前缀（手机的 Constant.kScriptSitePrefix）
  static const String kScriptSitePrefix = "js:";

  /// /info 的 extSites 里声明“接受所有直播源平台（js:*）”
  static const String kScriptSitesWildcard = "$kScriptSitePrefix*";

  static bool isUpstreamSite(String siteId) => upstreamSiteIds.contains(siteId);

  /// 直播源（.live.js 脚本）平台，id 形如 js:acfun
  static bool isScriptSite(String siteId) =>
      siteId.startsWith(kScriptSitePrefix);

  /// 关注 id 形如 js:acfun_123；直播源的 key 里也可能有下划线，只按前缀判断
  static bool isScriptFollowId(String id) => id.startsWith(kScriptSitePrefix);

  /// 新平台账号（斗鱼、虎牙、Twitch、Kick、YouTube），不发给官方版
  static const Set<String> extSettingKeys = {
    LocalStorageService.kDouyuCookie,
    LocalStorageService.kDouyuLtp0,
    LocalStorageService.kDouyuPassportDid,
    LocalStorageService.kHuyaCookie,
    LocalStorageService.kTwitchToken,
    LocalStorageService.kTwitchLogin,
    LocalStorageService.kTwitchDisplayName,
    LocalStorageService.kKickToken,
    LocalStorageService.kKickUserName,
    LocalStorageService.kYouTubeClientId,
    LocalStorageService.kYouTubeClientSecret,
    LocalStorageService.kYouTubeOAuthToken,
    LocalStorageService.kYouTubeOAuthChannel,
    LocalStorageService.kYouTubeCookie,
    LocalStorageService.kYouTubeCookieChannel,
  };

  /// 同步“其他平台账号”时恢复的设置（哔哩哔哩的单独一项）
  static const Set<String> accountSettingKeys = {
    ...extSettingKeys,
    LocalStorageService.kDouyinCookie,
  };

  static List<FollowUser> upstreamFollows(Iterable<FollowUser> follows) =>
      follows.where((e) => isUpstreamSite(e.siteId)).toList();

  /// 备份的 ext：自带的新平台。不含直播源平台，它们另放在
  /// [SyncBackupFormat.scriptsKey]
  static List<FollowUser> extFollows(Iterable<FollowUser> follows) => follows
      .where((e) => !isUpstreamSite(e.siteId) && !isScriptSite(e.siteId))
      .toList();

  /// 直播源平台的关注
  static List<FollowUser> scriptFollows(Iterable<FollowUser> follows) =>
      follows.where((e) => isScriptSite(e.siteId)).toList();

  static List<History> upstreamHistories(Iterable<History> histories) =>
      histories.where((e) => isUpstreamSite(e.siteId)).toList();

  /// 规则同 [extFollows]
  static List<History> extHistories(Iterable<History> histories) => histories
      .where((e) => !isUpstreamSite(e.siteId) && !isScriptSite(e.siteId))
      .toList();

  /// 直播源平台的历史
  static List<History> scriptHistories(Iterable<History> histories) =>
      histories.where((e) => isScriptSite(e.siteId)).toList();

  /// 关注的 id 形如 siteId_roomId
  static bool isUpstreamFollowId(String id) {
    var index = id.indexOf('_');
    return index > 0 && isUpstreamSite(id.substring(0, index));
  }

  /// 对方能接收的平台：官方版（[peerExtSites] 为空）只有官方平台，
  /// 本版本还有它在 /info 中声明的新平台
  static bool peerSupportsSite(String siteId, Iterable<String> peerExtSites) {
    if (isUpstreamSite(siteId)) {
      return true;
    }
    if (isScriptSite(siteId)) {
      return peerSupportsScripts(peerExtSites);
    }
    return peerExtSites.contains(siteId);
  }

  /// 对方是否支持直播源平台
  static bool peerSupportsScripts(Iterable<String> peerExtSites) =>
      peerExtSites.contains(kScriptSitesWildcard);

  /// 关注 id（siteId_roomId）对应的平台对方是否支持
  static bool peerSupportsFollowId(String id, Iterable<String> peerExtSites) {
    if (isScriptFollowId(id)) {
      return peerSupportsScripts(peerExtSites);
    }
    var index = id.indexOf('_');
    return index > 0 && peerSupportsSite(id.substring(0, index), peerExtSites);
  }

  /// 本机 /info 声明的扩展平台：自带的新平台；[scripts] 为 true 时
  /// 加上 [kScriptSitesWildcard]（能显示直播源平台的关注时）
  static List<String> localExtSites(
    Iterable<String> siteIds, {
    bool scripts = false,
  }) =>
      [
        ...{...siteIds}.where((e) => !isUpstreamSite(e) && !isScriptSite(e)),
        if (scripts) kScriptSitesWildcard,
      ];

  static List<FollowUser> followsForPeer(
          Iterable<FollowUser> follows, Iterable<String> peerExtSites) =>
      follows.where((e) => peerSupportsSite(e.siteId, peerExtSites)).toList();

  static List<History> historiesForPeer(
          Iterable<History> histories, Iterable<String> peerExtSites) =>
      histories.where((e) => peerSupportsSite(e.siteId, peerExtSites)).toList();

  /// 标签中去掉对方不支持的平台的关注
  static List<FollowUserTag> tagsForPeer(
          Iterable<FollowUserTag> tags, Iterable<String> peerExtSites) =>
      tags
          .map((e) => e.copyWith(
                userId: e.userId
                    .where((id) => peerSupportsFollowId(id, peerExtSites))
                    .toList(),
              ))
          .toList();

  /// 标签中去掉新平台关注的 id
  static List<FollowUserTag> upstreamTags(Iterable<FollowUserTag> tags) => tags
      .map((e) => e.copyWith(
            userId: e.userId.where(isUpstreamFollowId).toList(),
          ))
      .toList();

  /// 备份 ext 里的完整标签：去掉直播源平台的关注（另放在 [scriptTagMembers]）
  static List<FollowUserTag> extTags(Iterable<FollowUserTag> tags) => tags
      .map((e) => e.copyWith(
            userId: e.userId.where((id) => !isScriptFollowId(id)).toList(),
          ))
      .toList();

  /// 各标签里直播源平台的关注：标签 id → 关注 id
  static Map<String, List<String>> scriptTagMembers(
      Iterable<FollowUserTag> tags) {
    var result = <String, List<String>>{};
    for (var tag in tags) {
      var ids = tag.userId.where(isScriptFollowId).toList();
      if (ids.isNotEmpty) {
        result[tag.id] = ids;
      }
    }
    return result;
  }

  /// 覆盖时是否清掉本地这个平台的数据：
  /// 来自官方版（[includeExt] 为 false）时只清官方平台；
  /// 来自还不支持直播源的本版本旧版（[includeScripts] 为 false）时保留直播源平台
  static bool shouldClearSite(
    String siteId, {
    required bool includeExt,
    bool includeScripts = true,
  }) {
    if (isUpstreamSite(siteId)) {
      return true;
    }
    if (!includeExt) {
      return false;
    }
    return includeScripts || !isScriptSite(siteId);
  }

  /// 覆盖本地关注前清空：来自官方版（[includeExt] 为 false）时保留新平台的关注，
  /// 来自不支持直播源的旧版（[includeScripts] 为 false）时保留直播源平台的关注
  static Future<void> clearFollows({
    required bool includeExt,
    bool includeScripts = true,
  }) async {
    var box = DBService.instance.followBox;
    if (includeExt && includeScripts) {
      await box.clear();
      return;
    }
    var keys = box.values
        .where((e) => shouldClearSite(e.siteId,
            includeExt: includeExt, includeScripts: includeScripts))
        .map((e) => e.id)
        .toList();
    await box.deleteAll(keys);
  }

  /// 覆盖本地历史前清空，规则同 [clearFollows]
  static Future<void> clearHistories({
    required bool includeExt,
    bool includeScripts = true,
  }) async {
    var box = DBService.instance.historyBox;
    if (includeExt && includeScripts) {
      await box.clear();
      return;
    }
    var keys = box.values
        .where((e) => shouldClearSite(e.siteId,
            includeExt: includeExt, includeScripts: includeScripts))
        .map((e) => e.id)
        .toList();
    await box.deleteAll(keys);
  }

  /// 记录各标签中新平台关注的 id，用于接收官方版标签后补回；
  /// [scriptsOnly] 只记录直播源平台的（接收不支持直播源的旧版标签时）
  static Map<String, List<String>> snapshotExtTagMembers({
    bool scriptsOnly = false,
  }) {
    var result = <String, List<String>>{};
    for (var tag in DBService.instance.tagBox.values) {
      var ids = tag.userId
          .where(
              (e) => scriptsOnly ? isScriptFollowId(e) : !isUpstreamFollowId(e))
          .toList();
      if (ids.isNotEmpty) {
        result[tag.id] = ids;
      }
    }
    return result;
  }

  static Future<void> restoreExtTagMembers(
      Map<String, List<String>> snapshot) async {
    var box = DBService.instance.tagBox;
    for (var entry in snapshot.entries) {
      var tag = box.get(entry.key);
      if (tag == null) {
        continue;
      }
      var ids = [...tag.userId];
      for (var id in entry.value) {
        if (!ids.contains(id)) {
          ids.add(id);
        }
      }
      await box.put(tag.id, tag.copyWith(userId: ids));
    }
  }

  // ---------------------------------------------------------------------
  // 设置（电视的键表）
  // ---------------------------------------------------------------------

  static bool _isBool(Object? value) => value is bool;

  static bool Function(Object?) _oneOf(Set<num> values) =>
      (value) => value is num && values.contains(value);

  /// 手机的设置里电视接收的项：键名、含义都和电视一样，值也在电视的选项里
  /// （不在时不收，保留电视原来的）。没列出的（弹幕大小、描边、显示区域、兼容模式等
  /// 手机和电视取值不同的，以及电视没有的）一律不收。
  /// 电视以后新加和手机同名的设置时加在这里
  static final Map<String, bool Function(Object?)> tvSettingRules = {
    LocalStorageService.kDanmuEnable: _isBool,
    LocalStorageService.kHardwareDecode: _isBool,
    LocalStorageService.kPlayWithLogin: _isBool,
    LocalStorageService.kAutoUpdateFollowEnable: _isBool,
    LocalStorageService.kQualityLevel: _oneOf({0, 1, 2}),
    LocalStorageService.kPlayerScaleMode: _oneOf({0, 1, 2, 3, 4}),
    LocalStorageService.kDanmuSpeed:
        _oneOf({18.0, 14.0, 12.0, 10.0, 8.0, 6.0, 4.0}),
    LocalStorageService.kDanmuOpacity:
        _oneOf({0.1, 0.2, 0.3, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9, 1.0}),
    LocalStorageService.kUpdateFollowDuration:
        _oneOf({5, 10, 15, 20, 25, 30, 60}),
    LocalStorageService.kUpdateFollowThreadCount:
        _oneOf({1, 2, 3, 4, 6, 8, 10, 12}),
    // 被屏蔽的人发的 SC 和礼物也不显示
    ChatUsersService.kHidePaid: _isBool,
  };

  /// [tvSettingRules] 里在备份 ext 部分的项（官方版没有的）
  static const Set<String> tvExtSettingKeys = {
    LocalStorageService.kPlayWithLogin,
    ChatUsersService.kHidePaid,
  };

  /// 电视收不收这一项设置（[syncAccounts]：同步“其他平台账号”时收账号）
  static bool acceptsSetting(
    String key,
    Object? value, {
    bool syncAccounts = false,
  }) {
    if (accountSettingKeys.contains(key)) {
      return syncAccounts && value is String;
    }
    var rule = tvSettingRules[key];
    return rule != null && rule(value);
  }

  /// 恢复后的完整设置：本机的设置全部留着，只把备份里电视接收的项（[acceptsSetting]）
  /// 换成备份的值。账号只在备份里有值时才用（一台设备没登录，不让这台退出登录）
  static Map<String, dynamic> mergeRestoredSettings(
    Map local,
    Map<String, dynamic> main,
    Map<String, dynamic>? ext, {
    bool syncAccounts = true,
  }) {
    var result = <String, dynamic>{
      for (var entry in local.entries) entry.key.toString(): entry.value,
    };
    for (var source in [main, if (ext != null) ext]) {
      source.forEach((key, value) {
        if (!acceptsSetting(key, value, syncAccounts: syncAccounts)) {
          return;
        }
        if (accountSettingKeys.contains(key) && value == "") {
          return;
        }
        result[key] = value;
      });
    }
    return result;
  }

  /// 写入恢复的设置（只增改，不删本机的项）。账号用这台设备的密钥加密后再写。
  /// 返回账号有没有变（变了要调用各账号服务的 reload）
  static Future<bool> restoreSettings(
    Map<String, dynamic> main,
    Map<String, dynamic>? ext, {
    bool syncAccounts = true,
  }) async {
    var storage = LocalStorageService.instance;
    var local = storage.plainSettings();
    var merged = mergeRestoredSettings(
      local,
      main,
      ext,
      syncAccounts: syncAccounts,
    );
    var changed = <String, dynamic>{
      for (var entry in merged.entries)
        if (local[entry.key] != entry.value) entry.key: entry.value,
    };
    if (changed.isNotEmpty) {
      await storage.settingsBox
          .putAll(DeviceSecrets.instance.protectSettings(changed));
    }
    return changed.keys.any(accountSettingKeys.contains);
  }

  /// 电视上传设置文件：云端原有的设置原样留着，电视的设置一项也不写进去。
  /// 硬件解码、清晰度这类和设备有关，电视的值不该带到手机上；手机恢复时以存档里的设置为准，
  /// 存档缺的项会被当成默认值，所以云端还没有设置时也不写（返回 null，手机恢复时跳过设置）。
  /// 设置只从云端流向电视（见 [restoreSettings]）。账号不在这里（存档另行加密）
  static (Map<String, dynamic>?, Map<String, dynamic>?) settingsForUpload(
    Map<String, dynamic>? remoteMain,
    Map<String, dynamic>? remoteExt,
  ) =>
      (
        remoteMain == null ? null : {...remoteMain},
        remoteExt == null ? null : {...remoteExt},
      );
}
