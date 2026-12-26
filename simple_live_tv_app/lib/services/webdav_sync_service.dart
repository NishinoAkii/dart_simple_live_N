import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/sync/remote_sync/webdav/webdav_client.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/sync_backup_format.dart';
import 'package:simple_live_tv_app/services/sync_compat.dart';
import 'package:simple_live_tv_app/services/sync_vault.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';
import 'package:simple_live_tv_app/services/webdav_addresses.dart';
import 'package:simple_live_tv_app/services/webdav_archive.dart';
import 'package:simple_live_tv_app/services/webdav_auto_sync.dart';

/// WebDAV 同步（电视版，功能比手机少，存档格式和手机完全一样）：手动上传、恢复；
/// 打开自动同步时启动后比较时间戳，云端新就拉取、本机新就上传。
///
/// 电视常被直接断电或按主页键离开，收不到退出的通知，所以以启动时拉取为主；
/// 改动后过一会儿上传、切到后台时上传是补充，没传成的下次启动时补上。
///
/// 上传前先读云端的存档：电视的数据比手机少，以云端的为底，手机的设置、电视不认识的
/// 账号和附加项原样留着（见 [WebDavArchive.build]）
/// 要上传时发现云端已经有更新的存档（别的设备刚传过）：不覆盖，先拉取
class WebDavRemoteNewer implements Exception {
  @override
  String toString() => "云端有更新的存档，先同步云端的".t;
}

/// 云端有存档但读不出来：自动上传时不用电视的内容覆盖它
class WebDavRemoteUnreadable implements Exception {
  @override
  String toString() => "云端的备份打不开，没有自动上传".t;
}

