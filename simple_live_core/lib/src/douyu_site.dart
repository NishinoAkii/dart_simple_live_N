import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:simple_live_core/src/account_follows/douyu_account_follows.dart';
import 'package:simple_live_core/src/common/account_follow_http.dart';
import 'package:simple_live_core/src/common/avplayer_url.dart';
import 'package:simple_live_core/src/common/core_log.dart';
import 'package:simple_live_core/src/common/douyu_login.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/play_login.dart';
import 'package:simple_live_core/src/common/room_area.dart';
import 'package:simple_live_core/src/common/search_parser.dart';
import 'package:simple_live_core/src/common/server_clock.dart';
import 'package:simple_live_core/src/danmaku/douyu_danmaku.dart';
import 'package:simple_live_core/src/danmaku/douyu_emotes.dart';
import 'package:simple_live_core/src/danmaku/douyu_super_chat.dart';
import 'package:simple_live_core/src/interface/live_account_follow_site.dart';
import 'package:simple_live_core/src/interface/live_danmaku.dart';
import 'package:simple_live_core/src/interface/live_rank_site.dart';
import 'package:simple_live_core/src/interface/live_site.dart';
import 'package:simple_live_core/src/model/live_rank.dart';
import 'package:simple_live_core/src/rank_parsers.dart';
import 'package:simple_live_core/src/common/core_error.dart';
import 'package:simple_live_core/src/common/core_text.dart';
import 'package:simple_live_core/src/model/live_category.dart';
import 'package:simple_live_core/src/model/live_message.dart';
import 'package:simple_live_core/src/model/live_play_url.dart';
import 'package:simple_live_core/src/model/live_room_item.dart';
import 'package:simple_live_core/src/model/live_search_result.dart';
import 'package:simple_live_core/src/model/live_suggestion.dart';
import 'package:simple_live_core/src/model/live_room_detail.dart';
import 'package:simple_live_core/src/model/live_play_quality.dart';
import 'package:simple_live_core/src/model/live_category_result.dart';
import 'package:crypto/crypto.dart';
import 'package:html_unescape/html_unescape.dart';
import 'package:simple_live_core/src/scripts/douyu_sign.dart';

/// 首页、分类第 [page] 页之后还有没有。分类的 pgcnt 是总页数；
/// 首页（allpage）的 pgcnt 一直是 0，这时这一页有直播间就当作还有
bool douyuHasMore(dynamic data, int page) {
  var pages = data is Map ? data['pgcnt'] : null;
  if (pages is num && pages > 0) {
    return page < pages;
  }
  var list = data is Map ? data['rl'] : null;
  return list is List && list.isNotEmpty;
}

class DouyuSite with DouyuAccountFollows implements LiveSite, LiveRankSite {
  @override
  String id = "douyu";

  @override
  String name = "斗鱼直播";

  /// 登录 Cookie（扫码登录后经 safeAuth 换取，含 acf_uid、acf_ltkid、acf_stk 等），
  /// 用于取流（登录用户的清晰度）和读写账号关注
  @override
  String get cookie => _cookie;
  String _cookie = "";

  /// 换了登录（登录、退出、续期）：取流重新按新的登录来
  set cookie(String value) {
    if (value == _cookie) {
      return;
    }
    _cookie = value;
    _loginPlayRetryAt = null;
    _streamKey = null;
  }

  /// 登录时使用的设备号（dy_did），与登录凭据绑定
  String deviceId = "";

  /// 登录 Cookie 过期时的续期回调，返回新的 Cookie，失败返回 null
  @override
  Future<String?> Function()? onCookieExpired;

  @override
  LiveDanmaku getDanmaku() => DouyuDanmaku(site: this);

  @override
  Future<List<LiveCategory>> getCategores() async {
    List<LiveCategory> categories = [];
    var result = await HttpClient.instance.getJson(
      "https://m.douyu.com/api/cate/list",
    );
    var subCateList = result["data"]["cate2Info"] as List;
    for (var item in result["data"]["cate1Info"]) {
      var cate1Id = item["cate1Id"];
      var cate1Name = item["cate1Name"];
      List<LiveSubCategory> subCategories = [];
      subCateList.where((x) => x["cate1Id"] == cate1Id).forEach((element) {
        subCategories.add(
          LiveSubCategory(
            pic: element["icon"],
            id: element["cate2Id"].toString(),
            parentId: cate1Id.toString(),
            name: element["cate2Name"].toString(),
          ),
        );
      });
      categories.add(
        LiveCategory(
          id: cate1Id.toString(),
          name: cate1Name.toString(),
          children: subCategories,
        ),
      );
    }
    // 根据ID排序
    categories.sort((a, b) => int.parse(a.id).compareTo(int.parse(b.id)));

    return categories;
  }

