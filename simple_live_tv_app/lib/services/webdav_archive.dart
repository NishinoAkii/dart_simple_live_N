import 'dart:convert';

import 'package:archive/archive.dart';
import 'package:flutter/foundation.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/douyin_account_service.dart';
import 'package:simple_live_tv_app/services/douyu_account_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/huya_account_service.dart';
import 'package:simple_live_tv_app/services/kick_account_service.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/sync_backup_format.dart';
import 'package:simple_live_tv_app/services/sync_compat.dart';
import 'package:simple_live_tv_app/services/sync_vault.dart';
import 'package:simple_live_tv_app/services/twitch_account_service.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';
import 'package:simple_live_tv_app/services/webdav_addresses.dart';
import 'package:simple_live_tv_app/services/webdav_auto_sync.dart';
import 'package:simple_live_tv_app/services/youtube_account_service.dart';

/// WebDAV 同步选项，手动恢复和自动同步共用，只在本机保存（和手机一样）
class WebDavSyncOptions {
  static const String follows = "follows";
  static const String histories = "histories";
  static const String blockWord = "blockWord";
  static const String bilibiliAccount = "bilibiliAccount";
  static const String platformAccounts = "platformAccounts";
  static const String liveSources = "liveSources";

  static Set<String> get _off => LocalStorageService.instance
      .getValue(LocalStorageService.kWebDAVSyncOff, "")
      .split(",")
      .where((e) => e.isNotEmpty)
      .toSet();

  static bool isOn(String name) => !_off.contains(name);

  static void set(String name, bool on) {
    var off = _off;
    if (on) {
      off.remove(name);
    } else {
      off.add(name);
    }
    LocalStorageService.instance
        .setValue(LocalStorageService.kWebDAVSyncOff, off.join(","));
  }

  /// 自动同步时要不要也同步设置（电视收的只有电视也有的几项，见 SyncCompat）。
  /// 默认不同步；手动恢复不看这一项
  static bool get autoSettings => LocalStorageService.instance
      .getValue(LocalStorageService.kWebDAVAutoSyncSettings, false);
}

/// 上传前从云端读到的存档。电视的数据比手机少（设置只有几项、不认识的账号），
/// 上传时以它为底：电视没有的、不认识的原样留着，手机恢复时不会丢
class WebDavRemoteBase {
  final SyncBackupFormat backup;

  /// 云端存档里的账号（加密的解开了，旧存档里明文的也算）
  final Map<String, dynamic> accounts;

  /// 云端存档里用过的 WebDAV 地址（解开的），没有或解不开时为 null
  final String? addresses;

  /// 云端加密的账号解开了（或者没有加密的账号）。解不开时 [accounts] 里没有那部分
  final bool accountsReadable;

  const WebDavRemoteBase(
    this.backup, {
    this.accounts = const {},
    this.addresses,
    this.accountsReadable = true,
  });

  /// 读出云端存档里的账号和地址表；解不开时只有电视自己的
  static Future<WebDavRemoteBase> open(
    SyncBackupFormat backup, {
    required String user,
    required String password,
  }) async {
    const settingsFile = SyncBackupFormat.settingsFile;
    var context = SyncVault.webDavContext(backup.dataTime ?? 0);
    var accounts = <String, dynamic>{};
    // 官方版和旧版的存档里账号是明文
    for (var source in [
      backup.main(settingsFile),
      backup.extMap(settingsFile, 'settings'),
    ]) {
      if (source is Map) {
        accounts.addAll(SyncVault.split(source).$2);
      }
    }
    var bili = backup.main(SyncBackupFormat.bilibiliAccountFile);
    if (bili is Map && (bili['cookie'] ?? '').toString().isNotEmpty) {
      accounts[LocalStorageService.kBilibiliCookie] = bili['cookie'].toString();
    }
    var vault = backup.extraMap(settingsFile, SyncVault.extraKey);
    var readable = true;
    if (vault != null) {
      var opened = await SyncVault.open(
        vault,
        user: user,
        password: password,
        context: context,
      );
      if (opened == null) {
        readable = false;
        Log.w("云端存档里的账号解不开，上传时只带本机的账号");
      } else {
        accounts.addAll(opened);
      }
    }
    var addresses = await SyncVault.openAddresses(
      backup.extraMap(settingsFile, SyncVault.addressesKey),
      user: user,
      password: password,
      context: context,
    );
    return WebDavRemoteBase(
      backup,
      accounts: accounts,
      addresses: addresses,
      accountsReadable: readable,
    );
  }
}

