import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:network_info_plus/network_info_plus.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_service.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/log_export.dart';
import 'package:simple_live_tv_app/services/sync_compat.dart';
import 'package:simple_live_tv_app/services/sync_lan_crypto.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';
import 'package:udp/udp.dart';
import 'package:shelf/shelf.dart' as shelf;
import 'package:shelf/shelf_io.dart' as shelf_io;
import 'package:shelf_router/shelf_router.dart';
import 'package:uuid/uuid.dart';

// 局域网同步的附加内容（和手机的 sync_service.dart 一样）。

/// 局域网同步：支持直播源（订阅与已安装的源）
const kSyncFeatureLiveSources = "live_sources";

/// 局域网同步：支持屏蔽的人（永久的）和备注（只在本版本之间）
const kSyncFeatureChatUsers = "chat_users";

/// 局域网同步：支持直播间观看时长（只在本版本之间）
const kSyncFeatureWatchTime = "watch_time";

/// 局域网同步：支持关注的备注、置顶、手动顺序和特别关注（只在本版本之间）
const kSyncFeatureFollowMeta = "follow_meta";

class SyncService extends GetxService {
  static SyncService get instance => Get.find<SyncService>();

  /// 收到同步后的提示（测试里换掉）
  static void Function(String text) toast = SmartDialog.showToast;

  UDP? udp;
  static const int udpPort = 23235;
  static const int httpPort = 23234;
  DeviceInfoPlugin deviceInfo = DeviceInfoPlugin();
  NetworkInfo networkInfo = NetworkInfo();
  HttpServer? server;

  var ipAddress = "".obs;
  var httpRunning = false.obs;
  var httpErrorMsg = "".obs;

  var deviceId = "";

  /// 这次启动同步服务用的密钥（见 [LanSyncCrypto]）
  LanSyncCrypto? _lanCrypto;

  @override
  void onInit() {
    Log.d('SyncService init');
    deviceId = (const Uuid().v4()).split('-').first;
    listenUDP();
    initServer();
    super.onInit();
  }

  /// 监听来自其他客户端的UDP广播
  /// - 如果收到广播，回复自己的信息
  void listenUDP() async {
    udp = await UDP.bind(Endpoint.any(port: const Port(udpPort)));
    udp!.asStream().listen((datagram) {
      var str = String.fromCharCodes(datagram!.data);
      Log.i("Received: $str from ${datagram.address}:${datagram.port}");
      if (str.startsWith('{') && str.endsWith('}')) {
        var data = json.decode(str);

        //处理Hello的广播
        if (data["type"] == "hello") {
          //如果http服务已经启动，就回复自己的信息
          if (httpRunning.value) {
            sendInfo();
          }
          return;
        }
      } else if (str == 'Who is SimpleLive?') {
        //如果http服务已经启动，就回复自己的信息
        if (httpRunning.value) {
          sendInfo();
        }
      }
    });
  }

  /// 发送自己的信息
  void sendInfo() async {
    //var ip = await getLocalIP();

    var name = await getDeviceName();

    var data = {
      "id": deviceId,
      "type": "tv",
      "name": name,
      //"address": ip,
      //"port": httpPort,
    };

    await udp!.send(
      json.encode(data).codeUnits,
      Endpoint.broadcast(
        port: const Port(udpPort),
      ),
    );
    Log.i("send udp info: $data");
  }

  /// 读取本地IP
  /// - 如果是wifi，直接获取wifi的IP
  /// - 如果是有线，获取所有的IP，找到全部的IP
  Future<String> getLocalIP() async {
    var ip = await networkInfo.getWifiIP();
    if (ip == null || ip.isEmpty) {
      var interfaces = await NetworkInterface.list();
      var ipList = <String>[];
      for (var interface in interfaces) {
        for (var addr in interface.addresses) {
          if (addr.type.name == 'IPv4' &&
              !addr.address.startsWith('127') &&
              !addr.isMulticast &&
              !addr.isLoopback) {
            ipList.add(addr.address);
            break;
          }
        }
      }
      ip = ipList.join(';');
    }
    return ip;
  }