  @override
  Future<LiveCategoryResult> getCategoryRooms(
    LiveSubCategory category, {
    int page = 1,
  }) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/gapi/rkc/directory/mixList/2_${category.id}/$page",
      queryParameters: {},
    );

    var items = <LiveRoomItem>[];
    for (var item in result['data']['rl']) {
      if (item["type"] != 1) {
        continue;
      }
      var roomItem = LiveRoomItem(
        cover: item['rs16'].toString(),
        online: item['ol'],
        roomId: item['rid'].toString(),
        title: item['rn'].toString(),
        userName: item['nn'].toString(),
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(
      hasMore: douyuHasMore(result['data'], page),
      items: items,
    );
  }

  static const String _playUserAgent =
      "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43";

  /// 带登录取流没成功以后，这么久之内照游客取（登录失效时不每次都多请求一遍）
  static const Duration kLoginPlayRetry = Duration(minutes: 5);

  /// 取流时续期登录最多这么久一次（过期的 Cookie 续不出新的时不每次都去续）
  static const Duration kPlayRenewGap = Duration(minutes: 10);

  /// 取流签名用的时间：斗鱼那边的，设备时钟不准也能播（测试时换掉）
  DateTime Function() playClock = () => ServerClock.now("www.douyu.com");

  DateTime? _loginPlayRetryAt;
  DateTime? _playRenewedAt;

  /// 正在进行的续期：同时来的取流请求一起等这一次
  Future<void>? _playRenewal;

  /// 登录后取流用的密钥，按设备号存着，过期了重新取
  DouyuStreamKey? _streamKey;
  String _streamKeyDevice = "";

  /// 取流用的设备号：登录时绑定的那个，没有时用 Cookie 里的
  String _playDeviceId() {
    if (deviceId.isNotEmpty) {
      return deviceId;
    }
    for (var name in const ["acf_did", "dy_did", "acf_devid"]) {
      var value = DouyuCookie.read(cookie, name);
      if (value.isNotEmpty) {
        return value;
      }
    }
    return "";
  }

  /// App 里登录着斗鱼账号：有登录 Cookie，或者有登录时绑定的设备号
  /// （只剩续期凭据、Cookie 是空的时候也算；退出登录时两样都清掉）
  bool get _hasAccount => cookie.isNotEmpty || deviceId.isNotEmpty;

  /// 取流用的登录：登录 Cookie（带上设备号）、登录时绑定的设备号，
  /// 以及它是照哪一份登录 Cookie 拼的（[account]，换了登录以后这份就不用了）。
  /// 没登录、没有设备号、设置里关了“播放时使用登录账号”时 Cookie 为空，照游客取流
  /// （刚刚带登录取流没成功的那一阵由 [_play] 照游客取）。
  /// Cookie 没有或者过期了先续期（只剩续期凭据时也是）；关了开关时不续期
  Future<_DouyuPlayLogin> _playLogin() async {
    const guest = (cookie: "", deviceId: "", account: "");
    if (!PlayLogin.enabled) {
      return guest;
    }
    var renew = onCookieExpired;
    if (renew != null &&
        (cookie.isEmpty || DouyuCookie.expired(cookie, now: playClock()))) {
      // 正在续的那一次一起等；没有在续的，离上次续完满 [kPlayRenewGap] 再续
      var running = _playRenewal;
      var last = _playRenewedAt;
      if (running == null &&
          (last == null || playClock().difference(last) >= kPlayRenewGap)) {
        running = _playRenewal = _renewForPlay(renew);
      }
      if (running != null) {
        await running;
      }
    }
    var did = _playDeviceId();
    if (cookie.isEmpty || did.isEmpty) {
      return guest;
    }
    // 请求体里的设备号和 Cookie 里的一致（网页的 did 就取自 Cookie 的 dy_did）
    return (
      cookie: DouyuCookie.merge(cookie, "dy_did=$did; acf_did=$did"),
      deviceId: did,
      account: cookie,
    );
  }

  /// 为取流续期一次登录，出错不往外抛；续完记下时间
  Future<void> _renewForPlay(Future<String?> Function() renew) async {
    try {
      // Future.sync：续期的函数当场抛错时也等到下一步再收尾。不然 finally 先清掉
      // [_playRenewal]，调用的地方随后又把这次已经结束的续期记上去，以后都不再续
      await Future.sync(renew);
    } catch (e) {
      CoreLog.w("斗鱼：登录 Cookie 续期出错 $e");
    } finally {
      _playRenewedAt = playClock();
      _playRenewal = null;
    }
  }

  /// [login] 现在还能不能用：开关开着，登录也还是它拼的时候那一份
  /// （取几条线路的中间关了开关、换了登录、退出了，剩下的照游客取）
  bool _loginUsable(_DouyuPlayLogin login) =>
      login.cookie.isNotEmpty && PlayLogin.enabled && login.account == cookie;

  /// 一次取流请求。带着登录 Cookie 时不经过 HttpClient（它的日志会记下请求头）
  Future<dynamic> _requestPlay(
    String method,
    String url, {
    required String roomId,
    required String cookie,
    String? form,
  }) async {
    AccountFollowHttpResponse response;
    try {
      response = await AccountFollowHttp.send(
        method,
        Uri.parse(url),
        headers: {
          if (form != null) "Content-Type": "application/x-www-form-urlencoded",
          "Referer": "https://www.douyu.com/$roomId",
          "User-Agent": _playUserAgent,
          if (cookie.isNotEmpty) "Origin": "https://www.douyu.com",
          if (cookie.isNotEmpty) "Cookie": cookie,
        },
        body: form,
      );
    } on AccountFollowNetworkError {
      throw CoreError(
        method == "GET" ? "发送GET请求失败".t : "发送POST请求失败".t,
      );
    }
    if (response.statusCode != 200) {
      throw CoreError("", statusCode: response.statusCode);
    }
    return response.json;
  }

  /// 登录后取流用的密钥（网页的 getEncryption），和设备号对应，十分钟左右过期
  Future<DouyuStreamKey> _loginStreamKey(
    _DouyuPlayLogin login,
    String roomId,
  ) async {
    var cached = _streamKey;
    if (cached != null &&
        _streamKeyDevice == login.deviceId &&
        cached.validAt(playClock())) {
      return cached;
    }
    var key = DouyuStreamKey.parse(
      await _requestPlay(
        "GET",
        "https://www.douyu.com/wgapi/livenc/liveweb/websec/getEncryption"
            "?did=${login.deviceId}",
        roomId: roomId,
        cookie: login.cookie,
      ),
    );
    // 取的时候换了登录：这把密钥不留给新的登录
    if (login.account == cookie) {
      _streamKey = key;
      _streamKeyDevice = login.deviceId;
    }
    return key;
  }

  /// 取一次播放信息。[list] 为 true 时只要清晰度和线路（让斗鱼自己挑一档）。
  ///
  /// 斗鱼只给登录用户最高的几档：没登录时，有“蓝光4M”的直播间请求原画、蓝光8M 给的都是
  /// 蓝光4M。所以登录了照网页现在的做法取：getEncryption 的密钥签名，带登录 Cookie 请求
  /// getH5PlayV1。这样请求没成功时照游客再取一次（登录失效不影响播放），并且
  /// [kLoginPlayRetry] 之内都照游客取；未开播这类直播间本身的错误不再重试
  Future<DouyuPlayAnswer> _play(
    LiveRoomDetail detail, {
    required _DouyuPlayLogin login,
    String cdn = "",
    int rate = -1,
    bool list = false,
  }) async {
    var roomId = detail.roomId;
    var retryAt = _loginPlayRetryAt;
    var blocked = retryAt != null && playClock().isBefore(retryAt);
    if (_loginUsable(login) && !blocked) {
      try {
        var key = await _loginStreamKey(login, roomId);
        var sign = key.sign(roomId, login.deviceId, playClock());
        return DouyuPlayAnswer.parse(
          await _requestPlay(
            "POST",
            "https://www.douyu.com/lapi/live/getH5PlayV1/$roomId",
            roomId: roomId,
            cookie: login.cookie,
            form: "$sign&cdn=$cdn&rate=$rate&ver=Douyu_new"
                "&iar=0&ive=0&sov=0&hevc=0&fa=0",
          ),
          loggedIn: true,
        );
      } catch (e) {
        if (e is DouyuPlayError && e.roomLevel) {
          rethrow;
        }
        // 等的时候换了登录：新的登录还没试过，不用等
        if (login.account == cookie) {
          _loginPlayRetryAt = playClock().add(kLoginPlayRetry);
        }
        CoreLog.w("斗鱼：带登录取流没成功，接下来照游客取（$e）");
      }
    }
    // iar=1：让斗鱼自己挑一档（只用它列出来的清晰度和线路）
    var fields = list
        ? "cdn=&rate=-1&ver=Douyu_223061205&iar=1&ive=1&hevc=0&fa=0"
        : "cdn=$cdn&rate=$rate";
    return DouyuPlayAnswer.parse(
      await _requestPlay(
        "POST",
        "https://www.douyu.com/lapi/live/getH5Play/$roomId",
        roomId: roomId,
        cookie: "",
        form: "${detail.data}&$fields",
      ),
      loggedIn: false,
    );
  }

  @override
  Future<List<LivePlayQuality>> getPlayQualites({
    required LiveRoomDetail detail,
  }) async {
    var answer = await _play(detail, login: await _playLogin(), list: true);
    // scdn 开头的线路放到最后，其余保持斗鱼给的顺序
    var cdns = [
      ...answer.cdns.where((e) => !e.startsWith("scdn")),
      ...answer.cdns.where((e) => e.startsWith("scdn")),
    ];
    var rates = answer.rates;
    return [
      for (var (index, rate) in rates.indexed)
        LivePlayQuality(
          quality: rate.label,
          data: DouyuPlayData(rate.rate, cdns, rates),
          sort: rates.length - index,
        ),
      // 仅音频：最低一档的地址加 only-audio=1（2026-12-12 实测只有音频帧）
      if (rates.isNotEmpty)
        LivePlayQuality(
          quality: "仅音频",
          data: DouyuPlayData(rates.last.rate, cdns, rates, true),
          audioOnly: true,
        ),
    ];
  }

  @override
  Future<LivePlayUrl> getPlayUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    var data = quality.data as DouyuPlayData;
    var login = await _playLogin();
    var answers = <DouyuPlayAnswer>[];
    // 没列出线路时不指定线路取一次
    for (var cdn in data.cdns.isEmpty ? const [""] : data.cdns) {
      var answer = await _play(detail, login: login, cdn: cdn, rate: data.rate);
      if (answer.url.isNotEmpty) {
        answers.add(answer);
      }
    }
    if (data.audioOnly) {
      // 只要声音：不管给的是哪一档画面
      CoreLog.i("斗鱼取流：仅音频（${answers.length}/${data.cdns.length} 条线路）");
      return LivePlayUrl(
        urls: [for (var e in answers) douyuAudioOnlyUrl(e.url)],
      );
    }
    // 登录、开关照取完以后的算（取的中间变了的，后面几条线路已经照新的取）
    var loginOff = _hasAccount && !PlayLogin.enabled;
    var play = douyuPlayUrl(
      answers,
      requested: data.rate,
      hasLogin: _hasAccount,
      loginOff: loginOff,
    );
    var how = answers.any((e) => e.loggedIn)
        ? "带登录"
        : loginOff
            ? "开关关闭，按游客"
            : "游客";
    CoreLog.i(
      "斗鱼取流：请求码率档 ${data.rate}，给的是 "
      "${answers.map((e) => e.rate).toSet().join("/")}"
      "（$how，${play.urls.length}/${data.cdns.length} 条线路）",
    );
    return play;
  }

  /// 手机网页（iPhone Safari）的 User-Agent，斗鱼手机网页接口和它给的 HLS 地址都用这个
  static const String kMobileUserAgent =
      "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1";

  /// iOS 系统画中画（AVPlayer）用的 HLS 地址
  ///
  /// 网页端接口（getH5Play）只给 FLV；手机网页（m.douyu.com）的取流接口给 HLS
  /// （H.264 + AAC，3 秒一片）。HLS 最高约 720P，原画只有 FLV：
  /// 按所选清晰度请求，接口给哪一档就播哪一档。
  ///
  /// 2026-12-01 匿名实测：手机网页的清晰度只有原画、超清、高清；请求它没有的一档
  /// （蓝光4M、蓝光8M）接口报错，别的不管请求哪一档给的都是超清（_2000.m3u8），
  /// 回答里的 rate 却写 0。所以报错时不指定档位再取一次，实际是哪一档按地址里的码率认
  /// （[douyuHlsServed]），不是选的那一档时在 [LivePlayUrl.servedQuality] 里说明
  @override
  Future<LivePlayUrl?> getAvPlayerUrls({
    required LiveRoomDetail detail,
    required LivePlayQuality quality,
  }) async {
    // 仅音频没有画面，不开系统画中画
    if (quality.audioOnly) {
      return null;
    }
    var data = quality.data is DouyuPlayData
        ? quality.data as DouyuPlayData
        : null;
    var rate = data?.rate ?? -1;
    var roomId = detail.roomId;
    var referer = "https://m.douyu.com/$roomId";
    // 参数放在查询串里，请求体为空（和手机网页一致）
    Future<String?> ask(int rate) async => parseDouyuRateStream(
          await HttpClient.instance.postJson(
            "https://m.douyu.com/api/room/ratestream?${detail.data}&ver=219032101&rid=$roomId&rate=$rate",
            header: {'referer': referer, 'user-agent': kMobileUserAgent},
            formUrlEncoded: true,
          ),
        );
    var url = await ask(rate);
    if (url == null && rate >= 0) {
      url = await ask(-1);
    }
    if (url == null) {
      return null;
    }
    var served = data == null ? null : douyuHlsServed(url, data.rates, rate);
    return LivePlayUrl(
      urls: [url],
      headers: {'referer': referer, 'user-agent': kMobileUserAgent},
      servedQuality: served,
      servedNote: served == null ? null : "斗鱼的画中画线路没有提供所选清晰度".t,
    );
  }

  @override
  Future<LiveCategoryResult> getRecommendRooms({int page = 1}) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/weblist/apinc/allpage/6/$page",
      queryParameters: {},
    );

    var items = <LiveRoomItem>[];
    for (var item in result['data']['rl']) {
      if (item["type"] != 1) {
        continue;
      }
      var roomItem = LiveRoomItem(
        cover: item['rs16'].toString(),
        online: item['ol'],
        roomId: item['rid'].toString(),
        title: item['rn'].toString(),
        userName: item['nn'].toString(),
      );
      items.add(roomItem);
    }
    return LiveCategoryResult(
      hasMore: douyuHasMore(result['data'], page),
      items: items,
    );
  }

  @override
  Future<LiveRoomDetail> getRoomDetail({required String roomId}) async {
    Map roomInfo = await _getRoomInfo(roomId);

    Map h5RoomInfo = await HttpClient.instance.getJson(
      "https://www.douyu.com/swf_api/h5room/$roomId",
      queryParameters: {},
      header: {
        'referer': 'https://www.douyu.com/$roomId',
        'user-agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
      },
    );
    String? showTime = h5RoomInfo["data"]?["show_time"]?.toString();

    var jsEncResult = await HttpClient.instance.getText(
      "https://www.douyu.com/swf_api/homeH5Enc?rids=$roomId",
      queryParameters: {},
      header: {
        'referer': 'https://www.douyu.com/$roomId',
        'user-agent': _playUserAgent,
      },
    );
    var crptext = json.decode(jsEncResult)["data"]["room$roomId"].toString();

    if (showTime != null && showTime.isNotEmpty) {
      try {
        int startTimeStamp = int.parse(showTime);
        int currentTimeStamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
        int durationInSeconds = currentTimeStamp - startTimeStamp;

        int hours = durationInSeconds ~/ 3600;
        int minutes = (durationInSeconds % 3600) ~/ 60;
        int seconds = durationInSeconds % 60;

        String formattedDuration =
            '${hours.toString().padLeft(2, '0')}:${minutes.toString().padLeft(2, '0')}:${seconds.toString().padLeft(2, '0')}';
        print('斗鱼直播间 $roomId 开播时长: $formattedDuration');
      } catch (e) {
        print('计算开播时长出错: $e');
      }
    }

    return LiveRoomDetail(
      cover: roomInfo["room_pic"].toString(),
      online: int.tryParse(roomInfo["room_biz_all"]["hot"].toString()) ?? 0,
      roomId: roomInfo["room_id"].toString(),
      title: roomInfo["room_name"].toString(),
      userName: roomInfo["owner_name"].toString(),
      userAvatar: roomInfo["owner_avatar"].toString(),
      introduction: roomInfo["show_details"].toString(),
      notice: "",
      status: roomInfo["show_status"] == 1 && roomInfo["videoLoop"] != 1,
      danmakuData: roomInfo["room_id"].toString(),
      // 游客取流的签名；登录后取流用网页现在的那套（见 _play）
      data: DouyuSign.getSign(
        crptext,
        roomInfo["room_id"].toString(),
        now: playClock(),
      ),
      url: "https://www.douyu.com/$roomId",
      isRecord: roomInfo["videoLoop"] == 1,
      showTime: showTime,
      area: LiveRoomArea.douyu(roomInfo, h5RoomInfo["data"]),
    );
  }

  @override
  Future<LiveSearchRoomResult> searchRooms(
    String keyword, {
    int page = 1,
  }) async {
    var did = generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/searchShow",
      queryParameters: {"kw": keyword, "page": page, "pageSize": 20},
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did',
      },
    );
    if (result['error'] != 0) {
      throw Exception(result['msg']);
    }
    var items = <LiveRoomItem>[];
    var list = (result["data"]?["relateShow"] as List?) ?? const [];
    for (var item in list) {
      var roomItem = LiveRoomItem(
        roomId: item["rid"].toString(),
        title: item["roomName"].toString(),
        cover: item["roomSrc"].toString(),
        userName: item["nickName"].toString(),
        online: parseHotNum(item["hot"].toString()),
      );
      items.add(roomItem);
    }
    var total = int.tryParse(result["data"]?["total"]?.toString() ?? "") ?? 0;
    var hasMore = total > 0 ? page * 20 < total : list.isNotEmpty;
    return LiveSearchRoomResult(hasMore: hasMore, items: items);
  }

  Future<Map> _getRoomInfo(String roomId) async {
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/betard/$roomId",
      queryParameters: {},
      header: {
        'referer': 'https://www.douyu.com/$roomId',
        'user-agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43',
      },
    );
    Map roomInfo;
    if (result is String) {
      roomInfo = json.decode(result)["room"];
    } else {
      roomInfo = result["room"];
    }
    return roomInfo;
  }

  /// 房间 [roomId] 的主播名，没有时为 null（粉丝牌只带着房间号，用它查是谁的）。
  /// 和 [getLiveStatus] 一样只读一次 betard：匿名、不用签名
  Future<String?> getRoomOwnerName({required String roomId}) async {
    var roomInfo = await _getRoomInfo(roomId);
    var name = roomInfo["owner_name"]?.toString().trim() ?? "";
    return name.isEmpty ? null : name;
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

  @override
  Future<LiveSearchAnchorResult> searchAnchors(
    String keyword, {
    int page = 1,
  }) async {
    var did = generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/searchUser",
      queryParameters: {
        "kw": keyword,
        "page": page,
        "pageSize": 20,
        "filterType": 1,
      },
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did',
      },
    );

    // isLoop 为 1 显示“轮播”，isLive 为 1 是直播中（和网页一样，不看 roomType）；
    // 不是主播的项没有 anchorInfo，跳过
    return parseDouyuAnchorSearch(result, page, 20);
  }

  /// 搜索联想：主播卡片（含未开播，可以直接打开）和分类等词；不支持拼音首字母
  @override
  Future<List<LiveSuggestion>> getSearchSuggestions(String keyword) async {
    var did = generateRandomString(32);
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/search/api/getSearchRecV2",
      queryParameters: {"kw": keyword},
      header: {
        'User-Agent':
            'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.51',
        'referer': 'https://www.douyu.com/search/',
        'Cookie': 'dy_did=$did;acf_did=$did',
      },
    );
    return parseDouyuSuggestions(result);
  }

  @override
  Future<bool> getLiveStatus({required String roomId}) async {
    var roomInfo = await _getRoomInfo(roomId);
    return roomInfo["show_status"] == 1 && roomInfo["videoLoop"] != 1;
  }

  int parseHotNum(String hn) {
    try {
      var num = double.parse(hn.replaceAll("万", ""));
      if (hn.contains("万")) {
        num *= 10000;
      }
      return num.round();
    } catch (_) {
      return -999;
    }
  }

  /// 进直播间时还在显示的高能弹幕（网页的高能队列 queryQueue）。
  /// 游客请求只得到“系统繁忙”，所以只在登录时读；读不到时返回空列表，不报错
  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) async {
    if (DouyuCookie.read(cookie, "acf_uid").isEmpty) {
      return [];
    }
    try {
      var renew = onCookieExpired;
      if (renew != null && DouyuCookie.expired(cookie)) {
        await renew();
      }
      var response = await AccountFollowHttp.send(
        "GET",
        Uri.https(
          "www.douyu.com",
          "/japi/revenuenc/web/voiceDanmu/play/queryQueue",
          {"rid": roomId},
        ),
        headers: {
          "Cookie": cookie,
          "User-Agent": DouyuDanmaku.browserUserAgent,
          "Referer": "https://www.douyu.com/$roomId",
          "X-Requested-With": "XMLHttpRequest",
        },
      );
      var result = response.json;
      if (response.statusCode != 200 ||
          result is! Map ||
          "${result["error"]}" != "0") {
        var error = result is Map ? "${result["error"]} ${result["msg"]}" : "";
        CoreLog.w("斗鱼高能弹幕队列读取失败：${response.statusCode} $error");
        return [];
      }
      var data = result["data"];
      var list = parseDouyuVoiceQueue(
        data,
        roomId: roomId,
        now: DateTime.now(),
        room: DouyuRoomEmotes.of(roomId),
      );
      // 字段名按第三方的记录，没有用登录账号核对过：有项没解出来时记下第一项的字段名
      if (data is List && list.length < data.length) {
        dynamic first = data.first;
        if (first is String) {
          try {
            first = json.decode(first);
          } catch (_) {}
        }
        CoreLog.w(
          "斗鱼高能弹幕队列 ${data.length} 项，解析出 ${list.length} 条，"
          "第一项：${first is Map ? first.keys.toList() : first.runtimeType}",
        );
      }
      return list;
    } catch (e) {
      CoreLog.error(e);
      return [];
    }
  }

  @override
  List<LiveRankBoard> get rankBoards => kDouyuRankBoards;

  /// 亲密榜（粉丝团页的接口，没有公开文档）
  @override
  Future<LiveRankList> getRank(
    String boardId, {
    required LiveRoomDetail detail,
  }) async {
    if (boardId != "intimacy") {
      throw CoreError("不支持这个榜单".t);
    }
    var roomId = detail.roomId;
    var result = await HttpClient.instance.getJson(
      "https://www.douyu.com/japi/interact/comm/fanshome/rank/top10",
      queryParameters: {"rid": roomId},
      header: {
        'referer': 'https://www.douyu.com/$roomId',
        'user-agent':
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/114.0.0.0 Safari/537.36 Edg/114.0.1823.43",
      },
    );
    return parseDouyuIntimacyRank(result);
  }
}

