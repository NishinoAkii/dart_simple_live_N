import 'dart:convert';
import 'dart:math';

import 'package:simple_live_core/src/common/avplayer_url.dart';
import 'package:simple_live_core/src/common/core_error.dart';
import 'package:simple_live_core/src/common/core_log.dart';
import 'package:simple_live_core/src/common/hls_master.dart';
import 'package:simple_live_core/src/common/hls_replay_play_info.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:simple_live_core/src/common/kick_http.dart';
import 'package:simple_live_core/src/common/play_login.dart';
import 'package:simple_live_core/src/danmaku/kick_danmaku.dart';
import 'package:simple_live_core/src/interface/live_replay_avplayer_site.dart';
import 'package:simple_live_core/src/interface/live_replay_site.dart';
import 'package:simple_live_core/src/kick_site.dart';
import 'package:simple_live_core/src/model/live_message.dart';
import 'package:simple_live_core/src/model/live_play_url.dart';
import 'package:simple_live_core/src/model/live_replay.dart';
import 'package:simple_live_core/src/common/core_text.dart';

/// Kick 的直播回放（VOD）、剪辑和聊天回放。
///
/// 全部是匿名可用的网页接口，必须经由 [KickHttp] 请求（kick.com 按 TLS 指纹
/// 拦截 dart:io）；播放列表在 stream.kick.com / clips.kick.com 上，不拦截，
/// 与直播一样直接用 [HttpClient] 读取。
/// 登录后回放列表带登录读取（见 [_loadVideoList]），关闭“播放时使用登录账号”
/// （[PlayLogin.enabled]）时按游客读取。
///
/// - 回放列表一次返回全部（三十条左右，忽略翻页参数），按开播时间倒序；
///   播放地址在 web.kick.com 的新版接口里（见 [_webVideoIds]）；
/// - 剪辑列表每页 20 条，用 nextCursor 翻页；
/// - 聊天回放只能按时刻读取：每次返回从该时刻起 [kKickChatWindowSeconds] 秒内、
///   按时间正序的前 25 条左右；消息时间只精确到秒，响应里的 cursor 是本页最后
///   一条的微秒时间，用来接着读。按开播时间（start_time）换算成播放进度。
mixin KickReplay implements LiveReplaySite, LiveReplayAvPlayerSite {
  /// 登录后的会话令牌（KickSite.token），没登录时为空
  String get token;

  /// 回放列表（播放地址只在列表里）带不带登录：已登录且开关开着
  bool get _playLogin => PlayLogin.enabled && token.isNotEmpty;

  /// 现在读回放列表用的登录：带登录时为令牌，否则为空（只用来比较，不写日志）
  String get _readKey => _playLogin ? token : "";

  /// 已登录、开关关着
  bool get _switchOff => token.isNotEmpty && !PlayLogin.enabled;

  /// 日志里列表是怎样读的
  String _listMode(bool login) => login
      ? "带登录"
      : _switchOff
      ? "开关关闭"
      : "游客";

  /// 剪辑翻页游标：“频道|关键词|页码”→ 读取这一页用的 cursor。
  /// 按页码记录，同一频道的两个列表（直播间页签和回放页侧栏）互不影响
  final Map<String, String> _clipCursors = {};

  /// 请求 Kick 网页接口。
  ///
  /// 成人内容的回放匿名请求时大约五分之一返回 403 CONTENT_UNAVAILABLE，
  /// 重试即可；网络抖动、限流、服务器错误也重试几次。
  /// 404 时抛出 [notFound]，[notFound] 为 null 时返回 null。
  /// [withLogin] 为 true 且已登录时带上登录令牌（与网页端相同：Bearer 加会话
  /// Cookie）；KickHttp 不写日志。[host] 为 web.kick.com 时读新版接口
  Future<dynamic> _replayJson(
    String path, {
    Map<String, String>? query,
    String? notFound = "Kick 回放不存在或已被删除(404)",
    bool withLogin = false,
    String host = "kick.com",
  }) async {
    var url = Uri.https(host, path, query);
    var login = withLogin && token.isNotEmpty;
    KickHttpResponse? response;
    for (var attempt = 0; attempt < 4; attempt++) {
      if (attempt > 0) {
        await Future.delayed(Duration(milliseconds: 400 * attempt));
      }
      try {
        response = await KickHttp.send(
          "GET",
          url,
          headers: {
            "User-Agent": KickSite.kUserAgent,
            "Accept": "application/json",
            "Accept-Language": "en-US,en;q=0.9",
            if (login) ...{
              "Referer": "https://kick.com/",
              "x-app-platform": "web",
              "Authorization": "Bearer $token",
              "Cookie": "session_token=${Uri.encodeComponent(token)}",
            },
          },
        );
      } on CoreError catch (e) {
        if (attempt == 3) throw _KickRequestFailed(e.message);
        continue;
      }
      var code = response.statusCode;
      if (code == 200) {
        try {
          return json.decode(response.body);
        } on FormatException {
          throw CoreError("Kick 返回了无法识别的内容".t);
        }
      }
      if (code == 404) {
        if (notFound == null) {
          return null;
        }
        // 默认的那句在这里才翻译；调用的地方传进来的已经是译文，再查一次也查不到，原样
        throw CoreError(notFound.t);
      }
      if (code == 403 && response.body.contains("blocked by security policy")) {
        throw CoreError("Kick 拒绝了当前网络请求(403)".t);
      }
      var retry =
          code == 0 ||
          code == 429 ||
          code >= 500 ||
          (code == 403 && response.body.contains("CONTENT_UNAVAILABLE"));
      if (!retry) {
        break;
      }
    }
    if (response?.statusCode == 403) {
      throw CoreError("这个回放暂时无法观看(403)".t);
    }
    // 接口路径还在、读取方式被停用
    if (response?.statusCode == 405) {
      throw CoreError("Kick 接口已变更，暂时无法读取回放(405)".t);
    }
    throw CoreError("", statusCode: response?.statusCode ?? 0);
  }

  @override
  List<LiveReplayLine> get replayLines => const [LiveReplayLine("", "默认线路")];

  @override
  Map<LiveReplaySource, String> get replaySourceNames => const {
    LiveReplaySource.replay: "直播回放",
    LiveReplaySource.upload: "精彩片段",
  };

  @override
  Future<LiveReplayResult> getReplays({
    required String roomId,
    int page = 1,
    String keyword = "",
    LiveReplaySource source = LiveReplaySource.replay,
    String? uploaderId,
  }) async {
    var slug = roomId.trim().toLowerCase();
    var word = keyword.trim().toLowerCase();
    if (source == LiveReplaySource.upload) {
      return _getClips(slug, page, word);
    }
    // 一次取完，没有下一页
    if (page > 1) {
      return LiveReplayResult(items: [], hasMore: false);
    }
    var data = await _loadVideoList(slug, notFound: "Kick 频道不存在(404)".t);
    var items = parseKickVideos(data);
    if (word.isNotEmpty) {
      items = items.where((e) => e.title.toLowerCase().contains(word)).toList();
    }
    return LiveReplayResult(items: items, hasMore: false);
  }

  /// 回放 uuid →（频道 slug, 频道回放列表里的那一项）。
  /// /api/v1/video/{uuid} 已不能读取（只剩 DELETE），回放详情从频道的回放列表
  /// （/api/v2/channels/{slug}/videos）里找
  final Map<String, (String, Map)> _videoItems = {};

  /// 回放 uuid → 频道 slug，由播放页告知（从观看记录等处打开、还没读过列表时用）
  final Map<String, String> _videoChannels = {};

  /// 告知回放 [replayId] 属于频道 [roomId]；读取详情时到这个频道的回放列表里找
  void setReplayChannel(String replayId, String roomId) {
    var slug = roomId.trim().toLowerCase();
    if (slug.isNotEmpty) {
      _videoChannels[replayId.trim()] = slug;
    }
  }

  /// 带登录读到的回放（uuid），写日志用
  final Set<String> _loginVideos = {};

  /// 回放 uuid → 读列表时要用的登录（[_readKey]）。登录、退出、换了令牌或
  /// 开关变了之后重新读列表；带登录被拒、照游客读的也记下那个令牌，同一令牌
  /// 不反复重读
  final Map<String, String> _videoReadKey = {};

  /// 读取频道的回放列表，并记下每一项（读取详情用）。
  ///
  /// 播放地址（source）只在这个列表里。Kick 有订阅者专享的回放（网页端有
  /// “Make Video Subscriber-Only”“Sub-only”），所以登录了先带登录读；
  /// 登录被拒时照游客再读一次，登录失效不影响观看。网络不通、限流、服务器
  /// 出错、频道不存在时游客也读不到，不再重读。开关关着时只按游客读
  Future<dynamic> _loadVideoList(String slug, {String? notFound}) async {
    var path = "/api/v2/channels/$slug/videos";
    var key = _readKey;
    var wantLogin = key.isNotEmpty;
    dynamic data;
    var login = false;
    if (wantLogin) {
      try {
        data = await _replayJson(path, notFound: null, withLogin: true);
        login = true;
      } on CoreError catch (e) {
        if (e is _KickRequestFailed ||
            e.statusCode == 429 ||
            e.statusCode >= 500) {
          rethrow;
        }
        CoreLog.w("Kick 回放：带登录读回放列表没成功，照游客再读一次（$e）");
      }
      if (login && data == null && notFound != null) {
        throw CoreError(notFound.t);
      }
    }
    if (!login) {
      data = await _replayJson(path, notFound: notFound);
    }
    if (data is List) {
      for (var item in data.whereType<Map>()) {
        var uuid = item["video"]?["uuid"]?.toString() ?? "";
        if (uuid.isNotEmpty) {
          _videoItems[uuid] = (slug, item);
          _videoReadKey[uuid] = key;
          if (login) {
            _loginVideos.add(uuid);
          } else {
            _loginVideos.remove(uuid);
          }
        }
      }
    }
    return data;
  }

  /// 频道 id →（开播时间的秒数 → web.kick.com 新版接口里这一场的视频 id）。
  ///
  /// 2026 年 12 月起旧列表里的 source 一律为空，播放地址改在新版接口的视频
  /// 详情（recording_url）里，游客也能读。新旧两份列表的 id 不同，按开播时间
  /// （精确到秒，两边一致）对应。新版列表里每场的截图要登录才能读取，封面不换
  final Map<int, Map<int, String>> _webVideoIds = {};

  /// 新版接口里开播时间为 [data].origin 的那场回放的播放地址；对应不上或
  /// 没有地址时为空。新开播的场次不在记下的列表里时重读一次列表
  Future<String> _webRecordingUrl(
    KickReplayData data, {
    required bool login,
  }) async {
    var origin = data.origin;
    if (data.channelId == 0 || origin == null) {
      return "";
    }
    var second = origin.millisecondsSinceEpoch ~/ 1000;
    var id = _webVideoIds[data.channelId]?[second];
    if (id == null) {
      var list = await _replayJson(
        "/api/v1/channels/${data.channelId}/videos",
        host: "web.kick.com",
        notFound: null,
        withLogin: login,
      );
      var items = list is Map && list["data"] is List
          ? list["data"] as List
          : const [];
      var ids = <int, String>{};
      for (var item in items.whereType<Map>()) {
        var start = parseKickTime(item["start_time"]);
        var webId = item["id"]?.toString() ?? "";
        if (start != null && webId.isNotEmpty) {
          ids[start.millisecondsSinceEpoch ~/ 1000] = webId;
        }
      }
      _webVideoIds[data.channelId] = ids;
      id = ids[second];
    }
    if (id == null) {
      return "";
    }
    var detail = await _replayJson(
      "/api/v1/channels/${data.channelId}/videos/$id",
      host: "web.kick.com",
      notFound: null,
      withLogin: login,
    );
    if (detail is! Map) {
      return "";
    }
    return detail["data"]?["recording_url"]?.toString() ?? "";
  }

  /// 在频道回放列表里找回放 [uuid]，返回（频道 slug, 列表项）；找不到时为 null。
  /// 频道按 [slug]、读过的列表、[setReplayChannel] 的顺序确定。
  /// 没读过、还在直播（时长在变）或读的时候用的登录与现在不同时重新读一次
  /// 列表。只因还在直播而重读、没读成时照用读过的；登录、退出、换了令牌或
  /// 开关变了时不用按原来方式读到的那一项：重读失败时报错，重读后列表里
  /// 没有、之前带登录读到的不再用（开关关着时不能用带登录读到的播放地址）
  Future<(String, Map)?> _findVideo(String uuid, {String slug = ""}) async {
    var hit = _videoItems[uuid];
    var channel = slug.isNotEmpty
        ? slug
        : hit?.$1 ?? _videoChannels[uuid] ?? "";
    var key = _readKey;
    var stale =
        hit == null ||
        hit.$2["is_live"] == true ||
        _videoReadKey[uuid] != key;
    if (stale && channel.isNotEmpty) {
      try {
        await _loadVideoList(channel, notFound: null);
      } catch (e) {
        if (hit == null || _videoReadKey[uuid] != key) {
          rethrow;
        }
        CoreLog.w("Kick 回放：重读回放列表没成功，用之前读到的（$e）");
      }
      hit = _videoItems[uuid] ?? hit;
    }
    if (hit != null &&
        _videoReadKey[uuid] != key &&
        _loginVideos.contains(uuid)) {
      return null;
    }
    return hit;
  }

  /// 频道的剪辑，按创建时间倒序翻页。
  ///
  /// 关键词只能在本地筛选；某页没有匹配时接着多读几页，因为列表收到空页就会停止加载。
  Future<LiveReplayResult> _getClips(String slug, int page, String word) async {
    var key = "$slug|$word";
    String? cursor;
    if (page > 1) {
      cursor = _clipCursors["$key|$page"];
      if (cursor == null) {
        return LiveReplayResult(items: [], hasMore: false);
      }
    }
    var items = <LiveReplayItem>[];
    var hasMore = true;
    for (var round = 0; round < (word.isEmpty ? 1 : 5) && hasMore; round++) {
      var (clips, next) = await _clipPage(slug, cursor);
      items.addAll(
        word.isEmpty
            ? clips
            : clips.where((e) => e.title.toLowerCase().contains(word)),
      );
      cursor = next;
      hasMore = next != null;
      if (items.isNotEmpty) {
        break;
      }
    }
    if (hasMore) {
      _clipCursors["$key|${page + 1}"] = cursor!;
    }
    return LiveReplayResult(items: items, hasMore: hasMore);
  }

  /// 读取一页剪辑，返回（剪辑, 下一页游标）。
  ///
  /// 接口偶尔只返回一页 20 条中的一部分（10 条或 0 条），游标却仍指向完整一页的
  /// 最后一条，直接翻页会漏掉中间的剪辑；这时重试，取条数最多的一次。
  Future<(List<LiveReplayItem>, String?)> _clipPage(
    String slug,
    String? cursor,
  ) async {
    var best = <LiveReplayItem>[];
    String? bestNext;
    for (var attempt = 0; attempt < 3; attempt++) {
      if (attempt > 0) {
        await Future.delayed(const Duration(milliseconds: 300));
      }
      var data = await _replayJson(
        "/api/v2/channels/$slug/clips",
        query: {
          "sort": "date",
          "time": "all",
          if (cursor != null) "cursor": cursor,
        },
        notFound: "Kick 频道不存在(404)".t,
      );
      var clips = parseKickClips(data);
      var next = data is Map ? data["nextCursor"]?.toString() : null;
      if (next != null && next.isEmpty) {
        next = null;
      }
      if (attempt == 0 || clips.length > best.length) {
        best = clips;
        bestNext = next;
      }
      if (!_isPartialClipPage(clips, next)) {
        break;
      }
    }
    return (best, bestNext);
  }

  @override
  Future<LiveReplayDetail> getReplayDetail({required String replayId}) async {
    var id = replayId.trim();
    if (id.startsWith("clip_")) {
      var data = await _replayJson(
        "/api/v2/clips/$id",
        notFound: "这个剪辑不存在或已被删除".t,
      );
      return parseKickClipDetail(data);
    }
    // 列表只有最近三十场左右，更早的回放已过期
    var found = await _findVideo(id);
    if (found == null) {
      // 带登录读到过、开关关着按游客读的列表里没有：说明是开关的缘故
      if (_switchOff && _loginVideos.contains(id)) {
        throw CoreError(
          "Kick 没有给出这个回放的播放地址。{note}".tf({
            "note": PlayLogin.offRequestNote.t,
          }),
        );
      }
      throw CoreError("这个回放不存在或已过期".t);
    }
    return parseKickVideoDetail(found.$2, slug: found.$1);
  }

  @override
  Future<LiveReplayPlayInfo> getReplayPlayInfo({
    required LiveReplayDetail detail,
    required LiveReplayPart part,
    int? qualityId,
    String line = "",
  }) async {
    // 详情是登录、退出或改开关之前读的：按现在的方式重读列表
    var readKey = _videoReadKey[detail.id];
    var data = detail.data is KickReplayData &&
            (readKey == null || readKey == _readKey)
        ? detail.data as KickReplayData
        : (await getReplayDetail(replayId: detail.id)).data as KickReplayData;
    var status = _videoItems[detail.id]?.$2["video"]?["status"]?.toString();
    var login = _loginVideos.contains(detail.id);
    // 剪辑不带登录读，登录帮不上
    var clip = detail.id.startsWith("clip_");
    var source = data.source;
    if (source.isEmpty && !clip) {
      // 旧列表不再给地址，到新版接口的视频详情里取
      try {
        source = await _webRecordingUrl(data, login: login);
      } on CoreError catch (e) {
        if (e.message.isNotEmpty) {
          rethrow;
        }
        CoreLog.w("Kick 回放取流：新版接口没读成（${e.statusCode}）");
      }
    }
    if (source.isEmpty) {
      CoreLog.w(
        "Kick 回放取流：列表里没有播放地址（${_listMode(login)}，"
        "状态 ${status ?? "未知"}）",
      );
      throw CoreError(
        clip
            ? "这个回放暂时无法播放".t
            : token.isEmpty
            ? "Kick 没有给出这个回放的播放地址。订阅者专享的回放需要登录 Kick 账号".t
            : _switchOff
            ? "Kick 没有给出这个回放的播放地址。{note}".tf({
                "note": PlayLogin.offRequestNote.t,
              })
            : "这个回放暂时无法播放".t,
      );
    }
    // 播放列表在 stream.kick.com / clips.kick.com 上，不带登录
    var headers = {
      "user-agent": KickSite.kUserAgent,
      "referer": "https://kick.com/",
    };
    var text = await HttpClient.instance.getText(source, header: headers);
    var variants = parseHlsMaster(text, Uri.parse(source));
    if (variants.isEmpty) {
      // 剪辑只有一路码流，地址本身就是媒体播放列表
      if (text.contains("#EXTINF")) {
        return LiveReplayPlayInfo(
          url: source,
          headers: headers,
          qualities: [LiveReplayQuality(id: 0, name: "原画")],
          quality: 0,
        );
      }
      throw CoreError("这个回放暂时无法播放".t);
    }
    // 回放的列表不标源画（没有 chunked、IVS-VARIANT-SOURCE），不按位置猜
    var info = hlsReplayPlayInfo(variants, qualityId, headers: headers);
    CoreLog.i(
      "Kick 回放取流：${_listMode(login)}读的列表，"
      "状态 ${status ?? "未知"}，${variants.length} 档，"
      "请求 ${qualityId ?? "默认"}，播放 ${info.quality}",
    );
    return info;
  }

  /// iOS 系统画中画（AVPlayer）用的地址：回放和剪辑本来就是 HLS，和 [getReplayPlayInfo] 相同
  /// （播放列表在 stream.kick.com / clips.kick.com 上，AVPlayer 可以直接请求）
  @override
  Future<LivePlayUrl?> getReplayAvPlayerUrl({
    required LiveReplayDetail detail,
    required LiveReplayPart part,
    int? qualityId,
  }) async {
    var info = await getReplayPlayInfo(
      detail: detail,
      part: part,
      qualityId: qualityId,
    );
    return hlsOnlyPlayUrl(LivePlayUrl(urls: [info.url], headers: info.headers));
  }

  /// 每段一分钟，即 12 个 5 秒窗口，同时读取（见 [_chatConcurrency]）。
  ///
  /// 播放页在每段最后 30 秒预读下一段；一分钟一段，十几小时的回放也不会
  /// 超过播放页的 1000 段上限。
  @override
  int get replayDanmakuSegmentMs => 60 * 1000;

  @override
  bool get replayDanmakuSearchAll => false;

  /// [userId] 是用户 id（纯数字时播放页直接当作 UID）或用户名
  @override
  bool isDanmakuSentBy(LiveReplayDanmaku danmaku, String userId) {
    var id = userId.trim();
    return danmaku.sender == id ||
        danmaku.senderName.toLowerCase() == id.toLowerCase();
  }

  /// 每个 Kick 用户都有同名频道，频道接口里的 user_id 就是聊天消息的发送者 id
  @override
  Future<(String, String)?> findReplayUser(String query) async {
    var slug = parseKickSlug(query);
    if (slug == null) {
      return null;
    }
    var channel = await _replayJson("/api/v2/channels/$slug", notFound: null);
    if (channel is! Map) {
      return null;
    }
    var user = channel["user"] ?? {};
    var id = (channel["user_id"] ?? user["id"])?.toString() ?? "";
    if (id.isEmpty) {
      return null;
    }
    return (id, user["username"]?.toString() ?? slug);
  }

  @override
  Future<List<LiveReplayDanmaku>> getReplayDanmaku({
    required LiveReplayDetail detail,
    required LiveReplayPart part,
    required int segmentIndex,
  }) async {
    var data = detail.data;
    if (data is! KickReplayData || data.channelId == 0) {
      return [];
    }
    var origin = await _chatOrigin(detail, data);
    if (origin == null) {
      return [];
    }
    var start = (segmentIndex - 1) * replayDanmakuSegmentMs ~/ 1000;
    var end = start + replayDanmakuSegmentMs ~/ 1000;
    // 最后一段不读视频结尾之后的窗口（时长取整，多留一秒）
    if (part.duration > 0) {
      end = min(end, part.duration + 1);
    }
    if (start >= end) {
      return [];
    }
    // 分成至多 12 段同时读；一分钟正好是 12 个 5 秒窗口，剪辑等较短的部分分得更细
    var step = ((end - start) / _chatConcurrency).ceil().clamp(
      1,
      kKickChatWindowSeconds,
    );
    var results = await Future.wait([
      for (var s = start; s < end; s += step)
        _readChat(data.channelId, origin, s, min(s + step, end)),
    ]);
    return kickChatToDanmaku([for (var list in results) ...list]);
  }

  /// 同时读取的请求数。
  ///
  /// 桌面端每次请求都启动一个 curl，单次一秒多，必须并发；实测连续 48 个
  /// 并发请求没有被限流。
  static const int _chatConcurrency = 12;

  /// 剪辑所属回放的开播时间 + 剪辑在回放中的起点，读取失败时用剪辑详情里的起点
  final Map<String, Future<DateTime?>> _clipOrigins = {};

  /// 视频开头对应的聊天时间。
  ///
  /// 直播回放按开播时间（start_time）对齐。剪辑详情里的 started_at 按播放列表的
  /// 时间线计算，比“开播时间 + 剪辑起点”早 1~4 秒；为了和同一段直播回放里的弹幕
  /// 时间一致，第一次读弹幕时在频道回放列表里查一次所属回放的开播时间
  /// （回放已过期、不在列表里时用 started_at）。
  Future<DateTime?> _chatOrigin(LiveReplayDetail detail, KickReplayData data) {
    if (data.vodId.isEmpty) {
      return Future.value(data.origin);
    }
    return _clipOrigins.putIfAbsent(detail.id, () async {
      try {
        var video = await _findVideo(data.vodId, slug: detail.userId);
        var start = parseKickTime(video?.$2["start_time"]);
        if (start != null) {
          return start.add(Duration(seconds: data.vodOffset));
        }
      } catch (_) {}
      return data.origin;
    });
  }

  /// 读取 [from, to) 秒内的聊天消息，按时间正序。
  ///
  /// 一次最多返回 25 条左右（有时过滤后只剩 24 条），读满时接着读下一页：
  /// 响应里的 cursor 是本页最后一条的发送时间（微秒），起始时间可以精确到微秒，
  /// 从 cursor 开始读正好接上（不含这一条），不重复也不遗漏。
  /// 没有 cursor 时从最后一条所在的那一秒重读，已读过的按 id 跳过。
  Future<List<KickChatMessage>> _readChat(
    int channelId,
    DateTime origin,
    int from,
    int to,
  ) async {
    var result = <KickChatMessage>[];
    var seen = <String>{};
    var atUs = from * Duration.microsecondsPerSecond;
    for (var round = 0; round < 40; round++) {
      var page = await _replayJson(
        "/api/v2/channels/$channelId/messages",
        query: {
          "start_time": origin
              .add(Duration(microseconds: atUs))
              .toUtc()
              .toIso8601String(),
        },
      );
      var raw = (page?["data"]?["messages"] as List?) ?? const [];
      for (var message in parseKickChatMessages(raw, origin)) {
        if (message.second >= from &&
            message.second < to &&
            seen.add(message.id)) {
          result.add(message);
        }
      }
      if (raw.length < kKickChatPageFull) {
        break;
      }
      var last = parseKickTime(raw.last?["created_at"]);
      if (last == null) {
        break;
      }
      var lastUs = last.difference(origin).inMicroseconds;
      if (lastUs >= to * Duration.microsecondsPerSecond) {
        break;
      }
      // cursor 应在最后一条所在的那一秒里，否则不用
      var cursor = int.tryParse(page?["data"]?["cursor"]?.toString() ?? "");
      var cursorUs = cursor == null
          ? null
          : cursor - origin.microsecondsSinceEpoch;
      var nextUs =
          cursorUs != null &&
              cursorUs >= lastUs &&
              cursorUs < lastUs + Duration.microsecondsPerSecond
          ? cursorUs
          : lastUs;
      atUs = nextUs > atUs ? nextUs : atUs + 250 * 1000;
    }
    return result;
  }
}

