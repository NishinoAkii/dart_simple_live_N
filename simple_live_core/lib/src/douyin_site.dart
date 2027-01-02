import 'dart:convert';
import 'dart:math';

import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/avplayer_url.dart';
import 'package:simple_live_core/src/common/convert_helper.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/room_area.dart';
import 'package:simple_live_core/src/common/search_parser.dart';
import 'package:simple_live_core/src/scripts/douyin_sign.dart';

class DouyinSite implements LiveSite, LiveRankSite {
  @override
  String id = "douyin";

  @override
  String name = "抖音直播";

  @override
  LiveDanmaku getDanmaku() => DouyinDanmaku();

  /// 使用 QQBrowser User-Agent（参考 DouyinLiveRecorder）
  static const String kDefaultUserAgent =
      "Mozilla/5.0 (Windows NT 10.0; WOW64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/116.0.5845.97 Safari/537.36 Core/1.116.567.400 QQBrowser/19.7.6764.400";

  static const String kDefaultReferer = "https://live.douyin.com";

  static const String kDefaultAuthority = "live.douyin.com";

  /// 默认 Cookie - 只需要 ttwid 字段即可获取所有画质（包括蓝光）
  /// 经过测试验证，LOGIN_STATUS=1 等其他字段都是可选的
  static const String kDefaultCookie =
      "ttwid=1%7CB1qls3GdnZhUov9o2NxOMxxYS2ff6OSvEWbv0ytbES4%7C1680522049%7C280d802d6d478e3e78d0c807f7c487e7ffec0ae4e5fdd6a0fe74c3c6af149511";

  /// 用户设置的 cookie
  String cookie = "";

  void _logDebug(String msg) {
    // 同时使用 print 和 CoreLog 确保日志输出
    print("[Douyin] $msg");
    CoreLog.d("[Douyin] $msg");
  }

  Map<String, dynamic> headers = {
    "Authority": kDefaultAuthority,
    "Referer": kDefaultReferer,
    "User-Agent": kDefaultUserAgent,
  };