/// 取流用的登录（见 [DouyuSite._playLogin]）
typedef _DouyuPlayLogin = ({String cookie, String deviceId, String account});

class DouyuPlayData {
  final int rate;
  final List<String> cdns;

  /// 这个直播间的各档清晰度（系统画中画按地址里的码率认出给的是哪一档时用）
  final List<DouyuRate> rates;

  /// 仅音频（地址加 only-audio=1）
  final bool audioOnly;
  DouyuPlayData(
    this.rate,
    this.cdns, [
    this.rates = const [],
    this.audioOnly = false,
  ]);

  /// 给直播源修正脚本看的（只有码率档和线路名）
  Map<String, dynamic> toJson() => {
    "rate": rate,
    "cdns": cdns,
    if (audioOnly) "audioOnly": true,
  };
}

/// 斗鱼的 FLV 地址只取声音：加 only-audio=1
String douyuAudioOnlyUrl(String url) {
  if (url.isEmpty || url.contains("only-audio=")) {
    return url;
  }
  return url.contains("?") ? "$url&only-audio=1" : "$url?only-audio=1";
}

/// 斗鱼的一档清晰度（取流回答的 multirates 里的一项）
class DouyuRate {
  /// 斗鱼给的名字（原画1080P60、蓝光4M、超清、高清）
  final String name;