/// 剪辑页是否不完整：下一页游标（{"view":0,"id":"clip_…"}）里的 id 不是本页最后一条
bool _isPartialClipPage(List<LiveReplayItem> clips, String? next) {
  if (next == null) {
    return false;
  }
  String? id;
  try {
    id = json.decode(next)?["id"]?.toString();
  } catch (_) {
    return false;
  }
  if (id == null) {
    return false;
  }
  return clips.isEmpty || clips.last.id != id;
}

/// 聊天回放接口一次覆盖的秒数
const int kKickChatWindowSeconds = 5;

/// 一次返回至少这么多条时认为没有读完（上限约 25 条）
const int kKickChatPageFull = 20;

/// 请求 Kick 本身失败（网络不通、curl 出错），不是 Kick 的回答
class _KickRequestFailed extends CoreError {
  _KickRequestFailed(super.message);
}

/// Kick 回放详情里平台内部使用的数据
class KickReplayData {
  /// 聊天所在频道的 id（聊天回放接口用）
  final int channelId;

  /// 视频开头对应的时间（UTC）：直播回放为开播时间，剪辑为剪辑起点；
  /// 为空时没有聊天回放
  final DateTime? origin;

  /// HLS 播放列表：直播回放为多码率主列表，剪辑为单一码流的媒体列表
  final String source;