  Future<String> getDeviceName() async {
    var name = "SimpleLive-TV";
    if (Platform.isAndroid) {
      var info = await deviceInfo.androidInfo;
      name = info.model;
    } else if (Platform.isIOS) {
      var info = await deviceInfo.iosInfo;
      name = info.name;
    } else if (Platform.isMacOS) {
      var info = await deviceInfo.macOsInfo;
      name = info.computerName;
    } else if (Platform.isLinux) {
      var info = await deviceInfo.linuxInfo;
      name = info.name;
    } else if (Platform.isWindows) {
      var info = await deviceInfo.windowsInfo;
      name = info.userName;
    }
    return name;
  }

  /// 初始化HTTP服务
  void initServer() async {
    try {
      var server = await shelf_io.serve(
        buildHandler(),
        InternetAddress.anyIPv4,
        httpPort,
      );

      // Enable content compression
      server.autoCompress = true;

      httpRunning.value = true;

      var ip = await getLocalIP();
      ipAddress.value = ip;

      Log.d('Serving at http://$ip:${server.port}');
    } catch (e) {
      httpErrorMsg.value = e.toString();
      Log.logPrint(e);
    }
  }

  /// 各接口（和手机的服务端一样），加密发来的内容先解开。每次调用换一对新的密钥
  shelf.Handler buildHandler() {
    var serverRouter = Router();
    serverRouter.get('/', _helloRequest);
    serverRouter.get('/info', _infoRequest);
    serverRouter.post('/sync/follow', _syncFollowUserReuqest);
    serverRouter.post('/sync/tag', _syncFollowUserTagRequest);
    serverRouter.post('/sync/history', _syncHistoryReuqest);
    serverRouter.post('/sync/live_sources', _syncLiveSourcesRequest);
    serverRouter.post('/sync/blocked_word', _syncBlockedWordReuqest);
    serverRouter.post('/sync/chat_users', _syncChatUsersRequest);
    serverRouter.post('/sync/watch_time', _syncWatchTimeRequest);
    serverRouter.post('/sync/follow_meta', _syncFollowMetaRequest);
    serverRouter.post('/sync/account/bilibili', _syncBiliAccountReuqest);
    // 手机扫码打开的填写页（WebDAV、直播源订阅等），要一次性令牌
    serverRouter.get('/setup', (r) => LanSetupService.instance.handleGet(r));
    serverRouter.post('/setup', (r) => LanSetupService.instance.handlePost(r));
    // 导出日志：手机浏览器带着电视上显示的口令下载（LogExport）
    serverRouter.get('/log', LogExport.handle);

    _lanCrypto = LanSyncCrypto();
    return const shelf.Pipeline()
        .addMiddleware(_decryptBodies)
        .addHandler(serverRouter.call);
  }

  /// 局域网发来的内容最多这么大（关注、记录很多时也远不到），超过的不收
  static const int kMaxBodyBytes = 32 * 1024 * 1024;

  /// 读请求内容，超过 [kMaxBodyBytes] 时返回 null
  static Future<String?> readLimitedBody(shelf.Request request) async {
    var length = request.contentLength;
    if (length != null && length > kMaxBodyBytes) {
      return null;
    }
    var bytes = BytesBuilder(copy: false);
    await for (var chunk in request.read()) {
      bytes.add(chunk);
      if (bytes.length > kMaxBodyBytes) {
        return null;
      }
    }
    return utf8.decode(bytes.takeBytes(), allowMalformed: true);
  }