  /// 码率档：0 原画，8 蓝光8M，4 蓝光4M，3 超清，2 高清
  final int rate;

  /// 只给钻粉的一档
  final bool diamondFan;

  /// 码率（kbps，multirates 的 bit）。转码的几档，地址的文件名以“_码率”结尾
  /// （蓝光4M 是 _4000，超清是 _2000）；没给时为 null
  final int? bit;

  const DouyuRate(this.name, this.rate, {this.diamondFan = false, this.bit});

  /// 清晰度列表里显示的名字：钻粉专享的带上标记（和网页一样）
  String get label =>
      diamondFan ? "{name}（钻粉）".tf({"name": name}) : name;
}

/// 斗鱼取流接口回的错误（error 不为 0）
class DouyuPlayError extends CoreError {
  /// 斗鱼的错误码
  final String code;

  DouyuPlayError(super.message, this.code);

  /// 直播间本身的问题（-5 未开播，126 这个地区看不了）：带不带登录都一样
  bool get roomLevel => code == "-5" || code == "126";
}

/// 登录后取流用的密钥（网页的 getEncryption 给的），签出取流请求里的 auth
class DouyuStreamKey {
  final String key;
  final String randStr;
  final String encData;

  /// 签名时先把 rand_str 连着密钥做这么多遍 MD5
  final int encTime;