  /// 剪辑所属直播回放的 uuid，以及剪辑在回放中的起点（秒）；直播回放为空
  final String vodId;
  final int vodOffset;

  KickReplayData({
    required this.channelId,
    required this.origin,
    required this.source,
    this.vodId = "",
    this.vodOffset = 0,
  });
}

/// 一条 Kick 聊天回放消息
class KickChatMessage {
  final String id;

  /// 相对视频开头的秒数（接口里的时间只精确到秒）
  final int second;
  final String userId;
  final String userName;
  final String text;

  /// 发送者的名字颜色（RGB）
  final int color;

  /// 消息里的表情图片
  final List<LiveEmote>? emotes;
  KickChatMessage({
    required this.id,
    required this.second,
    required this.userId,
    required this.userName,
    required this.text,
    required this.color,
    this.emotes,
  });

  /// [millis] 为在这一秒里的位置，把同一秒里的消息错开
  LiveReplayDanmaku toDanmaku([int millis = 0]) => LiveReplayDanmaku(
    progress: second * 1000 + millis,
    content: text,
    color: color,
    mode: 1,
    sender: userId,
    senderName: userName,
    emotes: emotes,
  );
}

/// 解析 Kick 接口里的时间，统一为 UTC。
///
/// 有“2026-10-25 12:14:06”（不带时区，为 UTC）、“2026-10-25T12:14:06+00:00”、
/// “2026-10-25T12:14:07.000000Z”几种；剪辑列表里没有值时为“0001-01-01T00:00:00Z”，返回 null
DateTime? parseKickTime(dynamic value) {
  var text = value?.toString().trim() ?? "";
  if (text.isEmpty) {
    return null;
  }
  text = text.replaceFirst(' ', 'T');
  if (!RegExp(r'(Z|[+-]\d{2}:?\d{2})$').hasMatch(text)) {
    text = "${text}Z";
  }
  var time = DateTime.tryParse(text)?.toUtc();
  if (time == null || time.year < 2000) {
    return null;
  }
  return time;
}