  /// 加密发来的内容先解开，后面各接口照常处理；官方版发来的明文直接放行。
  /// 内容过大的直接拒收
  shelf.Handler _decryptBodies(shelf.Handler inner) {
    return (shelf.Request request) async {
      if (request.method != 'POST') {
        return inner(request);
      }
      var body = await readLimitedBody(request);
      if (body == null) {
        return shelf.Response(413);
      }
      var crypto = _lanCrypto;
      if (crypto == null) {
        return inner(request.change(body: body));
      }
      String? plain;
      try {
        plain = crypto.open(request.requestedUri.path, body);
      } catch (e) {
        Log.w("局域网同步：内容解不开：$e");
        return toJsonResponse({
          'status': false,
          'message': "对方没能解开内容，请刷新设备列表后重试".t,
        });
      }
      return inner(request.change(body: plain ?? body));
    };
  }

  /// /info 里和手机一样声明的项：支持的新平台、附加同步内容和加密公钥。
  /// 手机据此把电视当作本版本，发送新平台的关注、备注置顶、观看时长、屏蔽的人和账号
  Map<String, dynamic> infoExtras() {
    var crypto = _lanCrypto;
    return {
      // 官方版没有这个字段，发送方据此决定是否过滤。
      // Twitch、Kick、YouTube 和手机一样声明（平台在 sites.dart 注册）。
      // 直播源平台用 js:* 一项声明（没装的源也能接收，显示为平台未安装）
      SyncCompat.kInfoExtKey: SyncCompat.localExtSites(
          [...Sites.allSites.keys, ...SyncCompat.forkExtraSites],
          scripts: LiveSourceService.registered),
      // 支持的附加同步内容
      'features': [
        if (LiveSourceService.registered) kSyncFeatureLiveSources,
        if (ChatUsersService.maybeInstance != null) kSyncFeatureChatUsers,
        if (WatchTimeService.maybeInstance != null) kSyncFeatureWatchTime,
        if (FollowMetaService.maybe != null) kSyncFeatureFollowMeta,
        if (crypto != null) LanSyncCrypto.feature,
      ],
      if (crypto != null) LanSyncCrypto.infoKey: crypto.publicKey,
    };
  }

  /// 测试服务能否正常访问
  shelf.Response _helloRequest(shelf.Request request) {
    return toJsonResponse({
      'status': true,
      'message': 'http server is running...',
      "version":
          'SimpeLive ${Platform.operatingSystem} v${Utils.packageInfo.version}',
    });
  }

  /// 发送自己的信息
  Future<shelf.Response> _infoRequest(shelf.Request request) async {
    var name = await getDeviceName();
    return toJsonResponse({
      "id": deviceId,
      'type': 'tv',
      'name': name,
      'version': Utils.packageInfo.version,
      'address': ipAddress.value,
      'port': httpPort,
      ...infoExtras(),
    });
  }

  /// 同步关注用户列表
  Future<shelf.Response> _syncFollowUserReuqest(shelf.Request request) async {
    try {
      var overlay =
          int.parse(request.requestedUri.queryParameters['overlay'] ?? '0');

      var body = await request.readAsString();
      Log.d('_syncFollowUserReuqest: $body');
      var jsonBody = json.decode(body);
      // 发送方是官方版（没有 ext=1）时保留本地新平台的关注，
      // 是不支持直播源的旧版（没有 js=1）时保留本地直播源平台的关注
      var ext = request.requestedUri.queryParameters['ext'] == '1';
      var js = request.requestedUri.queryParameters['js'] == '1';
      // 先全部解析，有一条不对时本地一条不动
      var users = [for (var item in jsonBody as List) FollowUser.fromJson(item)];
      if (overlay == 1) {
        await SyncCompat.clearFollows(includeExt: ext, includeScripts: js);
      }
      for (var user in users) {
        await DBService.instance.followBox.put(user.id, user);
      }

      toast('已同步关注用户列表'.t);
      EventBus.instance.emit(Constant.kUpdateFollow, 0);
      return toJsonResponse({
        'status': true,
        'message': 'success',
      });
    } catch (e) {
      return toJsonResponse({
        'status': false,
        'message': e.toString(),
      });
    }
  }