  /// 为 true 时最后一遍不带房间号和时间
  final bool special;

  /// 过期时间（秒）
  final int expireAt;

  const DouyuStreamKey({
    required this.key,
    required this.randStr,
    required this.encData,
    required this.encTime,
    required this.special,
    required this.expireAt,
  });

  /// 解析 getEncryption 的返回，不对时抛 [CoreError]
  static DouyuStreamKey parse(dynamic result) {
    var data = result is Map ? result["data"] : null;
    var error = result is Map ? result["error"]?.toString() ?? "0" : "";
    if (error != "0" || data is! Map) {
      throw CoreError("斗鱼返回错误（{code}）".tf({"code": error}));
    }
    var key = data["key"]?.toString() ?? "";
    var randStr = data["rand_str"]?.toString() ?? "";
    var encData = data["enc_data"]?.toString() ?? "";
    var encTime = int.tryParse("${data["enc_time"]}") ?? -1;
    // 遍数不合常理时不用（网页现在是 1 遍）
    if (key.isEmpty ||
        randStr.isEmpty ||
        encData.isEmpty ||
        encTime < 0 ||
        encTime > 10000) {
      throw CoreError("斗鱼返回了无法识别的结果".t);
    }
    return DouyuStreamKey(
      key: key,
      randStr: randStr,
      encData: encData,
      encTime: encTime,
      special: "${data["is_special"]}" == "1",
      expireAt: int.tryParse("${data["expire_at"]}") ?? 0,
    );
  }