  Future<Map<String, dynamic>> getRequestHeaders() async {
    var result = Map<String, dynamic>.from(headers);
    try {
      // 如果用户已设置 cookie，直接使用用户的 cookie
      if (cookie.isNotEmpty) {
        result["cookie"] = cookie;
        return result;
      }

      // 使用默认的 ttwid cookie（只需要 ttwid 即可获取所有画质）
      result["cookie"] = kDefaultCookie;
      return result;
    } catch (e) {
      CoreLog.error(e);
      if (!(result["cookie"]?.toString().isNotEmpty ?? false)) {
        result["cookie"] = kDefaultCookie;
      }
      return result;
    }
  }

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/",
      queryParameters: {},
      header: await getRequestHeaders(),
    );

    var categoryJson = douyinCategoryJson(result);
    if (categoryJson == null) {
      throw CoreError("抖音首页里没有找到分类".t);
    }
    categories.addAll(douyinCategories(json.decode(categoryJson)));
    return categories;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(
    LiveSubCategory category, {
    int page = 1,
  }) async {
    var ids = category.id.split(',');
    var partitionId = ids[0];
    var partitionType = ids[1];

    String serverUrl =
        "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "enter_from": "link_share",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "count": '15',
        "offset": ((page - 1) * 15).toString(),
        "partition": partitionId,
        "partition_type": partitionType,
        "req_from": '2',
      },
    );
    var requestUrl = DouyinSign.getAbogusUrl(uri.toString(), kDefaultUserAgent);

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: await getRequestHeaders(),
    );
    return douyinCategoryRooms(result);
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    String serverUrl =
        "https://live.douyin.com/webcast/web/partition/detail/room/v2/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "enter_from": "link_share",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "count": '15',
        "offset": ((page - 1) * 15).toString(),
        "partition": '720',
        "partition_type": '1',
        "req_from": '2',
      },
    );
    var requestUrl = DouyinSign.getAbogusUrl(uri.toString(), kDefaultUserAgent);

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: await getRequestHeaders(),
    );
    return douyinCategoryRooms(result);
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    // 有两种roomId，一种是webRid，一种是roomId
    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // roomId一般长度为19位，例如：7376429659866598196
    // webRid是固定的，用户每次开播都是同一个webRid
    // webRid一般长度为11-12位，例如：416144012050
    // 这里简单进行判断，如果roomId长度小于15，则认为是webRid
    if (roomId.length <= 16) {
      var webRid = roomId;
      return await getRoomDetailByWebRid(webRid);
    }

    return await getRoomDetailByRoomId(roomId);
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  /// - 返回直播间信息
  Future<LiveRoomDetail> getRoomDetailByRoomId(String roomId) async {
    // 读取房间信息
    var roomData = await _getRoomDataByRoomId(roomId);

    // 通过房间信息获取WebRid
    var webRid = roomData["data"]["room"]["owner"]["web_rid"].toString();

    // 读取用户唯一ID，用于弹幕连接
    // 似乎这个参数不是必须的，先随机生成一个
    //var userUniqueId = await _getUserUniqueId(webRid);
    var userUniqueId = generateRandomNumber(12).toString();

    var room = roomData["data"]["room"];
    var owner = room["owner"];

    var status = asT<int?>(room["status"]) ?? 0;

    // roomId是一次性的，用户每次重新开播都会生成一个新的roomId
    // 所以如果roomId对应的直播间状态不是直播中，就通过webRid获取直播间信息
    if (status == 4) {
      var result = await getRoomDetailByWebRid(webRid);
      return result;
    }

    var roomStatus = status == 2;
    // reflow 不带登录（另一个域名）；登录了改用 webRid 带登录读一次，
    // 清晰度和地址取自那份。没读到时用 reflow 的（已是游客的数据，
    // 不再照游客重读接口或网页）。「播放时使用登录账号」关闭时只用 reflow
    if (roomStatus && cookie.isNotEmpty && PlayLogin.enabled) {
      try {
        CoreLog.i("抖音：房间号 $roomId 改用 webRid $webRid 带登录读直播间");
        return await _getRoomDetailByWebRidApi(webRid);
      } catch (e) {
        CoreLog.error(e);
      }
    }
    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();

    return LiveRoomDetail(
      roomId: webRid,
      title: room["title"].toString(),
      cover: roomStatus ? room["cover"]["url_list"][0].toString() : "",
      userName: owner["nickname"].toString(),
      userAvatar: owner["avatar_thumb"]["url_list"][0].toString(),
      online: roomStatus
          ? asT<int?>(room["room_view_stats"]["display_value"]) ?? 0
          : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner["signature"].toString(),
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
        // 连麦名单里去掉本直播间的主播
        anchorId: owner?["id_str"]?.toString() ?? "",
        secAnchorId: owner?["sec_uid"]?.toString() ?? "",
      ),
      data: room["stream_url"],
    );
  }

  /// 正在进行中的同房间请求，避免连续快速刷新叠加并发触发抖音风控
  final Map<String, Future<LiveRoomDetail>> _inFlightWebRid = {};

  /// 短时缓存（防止手快连点刷新在几秒内重复打接口触发 WAF）
  final Map<String, ({LiveRoomDetail detail, DateTime time})>
  _recentWebRidCache = {};
  static const Duration _kRapidRefreshCooldown = Duration(milliseconds: 2500);

  /// 通过WebRid获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> getRoomDetailByWebRid(String webRid) async {
    // 「播放时使用登录账号」关闭时照游客读（清晰度和地址都取自这份）
    var login = PlayLogin.enabled;
    var cacheKey = "$webRid|$login|$cookie";

    var cached = _recentWebRidCache[cacheKey];
    if (cached != null &&
        cached.detail.status &&
        DateTime.now().difference(cached.time) < _kRapidRefreshCooldown) {
      return cached.detail;
    }

    var inFlight = _inFlightWebRid[cacheKey];
    if (inFlight != null) {
      return await inFlight;
    }

    var future = _fetchRoomDetailByWebRid(webRid, login: login);
    _inFlightWebRid[cacheKey] = future;
    try {
      var detail = await future;
      if (detail.status) {
        _recentWebRidCache[cacheKey] = (detail: detail, time: DateTime.now());
      }
      return detail;
    } catch (e) {
      // 短时间内连续刷新触发抖音临时限流时，优先回退到 15 秒内的有效房间信息，避免直接白屏报错
      if (cached != null &&
          cached.detail.status &&
          DateTime.now().difference(cached.time) < const Duration(seconds: 15)) {
        CoreLog.w("抖音：刷新 $webRid 暂时受限，复用最近一次有效房间信息（$e）");
        return cached.detail;
      }
      rethrow;
    } finally {
      _inFlightWebRid.remove(cacheKey);
    }
  }

  Future<LiveRoomDetail> _fetchRoomDetailByWebRid(
    String webRid, {
    required bool login,
  }) async {
    try {
      var result = await _getRoomDetailByWebRidApi(webRid, login: login);
      return result;
    } catch (e) {
      CoreLog.error(e);
    }
    // 带登录没读到时稍作退避再照游客读一次，避免瞬间连发触发频率风控
    if (login && cookie.isNotEmpty) {
      await Future.delayed(const Duration(milliseconds: 350));
      try {
        CoreLog.w("抖音：带登录读直播间没成功，照游客再读一次");
        return await _getRoomDetailByWebRidApi(webRid, login: false);
      } catch (e) {
        CoreLog.error(e);
      }
    }
    await Future.delayed(const Duration(milliseconds: 350));
    return await _getRoomDetailByWebRidHtml(webRid);
  }

  /// 通过WebRid访问直播间API，从API中获取直播间信息
  /// - [webRid] 直播间RID
  /// - [login] 为 false 时照游客请求（内置的匿名 ttwid）
  /// - 返回直播间信息
  Future<LiveRoomDetail> _getRoomDetailByWebRidApi(
    String webRid, {
    bool login = true,
  }) async {
    // 读取房间信息
    var data = await _getRoomDataByApi(webRid, login: login);

    var rooms = data["data"];
    if (rooms is! List || rooms.isEmpty || rooms[0] is! Map) {
      throw CoreError("抖音接口未返回直播间数据（可能刷新过快触发限流，请稍后再试）");
    }
    var roomData = rooms[0] as Map;
    var userData = data["user"] is Map ? data["user"] as Map : const {};
    var roomId = roomData["id_str"]?.toString() ?? "";
    var mode = cookie.isEmpty
        ? "游客"
        : login
        ? "带登录"
        : PlayLogin.enabled
        ? "游客"
        : "开关关闭";
    CoreLog.i(
      "抖音读直播间 $webRid：$mode，"
      "清晰度 ${douyinQualitySummary(roomData["stream_url"])}",
    );

    // 读取用户唯一ID，用于弹幕连接
    // 似乎这个参数不是必须的，先随机生成一个
    //var userUniqueId = await _getUserUniqueId(webRid);
    var userUniqueId = generateRandomNumber(12).toString();

    var owner = roomData["owner"] is Map ? roomData["owner"] as Map : null;

    var roomStatus = (asT<int?>(roomData["status"]) ?? 0) == 2;
    var coverUrls = roomData["cover"] is Map
        ? roomData["cover"]["url_list"]
        : null;
    var ownerAvatarUrls = owner?["avatar_thumb"] is Map
        ? owner!["avatar_thumb"]["url_list"]
        : null;
    var userAvatarUrls = userData["avatar_thumb"] is Map
        ? userData["avatar_thumb"]["url_list"]
        : null;
    var viewStats = roomData["room_view_stats"] is Map
        ? roomData["room_view_stats"] as Map
        : null;

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();
    return LiveRoomDetail(
      roomId: webRid,
      title: roomData["title"]?.toString() ?? "",
      cover: roomStatus && coverUrls is List && coverUrls.isNotEmpty
          ? coverUrls[0].toString()
          : "",
      userName: roomStatus
          ? (owner?["nickname"] ?? userData["nickname"] ?? "").toString()
          : (userData["nickname"] ?? owner?["nickname"] ?? "").toString(),
      userAvatar: roomStatus
          ? (ownerAvatarUrls is List && ownerAvatarUrls.isNotEmpty
                ? ownerAvatarUrls[0].toString()
                : (userAvatarUrls is List && userAvatarUrls.isNotEmpty
                      ? userAvatarUrls[0].toString()
                      : ""))
          : (userAvatarUrls is List && userAvatarUrls.isNotEmpty
                ? userAvatarUrls[0].toString()
                : ""),
      online: roomStatus
          ? asT<int?>(viewStats?["display_value"]) ?? 0
          : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
        // 连麦名单里去掉本直播间的主播
        anchorId: owner?["id_str"]?.toString() ?? "",
        secAnchorId: owner?["sec_uid"]?.toString() ?? "",
      ),
      data: roomStatus ? (roomData["stream_url"] ?? {}) : {},
      area: LiveRoomArea.douyin(data["partition_road_map"]),
    );
  }

  /// 通过WebRid访问直播间网页，从网页HTML中获取直播间信息
  /// - [webRid] 直播间RID
  /// - 返回直播间信息
  Future<LiveRoomDetail> _getRoomDetailByWebRidHtml(String webRid) async {
    var roomData = await _getRoomDataByHtml(webRid);
    var roomStore = roomData["roomStore"] is Map ? roomData["roomStore"] as Map : null;
    var roomInfo = roomStore?["roomInfo"] is Map ? roomStore!["roomInfo"] as Map : null;
    var room = roomInfo?["room"] is Map ? roomInfo!["room"] as Map : null;
    if (room == null) {
      throw CoreError("抖音网页未返回直播间数据（可能刷新过快触发限流，请稍后再试）");
    }
    var roomId = room["id_str"]?.toString() ?? "";
    var userStore = roomData["userStore"] is Map ? roomData["userStore"] as Map : null;
    var odin = userStore?["odin"] is Map ? userStore!["odin"] as Map : null;
    var userUniqueId =
        odin?["user_unique_id"]?.toString() ?? generateRandomNumber(12).toString();

    var owner = room["owner"] is Map ? room["owner"] as Map : null;
    var anchor = roomInfo?["anchor"] is Map ? roomInfo!["anchor"] as Map : const {};
    var roomStatus = (asT<int?>(room["status"]) ?? 0) == 2;
    var coverUrls = room["cover"] is Map ? room["cover"]["url_list"] : null;
    var ownerAvatarUrls = owner?["avatar_thumb"] is Map
        ? owner!["avatar_thumb"]["url_list"]
        : null;
    var anchorAvatarUrls = anchor["avatar_thumb"] is Map
        ? anchor["avatar_thumb"]["url_list"]
        : null;
    var viewStats = room["room_view_stats"] is Map
        ? room["room_view_stats"] as Map
        : null;

    // 主要是为了获取cookie,用于弹幕websocket连接
    var headers = await getRequestHeaders();

    return LiveRoomDetail(
      roomId: webRid,
      title: room["title"]?.toString() ?? "",
      cover: roomStatus && coverUrls is List && coverUrls.isNotEmpty
          ? coverUrls[0].toString()
          : "",
      userName: roomStatus
          ? (owner?["nickname"] ?? anchor["nickname"] ?? "").toString()
          : (anchor["nickname"] ?? owner?["nickname"] ?? "").toString(),
      userAvatar: roomStatus
          ? (ownerAvatarUrls is List && ownerAvatarUrls.isNotEmpty
                ? ownerAvatarUrls[0].toString()
                : (anchorAvatarUrls is List && anchorAvatarUrls.isNotEmpty
                      ? anchorAvatarUrls[0].toString()
                      : ""))
          : (anchorAvatarUrls is List && anchorAvatarUrls.isNotEmpty
                ? anchorAvatarUrls[0].toString()
                : ""),
      online: roomStatus
          ? asT<int?>(viewStats?["display_value"]) ?? 0
          : 0,
      status: roomStatus,
      url: "https://live.douyin.com/$webRid",
      introduction: owner?["signature"]?.toString() ?? "",
      notice: "",
      danmakuData: DouyinDanmakuArgs(
        webRid: webRid,
        roomId: roomId,
        userId: userUniqueId,
        cookie: headers["cookie"],
        // 连麦名单里去掉本直播间的主播
        anchorId: owner?["id_str"]?.toString() ?? "",
        secAnchorId: owner?["sec_uid"]?.toString() ?? "",
      ),
      data: roomStatus ? (room["stream_url"] ?? {}) : {},
      // 网页里的 roomInfo 和接口的 data 是同一份
      area: LiveRoomArea.douyin(
        roomInfo?["partition_road_map"],
      ),
    );
  }

  /// 读取用户的唯一ID
  /// - [webRid] 直播间RID
  // ignore: unused_element
  Future<String> _getUserUniqueId(String webRid) async {
    try {
      var webInfo = await _getRoomDataByHtml(webRid);
      return webInfo["userStore"]["odin"]["user_unique_id"].toString();
    } catch (e) {
      return generateRandomNumber(12).toString();
    }
  }

  /// 进入直播间前需要先获取cookie
  /// - [webRid] 直播间RID
  ///
  /// 网页按游客读，这里也只带内置的匿名 ttwid，不带用户的 Cookie
  Future<String> _getWebCookie(String webRid) async {
    var headResp = await HttpClient.instance.head(
      "https://live.douyin.com/$webRid",
      header: <String, dynamic>{...headers, "cookie": kDefaultCookie},
    );
    var dyCookie = "";
    headResp.headers["set-cookie"]?.forEach((element) {
      var cookie = element.split(";")[0];
      if (cookie.contains("ttwid")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("__ac_nonce")) {
        dyCookie += "$cookie;";
      }
      if (cookie.contains("msToken")) {
        dyCookie += "$cookie;";
      }
    });
    return dyCookie;
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  Future<Map> _getRoomDataByHtml(String webRid) async {
    var dyCookie = await _getWebCookie(webRid);
    if (dyCookie.isEmpty) {
      dyCookie = kDefaultCookie;
    }
    var result = await HttpClient.instance.getText(
      "https://live.douyin.com/$webRid",
      queryParameters: {},
      header: {
        "Authority": kDefaultAuthority,
        "Referer": kDefaultReferer,
        "Cookie": dyCookie,
        "User-Agent": kDefaultUserAgent,
      },
    );
    return douyinRoomPageState(result);
  }

  /// 通过webRid获取直播间Web信息
  /// - [webRid] 直播间RID
  /// - [login] 为 false 时不带用户的 Cookie，用内置的匿名 ttwid
  Future<Map> _getRoomDataByApi(String webRid, {bool login = true}) async {
    String serverUrl = "https://live.douyin.com/webcast/room/web/enter/";

    // 提前获取 headers
    var requestHeader = login
        ? await getRequestHeaders()
        : <String, dynamic>{...headers, "cookie": kDefaultCookie};

    // 使用动态 Referer（包含房间号，参考 DouyinLiveRecorder）
    requestHeader["Referer"] = "https://live.douyin.com/$webRid";

    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "aid": '6383',
        "app_name": "douyin_web",
        "live_id": '1',
        "device_platform": "web",
        "language": "zh-CN",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Chrome",
        "browser_version": "125.0.0.0",
        "web_rid": webRid,
        "msToken": "",
      },
    );
    var requestUrl = DouyinSign.getAbogusUrl(uri.toString(), kDefaultUserAgent);

    var result = await HttpClient.instance.getJson(
      requestUrl,
      header: requestHeader,
    );

    if (result is! Map || result["data"] is! Map) {
      throw Exception("抖音返回的数据格式不对".t);
    }

    return result["data"];
  }

  @override
  List<LiveRankBoard> get rankBoards => kDouyinRankBoards;

  /// 在线观众榜（要 a_bogus 签名）。房间号、主播的 id 和 sec_uid 进直播间时已经存在
  /// 弹幕参数里，没有时再读一次房间信息。
  @override
  Future<LiveRankList> getRank(
    String boardId, {
    required LiveRoomDetail detail,
  }) async {
    if (boardId != "online") {
      throw CoreError("不支持这个榜单".t);
    }
    var webRid = detail.roomId;
    var args = detail.danmakuData;
    var roomId = "";
    var anchorId = "";
    var secAnchorId = "";
    if (args is DouyinDanmakuArgs) {
      webRid = args.webRid.isEmpty ? webRid : args.webRid;
      roomId = args.roomId;
      anchorId = args.anchorId;
      secAnchorId = args.secAnchorId;
    }
    if (roomId.isEmpty || anchorId.isEmpty || secAnchorId.isEmpty) {
      var data = await _getRoomDataByApi(webRid);
      var rooms = data["data"];
      var room = rooms is List && rooms.isNotEmpty ? rooms.first : const {};
      var owner = room["owner"] ?? data["user"] ?? const {};
      if (roomId.isEmpty) roomId = room["id_str"]?.toString() ?? "";
      if (anchorId.isEmpty) anchorId = owner["id_str"]?.toString() ?? "";
      if (secAnchorId.isEmpty) secAnchorId = owner["sec_uid"]?.toString() ?? "";
    }
    if (roomId.isEmpty || anchorId.isEmpty || secAnchorId.isEmpty) {
      throw CoreError("没有读取到直播间信息，可能还没有开播".t);
    }
    var header = await getRequestHeaders();
    header = {...header, "Referer": "https://live.douyin.com/$webRid"};
    var uri = Uri.parse("https://live.douyin.com/webcast/ranklist/audience/")
        .replace(
          queryParameters: {
            "aid": "6383",
            "app_name": "douyin_web",
            "live_id": "1",
            "device_platform": "web",
            "language": "zh-CN",
            "enter_from": "link_share",
            "cookie_enabled": "true",
            "screen_width": "1920",
            "screen_height": "1080",
            "browser_language": "zh-CN",
            "browser_platform": "Win32",
            "browser_name": "Chrome",
            "browser_version": "125.0.0.0",
            "webcast_sdk_version": "2450",
            "room_id": roomId,
            "anchor_id": anchorId,
            "sec_anchor_id": secAnchorId,
            "rank_type": "30",
          },
        );
    var url = DouyinSign.getAbogusUrl(uri.toString(), kDefaultUserAgent);
    var result = await HttpClient.instance.getJson(url, header: header);
    return parseDouyinAudienceRank(result);
  }

  /// 通过roomId获取直播间信息
  /// - [roomId] 直播间ID
  ///
  /// webcast.amemv.com 不是 douyin.com，用户的 Cookie 不发过去，
  /// 只带内置的匿名 ttwid（没登录时一直如此）
  Future<Map> _getRoomDataByRoomId(String roomId) async {
    var result = await HttpClient.instance.getJson(
      'https://webcast.amemv.com/webcast/room/reflow/info/',
      queryParameters: {
        "type_id": 0,
        "live_id": 1,
        "room_id": roomId,
        "sec_user_id": "",
        "version_code": "99.99.99",
        "app_id": 6383,
      },
      header: <String, dynamic>{...headers, "cookie": kDefaultCookie},
    );
    return result;
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) async {
    List<LivePlayQuality> qualities = [];

    try {
      var liveCoreData = detail.data["live_core_sdk_data"];

      if (liveCoreData == null) {
        return qualities;
      }

      var pullData = liveCoreData["pull_data"];

      if (pullData == null) {
        return qualities;
      }

      var options = pullData["options"];

      var qulityList = options is Map ? options["qualities"] : null;
      if (qulityList is! List) {
        return qualities;
      }

      var streamData = pullData["stream_data"]?.toString() ?? "";

      // stream_data 是 JSON 时按 sdk_key 取；不是（或解析失败）时按名称从
      // flv_pull_url / hls_pull_url_map 里取
      Map? qualityData;
      if (streamData.startsWith('{')) {
        try {
          var decoded = json.decode(streamData);
          if (decoded is Map && decoded["data"] is Map) {
            qualityData = decoded["data"];
          }
        } catch (e) {
          CoreLog.error(e);
        }
      }

      // 每一项单独处理，一项数据有问题时跳过这一项
      for (var quality in qulityList) {
        try {
          if (quality is! Map) {
            continue;
          }
          var name = quality["name"]?.toString() ?? "";
          if (name.isEmpty) {
            continue;
          }
          var level =
              asT<int?>(quality["level"]) ??
              int.tryParse("${quality["level"]}") ??
              0;
          List<String> urls = [];
          if (qualityData != null) {
            var stream = qualityData[quality["sdk_key"]?.toString()];
            var main = stream is Map ? stream["main"] : null;
            if (main is Map) {
              var flvUrl = main["flv"]?.toString() ?? "";
              if (flvUrl.isNotEmpty) {
                urls.add(flvUrl);
              }
              var hlsUrl = main["hls"]?.toString() ?? "";
              if (hlsUrl.isNotEmpty) {
                urls.add(hlsUrl);
              }
            }
          } else if (detail.data is Map) {
            urls = douyinLegacyPlayUrls(detail.data, name);
          }
          if (urls.isNotEmpty) {
            qualities.add(
              LivePlayQuality(quality: name, sort: level, data: urls),
            );
          }
        } catch (e) {
          CoreLog.error(e);
        }
      }
      // stream_data 里还有一路只有声音的（ao，清晰度列表里没有它）：作“仅音频”，放在最后
      var audio = qualities.isEmpty ? null : douyinAudioOnlyUrls(qualityData);
      if (audio != null) {
        qualities.add(
          LivePlayQuality(
            quality: "仅音频",
            sort: -1,
            data: audio,
            audioOnly: true,
          ),
        );
      }
    } catch (e, stackTrace) {
      CoreLog.error(e);
      CoreLog.error(stackTrace);
    }
    // var qualityData = json.decode(
    //     detail.data["live_core_sdk_data"]["pull_data"]["stream_data"])["data"];

    qualities.sort((a, b) => b.sort.compareTo(a.sort));
    _logDebug("获取到的画质列表: ${qualities.map((q) => q.quality).toList()}");
    return qualities;
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    // 返回列表的副本，防止外部 clear() 影响原始数据
    return LivePlayUrl(urls: List<String>.from(quality.data));
  }

  /// iOS 系统画中画（AVPlayer）用的 HLS 地址
  ///
  /// 直播间数据里每个清晰度都同时有 FLV 和 HLS，取所选清晰度的 HLS（见 [parseDouyinHlsUrls]）；
  /// 取不到时退回清晰度列表里记下的 m3u8 地址。
  /// 所选清晰度是 HEVC 或没有 HLS 时改用别的一档，servedQuality 是那一档的
  /// 名称，servedNote 按原因写。
  /// 所选清晰度是 HEVC、H.264 里也没有带 HLS 的一档时返回 null
  /// （App 改用 mpv 画中画）：清晰度列表里的 m3u8 是 HEVC 的 TS，
  /// 不交给 AVPlayer
  @override
  Future<LivePlayUrl?> getAvPlayerUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    // 仅音频没有画面，不开系统画中画
    if (quality.audioOnly) {
      return null;
    }
    String? served;
    var hevc = false;
    var hevcOnly = false;
    var urls = parseDouyinHlsUrls(
      detail.data,
      quality: quality.quality,
      level: quality.sort,
      served: (name, isHevc) {
        served = name;
        hevc = isHevc;
      },
      hevcOnly: () => hevcOnly = true,
    );
    if (hevcOnly) {
      return null;
    }
    if (urls.isNotEmpty && served != null && served != quality.quality) {
      return LivePlayUrl(
        urls: urls,
        servedQuality: served,
        servedNote: hevc
            ? "画中画不支持 HEVC 编码，已改用 H.264 编码的一档".t
            : "所选清晰度没有可用于画中画的地址".t,
      );
    }
    if (urls.isEmpty && quality.data is List) {
      urls = (quality.data as List)
          .map((e) => e.toString())
          .where(isHlsPlayUrl)
          .toList();
    }
    if (urls.isEmpty) {
      return null;
    }
    return LivePlayUrl(urls: urls);
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    String serverUrl = "https://www.douyin.com/aweme/v1/web/live/search/";
    var uri = Uri.parse(serverUrl).replace(
      scheme: "https",
      port: 443,
      queryParameters: {
        "device_platform": "webapp",
        "aid": "6383",
        "channel": "channel_pc_web",
        "search_channel": "aweme_live",
        "keyword": keyword,
        "search_source": "switch_tab",
        "query_correct_type": "1",
        "is_filter_search": "0",
        "from_group_id": "",
        "offset": ((page - 1) * 10).toString(),
        "count": "10",
        "pc_client_type": "1",
        "version_code": "170400",
        "version_name": "17.4.0",
        "cookie_enabled": "true",
        "screen_width": "1980",
        "screen_height": "1080",
        "browser_language": "zh-CN",
        "browser_platform": "Win32",
        "browser_name": "Edge",
        "browser_version": "125.0.0.0",
        "browser_online": "true",
        "engine_name": "Blink",
        "engine_version": "125.0.0.0",
        "os_name": "Windows",
        "os_version": "10",
        "cpu_core_num": "12",
        "device_memory": "8",
        "platform": "PC",
        "downlink": "10",
        "effective_type": "4g",
        "round_trip_time": "100",
        "webid": "7382872326016435738",
      },
    );
    //var requlestUrl = await getAbogusUrl(uri.toString());
    var requlestUrl = uri.toString();
    var dyCookie = await _searchCookie();

    var result = await HttpClient.instance.getJson(
      requlestUrl,
      queryParameters: {},
      header: {
        "Authority": 'www.douyin.com',
        'accept': 'application/json, text/plain, */*',
        'accept-language': 'zh-CN,zh;q=0.9,en;q=0.8',
        'cookie': dyCookie,
        'priority': 'u=1, i',
        'referer':
            'https://www.douyin.com/search/${Uri.encodeComponent(keyword)}?type=live',
        'sec-ch-ua':
            '"Microsoft Edge";v="125", "Chromium";v="125", "Not.A/Brand";v="24"',
        'sec-ch-ua-mobile': '?0',
        'sec-ch-ua-platform': '"Windows"',
        'sec-fetch-dest': 'empty',
        'sec-fetch-mode': 'cors',
        'sec-fetch-site': 'same-origin',
        'user-agent': kDefaultUserAgent,
      },
    );
    // 没登录时抖音返回 status_code 2483（“请先登录，再继续搜索吧”），
    // 抛出 LoginRequiredError 提示去登录，不当成没有结果
    var items = parseDouyinLiveSearch(result);
    return LiveSearchRoomResult(hasMore: items.length >= 10, items: items);
  }

  /// 匿名 Cookie 和取到的时间（几分钟内复用，翻页、重搜不用每次 HEAD）
  String _anonymousCookie = "";
  DateTime? _anonymousCookieTime;

  /// 搜索用的 Cookie：用户设置了（登录后的）Cookie 时用它，缺 ttwid 时补上匿名的；
  /// 没有设置时和以前一样，用 HEAD live.douyin.com 拿到的匿名 ttwid、__ac_nonce
  Future<String> _searchCookie() async {
    var user = cookie.trim();
    if (user.isNotEmpty && user.contains("ttwid=")) {
      return user;
    }
    var time = _anonymousCookieTime;
    if (_anonymousCookie.isNotEmpty &&
        time != null &&
        DateTime.now().difference(time) < const Duration(minutes: 5)) {
      return user.isEmpty
          ? _anonymousCookie
          : (user.endsWith(";")
                ? "$user$_anonymousCookie"
                : "$user;$_anonymousCookie");
    }
    var anonymous = "";
    try {
      var headResp = await HttpClient.instance.head(
        'https://live.douyin.com',
        header: headers,
      );
      headResp.headers["set-cookie"]?.forEach((element) {
        var item = element.split(";")[0];
        if (item.contains("ttwid") || item.contains("__ac_nonce")) {
          anonymous += "$item;";
        }
      });
    } catch (e) {
      if (user.isEmpty) rethrow;
    }
    if (anonymous.isNotEmpty) {
      _anonymousCookie = anonymous;
      _anonymousCookieTime = DateTime.now();
    }
    if (user.isEmpty) {
      return anonymous;
    }
    return user.endsWith(";") ? "$user$anonymous" : "$user;$anonymous";
  }

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    throw Exception("抖音暂不支持搜索主播，请直接搜索直播间".t);
  }

  /// 搜索联想：抖音的联想（search/sug）是全站的视频词，搜主播又要登录，所以没有联想；
  /// App 只显示本地匹配（关注、看过）
  @override
  Future<List<LiveSuggestion>> getSearchSuggestions(String keyword) async {
    return [];
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var result = await getRoomDetail(roomId: roomId);
    return result.status;
  }

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) {
    return Future.value(<LiveSuperChatMessage>[]);
  }

  //生成指定长度的16进制随机字符串
  String generateRandomString(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(16));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item.toRadixString(16));
    }
    return stringBuffer.toString();
  }

  // 生成随机的数字
  int generateRandomNumber(int length) {
    var random = Random.secure();
    var values = List<int>.generate(length, (i) => random.nextInt(10));
    StringBuffer stringBuffer = StringBuffer();
    for (var item in values) {
      stringBuffer.write(item);
    }
    return int.tryParse(stringBuffer.toString()) ??
        Random().nextInt(1000000000);
  }
}