String _kickThumb(dynamic value) {
  if (value is Map) {
    return (value["src"] ?? value["url"])?.toString() ?? "";
  }
  return value?.toString() ?? "";
}

/// 直播中的回放时长为 0：按开播到现在的时间估算（播放列表已经可以拖动到当前位置）
int _kickDurationSeconds(dynamic item, DateTime? start, DateTime? now) {
  var duration = ((item?["duration"] as num?)?.toInt() ?? 0) ~/ 1000;
  if (duration <= 0 && item?["is_live"] == true && start != null) {
    duration = max(0, (now ?? DateTime.now()).difference(start).inSeconds);
  }
  return duration;
}

/// 解析 /api/v2/channels/{slug}/videos（直播场次列表，每场带回放视频）
List<LiveReplayItem> parseKickVideos(dynamic list, {DateTime? now}) {
  if (list is! List) {
    return [];
  }
  var result = <LiveReplayItem>[];
  for (var item in list) {
    var uuid = item?["video"]?["uuid"]?.toString() ?? "";
    if (uuid.isEmpty) continue;
    var start =
        parseKickTime(item["start_time"]) ?? parseKickTime(item["created_at"]);
    var published = parseKickTime(item["video"]?["created_at"]) ?? start;
    result.add(
      LiveReplayItem(
        id: uuid,
        title: item["session_title"]?.toString() ?? "",
        cover: _kickThumb(item["thumbnail"]),
        duration: _kickDurationSeconds(item, start, now),
        publishTime: (published ?? DateTime.fromMillisecondsSinceEpoch(0))
            .toLocal(),
        liveTime: start?.toLocal(),
        viewCount:
            (item["views"] as num?)?.toInt() ??
            (item["video"]?["views"] as num?)?.toInt() ??
            0,
        official: true,
      ),
    );
  }
  return result;
}