  /// 同步观看记录
  Future<shelf.Response> _syncHistoryReuqest(shelf.Request request) async {
    try {
      var overlay =
          int.parse(request.requestedUri.queryParameters['overlay'] ?? '0');
      var body = await request.readAsString();
      Log.d('_syncFollowUserReuqest: $body');
      var jsonBody = json.decode(body);
      var ext = request.requestedUri.queryParameters['ext'] == '1';
      var js = request.requestedUri.queryParameters['js'] == '1';
      var histories = [
        for (var item in jsonBody as List) History.fromJson(item),
      ];
      if (overlay == 1) {
        await SyncCompat.clearHistories(includeExt: ext, includeScripts: js);
      }
      for (var history in histories) {
        if (DBService.instance.historyBox.containsKey(history.id)) {
          var old = DBService.instance.historyBox.get(history.id);
          //如果本地的更新时间比较新，就不更新
          if (old!.updateTime.isAfter(history.updateTime)) {
            continue;
          }
        }
        await DBService.instance.addOrUpdateHistory(history);
      }

      toast('已同步观看记录'.t);
      EventBus.instance.emit(Constant.kUpdateHistory, 0);
      return toJsonResponse({
        'status': true,
        'message': 'success',
      });
    } catch (e) {
      return toJsonResponse({
        'status': false,
        'message': e.toString(),
      });
    }
  }

  /// 同步标签列表（手机先发关注再发标签，两个都成功才算同步成功）
  Future<shelf.Response> _syncFollowUserTagRequest(
      shelf.Request request) async {
    try {
      var overlay =
          int.parse(request.requestedUri.queryParameters['overlay'] ?? '0');

      var body = await request.readAsString();
      Log.d('_syncFollowUserTagRequest: $body');
      var jsonBody = json.decode(body);
      var ext = request.requestedUri.queryParameters['ext'] == '1';
      var js = request.requestedUri.queryParameters['js'] == '1';
      var extMembers = !ext
          ? SyncCompat.snapshotExtTagMembers()
          : js
              ? <String, List<String>>{}
              : SyncCompat.snapshotExtTagMembers(scriptsOnly: true);
      if (overlay == 1) {
        await DBService.instance.tagBox.clear();
      }
      for (var item in jsonBody) {
        var tag = FollowUserTag.fromJson(item);
        await DBService.instance.tagBox.put(tag.id, tag);
      }
      await SyncCompat.restoreExtTagMembers(extMembers);

      toast('已同步标签'.t);
      EventBus.instance.emit(Constant.kUpdateFollow, 0);
      return toJsonResponse({
        'status': true,
        'message': 'success',
      });
    } catch (e) {
      return toJsonResponse({
        'status': false,
        'message': e.toString(),
      });
    }
  }

  /// 同步直播间观看时长（仅本版本之间）：和本机的合并，同一时间看的只算一次；
  /// 选了覆盖时换成对方的
  Future<shelf.Response> _syncWatchTimeRequest(shelf.Request request) async {
    try {
      var service = WatchTimeService.maybeInstance;
      if (service == null) {
        throw "不支持同步观看时长".t;
      }
      var overlay = request.requestedUri.queryParameters['overlay'] == '1';
      var jsonBody = json.decode(await request.readAsString());
      await service.importSync(jsonBody, replace: overlay);
      return toJsonResponse({
        'status': true,
        'message': 'success',
      });
    } catch (e) {
      return toJsonResponse({
        'status': false,
        'message': e.toString(),
      });
    }
  }

  /// 同步关注的备注、置顶、手动顺序和特别关注（仅本版本之间）：和本机的合并，
  /// 每个字段以后写的为准；选了覆盖时换成对方的
  Future<shelf.Response> _syncFollowMetaRequest(shelf.Request request) async {
    try {
      var service = FollowMetaService.maybe;
      if (service == null) {
        throw "数据格式不对".t;
      }
      var overlay = request.requestedUri.queryParameters['overlay'] == '1';
      var jsonBody = json.decode(await request.readAsString());
      if (jsonBody is! Map) {
        throw "数据格式不对".t;
      }
      await service.importSync(jsonBody, replace: overlay);
      EventBus.instance.emit(Constant.kUpdateFollow, 0);
      return toJsonResponse({'status': true, 'message': 'success'});
    } catch (e) {
      return toJsonResponse({'status': false, 'message': e.toString()});
    }
  }