/// 日志用：stream_url 里列出的清晰度，如“原画/蓝光/超清”。
/// 抖音标了 disable 的一档后面加“(disable)”；没有列表时是“无”
String douyinQualitySummary(dynamic streamUrl) {
  var liveCoreData = streamUrl is Map ? streamUrl["live_core_sdk_data"] : null;
  var pullData = liveCoreData is Map ? liveCoreData["pull_data"] : null;
  var options = pullData is Map ? pullData["options"] : null;
  var list = options is Map ? options["qualities"] : null;
  var items = [
    for (var item in list is List ? list : const [])
      if (item is Map && "${item["name"] ?? ""}".isNotEmpty)
        "${item["name"]}"
            "${"${item["disable"] ?? 0}" == "0" ? "" : "(disable)"}",
  ];
  return items.isEmpty ? "无" : items.reversed.join("/");
}

/// 从抖音直播间的 stream_url 里取出清晰度 [quality]（等级 [level]）的 HLS 地址
///
/// 对应关系和 [DouyinSite.getPlayQualites] 一样：
/// - live_core_sdk_data.pull_data.stream_data 是 JSON 时，按 options.qualities 里
///   同名清晰度的 sdk_key 取 data[sdk_key].main.hls；
/// - 否则按名称从 hls_pull_url_map 里取（见 [douyinLegacyPlayUrls]）。
/// 改用别的一档时，用那一档的名称调用 [served]，hevc 为 true 表示原因是
/// 所选清晰度为 HEVC（否则是这一档没有 HLS 地址）。
/// 所选清晰度是 HEVC、H.264 里也没有带 HLS 的一档时调用 [hevcOnly]。
/// 没有时返回空列表
List<String> parseDouyinHlsUrls(
  dynamic streamUrl, {
  required String quality,
  required int level,
  void Function(String quality, bool hevc)? served,
  void Function()? hevcOnly,
}) {
  if (streamUrl is! Map) {
    return [];
  }
  var urls = <String>[];
  void add(dynamic url) {
    var text = url?.toString().trim() ?? "";
    if (isHlsPlayUrl(text) && !urls.contains(text)) {
      urls.add(text);
    }
  }

  var liveCoreData = streamUrl["live_core_sdk_data"];
  var pullData = liveCoreData is Map ? liveCoreData["pull_data"] : null;
  var streamData = pullData is Map
      ? pullData["stream_data"]?.toString() ?? ""
      : "";
  Map? data;
  if (streamData.startsWith("{")) {
    try {
      var decoded = json.decode(streamData);
      data = decoded is Map && decoded["data"] is Map ? decoded["data"] : null;
    } catch (_) {
      data = null;
    }
  }
  // stream_data 不是 JSON 时没有 main，只看 v_codec
  Map? mainOf(Map item) {
    var stream = data?[item["sdk_key"]?.toString()];
    var main = stream is Map ? stream["main"] : null;
    return main is Map ? main : null;
  }

  // HEVC 的 HLS 是 TS 封装，AVPlayer 播不了（HEVC 只能用 fMP4）
  bool hevc(Map item) {
    var codec = item["v_codec"]?.toString() ?? "";
    var params = mainOf(item)?["sdk_params"];
    try {
      var decoded = params is String ? json.decode(params) : params;
      if (decoded is Map) {
        codec = "$codec ${decoded["VCodec"] ?? ""}";
      }
    } catch (_) {}
    codec = codec.toLowerCase();
    return codec.contains("265") ||
        codec.contains("hevc") ||
        codec.contains("bytevc1");
  }

  var options = pullData is Map ? pullData["options"] : null;
  var qualities = options is Map ? options["qualities"] : null;
  var items = (qualities is List ? qualities : const [])
      .whereType<Map>()
      .toList();
  var matched = items.where((e) => e["name"]?.toString() == quality).toList()
    // 同名时用等级区分
    ..sort(
      (a, b) =>
          (asT<int?>(a["level"]) == level ? 0 : 1) -
          (asT<int?>(b["level"]) == level ? 0 : 1),
    );
  // H.264 里等级最高的一档开始
  List<Map> h264() => items.where((e) => !hevc(e)).toList()
    ..sort(
      (a, b) => (asT<int?>(b["level"]) ?? 0).compareTo(
        asT<int?>(a["level"]) ?? 0,
      ),
    );
  if (data != null) {
    for (var item in matched.where((e) => !hevc(e))) {
      add(mainOf(item)?["hls"]);
    }
    if (urls.isEmpty && matched.isNotEmpty) {
      // 所选清晰度是 HEVC 或没有 HLS：改用 H.264 里等级最高的
      var isHevc = matched.any(hevc);
      for (var item in h264()) {
        add(mainOf(item)?["hls"]);
        if (urls.isNotEmpty) {
          var name = item["name"]?.toString() ?? "";
          if (name.isNotEmpty) {
            served?.call(name, isHevc);
          }
          break;
        }
      }
      if (urls.isEmpty && isHevc) {
        hevcOnly?.call();
      }
    }
    return urls;
  }
  if (matched.isNotEmpty && matched.every(hevc)) {
    // 所选清晰度是 HEVC：按名称改用 H.264 里等级最高、有 HLS 的一档
    for (var item in h264()) {
      var name = item["name"]?.toString() ?? "";
      if (name.isEmpty) {
        continue;
      }
      for (var url in douyinLegacyPlayUrls(streamUrl, name)) {
        add(url);
      }
      if (urls.isNotEmpty) {
        served?.call(name, true);
        break;
      }
    }
    if (urls.isEmpty) {
      hevcOnly?.call();
    }
    return urls;
  }
  for (var url in douyinLegacyPlayUrls(streamUrl, quality)) {
    add(url);
  }
  return urls;
}