/// 解析回放详情：频道回放列表（/api/v2/channels/{slug}/videos）里的一项，
/// 或旧的 /api/v1/video/{uuid}。列表项里没有频道和用户，用 [slug]
LiveReplayDetail parseKickVideoDetail(
  dynamic video, {
  String slug = "",
  DateTime? now,
}) {
  if (video is Map && video["livestream"] == null && video["video"] is Map) {
    // 列表项本身是那一场直播，回放视频在 video 里
    video = {
      ...video["video"] as Map,
      "source": video["source"],
      "views": video["views"] ?? video["video"]["views"],
      "livestream": video,
    };
  }
  if (video is! Map || video["uuid"] == null) {
    throw CoreError("这个回放不存在或已被删除".t);
  }
  var livestream = video["livestream"] ?? {};
  var channel = livestream["channel"] ?? {};
  var user = channel["user"] ?? {};
  var start =
      parseKickTime(livestream["start_time"]) ??
      parseKickTime(livestream["created_at"]);
  var published = parseKickTime(video["created_at"]) ?? start;
  var uuid = video["uuid"].toString();
  var categories = ((livestream["categories"] as List?) ?? const [])
      .map((e) => e?["name"]?.toString() ?? "")
      .where((e) => e.isNotEmpty);
  return LiveReplayDetail(
    id: uuid,
    title: livestream["session_title"]?.toString() ?? "",
    cover: _kickThumb(livestream["thumbnail"] ?? video["thumb"]),
    description: categories.join(" · "),
    userId: channel["slug"]?.toString() ?? slug,
    userName:
        user["username"]?.toString() ?? channel["slug"]?.toString() ?? slug,
    userAvatar: (user["profilepic"] ?? user["profile_pic"])?.toString() ?? "",
    publishTime: (published ?? DateTime.now()).toLocal(),
    liveTime: start?.toLocal(),
    danmakuCount: 0,
    viewCount: (video["views"] as num?)?.toInt() ?? 0,
    parts: [
      LiveReplayPart(
        id: uuid,
        title: "",
        duration: _kickDurationSeconds(livestream, start, now),
        index: 0,
      ),
    ],
    data: KickReplayData(
      channelId:
          (livestream["channel_id"] as num?)?.toInt() ??
          (channel["id"] as num?)?.toInt() ??
          0,
      origin: start,
      source: video["source"]?.toString() ?? "",
    ),
  );
}