  /// 同步屏蔽的人（永久的）和备注（仅本版本之间）
  Future<shelf.Response> _syncChatUsersRequest(shelf.Request request) async {
    try {
      var overlay = request.requestedUri.queryParameters['overlay'] == '1';
      var jsonBody = json.decode(await request.readAsString());
      var users = ChatUsersService.maybeInstance;
      if (jsonBody is! Map || users == null) {
        throw "数据格式不对".t;
      }
      users.importSync(jsonBody, replace: overlay);
      return toJsonResponse({'status': true, 'message': 'success'});
    } catch (e) {
      return toJsonResponse({'status': false, 'message': e.toString()});
    }
  }

  /// 同步直播源（仅本版本之间）：本机没有的订阅和源列为待确认，不联网。
  /// 先回复，再在后台整理，完成后在本机提示
  Future<shelf.Response> _syncLiveSourcesRequest(shelf.Request request) async {
    try {
      var jsonBody = json.decode(await request.readAsString());
      if (jsonBody is! Map) {
        throw "数据格式不对".t;
      }
      var live = LiveSourceService.maybeInstance;
      if (live == null || !live.available.value) {
        throw "对方设备的直播源功能不可用".t;
      }
      if (LiveSourceSyncData.fromJson(jsonBody).isEmpty) {
        return toJsonResponse({'status': true, 'message': 'success'});
      }
      toast('正在同步直播源'.t);
      live.restoreSyncDataInBackground(jsonBody);
      return toJsonResponse({'status': true, 'message': 'success'});
    } catch (e) {
      return toJsonResponse({'status': false, 'message': e.toString()});
    }
  }

  /// 同步弹幕屏蔽词
  Future<shelf.Response> _syncBlockedWordReuqest(shelf.Request request) async {
    try {
      var overlay =
          int.parse(request.requestedUri.queryParameters['overlay'] ?? '0');
      var body = await request.readAsString();
      Log.d('_syncBlockedWordReuqest: $body');
      var jsonBody = json.decode(body);
      if (overlay == 1) {
        await AppSettingsController.instance.clearShieldList();
      }
      for (var keyword in jsonBody) {
        AppSettingsController.instance.addShieldList(keyword.trim());
      }
      toast('已同步弹幕屏蔽词'.t);
      return toJsonResponse({
        'status': true,
        'message': 'success',
      });
    } catch (e) {
      return toJsonResponse({
        'status': false,
        'message': e.toString(),
      });
    }
  }

  /// 同步哔哩哔哩账号
  Future<shelf.Response> _syncBiliAccountReuqest(shelf.Request request) async {
    try {
      var body = await request.readAsString();
      // 内容是登录 Cookie，日志只写长度
      Log.d('_syncBiliAccountReuqest: ${body.length} 个字符');
      var jsonBody = json.decode(body);
      var cookie = jsonBody['cookie'];
      BiliBiliAccountService.instance.setCookie(cookie);
      BiliBiliAccountService.instance.loadUserInfo();
      toast('已同步哔哩哔哩账号'.t);
      return toJsonResponse({
        'status': true,
        'message': 'success',
      });
    } catch (e) {
      return toJsonResponse({
        'status': false,
        'message': e.toString(),
      });
    }
  }

  shelf.Response toJsonResponse(Map<String, dynamic> data) {
    return shelf.Response.ok(
      json.encode(data),
      headers: {
        'Content-Type': 'application/json',
      },
      encoding: Encoding.getByName('utf-8'),
    );
  }

  @override
  void onClose() {
    Log.d('SyncService close');
    udp?.close();
    server?.close(force: true);
    super.onClose();
  }
}