/// flv_pull_url / hls_pull_url_map 的键对应的清晰度名称，
/// stream_url 里没有 resolution_name 时用
const Map<String, String> _kDouyinResolutionNames = {
  "ORIGION": "原画",
  "FULL_HD1": "蓝光",
  "HD1": "超清",
  "SD2": "高清",
  "SD1": "标清",
};

/// stream_data 不是 JSON 时，清晰度 [name] 的 FLV 和 HLS 地址（先 FLV 后 HLS）
///
/// flv_pull_url / hls_pull_url_map 的顺序和等级无关，按名称对应的键取：
/// 键名用 resolution_name，没有时用 [_kDouyinResolutionNames]。
/// 原画（ORIGION）不在表里时，用顶层的 rtmp_pull_url / hls_pull_url，
/// 前提是它不是表里已有的某一档，也不是看得出的转码档或纯音频
/// （见 [_douyinMaybeSource]）。对不上时返回空列表
List<String> douyinLegacyPlayUrls(Map streamUrl, String name) {
  String? key;
  var names = streamUrl["resolution_name"];
  if (names is Map) {
    for (var entry in names.entries) {
      if (entry.value?.toString() == name) {
        key = entry.key.toString();
        break;
      }
    }
  }
  if (key == null) {
    for (var entry in _kDouyinResolutionNames.entries) {
      if (entry.value == name) {
        key = entry.key;
        break;
      }
    }
  }
  if (key == null) {
    return [];
  }
  String pathOf(dynamic url) {
    var text = url?.toString() ?? "";
    return Uri.tryParse(text)?.path ?? text;
  }

  String pick(String mapKey, String topKey) {
    var map = streamUrl[mapKey];
    var url = map is Map ? map[key]?.toString() ?? "" : "";
    if (url.isEmpty && key == "ORIGION") {
      var top = streamUrl[topKey]?.toString() ?? "";
      var listed = map is Map ? map.values.map(pathOf).toSet() : <String>{};
      if (top.startsWith("http") &&
          !listed.contains(pathOf(top)) &&
          _douyinMaybeSource(top)) {
        url = top;
      }
    }
    return url;
  }

  return [
    pick("flv_pull_url", "rtmp_pull_url"),
    pick("hls_pull_url_map", "hls_pull_url"),
  ].where((e) => e.isNotEmpty).toList();
}