class WebDavSyncService extends GetxService
    with WidgetsBindingObserver
    implements WebDavAutoSyncHost {
  static WebDavSyncService get instance => Get.find<WebDavSyncService>();
  static bool get registered => Get.isRegistered<WebDavSyncService>();

  /// 改动后过这么久上传，连续改动只传一次
  @visibleForTesting
  static Duration uploadDelay = const Duration(seconds: 30);

  /// 在后台待了这么久，回到前台时再比较一次
  @visibleForTesting
  static Duration resumeCheckAfter = const Duration(minutes: 5);

  /// 启动后等这么久再拉取（不和首页的请求抢网络）
  @visibleForTesting
  static Duration startDelay = const Duration(seconds: 3);

  /// 测试时不弹提示
  @visibleForTesting
  static void Function(String text) showToastText = _defaultToast;

  static void _defaultToast(String text) => SmartDialog.showToast(text);

  late final WebDavAutoSync _sync = WebDavAutoSync(this);
  final List<StreamSubscription> _subscriptions = [];

  /// 自动同步出的问题（连不上、没有覆盖），给同步页面显示；正常时为空
  final status = "".obs;

  /// WebDAV 设置变了（手机填写页改了地址、账号）时加一，页面据此刷新
  final configVersion = 0.obs;

  Future<void> _tail = Future.value();
  bool _ready = false;
  bool _checking = false;
  bool _changedDuringCheck = false;
  int _quietDepth = 0;
  DateTime? _backgroundAt;
  Timer? _uploadTimer;
  Future<void>? _pushing;

  LocalStorageService get _storage => LocalStorageService.instance;

  String get uri => _storage.getValue(LocalStorageService.kWebDAVUri, "");
  String get user => _davUser;

  /// 填过服务器地址
  bool get configured => uri.isNotEmpty;

  bool get enabled =>
      _storage.getValue(LocalStorageService.kWebDAVAutoSync, false) &&
      configured;

  @override
  void onInit() {
    super.onInit();
    status.value =
        _storage.getValue(LocalStorageService.kWebDAVAutoSyncStatus, "");
    _seedDataTime();
    // 开关关着时也记时间戳：关了一段时间再打开，这期间的改动也要算
    var db = DBService.instance;
    for (var stream in [
      db.followBox.watch(),
      db.tagBox.watch(),
      db.historyBox.watch(),
      _storage.shieldBox.watch(),
      if (ChatUsersService.maybeInstance case var users?) users.syncedChanges,
      if (FollowMetaService.maybe case var meta?) meta.changes,
    ]) {
      _subscriptions.add(stream.listen((_) => _touch()));
    }
    // 设置里只有账号、用过的地址（和打开了同步设置时电视的几项）算存档变化
    _subscriptions.add(_storage.settingsBox.watch().listen((event) {
      if (isSyncedSetting(
        event.key.toString(),
        syncSettings: WebDavSyncOptions.autoSettings,
      )) {
        _touch();
      }
    }));
    // 观看时长每 30 秒记一次，不算存档变化；看完一个直播间时另外上传
    if (WatchTimeService.maybeInstance case var watchTime?) {
      _subscriptions.add(
        watchTime.uploadRequests.listen((_) => unawaited(_uploadWatchTime())),
      );
    }
    WidgetsBinding.instance.addObserver(this);
    WidgetsBinding.instance.addPostFrameCallback((_) => onFirstFrame());
  }

  /// 这个设置变了，算不算本机存档变了
  static bool isSyncedSetting(String key, {required bool syncSettings}) {
    if (SyncCompat.accountSettingKeys.contains(key) ||
        key == LocalStorageService.kBilibiliCookie ||
        key == WebDavAddressBook.kKey) {
      return true;
    }
    return syncSettings && SyncCompat.tvSettingRules.containsKey(key);
  }

  @visibleForTesting
  void onFirstFrame() {
    // 第一帧之前的写入都是启动时程序自己做的，不算用户改了存档
    _ready = true;
    if (!enabled) {
      return;
    }
    _checking = true;
    Future.delayed(startDelay, () {
      unawaited(pullIfNewer(showToast: true));
    });
  }

  /// 第一次运行：用已有数据里最新的时间当时间戳。新装的设备是 0，打开自动同步时会拉取
  void _seedDataTime() {
    if (_storage.settingsBox.containsKey(LocalStorageService.kWebDAVDataTime)) {
      return;
    }
    var db = DBService.instance;
    var seed = [
      _storage.getValue(LocalStorageService.kWebDAVLastUploadTime, 0),
      _storage.getValue(LocalStorageService.kWebDAVLastRecoverTime, 0),
      for (var e in db.followBox.values) e.addTime.millisecondsSinceEpoch,
      for (var e in db.historyBox.values) e.updateTime.millisecondsSinceEpoch,
    ].fold<int>(0, math.max);
    dataTime = seed;
  }

  void _touch() {
    if (!_ready || _quietDepth > 0) {
      return;
    }
    if (_checking) {
      _changedDuringCheck = true;
      return;
    }
    dataTime = nextWebDavDataTime(
      dataTime,
      DateTime.now().millisecondsSinceEpoch,
    );
    if (enabled) {
      _uploadTimer?.cancel();
      _uploadTimer = Timer(
        uploadDelay,
        () => unawaited(pushIfNewer()),
      );
    }
  }

  /// 观看时长有新的：先和云端比一次（别的设备传过新的就先拉下来），再上传
  Future<void> _uploadWatchTime() async {
    if (!_ready || !enabled) {
      return;
    }
    try {
      await _enqueue(_pull);
    } catch (e) {
      Log.w("WebDAV 同步观看时长失败：$e");
      WatchTimeService.maybeInstance?.markPending();
      return;
    }
    _touch();
    await pushIfNewer();
  }

  /// 同步自己写入数据时不算本机有改动
  Future<T> _quietly<T>(Future<T> Function() action) async {
    _quietDepth++;
    try {
      return await action();
    } finally {
      // Hive 的变化事件是异步发出的，等它们发完
      await Future.delayed(Duration.zero);
      _quietDepth--;
    }
  }

  /// 同步操作一个接一个做：不能边恢复边上传
  Future<T> _enqueue<T>(Future<T> Function() task) {
    var result = _tail.then((_) => task());
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  // ---------------------------------------------------------------------
  // 账号和开关
  // ---------------------------------------------------------------------

  /// 保存服务器地址和账号（手机填写页送来的）。先连一下，连得上才保存；返回连没连上
  Future<bool> saveConfig(String address, String user, String password) async {
    var client = DAVClient(address.trim(), user, password);
    if (!await client.pingCompleter.future) {
      return false;
    }
    var old = uri;
    var changedServer = WebDavAddressBook.keyOf(old) !=
            WebDavAddressBook.keyOf(address) ||
        _davUser != user;
    // 填写服务器不算本机存档变了（否则电视会显得比云端新，把本机的关注传上去盖掉云端的）
    await _quietly(() async {
      await _storage.setValue(LocalStorageService.kWebDAVUri, address.trim());
      await _storage.setValue(LocalStorageService.kWebDAVUser, user);
      await _storage.setValue(LocalStorageService.kWebDAVPassword, password);
      await WebDavAddressBook.use(address);
    });
    if (changedServer) {
      // 换了服务器或账号：上次对齐的时间不算数了。本机时间戳也清零：
      // 云端有存档时先拉取（以云端为准，本机的另存一份），云端没有时再把本机的传上去
      syncedTime = 0;
      dataTime = 0;
      seenRemoteVersion = null;
      _setStatus("");
      if (enabled) {
        unawaited(pullIfNewer());
      }
    }
    configVersion.value++;
    return true;
  }

  /// 退出 WebDAV 账号：用过的地址留着
  Future<void> logout() async {
    await _storage.setValue(LocalStorageService.kWebDAVUri, "");
    await _storage.setValue(LocalStorageService.kWebDAVUser, "");
    await _storage.setValue(LocalStorageService.kWebDAVPassword, "");
    await disable();
    syncedTime = 0;
    seenRemoteVersion = null;
    _setStatus("");
    configVersion.value++;
  }

  /// 换到用过的另一个地址（账号密码不变），连得上才换
  Future<WebDavSwitchResult> switchAddress(String address) async {
    var (result, _) = await WebDavAddressBook.switchTo(address);
    if (result == WebDavSwitchResult.switched ||
        result == WebDavSwitchResult.same) {
      configVersion.value++;
      if (enabled) {
        unawaited(pullIfNewer());
      }
    }
    return result;
  }

  /// 打开自动同步：先比较一次，连不上就不打开（抛出异常）
  Future<WebDavPullResult> enable() async {
    var result = await _enqueue(_pull);
    await _storage.setValue(LocalStorageService.kWebDAVAutoSync, true);
    if (result == WebDavPullResult.localNewer ||
        result == WebDavPullResult.noRemote) {
      _markLocalForEmptyRemote(result);
      unawaited(pushIfNewer());
    }
    return result;
  }

  /// 云端还没有存档、本机有关注而时间戳是 0（刚换了服务器）：把本机的当作新内容传上去
  void _markLocalForEmptyRemote(WebDavPullResult result) {
    if (result == WebDavPullResult.noRemote &&
        dataTime <= syncedTime &&
        localFollowCount > 0) {
      dataTime = nextWebDavDataTime(
        dataTime,
        DateTime.now().millisecondsSinceEpoch,
      );
    }
  }

  Future<void> disable() async {
    _uploadTimer?.cancel();
    await _storage.setValue(LocalStorageService.kWebDAVAutoSync, false);
  }

  // ---------------------------------------------------------------------
  // 拉取和上传
  // ---------------------------------------------------------------------

  /// 比较时间戳，云端更新就拉取。出错只记下来，不打扰
  Future<void> pullIfNewer({bool showToast = false}) async {
    if (!enabled) {
      _checking = false;
      return;
    }
    try {
      var result = await _enqueue(_pull);
      if (result == WebDavPullResult.localNewer ||
          result == WebDavPullResult.noRemote) {
        // 上次没传成（直接关机、当时连不上），现在补上
        _markLocalForEmptyRemote(result);
        unawaited(pushIfNewer());
      }
      if (!showToast) {
        return;
      }
      var text = pullToast(result);
      if (text != null) {
        showToastText(text);
      }
    } catch (e, stackTrace) {
      Log.e("WebDAV 自动同步失败：$e", stackTrace);
      if (showToast) {
        showToastText(errorText(e));
      }
    }
  }

  Future<WebDavPullResult> _pull() async {
    _checking = true;
    _restoreWarning = null;
    try {
      var result = await _sync.pullIfNewer();
      _setStatus(
        result == WebDavPullResult.remoteEmpty
            ? _remoteEmptyText
            : _restoreWarning ?? "",
      );
      if (result == WebDavPullResult.pulled) {
        _storage.setValue(
          LocalStorageService.kWebDAVLastRecoverTime,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
      return result;
    } catch (e) {
      _setStatus(errorText(e));
      rethrow;
    } finally {
      _checking = false;
      if (_changedDuringCheck) {
        _changedDuringCheck = false;
        _touch();
      }
    }
  }

  /// 本机有新内容就上传。出错时时间戳不变，下次再传
  Future<void> pushIfNewer() {
    if (!enabled) {
      return Future.value();
    }
    return _pushing ??= _push().whenComplete(() => _pushing = null);
  }

  Future<void> _push() async {
    try {
      var result = await _enqueue(_sync.pushIfNewer);
      if (result == WebDavPushResult.nothingNew) {
        return;
      }
      _setStatus(result == WebDavPushResult.localEmpty ? _localEmptyText : "");
      if (result == WebDavPushResult.uploaded) {
        _storage.setValue(
          LocalStorageService.kWebDAVLastUploadTime,
          DateTime.now().millisecondsSinceEpoch,
        );
      }
    } catch (e, stackTrace) {
      if (e is WebDavRemoteNewer) {
        // 打包的时候别的设备传了更新的：不覆盖，拉下来（本机的改动按时间戳之后再传）
        Log.w("WebDAV：上传前云端有了更新的存档，改为先拉取");
        unawaited(pullIfNewer());
        return;
      }
      Log.e("WebDAV 自动上传失败：$e", stackTrace);
      _setStatus(errorText(e));
    }
  }

  /// 手动上传：用户明确要传，当作本机有了新内容
  Future<void> uploadNow() => _enqueue(() async {
        var stamp = nextWebDavDataTime(
          dataTime,
          DateTime.now().millisecondsSinceEpoch,
        );
        dataTime = stamp;
        // 用户明确要传：云端的存档读不出来时也照传（不以它为底）
        var zip = WebDavArchive.build(
          stamp,
          key: await _vaultKey(),
          remote: await _remoteBase(),
        );
        await _client().backup(Uint8List.fromList(zip));
        syncedTime = stamp;
        _storage.setValue(
          LocalStorageService.kWebDAVLastUploadTime,
          DateTime.now().millisecondsSinceEpoch,
        );
      });

  /// 手动恢复：恢复完两边算对齐了。返回要额外提示的话（账号解不开时）
  Future<String?> recoverNow() => _enqueue(() async {
        var client = _client();
        final data = await client.readBackup();
        if (data == null) {
          throw "云端没有备份，或者备份格式不对".t;
        }
        final files = await SyncBackupFormat.decodeZip(data);
        if (files.isEmpty) {
          throw "云端没有备份，或者备份格式不对".t;
        }
        var backup = SyncBackupFormat(files);
        String? warning;
        await _quietly(
          () => WebDavArchive.restore(
            backup,
            vaultUser: _davUser,
            vaultPassword: _davPassword,
            onWarning: (text) => warning = text,
          ),
        );
        var time = backup.dataTime ??
            (await client.backupTime())?.millisecondsSinceEpoch ??
            DateTime.now().millisecondsSinceEpoch;
        dataTime = time;
        syncedTime = time;
        _storage.setValue(
          LocalStorageService.kWebDAVLastRecoverTime,
          DateTime.now().millisecondsSinceEpoch,
        );
        return warning;
      });

  void _setStatus(String text) {
    var value = text.isEmpty ? "" : "${Utils.parseTime(DateTime.now())} $text";
    status.value = value;
    _storage.setValue(LocalStorageService.kWebDAVAutoSyncStatus, value);
  }

  static String errorText(Object e) {
    if (e is DioException) {
      var code = e.response?.statusCode;
      return code == null
          ? "连不上 WebDAV".t
          : "WebDAV 出错（{code}）".tf({"code": code});
    }
    if (e is SocketException || e is TimeoutException) {
      return "连不上 WebDAV".t;
    }
    var text = e.toString();
    return text.length > 60 ? "${text.substring(0, 60)}…" : text;
  }

  static String get _remoteEmptyText => "云端关注列表是空的，没有覆盖本机".t;
  static String get _localEmptyText => "本机关注列表是空的，没有覆盖云端".t;

  /// 比较之后要提示的话，其它情况不打扰
  static String? pullToast(WebDavPullResult result) {
    switch (result) {
      case WebDavPullResult.pulled:
        return "已同步云端的存档".t;
      case WebDavPullResult.remoteEmpty:
        return _remoteEmptyText;
      default:
        return null;
    }
  }

  // ---------------------------------------------------------------------
  // WebDavAutoSyncHost
  // ---------------------------------------------------------------------

  @override
  int get dataTime => _storage.getValue(LocalStorageService.kWebDAVDataTime, 0);

  @override
  set dataTime(int value) =>
      _storage.setValue(LocalStorageService.kWebDAVDataTime, value);

  @override
  int get syncedTime =>
      _storage.getValue(LocalStorageService.kWebDAVSyncedTime, 0);

  @override
  set syncedTime(int value) =>
      _storage.setValue(LocalStorageService.kWebDAVSyncedTime, value);

  @override
  Future<String?> remoteVersion() => _client().backupVersion();

  @override
  String? get seenRemoteVersion {
    var value = _storage.getValue(LocalStorageService.kWebDAVRemoteVersion, "");
    return value.isEmpty ? null : value;
  }

  @override
  set seenRemoteVersion(String? value) => _storage.setValue(
        LocalStorageService.kWebDAVRemoteVersion,
        value ?? "",
      );

  DAVClient _client() => DAVClient(uri, _davUser, _davPassword);

  String get _davUser => _storage.getValue(LocalStorageService.kWebDAVUser, "");

  String get _davPassword =>
      _storage.getValue(LocalStorageService.kWebDAVPassword, "");

  /// 加密账号的密钥（由 WebDAV 账号密码算出，每次运行只算一次）
  Future<SyncVaultKey?> _vaultKey() => SyncVault.keyFor(_davUser, _davPassword);

  /// 自动同步时账号没解开，拉取完显示在状态里
  String? _restoreWarning;

  @override
  Future<WebDavRemoteArchive?> fetchRemote() async {
    var client = _client();
    var data = await client.readBackup();
    if (data == null) {
      return null;
    }
    var files = await SyncBackupFormat.decodeZip(data);
    if (files.isEmpty) {
      throw "云端的备份打不开".t;
    }
    var backup = SyncBackupFormat(files);
    // 旧版和官方版传的备份没有时间戳，按文件的修改时间算
    var time = backup.dataTime ??
        (await client.backupTime())?.millisecondsSinceEpoch ??
        1;
    return WebDavRemoteArchive(backup, time);
  }

  /// 上传前读云端的存档当底；云端没有时为 null。连不上时抛出异常。
  /// 自动上传（[strict]）时：存档读不出来就不传（[WebDavRemoteUnreadable]），
  /// 云端的时间戳比 [notAfter] 新（打包期间别的设备传过）也不传（[WebDavRemoteNewer]）；
  /// 手动上传时读不出来的存档不当底
  Future<WebDavRemoteBase?> _remoteBase({
    bool strict = false,
    int? notAfter,
  }) async {
    var data = await _client().readBackup();
    if (data == null) {
      return null;
    }
    var files = await SyncBackupFormat.decodeZip(data);
    if (files.isEmpty || _settingsUnreadable(data, files)) {
      if (strict) {
        throw WebDavRemoteUnreadable();
      }
      Log.w("云端的备份打不开，上传时不以它为底");
      return null;
    }
    var backup = SyncBackupFormat(files);
    if (strict && notAfter != null && (backup.dataTime ?? 0) > notAfter) {
      throw WebDavRemoteNewer();
    }
    return WebDavRemoteBase.open(
      backup,
      user: _davUser,
      password: _davPassword,
    );
  }

  /// 存档里有设置文件，却没解析出来（文件坏了）：以它为底会丢掉手机的设置
  static bool _settingsUnreadable(List<int> data, Map<String, dynamic> files) {
    const name = SyncBackupFormat.settingsFile;
    if (files.containsKey(name)) {
      return false;
    }
    try {
      return ZipDecoder()
          .decodeBytes(data)
          .any((file) => file.isFile && file.name.split('/').last == name);
    } catch (_) {
      return true;
    }
  }

  @override
  Future<String?> uploadRemote(List<int> zip) async {
    var client = _client();
    var bytes = Uint8List.fromList(zip);
    await client.backup(bytes);
    try {
      await client.keepDailyCopy(bytes, DateTime.now());
    } catch (e) {
      // 只是多留一份，主存档已经传上去了
      Log.w("保存云端每日存档失败：$e");
    }
    try {
      var version = await client.backupVersion();
      return version != null && version.endsWith("|${zip.length}")
          ? version
          : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<List<int>> buildArchive(int dataTime) async {
    var remote = await _remoteBase(strict: true, notAfter: dataTime);
    return WebDavArchive.build(
      dataTime,
      key: await _vaultKey(),
      remote: remote,
    );
  }

  @override
  Future<bool> restoreArchive(SyncBackupFormat backup) => _quietly(
        () => WebDavArchive.restore(
          backup,
          auto: true,
          baseTime: syncedTime,
          vaultUser: _davUser,
          vaultPassword: _davPassword,
          onWarning: (text) => _restoreWarning = text,
        ),
      );

  @override
  Future<void> keepSafetyCopy() async {
    try {
      var zip = WebDavArchive.build(dataTime, key: await _vaultKey());
      var dir = await getApplicationSupportDirectory();
      await File(p.join(dir.path, "webdav_before_pull.zip"))
          .writeAsBytes(zip, flush: true);
    } catch (e, stackTrace) {
      Log.e("保存同步前的存档失败：$e", stackTrace);
    }
  }

  @override
  bool get guardFollows => WebDavSyncOptions.isOn(WebDavSyncOptions.follows);

  @override
  int get localFollowCount => DBService.instance.followBox.length;

  // ---------------------------------------------------------------------
  // 切到后台
  // ---------------------------------------------------------------------

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (!enabled) {
      return;
    }
    if (state == AppLifecycleState.paused) {
      _backgroundAt = DateTime.now();
      unawaited(_pushWithWatchTime());
    } else if (state == AppLifecycleState.resumed) {
      var at = _backgroundAt;
      _backgroundAt = null;
      if (at != null && DateTime.now().difference(at) >= resumeCheckAfter) {
        unawaited(pullIfNewer(showToast: true));
      }
    }
  }

  /// 切到后台之前：正在看的直播间时长记到现在，有新的就先和云端比一次再传
  Future<void> _pushWithWatchTime() async {
    var watchTime = WatchTimeService.maybeInstance;
    if (watchTime != null && await watchTime.settle()) {
      await _uploadWatchTime();
    }
    await pushIfNewer();
  }

  @override
  void onClose() {
    for (var subscription in _subscriptions) {
      subscription.cancel();
    }
    _uploadTimer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.onClose();
  }
}