/// WebDAV 备份的打包和恢复（照手机的 webdav_archive.dart，格式完全一样）
class WebDavArchive {
  // 备份所有数据
  //
  // 每个文件的 data 只含官方版支持的内容（官方版可直接恢复），
  // 本版本的补充内容放在同一文件的 ext 中，官方版会忽略。
  //
  // 账号加密后放进设置文件的 vault，明文部分里没有账号和 WebDAV 密码（见 SyncVault）；
  // [key] 为空（WebDAV 没有密码）时不放账号。
  //
  // 电视和手机的不同：[remote] 是上传前读到的云端存档。设置以它为底，只换电视也有的几项；
  // 账号、直播源、界面翻译、用过的地址和电视的合并；不认识的附加项原样带回去。
  // 没有云端存档时用上次恢复时记下的附加项
  static List<int> build(
    int dataTime, {
    SyncVaultKey? key,
    WebDavRemoteBase? remote,
  }) {
    final archive = Archive();
    var base = remote?.backup;
    var kept = base != null ? unknownExtras(base) : savedUnknownExtras();
    void write(String name, Map<String, dynamic> content) {
      // 本版本不认识的附加项原样带回去；本版本自己写的同名项为准
      if (kept[name] case Map extras) {
        content = {...Map<String, dynamic>.from(extras), ...content};
      }
      var bytes = utf8.encode(jsonEncode(content));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    }

    // 本机关掉同步的分类（[WebDavSyncOptions]）：云端存档里有这一份就原样留着，
    // 不拿电视的盖掉别的设备同步的内容（同手机）。云端存档来自官方版或旧版
    // （没有直播源一项，格式不全）时不用它
    const settingsFile = SyncBackupFormat.settingsFile;
    var keep = base?.extraMap(settingsFile, SyncBackupFormat.liveSourcesKey) !=
            null
        ? base
        : null;
    bool keepCloud(String option) =>
        keep != null && !WebDavSyncOptions.isOn(option);
    Map<String, dynamic>? cloudFile(String option, String name) =>
        keepCloud(option) && keep!.has(name)
            ? Map<String, dynamic>.from(keep.files[name] as Map)
            : null;

    // 直播源平台（js:xxx）的数据都放在 scripts 里，不放进 ext：
    // 还不支持直播源的本版本旧版读 ext 时遇到不认识的平台会出错
    // follows
    var follows = DBService.instance.getFollowList();
    write(
      SyncBackupFormat.followsFile,
      cloudFile(WebDavSyncOptions.follows, SyncBackupFormat.followsFile) ??
          SyncBackupFormat.pack(
            SyncCompat.upstreamFollows(follows).map((e) => e.toJson()).toList(),
            SyncCompat.extFollows(follows).map((e) => e.toJson()).toList(),
            {
              SyncBackupFormat.scriptsKey: SyncCompat.scriptFollows(follows)
                  .map((e) => e.toJson())
                  .toList(),
              if (FollowMetaService.maybe case var meta?)
                SyncBackupFormat.followMetaKey: meta.exportSync(),
            },
          ),
    );
    // 用户自定义标签：data 去掉新平台关注，ext 为完整标签（直播源平台的关注除外）
    var tags = DBService.instance.getFollowTagList();
    write(
      SyncBackupFormat.tagsFile,
      cloudFile(WebDavSyncOptions.follows, SyncBackupFormat.tagsFile) ??
          SyncBackupFormat.pack(
            SyncCompat.upstreamTags(tags).map((e) => e.toJson()).toList(),
            SyncCompat.extTags(tags).map((e) => e.toJson()).toList(),
            {
              SyncBackupFormat.scriptsKey: SyncCompat.scriptTagMembers(tags),
            },
          ),
    );
    // histories
    var histories = DBService.instance.getHistores();
    write(
      SyncBackupFormat.historiesFile,
      cloudFile(WebDavSyncOptions.histories, SyncBackupFormat.historiesFile) ??
          SyncBackupFormat.pack(
            SyncCompat.upstreamHistories(histories)
                .map((e) => e.toJson())
                .toList(),
            SyncCompat.extHistories(histories).map((e) => e.toJson()).toList(),
            {
              SyncBackupFormat.scriptsKey: SyncCompat.scriptHistories(histories)
                  .map((e) => e.toJson())
                  .toList(),
              if (WatchTimeService.maybeInstance case var watchTime?)
                SyncBackupFormat.watchTimeKey: watchTime.exportSync(),
            },
          ),
    );
    // blocked_word：data 是关键词；ext 是本版本的永久屏蔽的人和备注，官方版和旧版只读 data
    var chatUsers = ChatUsersService.maybeInstance?.exportSync();
    var blocked = cloudFile(
      WebDavSyncOptions.blockWord,
      SyncBackupFormat.blockedWordFile,
    );
    if (blocked != null && chatUsers != null) {
      // 关键词和永久屏蔽的人用云端的；备注不归这一项管，用电视的
      var people = blocked[SyncBackupFormat.extKey];
      var blocks = people is Map ? people[ChatUsersService.kBlocks] : null;
      blocked[SyncBackupFormat.extKey] = <String, dynamic>{
        for (var entry in chatUsers.entries)
          if (entry.key != ChatUsersService.kBlocks) entry.key: entry.value,
        if (blocks is List) ChatUsersService.kBlocks: blocks,
      };
    }
    write(
      SyncBackupFormat.blockedWordFile,
      blocked ??
          SyncBackupFormat.pack(
            AppSettingsController.instance.shieldList.toList(),
            chatUsers,
          ),
    );
    // settings：data 为官方版设置，ext 为本版本专用设置，liveSourceSync 为直播源的订阅与
    // 已安装的源，vault 为加密的账号，webdavAddresses 为加密的用过的 WebDAV 地址
    var all = LocalStorageService.instance.plainSettings();
    var (_, localAccounts) = SyncVault.split(all);
    var bilibili = BiliBiliAccountService.instance.cookie;
    if (bilibili.isNotEmpty) {
      localAccounts[LocalStorageService.kBilibiliCookie] = bilibili;
    }
    // 云端的设置（手机的）原样留着，电视的设置不写进去；账号不写明文
    Map<String, dynamic>? plain(Object? source) =>
        source is Map ? SyncVault.split(source).$1 : null;
    var (main, ext) = SyncCompat.settingsForUpload(
      plain(base?.main(settingsFile)),
      plain(base?.extMap(settingsFile, 'settings')),
    );
    // 电视没登录、不认识的账号留着云端的
    var accounts = <String, dynamic>{...?remote?.accounts, ...localAccounts};
    if (keep != null && remote!.accountsReadable) {
      accounts = keepCloudAccounts(
        accounts,
        remote.accounts,
        syncAccounts: !keepCloud(WebDavSyncOptions.platformAccounts),
        syncBilibili: !keepCloud(WebDavSyncOptions.bilibiliAccount),
      );
    }
    // 直播源关掉同步时云端的原样留着
    var liveSources = keepCloud(WebDavSyncOptions.liveSources)
        ? keep!.extraMap(settingsFile, SyncBackupFormat.liveSourcesKey)!
        : LiveSourceSyncData.merge(
            switch (base?.liveSources(settingsFile)) {
              Map<String, dynamic> data => LiveSourceSyncData.fromJson(data),
              _ => null,
            },
            LiveSourceService.maybeInstance == null
                ? const LiveSourceSyncData()
                : LiveSourceSyncData.fromJson(
                    LiveSourceService.instance.exportSyncData()),
          ).toJson();
    var languages = <String, dynamic>{
      ...?base?.extraMap(settingsFile, SyncBackupFormat.languagesKey),
      ...I18n.exportSync(),
    };
    var addressBook = WebDavAddressBook.mergeRaw(
      all[WebDavAddressBook.kKey],
      remote?.addresses,
    );
    write(
      settingsFile,
      SyncBackupFormat.pack(
        main,
        ext,
        {
          // 含直播源平台的完整平台排序：电视不改，云端的原样留着
          SyncBackupFormat.scriptsKey:
              base?.extraMap(settingsFile, SyncBackupFormat.scriptsKey) ??
                  <String, dynamic>{},
          SyncBackupFormat.liveSourcesKey: liveSources,
          SyncBackupFormat.dataTimeKey: dataTime,
          if (languages.isNotEmpty) SyncBackupFormat.languagesKey: languages,
          // 云端还没有设置（main 为 null）时账号不写：手机恢复时会把解开的账号当成整份
          // 设置，其余设置被清回默认。等手机传过设置以后再带上。地址表放在 ext 里，
          // 没有 ext 时两边都不读，照常写
          if (key != null && main != null)
            SyncVault.extraKey: SyncVault.seal(
              accounts,
              key,
              SyncVault.webDavContext(dataTime),
            ),
          if (SyncVault.sealAddresses(
            {WebDavAddressBook.kKey: addressBook},
            key,
            SyncVault.webDavContext(dataTime),
          )
              case var addresses?)
            SyncVault.addressesKey: addresses,
        },
      ),
    );
    return ZipEncoder().encode(archive);
  }