/// 顶层地址是直播间的默认档，不一定是源流（源流如 stream-…_or4）。
/// 文件名带转码档的后缀（_md、_ld、_sd、_hd、_uhd）或带 only_audio=1
/// （纯音频）时不是源流。纯音频按参数判断：没有后缀的 stream-….flv
/// 可能是别的推流方式的源流。HLS 也有 stream-…_or4/playlist.m3u8 的写法
bool _douyinMaybeSource(String url) {
  var uri = Uri.tryParse(url);
  var audio = RegExp(r"[?&]only_audio=([^&#]*)").firstMatch(url)?.group(1);
  if (audio != null && audio.isNotEmpty && audio != "0") {
    return false;
  }
  var segments = [
    for (var e in uri?.pathSegments ?? const <String>[])
      if (e.isNotEmpty) e,
  ];
  if (segments.isEmpty) {
    return false;
  }
  var stem = segments.last;
  var dot = stem.lastIndexOf(".");
  if (dot > 0) {
    stem = stem.substring(0, dot);
  }
  if ((stem == "playlist" || stem == "index") && segments.length > 1) {
    stem = segments[segments.length - 2];
  }
  var at = stem.lastIndexOf("_");
  if (at < 0) {
    return true;
  }
  var tier = stem.substring(at + 1).toLowerCase();
  return !const {"md", "ld", "sd", "hd", "uhd"}.contains(tier);
}