  /// 还没过期（提前半分钟算过期）
  bool validAt(DateTime now) =>
      expireAt * 1000 > now.millisecondsSinceEpoch + 30000;

  /// 取流请求开头的签名部分："enc_data=…&tt=…&did=…&auth=…"（和网页的算法一样）
  String sign(String roomId, String deviceId, DateTime now) {
    var time = now.millisecondsSinceEpoch ~/ 1000;
    var value = randStr;
    for (var i = 0; i < encTime; i++) {
      value = _md5("$value$key");
    }
    var auth = _md5("$value$key${special ? "" : "$roomId$time"}");
    return "enc_data=$encData&tt=$time&did=$deviceId&auth=$auth";
  }

  static String _md5(String text) => md5.convert(utf8.encode(text)).toString();
}

/// 取流回答里用得到的部分
class DouyuPlayAnswer {
  /// 播放地址，没给时为空串
  final String url;

  /// 实际给的码率档（data.rate）。斗鱼不按请求的给时（没登录、不是钻粉）和请求的不一样
  final int? rate;

  /// 这个直播间的各档清晰度，按斗鱼给的顺序（高的在前）
  final List<DouyuRate> rates;

  /// 线路（cdnsWithName 的 cdn）
  final List<String> cdns;

  /// 这次是带着登录 Cookie 请求的
  final bool loggedIn;