  /// 上传时关掉的账号分类用云端的（同手机）：[syncBilibili] 为 false 时哔哩哔哩账号、
  /// [syncAccounts] 为 false 时其他平台账号取云端的值，云端没有就不写
  @visibleForTesting
  static Map<String, dynamic> keepCloudAccounts(
    Map<String, dynamic> accounts,
    Map<String, dynamic>? cloudAccounts, {
    required bool syncAccounts,
    required bool syncBilibili,
  }) {
    if (cloudAccounts == null) {
      return accounts;
    }
    bool fromCloud(String key) => key == LocalStorageService.kBilibiliCookie
        ? !syncBilibili
        : !syncAccounts;
    return {
      for (var entry in accounts.entries)
        if (!fromCloud(entry.key)) entry.key: entry.value,
      for (var entry in cloudAccounts.entries)
        if (fromCloud(entry.key) && entry.value != null && entry.value != "")
          entry.key: entry.value,
    };
  }

  /// 本版本写进备份的文件，和每个文件里本版本自己读写的键（和手机一样）
  static const Set<String> _ownFiles = {
    SyncBackupFormat.followsFile,
    SyncBackupFormat.tagsFile,
    SyncBackupFormat.historiesFile,
    SyncBackupFormat.blockedWordFile,
    SyncBackupFormat.settingsFile,
  };
  static const Set<String> _knownKeys = {
    "data",
    SyncBackupFormat.extKey,
    SyncBackupFormat.liveSourcesKey,
    SyncBackupFormat.liveSourcesKeyR14,
    SyncBackupFormat.scriptsKey,
    SyncBackupFormat.dataTimeKey,
    SyncBackupFormat.languagesKey,
    SyncVault.extraKey,
  };