/// 抖音直播间网页里的页面数据（state），取不到时抛出异常
///
/// stream_url 的 stream_data 在网页里是对文本块的引用（如 "$13"），
/// 这里换成文本块的原文（各档的 JSON），和接口返回的一样
Map douyinRoomPageState(String html) {
  var renderData =
      RegExp(
        r'\{\\"state\\":\{\\"appStore.*?\]\\n',
      ).firstMatch(html)?.group(0) ??
      "";
  var str = renderData
      .trim()
      .replaceAll('\\"', '"')
      .replaceAll(r"\\", r"\")
      .replaceAll(']\\n', "");
  var renderDataJson = json.decode(str);
  Map state = renderDataJson["state"];
  try {
    var room = state["roomStore"]?["roomInfo"]?["room"];
    var streamUrl = room is Map ? room["stream_url"] : null;
    var liveCoreData = streamUrl is Map
        ? streamUrl["live_core_sdk_data"]
        : null;
    var pullData = liveCoreData is Map ? liveCoreData["pull_data"] : null;
    var ref = pullData is Map ? pullData["stream_data"]?.toString() : null;
    var match = RegExp(r'^\$([0-9a-f]+)$').firstMatch(ref ?? "");
    if (match != null) {
      var text = douyinPageTextChunk(html, match.group(1)!);
      var decoded = text != null && text.startsWith("{")
          ? json.decode(text)
          : null;
      if (decoded is Map && decoded["data"] is Map) {
        pullData["stream_data"] = text;
      }
    }
  } catch (e) {
    CoreLog.error(e);
  }
  return state;
}

/// 网页（React 服务端渲染）里编号为 [id] 的文本块原文，找不到时返回 null
///
/// 数据分在多个 self.__pace_f.push([1,"…"]) 的字符串里，连起来后
/// 每一行是 "<十六进制编号>:<类型>…"。文本块是 "<id>:T<十六进制字节数>,"，
/// 后面紧跟这么多字节（UTF-8）的原文。原文后面不一定有换行，
/// 下一行可能直接接着；别的行到换行为止。所以逐行往下走，文本块按字节数跳过
String? douyinPageTextChunk(String html, String id) {
  const push = 'self.__pace_f.push([1,"';
  var payload = StringBuffer();
  var at = html.indexOf(push);
  while (at >= 0) {
    var begin = at + push.length - 1;
    // 找到字符串结尾的引号（跳过转义）
    var end = begin + 1;
    while (end < html.length && html.codeUnitAt(end) != 0x22) {
      end += html.codeUnitAt(end) == 0x5c ? 2 : 1;
    }
    if (end >= html.length) {
      break;
    }
    try {
      payload.write(json.decode(html.substring(begin, end + 1)));
    } catch (_) {}
    at = html.indexOf(push, end + 1);
  }
  var bytes = utf8.encode(payload.toString());
  bool isHex(int c) => (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66);
  // 从 [from] 起读十六进制数字，返回读完的位置
  int hexEnd(int from) {
    var at = from;
    while (at < bytes.length && isHex(bytes[at])) {
      at++;
    }
    return at;
  }

  // 下一行的开头
  int nextLine(int from) {
    var at = bytes.indexOf(0x0a, from);
    return at < 0 ? bytes.length : at + 1;
  }

  var pos = 0;
  while (pos < bytes.length) {
    var start = pos;
    var idEnd = hexEnd(start);
    if (idEnd == start || idEnd >= bytes.length || bytes[idEnd] != 0x3a) {
      // 不是一行的开头（空行等）：到下一行
      pos = nextLine(start);
      continue;
    }
    var rowId = String.fromCharCodes(bytes, start, idEnd);
    var tag = idEnd + 1;
    if (tag >= bytes.length || bytes[tag] != 0x54) {
      pos = nextLine(tag);
      continue;
    }
    var sizeEnd = hexEnd(tag + 1);
    if (sizeEnd == tag + 1 ||
        sizeEnd >= bytes.length ||
        bytes[sizeEnd] != 0x2c) {
      pos = nextLine(tag);
      continue;
    }
    var size = int.parse(
      String.fromCharCodes(bytes, tag + 1, sizeEnd),
      radix: 16,
    );
    var begin = sizeEnd + 1;
    var end = begin + size;
    if (end > bytes.length) {
      // 文本块被截断，后面的行也对不上了
      return null;
    }
    if (rowId == id) {
      try {
        return utf8.decode(bytes.sublist(begin, end));
      } catch (_) {
        return null;
      }
    }
    pos = end;
  }
  return null;
}

/// 从抖音直播首页取出分类数组（categoryData）的 JSON 文本，找不到时返回 null。
///
/// 数据在页面脚本的字符串里，多了一层转义（\"、\\），后面紧接着别的组件数据，
/// 位置和结构常变。这里找到 categoryData 后去掉一层转义，再按括号配对截出整个数组
String? douyinCategoryJson(String html) {
  const escapedKey = r'\"categoryData\":';
  const plainKey = '"categoryData":';
  var escaped = true;
  var at = html.indexOf(escapedKey);
  var keyLength = escapedKey.length;
  if (at < 0) {
    escaped = false;
    at = html.indexOf(plainKey);
    keyLength = plainKey.length;
  }
  if (at < 0) {
    return null;
  }
  var start = html.indexOf('[', at + keyLength);
  if (start < 0) {
    return null;
  }
  // 1. 去掉一层转义：\" → "，\\ → \，其它（\n、& 等）原样保留
  var end = min(html.length, start + 2000000);
  var text = html.substring(start, end);
  if (escaped) {
    var out = StringBuffer();
    for (var i = 0; i < text.length; i++) {
      var c = text[i];
      if (c == r'\' && i + 1 < text.length) {
        var next = text[i + 1];
        if (next == '"' || next == r'\') {
          out.write(next);
          i++;
          continue;
        }
      }
      out.write(c);
    }
    text = out.toString();
  }
  // 2. 按括号配对截出整个数组，字符串里的括号不算
  var depth = 0;
  var inString = false;
  for (var i = 0; i < text.length; i++) {
    var c = text[i];
    if (inString) {
      if (c == r'\') {
        i++;
      } else if (c == '"') {
        inString = false;
      }
      continue;
    }
    if (c == '"') {
      inString = true;
    } else if (c == '[' || c == '{') {
      depth++;
    } else if (c == ']' || c == '}') {
      depth--;
      if (depth == 0) {
        return text.substring(0, i + 1);
      }
    }
  }
  return null;
}

/// 抖音的分类数组（[douyinCategoryJson] 解码后的）转成分类，一层套一层不限层数。
///
/// 每个一级分类的第一项是它自己（看这一类的全部直播），这一项的下一层是一级分类下面的各项，
/// 分类页据此在房间上方显示一排「全部」和下一层
List<LiveCategory> douyinCategories(List<dynamic> data) {
  var categories = <LiveCategory>[];
  for (var item in data) {
    if (item is! Map || item["partition"] is! Map) {
      continue;
    }
    var partition = item["partition"] as Map;
    var id = _douyinPartitionId(partition);
    var name = partition["title"]?.toString() ?? "";
    var subs = _douyinSubCategories(item["sub_partition"], id);
    categories.add(
      LiveCategory(
        id: id,
        name: name,
        children: [
          LiveSubCategory(
            id: id,
            name: name,
            parentId: id,
            pic: _douyinPartitionPic(partition),
            children: subs,
          ),
          ...subs,
        ],
      ),
    );
  }
  return categories;
}

List<LiveSubCategory> _douyinSubCategories(dynamic list, String parentId) {
  if (list is! List) {
    return const [];
  }
  var result = <LiveSubCategory>[];
  for (var item in list) {
    if (item is! Map || item["partition"] is! Map) {
      continue;
    }
    var partition = item["partition"] as Map;
    var id = _douyinPartitionId(partition);
    result.add(
      LiveSubCategory(
        id: id,
        name: partition["title"]?.toString() ?? "",
        parentId: parentId,
        pic: _douyinPartitionPic(partition),
        children: _douyinSubCategories(item["sub_partition"], id),
      ),
    );
  }
  return result;
}

/// 房间列表接口要的是“分类号,类型”
String _douyinPartitionId(Map partition) =>
    '${partition["id_str"]},${partition["type"]}';

/// 抖音给了图标时用它（现在网页数据里没有，留着以后有了能用）；没有时返回空，App 按名字配图标
String _douyinPartitionPic(Map partition) {
  for (var key in const [
    "icon",
    "icon_url",
    "image",
    "image_url",
    "cover",
    "pic",
  ]) {
    var value = partition[key];
    if (value is Map) {
      value = value["url_list"];
    }
    if (value is List && value.isNotEmpty) {
      value = value.first;
    }
    if (value is String &&
        (value.startsWith("http") || value.startsWith("//"))) {
      return value;
    }
  }
  return "";
}

/// 分类（和推荐）的房间列表。抖音访问太频繁时回 444（HTTP 状态码或者 status_code），
/// 这时报 444，App 提示请稍后再试。
/// 回答里没有“还有没有下一页”，也没核实过一页不满 15 个是否就是最后一页，
/// 所以有房间就当还有下一页，App 读到空页为止
LiveCategoryResult douyinCategoryRooms(dynamic result) {
  if (result is Map && result["status_code"] == 444) {
    throw CoreError("", statusCode: 444);
  }
  var list = result["data"]["data"] as List;
  var hasMore = list.isNotEmpty;
  var items = <LiveRoomItem>[];
  for (var item in list) {
    var roomItem = LiveRoomItem(
      roomId: item["web_rid"],
      title: item["room"]["title"].toString(),
      cover: item["room"]["cover"]["url_list"][0].toString(),
      userName: item["room"]["owner"]["nickname"].toString(),
      online:
          int.tryParse(
            item["room"]["room_view_stats"]["display_value"].toString(),
          ) ??
          0,
    );
    items.add(roomItem);
  }
  return LiveCategoryResult(hasMore: hasMore, items: items);
}

/// stream_data 里只有声音的一路（ao）的地址（FLV、HLS），没有时返回 null。
/// 它的 sdk_params 里码率、帧率都是 0
List<String>? douyinAudioOnlyUrls(Map? streamData) {
  var stream = streamData?["ao"];
  var main = stream is Map ? stream["main"] : null;
  if (main is! Map) {
    return null;
  }
  var urls = [
    for (var key in const ["flv", "hls"])
      if ((main[key]?.toString() ?? "").isNotEmpty) main[key].toString(),
  ];
  return urls.isEmpty ? null : urls;
}
