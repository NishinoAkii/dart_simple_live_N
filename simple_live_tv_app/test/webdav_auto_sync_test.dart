// 电视的 WebDAV 自动同步：和手机同一套时间戳逻辑（webdav_auto_sync.dart 照搬），
// 加上电视的流程（真的 Hive 和打包恢复，服务器是本机的假服务器，不联网）。
//   flutter test --no-pub test/webdav_auto_sync_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart' hide Response;
import 'package:hive/hive.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/sync/remote_sync/webdav/webdav_client.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/sync_backup_format.dart';
import 'package:simple_live_tv_app/services/sync_vault.dart';
import 'package:simple_live_tv_app/services/twitch_account_service.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';
import 'package:simple_live_tv_app/services/webdav_addresses.dart';
import 'package:simple_live_tv_app/services/webdav_archive.dart';
import 'package:simple_live_tv_app/services/webdav_auto_sync.dart';
import 'package:simple_live_tv_app/services/webdav_sync_service.dart';

SyncBackupFormat backupWith({int? time, int follows = 1}) => SyncBackupFormat({
      SyncBackupFormat.followsFile: {
        'data': List.generate(follows, (i) => {'id': 'douyu_$i'}),
      },
      SyncBackupFormat.settingsFile: {
        'data': <String, dynamic>{},
        if (time != null) SyncBackupFormat.dataTimeKey: time,
      },
    });

/// 云端已有手机传的设置（空的 data 和 ext）
WebDavRemoteBase phoneSettings() => WebDavRemoteBase(SyncBackupFormat({
      SyncBackupFormat.settingsFile: SyncBackupFormat.pack(
        <String, dynamic>{},
        <String, dynamic>{},
      ),
    }));

class FakeHost implements WebDavAutoSyncHost {
  @override
  int dataTime;
  @override
  int syncedTime;
  WebDavRemoteArchive? remote;
  Object? remoteError;
  @override
  bool guardFollows = true;
  @override
  int localFollowCount = 3;

  int restored = 0;
  int fetches = 0;
  String? version;
  @override
  String? seenRemoteVersion;
  bool keepsLocal = false;
  int safetyCopies = 0;
  int? uploadedStamp;
  List<String> order = [];

  FakeHost({this.dataTime = 0, this.syncedTime = 0, this.remote});

  @override
  Future<String?> remoteVersion() async {
    if (remoteError != null) throw remoteError!;
    return version;
  }

  @override
  Future<WebDavRemoteArchive?> fetchRemote() async {
    if (remoteError != null) throw remoteError!;
    fetches++;
    return remote;
  }

  @override
  Future<List<int>> buildArchive(int dataTime) async {
    uploadedStamp = dataTime;
    return [1];
  }

  @override
  Future<String?> uploadRemote(List<int> zip) async {
    order.add('upload');
    return version;
  }

  @override
  Future<void> keepSafetyCopy() async {
    safetyCopies++;
    order.add('safety');
  }

  @override
  Future<bool> restoreArchive(SyncBackupFormat backup) async {
    restored++;
    order.add('restore');
    return keepsLocal;
  }
}

/// 只实现用到的 WebDAV 方法，文件放在内存里。和用户的 IIS 一样：
/// 不带账号的请求一律回 401 + Basic，带对账号才处理
Future<HttpServer> fakeWebDav(Map<String, List<int>> files) async {
  var server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    var body = <int>[];
    await request.forEach(body.addAll);
    var path = request.uri.path;
    var response = request.response;
    if (request.headers.value(HttpHeaders.authorizationHeader) !=
        'Basic ${base64.encode(utf8.encode('u:p'))}') {
      response.statusCode = HttpStatus.unauthorized;
      response.headers.set(
        HttpHeaders.wwwAuthenticateHeader,
        'Basic realm="localhost"',
      );
      await response.close();
      return;
    }
    switch (request.method) {
      case 'OPTIONS':
        break;
      case 'MKCOL':
        response.statusCode = HttpStatus.created;
        break;
      case 'PUT':
        files[path] = body;
        response.statusCode = HttpStatus.created;
        break;
      case 'DELETE':
        files.remove(path);
        response.statusCode = HttpStatus.noContent;
        break;
      case 'GET':
        if (files.containsKey(path)) {
          response.add(files[path]!);
        } else {
          response.statusCode = HttpStatus.notFound;
        }
        break;
      case 'PROPFIND':
        // 和严格的服务器一样：文件路径后面多一个斜杠算不存在
        var children = files.keys.where((e) => e.startsWith(path)).toList();
        if (!path.endsWith('/') || children.isEmpty) {
          response.statusCode = HttpStatus.notFound;
          break;
        }
        response.statusCode = 207;
        response.write('''<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:">
<d:response><d:href>$path</d:href><d:propstat><d:prop>
<d:resourcetype><d:collection/></d:resourcetype>
</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
${children.map((e) => '''<d:response><d:href>$e</d:href><d:propstat><d:prop>
<d:getlastmodified>Sat, 07 Nov 2026 01:02:03 GMT</d:getlastmodified>
<d:getcontentlength>${files[e]!.length}</d:getcontentlength><d:resourcetype/>
</d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>''').join()}
</d:multistatus>''');
        break;
      default:
        response.statusCode = HttpStatus.methodNotAllowed;
    }
    await response.close();
  });
  return server;
}