/// 解析 /api/v2/channels/{slug}/clips 的一页（列表里没有剪辑起点时间）
List<LiveReplayItem> parseKickClips(dynamic data) {
  var clips = data is Map ? (data["clips"] as List?) ?? const [] : const [];
  var result = <LiveReplayItem>[];
  for (var clip in clips) {
    var id = clip?["id"]?.toString() ?? "";
    if (id.isEmpty) continue;
    var created = parseKickTime(clip["created_at"]);
    result.add(
      LiveReplayItem(
        id: id,
        title: clip["title"]?.toString().trim() ?? "",
        cover: clip["thumbnail_url"]?.toString() ?? "",
        duration: (clip["duration"] as num?)?.toInt() ?? 0,
        publishTime: (created ?? DateTime.fromMillisecondsSinceEpoch(0))
            .toLocal(),
        liveTime: parseKickTime(clip["started_at"])?.toLocal(),
        viewCount:
            (clip["views"] as num?)?.toInt() ??
            (clip["view_count"] as num?)?.toInt() ??
            0,
        userName: clip["channel"]?["username"]?.toString() ?? "",
      ),
    );
  }
  return result;
}

/// 解析 /api/v2/clips/{id}。列表里没有剪辑起点，详情里有：started_at（真实时间）、
/// 所属回放 vod.id 和在回放中的起点 vod_starts_at，用来读聊天回放
LiveReplayDetail parseKickClipDetail(dynamic data) {
  var clip = data is Map ? data["clip"] : null;
  if (clip is! Map || clip["id"] == null) {
    throw CoreError("这个剪辑不存在或已被删除".t);
  }
  var channel = clip["channel"] ?? {};
  var creator = clip["creator"] ?? {};
  var id = clip["id"].toString();
  var started = parseKickTime(clip["started_at"]);
  var created = parseKickTime(clip["created_at"]);
  var creatorName = creator["username"]?.toString() ?? "";
  return LiveReplayDetail(
    id: id,
    title: clip["title"]?.toString().trim() ?? "",
    cover: clip["thumbnail_url"]?.toString() ?? "",
    description: [
      if (creatorName.isNotEmpty) "剪辑：{creatorName}".tf({"creatorName": creatorName}),
      if (clip["category"]?["name"] != null)
        clip["category"]["name"].toString(),
    ].join(" · "),
    userId: channel["slug"]?.toString() ?? "",
    userName:
        channel["username"]?.toString() ?? channel["slug"]?.toString() ?? "",
    userAvatar: channel["profile_picture"]?.toString() ?? "",
    publishTime: (created ?? started ?? DateTime.now()).toLocal(),
    liveTime: started?.toLocal(),
    danmakuCount: 0,
    viewCount:
        (clip["views"] as num?)?.toInt() ??
        (clip["view_count"] as num?)?.toInt() ??
        0,
    parts: [
      LiveReplayPart(
        id: id,
        title: "",
        duration: (clip["duration"] as num?)?.toInt() ?? 0,
        index: 0,
      ),
    ],
    data: KickReplayData(
      channelId:
          (clip["channel_id"] as num?)?.toInt() ??
          (channel["id"] as num?)?.toInt() ??
          0,
      origin: started,
      source: (clip["video_url"] ?? clip["clip_url"])?.toString() ?? "",
      vodId: clip["vod"]?["id"]?.toString() ?? "",
      vodOffset: (clip["vod_starts_at"] as num?)?.toInt() ?? 0,
    ),
  );
}