  /// 备份里本版本不认识的附加项（文件名 → 键 → 原样的值），比如别的版本加的数据。
  /// 恢复时记下，打包时原样写回去：经过这台设备上传，别的设备的这部分数据也不会丢
  static Map<String, Map<String, dynamic>> unknownExtras(
      SyncBackupFormat backup) {
    var result = <String, Map<String, dynamic>>{};
    for (var name in _ownFiles) {
      var file = backup.files[name];
      if (file is! Map) {
        continue;
      }
      var extras = <String, dynamic>{
        for (var e in file.entries)
          if (!_knownKeys.contains(e.key)) e.key.toString(): e.value,
      };
      if (extras.isNotEmpty) {
        result[name] = extras;
      }
    }
    return result;
  }

  static Map<String, dynamic> savedUnknownExtras() {
    String raw = LocalStorageService.instance
        .getValue(LocalStorageService.kWebDAVPassThrough, "");
    if (raw.isEmpty) {
      return const {};
    }
    try {
      var value = jsonDecode(raw);
      return value is Map ? Map<String, dynamic>.from(value) : const {};
    } catch (_) {
      return const {};
    }
  }

  /// 恢复备份，兼容官方版、早期单独扩展文件与同文件 ext 三种格式。
  ///
  /// [auto] 是自动同步：屏蔽词以云端为准；观看记录按 [baseTime]（上次和云端对齐的时间）
  /// 合并，看过的不丢，别的设备删掉的也删掉；账号不因为别的设备没登录而退出；
  /// 设置默认不动，见 [WebDavSyncOptions.autoSettings]。
  ///
  /// 设置只收电视认识、也适合电视的几项（SyncCompat 的电视键表），本机别的设置不删。
  ///
  /// 加密的账号用 [vaultUser]、[vaultPassword]（本机的 WebDAV 账号密码）解开；
  /// 解不开时保留本机登录，并通过 [onWarning] 提示。
  ///
  /// 返回本机有没有云端没有的观看记录（自动同步时还要传上去）。
  static Future<bool> restore(
    SyncBackupFormat source, {
    bool auto = false,
    int baseTime = 0,
    String vaultUser = "",
    String vaultPassword = "",
    void Function(String message)? onWarning,
  }) async {
    // 先放回加密的账号，后面和明文的旧存档一样恢复
    var (backup, opened) = await SyncVault.openBackup(
      source,
      user: vaultUser,
      password: vaultPassword,
      localSettings: LocalStorageService.instance.plainSettings(),
    );
    if (!opened) {
      Log.w(SyncVault.openFailedText);
      onWarning?.call(SyncVault.openFailedText);
    }
    var unknown = unknownExtras(backup);
    await LocalStorageService.instance.setValue(
      LocalStorageService.kWebDAVPassThrough,
      unknown.isEmpty ? "" : jsonEncode(unknown),
    );
    const followsFile = SyncBackupFormat.followsFile;
    const tagsFile = SyncBackupFormat.tagsFile;
    const historiesFile = SyncBackupFormat.historiesFile;
    const blockedWordFile = SyncBackupFormat.blockedWordFile;
    const bilibiliAccountFile = SyncBackupFormat.bilibiliAccountFile;
    const settingsFile = SyncBackupFormat.settingsFile;
    var syncFollows = WebDavSyncOptions.isOn(WebDavSyncOptions.follows);

    var keptLocal = false;
    var errors = <String>[];
    Future<void> step(String label, Future<void> Function() action) async {
      try {
        await action();
        Log.i('已同步$label');
      } catch (e, stackTrace) {
        Log.e('同步$label失败：$e', stackTrace);
        errors.add(label);
      }
    }

    // 备份来自支持直播源的版本时才有直播源一项；
    // 来自旧版时保留本地直播源平台（js:xxx）的关注
    var liveSources = backup.liveSources(settingsFile);
    // 导入的界面翻译：本机没有的加上，不一样的换成云端的
    var languages = backup.extraMap(
      settingsFile,
      SyncBackupFormat.languagesKey,
    );
    if (languages != null) {
      await step('界面翻译'.t, () => I18n.restoreSync(languages));
    }
    var includeScripts = liveSources != null;
    if (syncFollows && backup.has(followsFile)) {
      await step('关注列表'.t, () async {
        var ext = backup.extList(followsFile, 'follows');
        // 直播源平台的关注在 scripts 里（旧版本的备份在 ext 里，两种都认）
        var scripts =
            backup.extraList(followsFile, SyncBackupFormat.scriptsKey);
        // 先解析再清空：备份有问题时本地的关注还在
        var users = [
          ...backup.mainList(followsFile),
          ...?ext,
          ...?scripts,
        ].map((item) => FollowUser.fromJson(item)).toList();
        // 没有 ext（来自官方版）时保留本地新平台的关注
        await SyncCompat.clearFollows(
          includeExt: ext != null,
          includeScripts: includeScripts,
        );
        for (var user in users) {
          await DBService.instance.followBox.put(user.id, user);
        }
        // 官方版传的存档没有新平台和直播源的关注，本机留着的要再传回云端
        if (auto &&
            DBService.instance.followBox.values.any(
              (e) => !SyncCompat.shouldClearSite(
                e.siteId,
                includeExt: ext != null,
                includeScripts: includeScripts,
              ),
            )) {
          keptLocal = true;
        }
        // 备注、置顶、手动顺序和特别关注：和本机的合并，每个字段以后写的为准
        if (FollowMetaService.maybe case var meta?) {
          var merged = await meta.importSync(
            backup.extraMap(followsFile, SyncBackupFormat.followMetaKey),
          );
          keptLocal = keptLocal || (auto && merged.localKept);
        }
      });
    }
    if (syncFollows && backup.has(tagsFile)) {
      // 标签功能和关注具有依赖关系，必须同时同步
      await step('标签'.t, () async {
        var ext = backup.extList(tagsFile, 'tags');
        var extMembers = ext == null
            ? SyncCompat.snapshotExtTagMembers()
            : includeScripts
                ? <String, List<String>>{}
                : SyncCompat.snapshotExtTagMembers(scriptsOnly: true);
        await DBService.instance.tagBox.clear();
        for (var item in ext ?? backup.mainList(tagsFile)) {
          var tag = FollowUserTag.fromJson(item);
          await DBService.instance.tagBox.put(tag.id, tag);
        }
        await SyncCompat.restoreExtTagMembers(extMembers);
        var scripts = backup.extraMap(tagsFile, SyncBackupFormat.scriptsKey);
        if (scripts != null) {
          await SyncCompat.restoreExtTagMembers({
            for (var entry in scripts.entries)
              if (entry.value is List)
                entry.key: [for (var id in entry.value as List) id.toString()],
          });
        }
      });
    }
    if (syncFollows) {
      EventBus.instance.emit(Constant.kUpdateFollow, 0);
    }
    if (WebDavSyncOptions.isOn(WebDavSyncOptions.histories) &&
        backup.has(historiesFile)) {
      await step('观看记录'.t, () async {
        var ext = backup.extList(historiesFile, 'histories');
        var items = [
          ...backup.mainList(historiesFile),
          ...?ext,
          ...?backup.extraList(historiesFile, SyncBackupFormat.scriptsKey),
        ].map((item) => History.fromJson(item)).toList();
        // 直播间观看时长：和本机的合并（并集）
        var watchTime = WatchTimeService.maybeInstance;
        if (watchTime != null) {
          var merged = await watchTime.importSync(
            backup.extraMap(historiesFile, SyncBackupFormat.watchTimeKey),
            quiet: true,
          );
          keptLocal = keptLocal || (auto && merged.localKept);
        }
        if (auto) {
          var merged = await _mergeHistories(
            items,
            baseTime: baseTime,
            includeExt: ext != null,
            includeScripts: includeScripts,
          );
          keptLocal = keptLocal || merged;
          return;
        }
        for (var history in items) {
          var old = DBService.instance.historyBox.get(history.id);
          // 如果本地的更新时间比较新，就不更新
          if (old != null && old.updateTime.isAfter(history.updateTime)) {
            continue;
          }
          await DBService.instance.addOrUpdateHistory(history);
        }
      });
      EventBus.instance.emit(Constant.kUpdateHistory, 0);
    }
    if (WebDavSyncOptions.isOn(WebDavSyncOptions.blockWord) &&
        backup.has(blockedWordFile)) {
      await step('屏蔽词'.t, () async {
        var words = backup
            .mainList(blockedWordFile)
            .map((keyword) => keyword.toString().trim())
            .where((e) => e.isNotEmpty)
            .toSet();
        var settings = AppSettingsController.instance;
        for (var word in words) {
          if (!settings.shieldList.contains(word)) {
            settings.addShieldList(word);
          }
        }
        // 自动同步时以云端为准
        if (auto) {
          for (var word in settings.shieldList
              .where((e) => !words.contains(e))
              .toList()) {
            settings.removeShieldList(word);
          }
        }
      });
    }
    // 屏蔽的人（永久的）和备注，在 blocked_word 的 ext 里；旧版和官方版的备份没有
    var people = backup.extMap(blockedWordFile, 'chatUsers');
    var users = ChatUsersService.maybeInstance;
    if (people != null && users != null) {
      await step('屏蔽的人和备注'.t, () async {
        users.importSync(
          people,
          replace: auto,
          includeBlocks: WebDavSyncOptions.isOn(WebDavSyncOptions.blockWord),
        );
      });
    }
    if (WebDavSyncOptions.isOn(WebDavSyncOptions.bilibiliAccount) &&
        backup.main(bilibiliAccountFile) is Map) {
      await step('哔哩哔哩账号'.t, () async {
        var account = backup.main(bilibiliAccountFile) as Map;
        var cookie = (account['cookie'] ?? '').toString();
        var service = BiliBiliAccountService.instance;
        // 别的设备没登录不等于这台要退出；账号没变时也不用再读一次账号信息
        if (cookie.isEmpty || cookie == service.cookie) {
          return;
        }
        service.setCookie(cookie);
        await service.loadUserInfo();
      });
    }
    if (backup.main(settingsFile) is Map) {
      await step('设置'.t, () async {
        var main = Map<String, dynamic>.from(backup.main(settingsFile));
        var ext = backup.extMap(settingsFile, 'settings');
        var scripts =
            backup.extraMap(settingsFile, SyncBackupFormat.scriptsKey);
        if (ext != null && scripts != null) {
          ext = {...ext, ...scripts};
        }
        var addresses = ext?[WebDavAddressBook.kKey];
        if (auto && !WebDavSyncOptions.autoSettings) {
          // 自动同步默认只收账号（云端有值时），设置不动
          main = onlyAccounts(main);
          ext = ext == null ? null : onlyAccounts(ext);
        }
        var accountsChanged = await SyncCompat.restoreSettings(
          main,
          ext,
          syncAccounts:
              WebDavSyncOptions.isOn(WebDavSyncOptions.platformAccounts),
        );
        // 用过的 WebDAV 地址：和本机的合并，不按“同步设置”
        await _mergeAddressBook(addresses);
        if (accountsChanged) {
          reloadAccounts();
        }
      });
    }
    // 直播源在后台处理：本机没有的订阅和源列为待确认，完成后另外提示
    if (WebDavSyncOptions.isOn(WebDavSyncOptions.liveSources) &&
        liveSources != null &&
        LiveSourceService.registered &&
        !LiveSourceSyncData.fromJson(liveSources).isEmpty) {
      LiveSourceService.instance.restoreSyncDataInBackground(liveSources);
    }
    if (errors.isNotEmpty) {
      throw "其中{errors}没能恢复".tf({"errors": errors.join("、".t)});
    }
    return keptLocal;
  }