/// 电视的流程：真的 Hive、真的打包和恢复、真的 WebDAV 客户端，只有服务器是假的
void tvFlowTests() {
  const backupPath = '/simple_live_app/backup.zip';
  late Directory temp;
  late HttpServer server;
  late Map<String, List<int>> files;
  late WebDavSyncService service;
  late LocalStorageService storage;
  late List<String> toasts;

  Future<void> waitFor(bool Function() done, String what) async {
    for (var i = 0; i < 200; i++) {
      if (done()) return;
      await Future.delayed(const Duration(milliseconds: 25));
    }
    fail('等不到：$what');
  }

  SyncBackupFormat remote() =>
      SyncBackupFormat(SyncBackupFormat.decodeZipSync(files[backupPath]!));

  FollowUser follow(String id, {String site = 'douyu'}) => FollowUser(
        id: '${site}_$id',
        roomId: id,
        siteId: site,
        userName: id,
        face: '',
        addTime: DateTime(2026),
      );

  List<int> zip(Map<String, Object> content) {
    var archive = Archive();
    content.forEach((name, value) {
      var bytes = utf8.encode(jsonEncode(value));
      archive.addFile(ArchiveFile(name, bytes.length, bytes));
    });
    return ZipEncoder().encode(archive);
  }

  void lifecycle(AppLifecycleState state) =>
      WidgetsBinding.instance.handleAppLifecycleStateChanged(state);

  setUp(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // 测试环境默认拦截 HTTP，这里要连本机的假服务器
    HttpOverrides.global = null;
    // 账号校验不联网
    AccountFollowHttp.transport =
        (channel, method, url, headers, body) async => throw 'offline';
    DeviceSecrets.instance
        .useKeyForTest(Uint8List.fromList(List.filled(32, 3)));
    temp = await Directory.systemTemp.createTemp('tv_webdav_flow');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (call) async => temp.path,
    );
    Hive.init(temp.path);
    Hive.registerAdapter(FollowUserAdapter(), override: true);
    Hive.registerAdapter(HistoryAdapter(), override: true);
    Hive.registerAdapter(FollowUserTagAdapter(), override: true);
    files = {};
    server = await fakeWebDav(files);
    storage = Get.put(LocalStorageService());
    await storage.init();
    await Get.put(DBService()).init();
    Get.put(AppSettingsController());
    Get.put(BiliBiliAccountService());
    Get.put(TwitchAccountService());
    await Get.put(FollowMetaService()).init();
    await Get.put(WatchTimeService()).init();
    await Get.put(ChatUsersService(
      storage: MemoryChatUsersStorage(),
      purgeInterval: null,
    )).init();
    await storage.setValue(
      LocalStorageService.kWebDAVUri,
      'http://127.0.0.1:${server.port}',
    );
    await storage.setValue(LocalStorageService.kWebDAVUser, 'u');
    await storage.setValue(LocalStorageService.kWebDAVPassword, 'p');
    WebDavSyncService.resumeCheckAfter = Duration.zero;
    WebDavSyncService.uploadDelay = const Duration(hours: 1);
    WebDavSyncService.startDelay = Duration.zero;
    toasts = [];
    WebDavSyncService.showToastText = toasts.add;
    service = Get.put(WebDavSyncService());
    service.onFirstFrame();
  });

  tearDown(() async {
    service.onClose();
    AccountFollowHttp.transport = null;
    DeviceSecrets.instance.useKeyForTest(null);
    Get.reset();
    await Hive.close();
    await server.close(force: true);
    await temp.delete(recursive: true);
  });

  test('开关默认关：切到后台不上传', () async {
    await DBService.instance.addFollow(follow('1'));
    lifecycle(AppLifecycleState.paused);
    await Future.delayed(const Duration(milliseconds: 100));
    expect(service.enabled, isFalse);
    expect(files, isEmpty);
    lifecycle(AppLifecycleState.resumed);
  });

  test('改动 → 切到后台上传；别的设备传了新的 → 拉取；弹幕大小不收', () async {
    expect(await service.enable(), WebDavPullResult.noRemote);
    await DBService.instance.addFollow(follow('1'));
    await waitFor(() => service.dataTime > 0, '时间戳更新');
    lifecycle(AppLifecycleState.paused);
    await waitFor(() => files.containsKey(backupPath), '上传');
    await waitFor(() => service.syncedTime == service.dataTime, '对齐');
    expect(remote().followCount, 1);
    lifecycle(AppLifecycleState.resumed);
    await service.pullIfNewer();

    var newer = service.dataTime + 1000;
    var theirs = zip({
      SyncBackupFormat.followsFile: {
        'data': [follow('1').toJson(), follow('2').toJson()],
        'ext': [],
      },
      SyncBackupFormat.blockedWordFile: {
        'data': ['云端屏蔽词'],
      },
      SyncBackupFormat.settingsFile: {
        'data': {
          LocalStorageService.kDanmuSize: 99.0,
          LocalStorageService.kHardwareDecode: false,
        },
        'ext': <String, dynamic>{},
        SyncBackupFormat.dataTimeKey: newer,
      },
    });
    files[backupPath] = theirs;
    await service.pullIfNewer(showToast: true);
    await waitFor(() => DBService.instance.followBox.length == 2, '拉取');
    expect(toasts, ['已同步云端的存档']);
    expect(AppSettingsController.instance.shieldList, contains('云端屏蔽词'));
    expect(service.dataTime, newer);
    expect(service.syncedTime, newer);
    // 自动同步默认不动设置；弹幕大小手机和电视取值不同，任何时候都不收
    expect(storage.getValue(LocalStorageService.kHardwareDecode, true), isTrue);
    expect(storage.getValue(LocalStorageService.kDanmuSize, 0.0), isNot(99.0));
    // 拉取写进来的不算本机改动，不会传回去
    lifecycle(AppLifecycleState.paused);
    await Future.delayed(const Duration(milliseconds: 100));
    expect(identical(files[backupPath], theirs), isTrue);
    lifecycle(AppLifecycleState.resumed);
    await service.pullIfNewer();
    expect(
      File('${temp.path}${Platform.pathSeparator}webdav_before_pull.zip')
          .existsSync(),
      isTrue,
    );
  });

  test('手动恢复：电视也有的设置用云端的，别的不收', () async {
    files[backupPath] = zip({
      SyncBackupFormat.settingsFile: {
        'data': {
          LocalStorageService.kDanmuSize: 99.0,
          LocalStorageService.kHardwareDecode: false,
          LocalStorageService.kQualityLevel: 9,
        },
        'ext': {LocalStorageService.kPlayWithLogin: true},
        SyncBackupFormat.dataTimeKey: 5,
      },
    });
    expect(await service.recoverNow(), isNull);
    expect(
        storage.getValue(LocalStorageService.kHardwareDecode, true), isFalse);
    expect(storage.getValue(LocalStorageService.kPlayWithLogin, false), isTrue);
    expect(storage.getValue(LocalStorageService.kDanmuSize, 0.0), isNot(99.0));
    // 不在电视选项里的值不收
    expect(storage.getValue(LocalStorageService.kQualityLevel, 1), isNot(9));
    expect(service.dataTime, 5);
    expect(service.syncedTime, 5);
  });

  test('电视上传：手机的设置、电视没有的账号、别的版本的附加项都留在云端', () async {
    // 手机传的存档：手机专用的设置、电视没登录的 Twitch、手机才有的附加项
    var phoneKey = await SyncVault.keyFor('u', 'p');
    var time = DateTime.now().millisecondsSinceEpoch - 60000;
    var phoneAccounts = {LocalStorageService.kTwitchToken: 'phone-twitch'};
    files[backupPath] = zip({
      SyncBackupFormat.followsFile: {
        'data': [follow('1').toJson()],
        'ext': [],
        'phoneOnly': [
          {'x': 1},
        ],
      },
      SyncBackupFormat.historiesFile: {'data': [], 'ext': []},
      SyncBackupFormat.settingsFile: {
        'data': {
          LocalStorageService.kDanmuSize: 30.0,
          'PhoneOnlySetting': 'keep',
          LocalStorageService.kHardwareDecode: true,
        },
        'ext': {'PhoneExtSetting': 1},
        'scripts': {
          'js:steam': {'a': 1},
        },
        SyncBackupFormat.languagesKey: {'xx': 'text'},
        SyncBackupFormat.liveSourcesKey: {
          'subscriptions': ['https://example.com/index.json'],
          'sources': [],
        },
        SyncBackupFormat.dataTimeKey: time,
        SyncVault.extraKey: SyncVault.seal(
          phoneAccounts,
          phoneKey!,
          SyncVault.webDavContext(time),
        ),
      },
    });
    await storage.setValue(LocalStorageService.kHardwareDecode, false);
    await storage.setValue(LocalStorageService.kDouyinCookie, 'tv-douyin');
    await DBService.instance.addFollow(follow('2'));
    await service.uploadNow();

    var again = remote();
    var settings = again.main(SyncBackupFormat.settingsFile) as Map;
    expect(settings['PhoneOnlySetting'], 'keep');
    expect(settings[LocalStorageService.kDanmuSize], 30.0);
    // 云端已有的项（手机的）不用电视的值盖掉
    expect(settings[LocalStorageService.kHardwareDecode], isTrue);
    expect(
      again.extMap(
          SyncBackupFormat.settingsFile, 'settings')!['PhoneExtSetting'],
      1,
    );
    expect(again.extraMap(SyncBackupFormat.settingsFile, 'scripts'), {
      'js:steam': {'a': 1},
    });
    expect(again.extraList(SyncBackupFormat.followsFile, 'phoneOnly'), [
      {'x': 1},
    ]);
    expect(
      again.liveSources(SyncBackupFormat.settingsFile)!['subscriptions'],
      ['https://example.com/index.json'],
    );
    expect(
      again.extraMap(
          SyncBackupFormat.settingsFile, SyncBackupFormat.languagesKey)!['xx'],
      'text',
    );
    expect(
      again.mainList(SyncBackupFormat.followsFile).map((e) => e['id']),
      ['douyu_2'],
    );
    // 账号：手机的 Twitch 留着，电视的抖音加进去；文件里看不到明文
    var text = ZipDecoder()
        .decodeBytes(files[backupPath]!)
        .map((file) => utf8.decode(file.content))
        .join('\n');
    expect(text, isNot(contains('phone-twitch')));
    expect(text, isNot(contains('tv-douyin')));
    expect(text, isNot(contains('127.0.0.1')));
    var (opened, ok) = await SyncVault.openBackup(
      again,
      user: 'u',
      password: 'p',
      localSettings: const {},
    );
    expect(ok, isTrue);
    expect(
      opened.extMap(SyncBackupFormat.settingsFile,
          'settings')![LocalStorageService.kTwitchToken],
      'phone-twitch',
    );
    expect(
      (opened.main(SyncBackupFormat.settingsFile)
          as Map)[LocalStorageService.kDouyinCookie],
      'tv-douyin',
    );
  });

  test('别的版本加的附加项：拉取时记下，云端读不了时也原样带上', () async {
    await service.enable();
    await DBService.instance.addFollow(follow('1'));
    var later = [
      {'id': 'x', 'updateTime': 5},
    ];
    files[backupPath] = zip({
      SyncBackupFormat.followsFile: {
        'data': [follow('1').toJson()],
      },
      SyncBackupFormat.historiesFile: {'data': [], 'ext': [], 'later': later},
      SyncBackupFormat.settingsFile: {
        'data': <String, Object>{},
        'ext': <String, Object>{},
        'laterMap': {'a': 1},
      },
    });
    service.dataTime = 1;
    service.syncedTime = 1;
    await service.pullIfNewer();
    await waitFor(
      () => storage
          .getValue(LocalStorageService.kWebDAVPassThrough, '')
          .isNotEmpty,
      '拉取',
    );
    // 没有云端存档可参照时（云端文件坏了），用拉取时记下的
    var built = SyncBackupFormat(
        SyncBackupFormat.decodeZipSync(WebDavArchive.build(99)));
    expect(built.extraList(SyncBackupFormat.historiesFile, 'later'), later);
    expect(built.extraMap(SyncBackupFormat.settingsFile, 'laterMap'), {'a': 1});
    var unknown = WebDavArchive.unknownExtras(built);
    expect(unknown[SyncBackupFormat.historiesFile]!.keys, contains('later'));
    expect(unknown[SyncBackupFormat.settingsFile]!.keys, contains('laterMap'));
  });

  test('密码不同的设备传的存档：解不开就保留本机登录，状态里说明', () async {
    await service.enable();
    await storage.setValue(LocalStorageService.kTwitchToken, 'other-token');
    var otherKey = await SyncVault.keyFor('u', 'other-password');
    files[backupPath] = WebDavArchive.build(
      DateTime.now().millisecondsSinceEpoch + 60000,
      key: otherKey,
      remote: phoneSettings(),
    );
    await storage.setValue(LocalStorageService.kTwitchToken, 'local-token');
    await service.pullIfNewer();
    await waitFor(
      () => service.status.value.endsWith(SyncVault.openFailedText),
      '提示',
    );
    expect(
      storage.getValue(LocalStorageService.kTwitchToken, ''),
      'local-token',
    );
  });

  test('自动同步：云端的账号收下，账号服务重新读取', () async {
    await service.enable();
    var key = await SyncVault.keyFor('u', 'p');
    await storage.setValue(LocalStorageService.kTwitchToken, 'from-phone');
    await storage.setValue(LocalStorageService.kTwitchLogin, 'phone_login');
    files[backupPath] = WebDavArchive.build(
      DateTime.now().millisecondsSinceEpoch + 60000,
      key: key,
      remote: phoneSettings(),
    );
    await storage.setValue(LocalStorageService.kTwitchToken, '');
    await storage.setValue(LocalStorageService.kTwitchLogin, '');
    TwitchAccountService.instance.reload();
    expect(TwitchAccountService.instance.logined.value, isFalse);
    await service.pullIfNewer();
    await waitFor(
      () =>
          storage.getValue(LocalStorageService.kTwitchToken, '') ==
          'from-phone',
      '拉取账号',
    );
    expect(TwitchAccountService.instance.logined.value, isTrue);
  });

  test('云端还没有设置：存档不带账号，手机恢复时不会把设置清掉', () async {
    await service.enable();
    await storage.setValue(LocalStorageService.kTwitchToken, 'tv-token');
    var key = await SyncVault.keyFor('u', 'p');
    var backup = SyncBackupFormat(
        SyncBackupFormat.decodeZipSync(WebDavArchive.build(1, key: key)));
    const settingsFile = SyncBackupFormat.settingsFile;
    expect(backup.main(settingsFile), isNull);
    expect(backup.extraMap(settingsFile, SyncVault.extraKey), isNull);
    var withPhone = SyncBackupFormat(
      SyncBackupFormat.decodeZipSync(
          WebDavArchive.build(1, key: key, remote: phoneSettings())),
    );
    expect(withPhone.extraMap(settingsFile, SyncVault.extraKey), isNotNull);
  });

  test('本机关掉的分类：上传时云端那份原样留着，开着的照常用电视的', () async {
    await service.enable();
    var key = await SyncVault.keyFor('u', 'p');
    await DBService.instance.addFollow(follow('tv'));
    AppSettingsController.instance.addShieldList('tv-word');
    await storage.setValue(LocalStorageService.kTwitchToken, 'tv-token');
    BiliBiliAccountService.instance.setCookie('tv-cookie');
    const settingsFile = SyncBackupFormat.settingsFile;
    const blockedFile = SyncBackupFormat.blockedWordFile;
    Map<String, dynamic> json(Object value) => jsonDecode(jsonEncode(value));
    var cloudFollows = json({
      'data': [follow('phone').toJson()],
      'ext': [],
    });
    var cloudSources = json({
      'subscriptions': ['https://a.example', 'https://a.example'],
      'sources': [],
    });
    var cloud = WebDavRemoteBase(
      SyncBackupFormat({
        SyncBackupFormat.followsFile: cloudFollows,
        blockedFile: json({
          'data': ['phone-word'],
          'ext': {
            ChatUsersService.kBlocks: [
              {'site': 'douyu', 'id': '1'},
            ],
            ChatUsersService.kRemarks: {'phone': 'note'},
          },
        }),
        settingsFile: SyncBackupFormat.pack(
          <String, dynamic>{},
          <String, dynamic>{},
          {SyncBackupFormat.liveSourcesKey: cloudSources},
        ),
      }),
      accounts: {
        LocalStorageService.kBilibiliCookie: 'phone-cookie',
        LocalStorageService.kTwitchToken: 'phone-token',
      },
    );
    for (var option in [
      WebDavSyncOptions.follows,
      WebDavSyncOptions.blockWord,
      WebDavSyncOptions.bilibiliAccount,
      WebDavSyncOptions.liveSources,
    ]) {
      WebDavSyncOptions.set(option, false);
    }
    Future<Map<String, dynamic>?> accountsIn(SyncBackupFormat backup) =>
        SyncVault.open(
          backup.extraMap(settingsFile, SyncVault.extraKey)!,
          user: 'u',
          password: 'p',
          context: SyncVault.webDavContext(1),
        );
    var built = SyncBackupFormat(SyncBackupFormat.decodeZipSync(
        WebDavArchive.build(1, key: key, remote: cloud)));
    expect(built.files[SyncBackupFormat.followsFile], cloudFollows);
    expect(built.main(blockedFile), ['phone-word']);
    var ext = built.files[blockedFile]['ext'] as Map;
    expect(ext[ChatUsersService.kBlocks], [
      {'site': 'douyu', 'id': '1'},
    ]);
    // 备注不归“屏蔽词”管，用电视的
    expect(
      ext[ChatUsersService.kRemarks],
      json(ChatUsersService.instance.exportSync())[ChatUsersService.kRemarks],
    );
    expect(
      built.extraMap(settingsFile, SyncBackupFormat.liveSourcesKey),
      cloudSources,
    );
    // 观看记录开着：用电视的
    expect(built.main(SyncBackupFormat.historiesFile), isA<List>());
    var accounts = (await accountsIn(built))!;
    expect(accounts[LocalStorageService.kBilibiliCookie], 'phone-cookie');
    expect(accounts[LocalStorageService.kTwitchToken], 'tv-token');

    // 云端的账号解不开：不按分类取云端的，只带电视的
    var unreadable = WebDavRemoteBase(cloud.backup, accountsReadable: false);
    var second = SyncBackupFormat(SyncBackupFormat.decodeZipSync(
        WebDavArchive.build(1, key: key, remote: unreadable)));
    expect(
      (await accountsIn(second))![LocalStorageService.kBilibiliCookie],
      'tv-cookie',
    );
    expect(second.files[SyncBackupFormat.followsFile], cloudFollows);

    // 云端存档来自官方版或旧版（没有直播源一项）：照常用电视的
    var old = WebDavRemoteBase(SyncBackupFormat({
      SyncBackupFormat.followsFile: cloudFollows,
      settingsFile: SyncBackupFormat.pack(
        <String, dynamic>{},
        <String, dynamic>{},
      ),
    }));
    var third = SyncBackupFormat(SyncBackupFormat.decodeZipSync(
        WebDavArchive.build(1, key: key, remote: old)));
    expect(
      (third.main(SyncBackupFormat.followsFile) as List)
          .map((e) => e['id'])
          .toList(),
      ['douyu_tv'],
    );
  });

  test('keepCloudAccounts：关掉的账号分类取云端的值，云端没有的不写', () {
    const bili = LocalStorageService.kBilibiliCookie;
    var local = {bili: 'tv', 'A': 'tv-a', 'B': 'tv-b'};
    var cloud = {bili: 'phone', 'A': 'phone-a', 'C': ''};
    expect(
      WebDavArchive.keepCloudAccounts(
        local,
        cloud,
        syncAccounts: false,
        syncBilibili: true,
      ),
      {bili: 'tv', 'A': 'phone-a'},
    );
    expect(
      WebDavArchive.keepCloudAccounts(
        local,
        cloud,
        syncAccounts: true,
        syncBilibili: false,
      ),
      {'A': 'tv-a', 'B': 'tv-b', bili: 'phone'},
    );
    expect(
      WebDavArchive.keepCloudAccounts(
        local,
        null,
        syncAccounts: false,
        syncBilibili: false,
      ),
      local,
    );
  });

  test('用过的 WebDAV 地址加密进存档；拉取时和本机的合并，正在用的地址不变', () async {
    await service.enable();
    var active = storage.getValue(LocalStorageService.kWebDAVUri, '');
    await WebDavAddressBook.use(active);
    await WebDavAddressBook.setNote('http://192.168.9.9:8090', '家里的路由器');
    // 云端已有手机传的设置（地址表放在 ext 里）
    files[backupPath] = WebDavArchive.build(
      DateTime.now().millisecondsSinceEpoch + 60000,
      key: await SyncVault.keyFor('u', 'p'),
      remote: phoneSettings(),
    );
    var text = ZipDecoder()
        .decodeBytes(files[backupPath]!)
        .map((file) => utf8.decode(file.content))
        .join('\n');
    expect(text, isNot(contains('192.168.9.9')));
    expect(text, isNot(contains('家里的路由器')));
    await storage.setValue(
      WebDavAddressBook.kKey,
      WebDavAddressBook.encode([
        const WebDavAddress(
            uri: 'https://dav.example.com', note: '外网', time: 1),
      ]),
    );
    expect(WebDavSyncOptions.autoSettings, isFalse);
    await service.pullIfNewer();
    await waitFor(() => WebDavAddressBook.visible().length == 3, '地址表合并');
    expect(
      WebDavAddressBook.visible().map((e) => e.label).toSet(),
      {active, '家里的路由器', '外网'},
    );
    expect(storage.getValue(LocalStorageService.kWebDAVUri, ''), active);
  });

  test('保存服务器：连不上不保存；同一个账号时对齐时间还算数；退出后地址留着', () async {
    var address = storage.getValue(LocalStorageService.kWebDAVUri, '');
    service.syncedTime = 5;
    expect(await service.saveConfig(address, 'u', 'wrong'), isFalse);
    expect(storage.getValue(LocalStorageService.kWebDAVPassword, ''), 'p');
    expect(service.syncedTime, 5);
    var version = service.configVersion.value;
    expect(await service.saveConfig('$address/', 'u', 'p'), isTrue);
    expect(service.syncedTime, 5);
    expect(service.configVersion.value, version + 1);
    expect(WebDavAddressBook.visible().length, 1);
    await service.logout();
    expect(service.configured, isFalse);
    expect(service.enabled, isFalse);
    expect(WebDavAddressBook.visible().length, 1);
  });

  test('连不上：报错，还是已登录，账号密码还在', () async {
    await service.enable();
    await server.close(force: true);
    await service.pullIfNewer(showToast: true);
    expect(toasts.toSet(), {'连不上 WebDAV'});
    expect(service.enabled, isTrue);
    expect(service.status.value, endsWith('连不上 WebDAV'));
    expect(storage.getValue(LocalStorageService.kWebDAVUser, ''), 'u');
    expect(storage.getValue(LocalStorageService.kWebDAVPassword, ''), 'p');
  });

  test('关掉开关后不再上传', () async {
    await service.enable();
    await service.disable();
    await DBService.instance.addFollow(follow('1'));
    lifecycle(AppLifecycleState.paused);
    await Future.delayed(const Duration(milliseconds: 100));
    expect(files, isEmpty);
    lifecycle(AppLifecycleState.resumed);
  });
}