int _kickColor(dynamic value) {
  var hex = value?.toString() ?? "";
  if (hex.length == 7 && hex.startsWith('#')) {
    var rgb = int.tryParse(hex.substring(1), radix: 16);
    if (rgb != null) {
      return rgb;
    }
  }
  return 0xFFFFFF;
}

/// 解析聊天回放接口的 data.messages；[origin] 为视频开头对应的时间
List<KickChatMessage> parseKickChatMessages(dynamic messages, DateTime origin) {
  if (messages is! List) {
    return [];
  }
  var result = <KickChatMessage>[];
  for (var message in messages) {
    if (message is! Map) continue;
    var created = parseKickTime(message["created_at"]);
    if (created == null) continue;
    var second = created.difference(origin).inSeconds;
    if (second < 0) continue;
    var content = message["content"]?.toString() ?? "";
    var text = KickDanmaku.replaceEmotes(
      content,
    ).replaceAll(RegExp(r"\s+"), " ").trim();
    if (text.isEmpty) continue;
    var sender = message["sender"] ?? {};
    result.add(
      KickChatMessage(
        id: message["id"]?.toString() ?? "",
        second: second,
        userId: (sender["id"] ?? message["user_id"])?.toString() ?? "",
        userName: sender["username"]?.toString() ?? "",
        text: text,
        color: _kickColor(sender["identity"]?["color"]),
        emotes: KickDanmaku.parseEmotes(content),
      ),
    );
  }
  return result;
}