  const DouyuPlayAnswer({
    required this.url,
    required this.rate,
    required this.rates,
    required this.cdns,
    required this.loggedIn,
  });

  /// 解析取流接口（getH5Play、getH5PlayV1）的返回。error 不为 0（未开播、签名过期等）
  /// 时抛 [DouyuPlayError]，返回的不是能认的格式时抛 [CoreError]
  static DouyuPlayAnswer parse(dynamic result, {required bool loggedIn}) {
    if (result is String) {
      try {
        result = json.decode(result);
      } catch (_) {
        result = null;
      }
    }
    if (result is! Map) {
      throw CoreError("斗鱼返回了无法识别的结果".t);
    }
    var error = result["error"]?.toString() ?? "0";
    var data = result["data"];
    if (error != "0") {
      var message = result["msg"]?.toString().trim() ?? "";
      throw DouyuPlayError(
        message.isNotEmpty ? message : "斗鱼返回错误（{code}）".tf({"code": error}),
        error,
      );
    }
    if (data is! Map) {
      throw CoreError("斗鱼返回了无法识别的结果".t);
    }
    var rates = <DouyuRate>[];
    var multirates = data["multirates"];
    for (var item in multirates is List ? multirates : const []) {
      var rate = item is Map ? int.tryParse("${item["rate"]}") : null;
      var name = item is Map ? item["name"]?.toString().trim() ?? "" : "";
      if (rate == null || name.isEmpty) {
        continue;
      }
      rates.add(
        DouyuRate(
          name,
          rate,
          diamondFan: "${item["diamondFan"]}" == "1",
          bit: int.tryParse("${item["bit"]}"),
        ),
      );
    }
    var cdns = <String>[];
    var lines = data["cdnsWithName"];
    for (var item in lines is List ? lines : const []) {
      var cdn = item is Map ? item["cdn"]?.toString() ?? "" : "";
      if (cdn.isNotEmpty) {
        cdns.add(cdn);
      }
    }
    var host = data["rtmp_url"]?.toString() ?? "";
    var path = data["rtmp_live"]?.toString() ?? "";
    return DouyuPlayAnswer(
      url: host.isEmpty || path.isEmpty
          ? ""
          : "$host/${HtmlUnescape().convert(path)}",
      rate: int.tryParse("${data["rate"]}"),
      rates: rates,
      cdns: cdns,
      loggedIn: loggedIn,
    );
  }