void main() {
  group('电视的流程', tvFlowTests);

  group('启动时比较', () {
    test('云端更新：先留一份再拉取，时间戳对齐，退出时不重复上传', () async {
      var host = FakeHost(
        dataTime: 100,
        syncedTime: 100,
        remote: WebDavRemoteArchive(backupWith(), 200),
      );
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.pulled);
      expect(host.order, ['safety', 'restore']);
      expect(host.dataTime, 200);
      expect(host.syncedTime, 200);
      expect(await sync.pushIfNewer(), WebDavPushResult.nothingNew);
    });

    test('拉取后本机还有云端没有的观看记录：退出时传上去', () async {
      var host = FakeHost(
        dataTime: 100,
        syncedTime: 100,
        remote: WebDavRemoteArchive(backupWith(), 200),
      )..keepsLocal = true;
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.pulled);
      expect(host.syncedTime, 200);
      expect(host.dataTime, greaterThan(200));
      expect(await sync.pushIfNewer(), WebDavPushResult.uploaded);
      expect(host.syncedTime, host.dataTime);
    });

    test('本机更新：不拉取，退出时上传', () async {
      var host = FakeHost(
        dataTime: 300,
        remote: WebDavRemoteArchive(backupWith(), 200),
      );
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.localNewer);
      expect(host.restored, 0);
      expect(host.dataTime, 300);
      expect(await sync.pushIfNewer(), WebDavPushResult.uploaded);
      expect(host.uploadedStamp, 300);
      expect(host.syncedTime, 300);
    });

    test('一样新：什么都不做', () async {
      var host = FakeHost(
        dataTime: 200,
        remote: WebDavRemoteArchive(backupWith(), 200),
      );
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.same);
      expect(await sync.pushIfNewer(), WebDavPushResult.nothingNew);
    });

    test('新装的设备时间戳是 0，会拉取', () async {
      var host = FakeHost(
        remote: WebDavRemoteArchive(backupWith(), 1),
      )..localFollowCount = 0;
      expect(await WebDavAutoSync(host).pullIfNewer(), WebDavPullResult.pulled);
    });

    test('本机关注是空的、云端有：就算本机时间戳新也拉取，不会盖掉云端', () async {
      var host = FakeHost(
        dataTime: 300,
        remote: WebDavRemoteArchive(backupWith(follows: 2), 200),
      )
        ..localFollowCount = 0
        ..keepsLocal = true
        ..version = 'v1';
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.pulled);
      expect(host.restored, 1);
      expect(host.seenRemoteVersion, 'v1');
      expect(host.syncedTime, 200);
      // 留下了刚看的记录，要传上去：这时本机已经有关注了
      host.localFollowCount = 2;
      expect(host.dataTime, greaterThan(200));
      expect(await sync.pushIfNewer(), WebDavPushResult.uploaded);
    });

    test('云端没有存档：退出时上传；本机也什么都没有时不传', () async {
      var host = FakeHost(dataTime: 100, syncedTime: 100);
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.noRemote);
      expect(await sync.pushIfNewer(), WebDavPushResult.uploaded);

      var empty = WebDavAutoSync(FakeHost());
      expect(await empty.pullIfNewer(), WebDavPullResult.noRemote);
      expect(await empty.pushIfNewer(), WebDavPushResult.nothingNew);
    });

    test('云端更新但关注列表是空的：不覆盖本机', () async {
      var host = FakeHost(
        dataTime: 100,
        remote: WebDavRemoteArchive(backupWith(follows: 0), 200),
      );
      expect(
        await WebDavAutoSync(host).pullIfNewer(),
        WebDavPullResult.remoteEmpty,
      );
      expect(host.restored, 0);
      expect(host.dataTime, 100);
    });

    test('连不上：抛出异常，时间戳不变', () async {
      var host = FakeHost(dataTime: 100, syncedTime: 50)
        ..remoteError = 'offline';
      await expectLater(WebDavAutoSync(host).pullIfNewer(), throwsA('offline'));
      expect(host.dataTime, 100);
      expect(host.syncedTime, 50);
    });
  });

  group('先看文件版本再下载', () {
    test('版本没变：启动和退出都不下载', () async {
      var host = FakeHost(
        dataTime: 200,
        syncedTime: 200,
        remote: WebDavRemoteArchive(backupWith(), 200),
      )
        ..version = 'v1'
        ..seenRemoteVersion = 'v1';
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.same);
      expect(host.fetches, 0);

      host.dataTime = 300;
      expect(await sync.pullIfNewer(), WebDavPullResult.localNewer);
      expect(await sync.pushIfNewer(), WebDavPushResult.uploaded);
      expect(host.fetches, 0);
    });

    test('版本变了才下载，下载后记下来', () async {
      var host = FakeHost(
        dataTime: 100,
        syncedTime: 100,
        remote: WebDavRemoteArchive(backupWith(), 200),
      )
        ..version = 'v2'
        ..seenRemoteVersion = 'v1';
      var sync = WebDavAutoSync(host);
      expect(await sync.pullIfNewer(), WebDavPullResult.pulled);
      expect(host.fetches, 1);
      expect(host.seenRemoteVersion, 'v2');
      expect(await sync.pullIfNewer(), WebDavPullResult.same);
      expect(host.fetches, 1);
    });

    test('上传后记下新版本', () async {
      var host = FakeHost(dataTime: 300, syncedTime: 200)..version = 'v3';
      expect(
        await WebDavAutoSync(host).pushIfNewer(),
        WebDavPushResult.uploaded,
      );
      expect(host.seenRemoteVersion, 'v3');
    });

    test('服务器不给版本：照常下载比较', () async {
      var host = FakeHost(
        dataTime: 100,
        syncedTime: 100,
        remote: WebDavRemoteArchive(backupWith(), 100),
      );
      expect(await WebDavAutoSync(host).pullIfNewer(), WebDavPullResult.same);
      expect(host.fetches, 1);
    });
  });

  group('退出时上传', () {
    test('别的设备传了更新的：不覆盖', () async {
      var host = FakeHost(
        dataTime: 300,
        syncedTime: 200,
        remote: WebDavRemoteArchive(backupWith(), 400),
      );
      expect(
        await WebDavAutoSync(host).pushIfNewer(),
        WebDavPushResult.remoteNewer,
      );
      expect(host.order, isEmpty);
      expect(host.syncedTime, 200);
    });

    test('本机的关注列表是空的、云端不是：不覆盖', () async {
      var host = FakeHost(
        dataTime: 300,
        syncedTime: 200,
        remote: WebDavRemoteArchive(backupWith(), 200),
      )..localFollowCount = 0;
      expect(
        await WebDavAutoSync(host).pushIfNewer(),
        WebDavPushResult.localEmpty,
      );
      expect(host.order, isEmpty);
    });

    test('没开关注同步的设备不做这个检查', () async {
      var host = FakeHost(
        dataTime: 300,
        syncedTime: 200,
        remote: WebDavRemoteArchive(backupWith(), 200),
      )
        ..localFollowCount = 0
        ..guardFollows = false;
      expect(
        await WebDavAutoSync(host).pushIfNewer(),
        WebDavPushResult.uploaded,
      );
    });

    test('上传失败：下次还会再传', () async {
      var host = FakeHost(dataTime: 300, syncedTime: 200)
        ..remoteError = 'offline';
      var sync = WebDavAutoSync(host);
      await expectLater(sync.pushIfNewer(), throwsA('offline'));
      expect(host.syncedTime, 200);
      host.remoteError = null;
      expect(await sync.pushIfNewer(), WebDavPushResult.uploaded);
    });
  });

  group('观看记录合并', () {
    // base 之前的时间是 100，之后是 300
    WebDavRecordMerge<(String, int)> merge(
      List<(String, int)> local,
      List<(String, int)> remote,
    ) =>
        mergeWebDavRecords<(String, int)>(
          local,
          remote,
          id: (e) => e.$1,
          time: (e) => DateTime.fromMillisecondsSinceEpoch(e.$2),
          base: 200,
        );

    test('两边都有：用新的', () {
      var older = merge([('a', 100)], [('a', 300)]);
      expect(older.put, [('a', 300)]);
      expect(older.localKept, isFalse);
      var newer = merge([('a', 300)], [('a', 100)]);
      expect(newer.put, isEmpty);
      expect(newer.localKept, isTrue);
      var same = merge([('a', 100)], [('a', 100)]);
      expect(same.put, isEmpty);
      expect(same.localKept, isFalse);
    });

    test('别的设备刚看的收下，本机刚看的留着', () {
      var merged = merge([('mine', 300)], [('theirs', 300)]);
      expect(merged.put, [('theirs', 300)]);
      expect(merged.delete, isEmpty);
      expect(merged.localKept, isTrue);
    });

    test('别的设备删掉的跟着删', () {
      var merged = merge([('gone', 100)], const []);
      expect(merged.delete, ['gone']);
      expect(merged.localKept, isFalse);
    });

    test('本机删掉的不再收回来，还要传上去', () {
      var merged = merge(const [], [('gone', 100)]);
      expect(merged.put, isEmpty);
      expect(merged.localKept, isTrue);
    });

    test('第一次同步（base 是 0）：两边的都留下', () {
      var merged = mergeWebDavRecords<(String, int)>(
        [('mine', 100)],
        [('theirs', 100)],
        id: (e) => e.$1,
        time: (e) => DateTime.fromMillisecondsSinceEpoch(e.$2),
        base: 0,
      );
      expect(merged.put, [('theirs', 100)]);
      expect(merged.delete, isEmpty);
    });
  });

  test('错误提示：连不上和服务器报错分开', () {
    var options = RequestOptions(path: '/');
    expect(
      WebDavSyncService.errorText(DioException(requestOptions: options)),
      '连不上 WebDAV',
    );
    expect(
      WebDavSyncService.errorText(
        DioException(
          requestOptions: options,
          response: Response(requestOptions: options, statusCode: 401),
        ),
      ),
      'WebDAV 出错（401）',
    );
  });

  test('观看记录的封面和标题：旧记录没有，新记录能存能读', () {
    var old = History.fromJson({
      'id': 'douyu_1',
      'roomId': '1',
      'siteId': 'douyu',
      'userName': 'a',
      'face': 'f',
      'updateTime': '2026-11-07 01:02:03.000',
    });
    expect(old.cover, isNull);
    expect(old.title, isNull);
    expect(old.toJson().containsKey('cover'), isFalse);
    old
      ..cover = 'c'
      ..title = 't';
    var again = History.fromJson(old.toJson());
    expect(again.cover, 'c');
    expect(again.title, 't');
  });

  test('时间戳：设备时钟慢时也比之前的大', () {
    expect(nextWebDavDataTime(100, 200), 200);
    expect(nextWebDavDataTime(300, 200), 301);
  });

  test('备份里的时间戳和关注数：旧版的备份没有时间戳', () {
    expect(backupWith(time: 123).dataTime, 123);
    expect(backupWith().dataTime, isNull);
    var backup = SyncBackupFormat({
      SyncBackupFormat.followsFile: {
        'data': [{}],
        'ext': [{}, {}],
        SyncBackupFormat.scriptsKey: [{}],
      },
    });
    expect(backup.followCount, 4);
  });

  group('自动同步的设置', () {
    test('本机专用的项不算存档变化，账号和用过的地址算', () {
      bool tracked(String key, {bool syncSettings = false}) =>
          WebDavSyncService.isSyncedSetting(key, syncSettings: syncSettings);
      for (var key in [
        LocalStorageService.kWebDAVDataTime,
        LocalStorageService.kWebDAVSyncedTime,
        LocalStorageService.kWebDAVAutoSync,
        LocalStorageService.kWebDAVAutoSyncStatus,
        LocalStorageService.kWebDAVLastUploadTime,
        LocalStorageService.kWebDAVUri,
        LocalStorageService.kLiveSourceLastCheck,
        LocalStorageService.kDanmuSize,
      ]) {
        expect(tracked(key, syncSettings: true), isFalse, reason: key);
      }
      expect(tracked(LocalStorageService.kTwitchToken), isTrue);
      expect(tracked(LocalStorageService.kBilibiliCookie), isTrue);
      expect(tracked(WebDavAddressBook.kKey), isTrue);
      expect(tracked(LocalStorageService.kHardwareDecode), isFalse);
      expect(
        tracked(LocalStorageService.kHardwareDecode, syncSettings: true),
        isTrue,
      );
    });

    test('不同步设置时只留账号', () {
      expect(
        WebDavArchive.onlyAccounts({
          LocalStorageService.kHardwareDecode: false,
          LocalStorageService.kTwitchToken: 't',
          LocalStorageService.kDouyinCookie: 'd',
          WebDavAddressBook.kKey: '[]',
        }),
        {
          LocalStorageService.kTwitchToken: 't',
          LocalStorageService.kDouyinCookie: 'd',
        },
      );
    });
  });

  group('WebDAV 读写', () {
    late HttpServer server;
    late Map<String, List<int>> files;
    late DAVClient client;

    setUp(() async {
      files = {};
      server = await fakeWebDav(files);
      client = DAVClient("http://127.0.0.1:${server.port}", "u", "p");
    });
    tearDown(() => server.close(force: true));

    test('刚建好的客户端马上读：不会和 ping 抢着认证而报 401', () async {
      for (var i = 0; i < 20; i++) {
        var fresh = DAVClient("http://127.0.0.1:${server.port}", "u", "p");
        expect(await fresh.readBackup(), isNull);
      }
      var data = Uint8List.fromList([1, 2, 3]);
      await DAVClient("http://127.0.0.1:${server.port}", "u", "p").backup(data);
      expect(
        await DAVClient("http://127.0.0.1:${server.port}", "u", "p")
            .backupVersion(),
        isNotNull,
      );
    });

    test('账号不对：报错，不是当作云端没有', () async {
      var wrong = DAVClient("http://127.0.0.1:${server.port}", "u", "wrong");
      await expectLater(wrong.readBackup(), throwsA(isA<DioException>()));
      await expectLater(wrong.backupVersion(), throwsA(isA<DioException>()));
    });

    test('文件版本：没有备份时为 null，内容变了就变', () async {
      expect(await client.backupVersion(), isNull);
      await client.backup(Uint8List.fromList([1, 2, 3]));
      var first = await client.backupVersion();
      expect(first, isNotNull);
      expect(await client.backupVersion(), first);
      await client.backup(Uint8List.fromList([1, 2, 3, 4]));
      expect(await client.backupVersion(), isNot(first));
    });

    test('每日存档：当天的覆盖，最多留 10 份，不碰 backup.zip', () async {
      var data = Uint8List.fromList([1, 2, 3]);
      await client.backup(data);
      for (var i = 1; i <= 12; i++) {
        await client.keepDailyCopy(data, DateTime(2026, 11, i));
      }
      await client.keepDailyCopy(
          Uint8List.fromList([9]), DateTime(2026, 11, 12));
      var names = files.keys
          .where((e) => e.contains('backup-'))
          .map((e) => e.split('/').last)
          .toList()
        ..sort();
      expect(names.length, 10);
      expect(names.first, 'backup-20261103.zip');
      expect(names.last, 'backup-20261112.zip');
      expect(files['/simple_live_app/backup-20261112.zip'], [9]);
      expect(files['/simple_live_app/backup.zip'], [1, 2, 3]);
      expect(await client.backupVersion(), endsWith('|3'));
    });

    test('云端没有备份时返回 null', () async {
      expect(await client.readBackup(), isNull);
      expect(await client.backupTime(), isNull);
    });

    test('传上去再读回来，带时间戳；旧版备份按文件修改时间', () async {
      var content = utf8.encode(jsonEncode({
        'data': <String, dynamic>{},
        SyncBackupFormat.dataTimeKey: 1234,
      }));
      var archive = Archive()
        ..addFile(ArchiveFile(
          SyncBackupFormat.settingsFile,
          content.length,
          content,
        ));
      await client.backup(Uint8List.fromList(ZipEncoder().encode(archive)));
      var data = await client.readBackup();
      expect(SyncBackupFormat(await SyncBackupFormat.decodeZip(data!)).dataTime,
          1234);
      var time = await client.backupTime();
      expect(time?.toUtc(), DateTime.utc(2026, 11, 7, 1, 2, 3));
    });
  });
}