/// 转为回放弹幕：按秒排序（同一秒保持接口里的先后），同一秒里的消息在这一秒内均匀错开
List<LiveReplayDanmaku> kickChatToDanmaku(List<KickChatMessage> messages) {
  var indexed = [for (var i = 0; i < messages.length; i++) (i, messages[i])]
    ..sort((a, b) {
      var bySecond = a.$2.second.compareTo(b.$2.second);
      return bySecond != 0 ? bySecond : a.$1.compareTo(b.$1);
    });
  var result = <LiveReplayDanmaku>[];
  var i = 0;
  while (i < indexed.length) {
    var j = i;
    while (j < indexed.length && indexed[j].$2.second == indexed[i].$2.second) {
      j++;
    }
    var count = j - i;
    for (var k = 0; k < count; k++) {
      result.add(indexed[i + k].$2.toDanmaku(k * 1000 ~/ count));
    }
    i = j;
  }
  return result;
}

/// 从用户名、@用户名、频道链接（kick.com/xxx）中取出频道 slug；不像用户名时返回 null。
///
/// slug 是用户名转小写、下划线换成连字符（如 Stoned_af420 → stoned-af420）
String? parseKickSlug(String input) {
  var text = input.trim();
  var link = RegExp(r"kick\.com/@?([A-Za-z0-9_\-]+)").firstMatch(text);
  if (link != null) {
    text = link.group(1)!;
    if (const {
      "video",
      "videos",
      "clips",
      "categories",
      "browse",
      "search",
    }.contains(text.toLowerCase())) {
      return null;
    }
  } else if (text.startsWith("@")) {
    text = text.substring(1);
  }
  if (!RegExp(r"^[A-Za-z0-9_\-]{2,30}$").hasMatch(text)) {
    return null;
  }
  return text.toLowerCase().replaceAll('_', '-');
}