  /// 设置里只留账号（自动同步不同步设置时）
  static Map<String, dynamic> onlyAccounts(Map<String, dynamic> settings) => {
        for (var entry in settings.entries)
          if (SyncCompat.accountSettingKeys.contains(entry.key))
            entry.key: entry.value,
      };

  static Future<void> _mergeAddressBook(Object? remote) async {
    if (remote == null) {
      return;
    }
    var storage = LocalStorageService.instance;
    const key = WebDavAddressBook.kKey;
    var local = storage.getValue(key, "");
    var merged =
        WebDavAddressBook.mergeRaw(local.isEmpty ? null : local, remote);
    if (merged != null && merged != local) {
      await storage.setValue(key, merged);
    }
  }

  /// 恢复设置后重新读取各平台账号（哔哩哔哩的单独恢复）
  static void reloadAccounts() {
    DouyuAccountService.maybeInstance?.reload();
    HuyaAccountService.maybeInstance?.reload();
    DouyinAccountService.maybeInstance?.reload();
    TwitchAccountService.maybeInstance?.reload();
    KickAccountService.maybeInstance?.reload();
    YouTubeAccountService.maybeInstance?.reload();
  }

  static Future<bool> _mergeHistories(
    List<History> items, {
    required int baseTime,
    required bool includeExt,
    required bool includeScripts,
  }) async {
    var db = DBService.instance;
    // 备份来自官方版或旧版时，它不认识的平台不算“云端没有”，不动本机的
    var histories = mergeWebDavRecords<History>(
      db.historyBox.values.where(
        (e) => SyncCompat.shouldClearSite(
          e.siteId,
          includeExt: includeExt,
          includeScripts: includeScripts,
        ),
      ),
      items,
      id: (e) => e.id,
      time: (e) => e.updateTime,
      base: baseTime,
    );
    await db.historyBox.deleteAll(histories.delete);
    for (var history in histories.put) {
      await db.addOrUpdateHistory(history);
    }
    return histories.localKept;
  }
}