  DouyuRate? rateOf(int rate) {
    for (var item in rates) {
      if (item.rate == rate) {
        return item;
      }
    }
    return null;
  }
}

/// 各条线路的回答合成播放地址。[requested] 是请求的码率档，[hasLogin] 是 App 里登录着斗鱼账号，
/// [loginOff] 是登录着但设置里关了“播放时使用登录账号”（这次是照游客取的）。
///
/// 斗鱼给的不是请求的那一档时（data.rate 不一样），在 [LivePlayUrl.servedQuality] 里说明
/// 实际是哪一档。原因只在说得准的时候给：请求的那一档是钻粉专享；或者它还在列表里、给的
/// 是比它低的一档（没登录的提示登录，登录着的提示重新登录，关了开关的说明开关关着）。
/// 各线路给的档不一样时只留同一档的：有请求的那一档就留它，没有就照第一条线路给的
LivePlayUrl douyuPlayUrl(
  List<DouyuPlayAnswer> answers, {
  required int requested,
  bool hasLogin = false,
  bool loginOff = false,
}) {
  if (answers.isEmpty) {
    return LivePlayUrl(urls: []);
  }
  var served = answers.any((e) => (e.rate ?? requested) == requested)
      ? requested
      : answers.first.rate!;
  var kept = [
    for (var e in answers)
      if ((e.rate ?? requested) == served) e,
  ];
  if (served == requested) {
    return LivePlayUrl(urls: [for (var e in kept) e.url]);
  }
  var first = kept.first;
  var asked = first.rateOf(requested);
  var askedAt = first.rates.indexWhere((e) => e.rate == requested);
  var servedAt = first.rates.indexWhere((e) => e.rate == served);
  var lower = askedAt >= 0 && servedAt > askedAt;
  String? note;
  if (loginOff && ((asked?.diamondFan ?? false) || lower)) {
    note = PlayLogin.offNote.t;
  } else if (asked?.diamondFan ?? false) {
    note = "所选清晰度仅限钻粉观看".t;
  } else if (lower) {
    note = hasLogin
        ? "斗鱼没有提供所选清晰度，登录可能已失效，可重新登录后再试".t
        : "斗鱼没有提供所选清晰度，登录后可能可用".t;
  }
  return LivePlayUrl(
    urls: [for (var e in kept) e.url],
    servedQuality: first.rateOf(served)?.label ?? "未知清晰度".t,
    servedNote: note,
  );
}

/// 手机网页给的 HLS 地址 [url] 实际是哪一档，返回它在清晰度列表里的名字；
/// 就是请求的那一档（[requested]）、说不准时返回 null。
///
/// 文件名以“_码率”结尾的（xxx_2000.m3u8）是转码的一档，[rates] 里码率一样的就是它。
/// 没有码率一样的一档时，只在肯定不是请求的那一档的情况下说“未知清晰度”：请求的是原画
/// （原画的文件名不带码率），或者请求的那一档码率和它不一样。文件名里没有码率、
/// 请求的那一档没写码率时不说
String? douyuHlsServed(String url, List<DouyuRate> rates, int requested) {
  var path = Uri.tryParse(url)?.path ?? "";
  var bit = int.tryParse(
    RegExp(r"_(\d+)\.m3u8$").firstMatch(path)?.group(1) ?? "",
  );
  if (bit == null) {
    return null;
  }
  DouyuRate? asked;
  for (var item in rates) {
    if (item.bit == bit) {
      return item.rate == requested ? null : item.label;
    }
    if (item.rate == requested) {
      asked = item;
    }
  }
  var askedBit = asked?.bit;
  var different = requested == 0 || (askedBit != null && askedBit != bit);
  return different ? "未知清晰度".t : null;
}

/// 解析手机网页取流接口（m.douyu.com/api/room/ratestream）的返回，得到 HLS 地址
///
/// 返回形如 `{code: 0, data: {url: "http://openhls-....m3u8?...", settings: [...], rate: 0}}`；
/// code 不为 0（未开播、签名过期等）或没有 m3u8 地址时返回 null
String? parseDouyuRateStream(dynamic result) {
  if (result is String) {
    try {
      result = json.decode(result);
    } catch (_) {
      return null;
    }
  }
  if (result is! Map || result["code"]?.toString() != "0") {
    return null;
  }
  var data = result["data"];
  var url = data is Map ? data["url"]?.toString().trim() ?? "" : "";
  url = url.replaceAll("&amp;", "&");
  return isHlsPlayUrl(url) ? url : null;
}
