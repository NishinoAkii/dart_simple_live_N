import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_core/src/common/http_client.dart';
import 'package:test/test.dart';

/// 接口返回的时间只精确到秒
String _second(DateTime t) =>
    "${t.toUtc().toIso8601String().substring(0, 19)}Z";

/// 模拟聊天回放接口：返回从 start_time（含，精确到微秒）起 5 秒内、按时间正序的
/// 前 25 条，cursor 为最后一条的微秒时间；[withCursor] 为 false 时给一个无关的值
class _FakeChat {
  final bool withCursor;
  _FakeChat({this.withCursor = true});

  final List<(DateTime, String, String)> messages = [];
  final List<DateTime> queries = [];

  void add(DateTime time, String id, String content) {
    messages.add((time, id, content));
  }

  KickHttpResponse handle(Uri url) {
    var start = DateTime.parse(url.queryParameters["start_time"]!);
    queries.add(start);
    var end = start.add(const Duration(seconds: 5));
    var page =
        (messages
                .where((e) => !e.$1.isBefore(start) && e.$1.isBefore(end))
                .toList()
              ..sort((a, b) => a.$1.compareTo(b.$1)))
            .take(25)
            .toList();
    var cursor = withCursor && page.isNotEmpty
        ? page.last.$1.microsecondsSinceEpoch
        : 1792930593856744;
    return KickHttpResponse(
      200,
      json.encode({
        "status": {"error": false, "code": 200, "message": "SUCCESS"},
        "data": {
          "messages": [
            for (var m in page)
              {
                "id": m.$2,
                "chat_id": 875396,
                "user_id": 7,
                "content": m.$3,
                "type": "message",
                "created_at": _second(m.$1),
                "sender": {
                  "id": 7,
                  "slug": "jk-99kx",
                  "username": "JK_99Kx",
                  "identity": {"color": "#00F1FF", "badges": []},
                },
              },
          ],
          "cursor": "$cursor",
          "pinned_message": null,
        },
      }),
    );
  }
}

KickReplayData _data(LiveReplayDetail detail) => detail.data as KickReplayData;

/// 频道回放列表（/api/v2/channels/{slug}/videos）里的一项，没有频道和用户
Map<String, dynamic> _listItem(String uuid, {bool live = false}) => {
  "id": 1,
  "channel_id": 875396,
  "created_at": "2026-10-23 05:40:45",
  "session_title": "title $uuid",
  "is_live": live,
  "start_time": "2026-10-23 05:40:44",
  "source": "https://stream.kick.com/$uuid/master.m3u8",
  "duration": live ? 0 : 5522000,
  "views": 12,
  "thumbnail": {"src": "https://images.kick.com/$uuid.webp", "srcset": ""},
  "categories": [
    {"name": "Just Chatting"},
  ],
  "video": {
    "uuid": uuid,
    "created_at": "2026-10-23T05:40:45.000000Z",
    "views": 10,
  },
};

/// Kick 回放主播放列表的一路码流（没有 chunked、IVS-VARIANT-SOURCE）
String _kickInf(
  String group,
  String name,
  int bandwidth,
  String size,
  int fps,
  String profile,
) =>
    '#EXT-X-MEDIA:TYPE=VIDEO,GROUP-ID="$group",NAME="$name",AUTOSELECT=YES\n'
    '#EXT-X-STREAM-INF:BANDWIDTH=$bandwidth,'
    'CODECS="avc1.$profile,mp4a.40.2",RESOLUTION=$size,VIDEO="$group",'
    'FRAME-RATE=$fps.000\n'
    '$group/playlist.m3u8';

/// 第 3 秒有 30 条（超过一页），第 10~14 秒每秒 8 条（5 秒 40 条），其余每秒 1 条；
/// 第一段要完整读出、按时间排好，最后一段只读到视频结尾
Future<void> _checkChatSegments(_FakeChat chat) async {
  var origin = DateTime.utc(2026, 10, 25, 7, 44, 7);
  var expected = 0;
  for (var s = 0; s < 70; s++) {
    var count = s == 3 ? 30 : (s >= 10 && s < 15 ? 8 : 1);
    for (var i = 0; i < count; i++) {
      chat.add(
        origin.add(Duration(seconds: s, microseconds: i * 1000000 ~/ count)),
        "m$s-$i",
        "msg $s $i",
      );
      if (s < 60) expected++;
    }
  }
  KickHttp.request = (method, url, headers, body) async {
    expect(url.host, "kick.com");
    expect(url.path, "/api/v2/channels/875396/messages");
    expect(url.queryParameters["start_time"], endsWith("Z"));
    return chat.handle(url);
  };
  var site = KickSite();
  var detail = _vodDetail(origin, 65);
  var list = await site.getReplayDanmaku(
    detail: detail,
    part: detail.parts.first,
    segmentIndex: 1,
  );
  expect(list, hasLength(expected));
  expect(list.map((e) => e.content).toSet(), hasLength(expected));
  for (var i = 1; i < list.length; i++) {
    expect(list[i].progress, greaterThanOrEqualTo(list[i - 1].progress));
  }
  expect(list.every((e) => e.progress >= 0 && e.progress < 60000), isTrue);
  // 第 3 秒的 30 条按先后在这一秒内错开
  var third = list.where((e) => e.progress ~/ 1000 == 3).toList();
  expect(third.map((e) => e.content), [
    for (var i = 0; i < 30; i++) "msg 3 $i",
  ]);
  expect(third.first.progress, 3000);
  expect(third.last.progress, 3000 + 29 * 1000 ~/ 30);
  // 12 个 5 秒窗口；有 cursor 时第 0~4 秒和第 10~14 秒各续读一次
  if (chat.withCursor) {
    expect(chat.queries, hasLength(14));
  } else {
    expect(chat.queries.length, lessThan(20));
  }

  // 最后一段只读到视频结尾：65 秒 → 60~66 秒，分成 6 个 1 秒同时读
  chat.queries.clear();
  var tail = await site.getReplayDanmaku(
    detail: detail,
    part: detail.parts.first,
    segmentIndex: 2,
  );
  expect(chat.queries, hasLength(6));
  expect(tail.map((e) => e.progress), [
    60000,
    61000,
    62000,
    63000,
    64000,
    65000,
  ]);
  expect(
    await site.getReplayDanmaku(
      detail: detail,
      part: detail.parts.first,
      segmentIndex: 3,
    ),
    isEmpty,
  );
}

LiveReplayDetail _vodDetail(DateTime origin, int duration) => LiveReplayDetail(
  id: "8e47dbc7-d689-4c5a-8b6b-1eb9715d6058",
  title: "",
  cover: "",
  description: "",
  userId: "adinross",
  userName: "AdinRoss",
  userAvatar: "",
  publishTime: origin,
  danmakuCount: 0,
  viewCount: 0,
  parts: [LiveReplayPart(id: "x", title: "", duration: duration, index: 0)],
  data: KickReplayData(channelId: 875396, origin: origin, source: ""),
);

void main() {
  test('parseKickTime', () {
    var utc = DateTime.utc(2026, 10, 25, 12, 14, 6);
    expect(parseKickTime("2026-10-25 12:14:06"), utc);
    expect(parseKickTime("2026-10-25T12:14:06+00:00"), utc);
    expect(parseKickTime("2026-10-25T20:14:06+08:00"), utc);
    expect(parseKickTime("2026-10-25T12:14:06.000000Z"), utc);
    expect(parseKickTime("0001-01-01T00:00:00Z"), isNull);
    expect(parseKickTime(""), isNull);
    expect(parseKickTime(null), isNull);
  });

  test('parseKickVideos', () {
    var now = DateTime.utc(2026, 10, 26, 2, 0, 0);
    var items = parseKickVideos([
      {
        "id": 134195547,
        "channel_id": 119117173,
        "created_at": "2026-10-25 12:14:07",
        "session_title": "GTAV故事重温DAY5",
        "is_live": false,
        "start_time": "2026-10-25 12:14:06",
        "duration": 18585000,
        "views": 11823,
        "thumbnail": {"src": "https://images.kick.com/a.webp", "srcset": ""},
        "video": {
          "uuid": "8e47dbc7-d689-4c5a-8b6b-1eb9715d6058",
          "created_at": "2026-10-25T12:14:07.000000Z",
        },
      },
      {
        "session_title": "直播中",
        "is_live": true,
        "start_time": "2026-10-26 00:00:00",
        "duration": 0,
        "thumbnail": null,
        "video": {"uuid": "1ed4577b-0000-0000-0000-000000000000"},
      },
      {"session_title": "没有回放视频", "video": null},
    ], now: now);
    expect(items, hasLength(2));
    var first = items.first;
    expect(first.id, "8e47dbc7-d689-4c5a-8b6b-1eb9715d6058");
    expect(first.title, "GTAV故事重温DAY5");
    expect(first.cover, "https://images.kick.com/a.webp");
    expect(first.duration, 18585);
    expect(first.viewCount, 11823);
    expect(first.official, isTrue);
    expect(first.liveTime, DateTime.utc(2026, 10, 25, 12, 14, 6).toLocal());
    expect(first.publishTime, DateTime.utc(2026, 10, 25, 12, 14, 7).toLocal());
    // 直播中的回放按开播到现在估算时长
    expect(items[1].duration, 2 * 3600);
    expect(items[1].cover, "");
    expect(parseKickVideos(null), isEmpty);
    expect(parseKickVideos({"message": "x"}), isEmpty);
  });

  test('parseKickVideoDetail', () {
    var detail = parseKickVideoDetail({
      "id": 129893754,
      "uuid": "8e47dbc7-d689-4c5a-8b6b-1eb9715d6058",
      "created_at": "2026-10-25T12:14:07.000000Z",
      "views": 11825,
      "source": "https://stream.kick.com/ivs/v1/1/2/master.m3u8",
      "livestream": {
        "channel_id": 119117173,
        "session_title": "GTAV故事重温DAY5",
        "is_live": false,
        "start_time": "2026-10-25T12:14:06+00:00",
        "duration": 18585000,
        "thumbnail": "https://images.kick.com/b.webp",
        "channel": {
          "id": 119117173,
          "slug": "quin3614",
          "user": {
            "username": "Quin3614",
            "profilepic": "https://files.kick.com/p.webp",
          },
        },
        "categories": [
          {"name": "Grand Theft Auto V (GTA)"},
        ],
      },
    });
    expect(detail.id, "8e47dbc7-d689-4c5a-8b6b-1eb9715d6058");
    expect(detail.title, "GTAV故事重温DAY5");
    expect(detail.cover, "https://images.kick.com/b.webp");
    expect(detail.userId, "quin3614");
    expect(detail.userName, "Quin3614");
    expect(detail.userAvatar, "https://files.kick.com/p.webp");
    expect(detail.description, "Grand Theft Auto V (GTA)");
    expect(detail.viewCount, 11825);
    expect(detail.liveTime, DateTime.utc(2026, 10, 25, 12, 14, 6).toLocal());
    expect(detail.parts.single.duration, 18585);
    expect(detail.parts.single.id, detail.id);
    var data = _data(detail);
    expect(data.channelId, 119117173);
    expect(data.origin, DateTime.utc(2026, 10, 25, 12, 14, 6));
    expect(data.source, endsWith("master.m3u8"));
    expect(data.vodId, isEmpty);
    expect(
      () => parseKickVideoDetail({"message": "x"}),
      throwsA(isA<CoreError>()),
    );
  });

  test('parseKickVideoDetail from a channel list item', () {
    var now = DateTime.utc(2026, 10, 23, 7, 40, 44);
    var detail = parseKickVideoDetail(_listItem("u1"), slug: "adinross");
    expect(detail.id, "u1");
    expect(detail.title, "title u1");
    expect(detail.cover, "https://images.kick.com/u1.webp");
    expect(detail.description, "Just Chatting");
    // 列表项里没有用户：用频道 slug
    expect(detail.userId, "adinross");
    expect(detail.userName, "adinross");
    expect(detail.userAvatar, "");
    expect(detail.viewCount, 12);
    expect(detail.liveTime, DateTime.utc(2026, 10, 23, 5, 40, 44).toLocal());
    expect(detail.publishTime, DateTime.utc(2026, 10, 23, 5, 40, 45).toLocal());
    expect(detail.parts.single.id, "u1");
    expect(detail.parts.single.duration, 5522);
    var data = _data(detail);
    expect(data.channelId, 875396);
    expect(data.origin, DateTime.utc(2026, 10, 23, 5, 40, 44));
    expect(data.source, "https://stream.kick.com/u1/master.m3u8");
    // 直播中的回放按开播到现在估算时长
    var live = parseKickVideoDetail(
      _listItem("u2", live: true),
      slug: "adinross",
      now: now,
    );
    expect(live.parts.single.duration, 2 * 3600);
  });

  test('parseKickClips and parseKickClipDetail', () {
    var items = parseKickClips({
      "clips": [
        {
          "id": "clip_01M5V6NAG47FFRSG7TJ2NYW4BZ",
          "title": "bob spin ",
          "thumbnail_url": "https://clips.kick.com/t.webp",
          "duration": 23,
          "views": 3,
          "started_at": "0001-01-01T00:00:00Z",
          "created_at": "2026-10-26T04:14:40.001392Z",
          "channel": {"username": "AdinRoss"},
        },
        {"id": null},
      ],
      "nextCursor": "{\"view\":0,\"id\":\"clip_01M5S3P210YJ9DESHWNC8XPQ0Z\"}",
    });
    expect(items, hasLength(1));
    var clip = items.single;
    expect(clip.title, "bob spin");
    expect(clip.duration, 23);
    expect(clip.viewCount, 3);
    expect(clip.official, isFalse);
    expect(clip.liveTime, isNull);
    expect(
      clip.publishTime,
      DateTime.utc(2026, 10, 26, 4, 14, 40, 1, 392).toLocal(),
    );

    var detail = parseKickClipDetail({
      "clip": {
        "id": "clip_01M5V6NAG47FFRSG7TJ2NYW4BZ",
        "channel_id": 875396,
        "title": "bob spin ",
        "video_url": "https://clips.kick.com/clips/x/playlist.m3u8",
        "thumbnail_url": "https://clips.kick.com/t.webp",
        "views": 3,
        "duration": 23,
        "started_at": "2026-10-17T00:18:09Z",
        "created_at": "2026-10-26T04:14:40.001392Z",
        "vod_starts_at": 1896,
        "vod": {"id": "ba474046-db45-46a3-b06d-2bdd95ba4b7f"},
        "category": {"name": "Special Events"},
        "creator": {"id": 1, "username": "mikey4s", "slug": "mikey4s"},
        "channel": {
          "id": 875396,
          "username": "AdinRoss",
          "slug": "adinross",
          "profile_picture": "https://files.kick.com/a.webp",
        },
      },
    });
    expect(detail.userId, "adinross");
    expect(detail.userName, "AdinRoss");
    expect(detail.description, "剪辑：mikey4s · Special Events");
    expect(detail.liveTime, DateTime.utc(2026, 10, 17, 0, 18, 9).toLocal());
    expect(detail.parts.single.duration, 23);
    var data = _data(detail);
    expect(data.channelId, 875396);
    expect(data.origin, DateTime.utc(2026, 10, 17, 0, 18, 9));
    expect(data.source, endsWith("playlist.m3u8"));
    expect(data.vodId, "ba474046-db45-46a3-b06d-2bdd95ba4b7f");
    expect(data.vodOffset, 1896);
  });

  test('parseKickChatMessages: emotes, colors, senders, progress', () {
    var origin = DateTime.utc(2026, 10, 25, 12, 14, 6);
    var messages = parseKickChatMessages([
      {
        "id": "a",
        "user_id": 124123351,
        "content": "[emote:5748013:collectiblesRAGEY]",
        "created_at": "2026-10-25T12:14:30Z",
        "sender": {
          "id": 124123351,
          "username": "OrMir04",
          "identity": {"color": "#00F1FF"},
        },
      },
      {
        "id": "b",
        "user_id": 5,
        "content": "hi  [emote:37226:KEKW]\nthere",
        "created_at": "2026-10-25T12:14:30Z",
        "sender": {"username": "NoColor", "identity": null},
      },
      {
        "id": "c",
        "content": "   ",
        "created_at": "2026-10-25T12:14:31Z",
        "sender": {"id": 1},
      },
      {
        "id": "d",
        "content": "before the stream",
        "created_at": "2026-10-25T12:14:05Z",
        "sender": {"id": 1},
      },
    ], origin);
    expect(messages, hasLength(2));
    expect(messages[0].text, "collectiblesRAGEY");
    expect(messages[0].second, 24);
    expect(messages[0].userId, "124123351");
    expect(messages[0].userName, "OrMir04");
    expect(messages[0].color, 0x00F1FF);
    expect(messages[1].text, "hi KEKW there");
    expect(messages[1].userId, "5");
    expect(messages[1].color, 0xFFFFFF);

    var danmaku = kickChatToDanmaku(messages);
    expect(danmaku.map((e) => e.progress), [24000, 24500]);
    expect(danmaku.first.mode, 1);
    expect(danmaku.first.sender, "124123351");
    expect(danmaku.first.senderName, "OrMir04");
    expect(danmaku.first.color, 0x00F1FF);
  });

  test('kickChatToDanmaku sorts by second and spreads each second', () {
    KickChatMessage m(String id, int second) => KickChatMessage(
      id: id,
      second: second,
      userId: "1",
      userName: "u",
      text: id,
      color: 0xFFFFFF,
    );
    var list = kickChatToDanmaku([m("x", 5), m("a", 3), m("b", 3), m("c", 3)]);
    expect(list.map((e) => e.content), ["a", "b", "c", "x"]);
    expect(list.map((e) => e.progress), [3000, 3333, 3666, 5000]);
  });

  test('parseKickSlug', () {
    expect(parseKickSlug("xQc"), "xqc");
    expect(parseKickSlug("Stoned_af420"), "stoned-af420");
    expect(parseKickSlug("@AdinRoss"), "adinross");
    expect(parseKickSlug("https://kick.com/adinross"), "adinross");
    expect(parseKickSlug("kick.com/Quin3614/videos"), "quin3614");
    expect(parseKickSlug("https://kick.com/video/8e47dbc7-d689"), isNull);
    expect(parseKickSlug("不是用户名"), isNull);
  });

  test('Kick replay site settings', () {
    var site = KickSite();
    expect(site, isA<LiveReplaySite>());
    expect(site.replayDanmakuSearchAll, isFalse);
    expect(site.replayDanmakuSegmentMs, 60000);
    expect(site.replayDanmakuSegmentMs % (kKickChatWindowSeconds * 1000), 0);
    expect(site.replaySourceNames[LiveReplaySource.replay], "直播回放");
    expect(site.replaySourceNames[LiveReplaySource.upload], "精彩片段");
    expect(site.replayLines, hasLength(1));
    var danmaku = LiveReplayDanmaku(
      progress: 0,
      content: "x",
      color: 0xFFFFFF,
      mode: 1,
      sender: "10633409",
      senderName: "Stoned_af420",
    );
    expect(site.isDanmakuSentBy(danmaku, "10633409"), isTrue);
    expect(site.isDanmakuSentBy(danmaku, "stoned_AF420"), isTrue);
    expect(site.isDanmakuSentBy(danmaku, "1063340"), isFalse);
  });

  group('with a fake Kick server', () {
    tearDown(() => KickHttp.request = null);

    for (var withCursor in [true, false]) {
      test('chat reads on past full pages (cursor: $withCursor)', () async {
        await _checkChatSegments(_FakeChat(withCursor: withCursor));
      });
    }

    test('detail comes from the channel list, retries CONTENT_UNAVAILABLE',
        () async {
      var calls = <String>[];
      KickHttp.request = (method, url, headers, body) async {
        calls.add(url.path);
        // 按 uuid 读详情的旧接口只剩 DELETE，不应再请求
        expect(url.path, isNot(startsWith("/api/v1/video")));
        if (url.path != "/api/v2/channels/adinross/videos") {
          return KickHttpResponse(404, "{}");
        }
        if (calls.length == 1) {
          return KickHttpResponse(403, '{"cause":"CONTENT_UNAVAILABLE"}');
        }
        return KickHttpResponse(200, json.encode([_listItem("u1")]));
      };
      var site = KickSite();
      // 没读过列表、也不知道频道：直接报不存在或已过期，不发请求
      await expectLater(
        site.getReplayDetail(replayId: "u1"),
        throwsA(
          isA<CoreError>().having((e) => e.message, "message", contains("已过期")),
        ),
      );
      expect(calls, isEmpty);
      site.setReplayChannel("u1", "AdinRoss");
      var detail = await site.getReplayDetail(replayId: "u1");
      expect(calls, hasLength(2));
      expect(detail.id, "u1");
      expect(detail.userId, "adinross");
      expect(detail.userName, "adinross");
      expect(detail.parts.single.duration, 5522);
      expect(_data(detail).source, "https://stream.kick.com/u1/master.m3u8");
      // 读过的列表直接用
      await site.getReplayDetail(replayId: "u1");
      expect(calls, hasLength(2));
      // 列表里没有（已过期）
      site.setReplayChannel("old", "adinross");
      await expectLater(
        site.getReplayDetail(replayId: "old"),
        throwsA(
          isA<CoreError>().having((e) => e.message, "message", contains("不存在")),
        ),
      );
      expect(calls, hasLength(3));
      // 频道不存在时也一样
      site.setReplayChannel("x", "nobody");
      await expectLater(
        site.getReplayDetail(replayId: "x"),
        throwsA(isA<CoreError>()),
      );
    });

    test('a list read for the replay page fills the detail cache', () async {
      var calls = 0;
      KickHttp.request = (method, url, headers, body) async {
        calls++;
        expect(url.path, "/api/v2/channels/adinross/videos");
        return KickHttpResponse(
          200,
          json.encode([_listItem("u1"), _listItem("u2", live: true)]),
        );
      };
      var site = KickSite();
      var list = await site.getReplays(roomId: "AdinRoss");
      expect(list.items.map((e) => e.id), ["u1", "u2"]);
      expect(calls, 1);
      var detail = await site.getReplayDetail(replayId: "u1");
      expect(calls, 1);
      expect(detail.userId, "adinross");
      // 还在直播的回放时长在变，重新读一次列表
      await site.getReplayDetail(replayId: "u2");
      expect(calls, 2);
    });

    test('a live item still opens from the cache when the refresh fails',
        () async {
      var calls = 0;
      KickHttp.request = (method, url, headers, body) async {
        calls++;
        expect(url.path, "/api/v2/channels/adinross/videos");
        if (calls == 1) {
          return KickHttpResponse(
            200,
            json.encode([_listItem("u1"), _listItem("u2", live: true)]),
          );
        }
        return KickHttpResponse(503, "Service Unavailable");
      };
      var site = KickSite();
      await site.getReplays(roomId: "adinross");
      // 还在直播的 u2 重读列表，四次都是 503：用读过的那一项
      var detail = await site.getReplayDetail(replayId: "u2");
      expect(calls, 5);
      expect(detail.id, "u2");
      expect(_data(detail).source, "https://stream.kick.com/u2/master.m3u8");
      // 没读过的回放照常报错
      site.setReplayChannel("u3", "adinross");
      await expectLater(
        site.getReplayDetail(replayId: "u3"),
        throwsA(isA<CoreError>()),
      );
    });

    test('405 gets a readable message', () async {
      KickHttp.request = (method, url, headers, body) async => KickHttpResponse(
        405,
        '{"message":"The GET method is not supported for this route."}',
      );
      var site = KickSite();
      await expectLater(
        site.getReplays(roomId: "adinross"),
        throwsA(
          isA<CoreError>().having((e) => e.message, "message", contains("405")),
        ),
      );
    });

    test('play info: stable ids, no source label by position', () async {
      var master = [
        "#EXTM3U",
        _kickInf("1080p60", "1080p60", 7244579, "1920x1080", 60, "64002A"),
        _kickInf("720p60", "720p60", 3551099, "1280x720", 60, "4D401F"),
        _kickInf("480p30", "480p", 1556099, "852x480", 30, "4D401F"),
        _kickInf("160p30", "160p", 230000, "284x160", 30, "4D401F"),
      ].join("\n");
      var interceptor = InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response(requestOptions: options, data: master, statusCode: 200),
        ),
      );
      HttpClient.instance.dio.interceptors.add(interceptor);
      addTearDown(
        () => HttpClient.instance.dio.interceptors.remove(interceptor),
      );
      KickHttp.request = (method, url, headers, body) async =>
          KickHttpResponse(200, json.encode([_listItem("u1")]));
      var site = KickSite();
      site.setReplayChannel("u1", "adinross");
      var detail = await site.getReplayDetail(replayId: "u1");
      var info = await site.getReplayPlayInfo(
        detail: detail,
        part: detail.parts.single,
      );
      expect(info.qualities.map((e) => e.name), [
        "1080p60",
        "720p60",
        "480p",
        "160p",
      ]);
      expect(info.qualities.map((e) => e.id), [
        1080060,
        720060,
        480030,
        160030,
      ]);
      expect(info.quality, 1080060);
      expect(info.url, "https://stream.kick.com/u1/1080p60/playlist.m3u8");
      expect(info.notice, isEmpty);
      // 选过的 480p 在别的回放里 id 不变
      info = await site.getReplayPlayInfo(
        detail: detail,
        part: detail.parts.single,
        qualityId: 480030,
      );
      expect(info.quality, 480030);
      expect(info.url, endsWith("/480p30/playlist.m3u8"));
      // 没有的 360p：最接近的一档，并说明
      info = await site.getReplayPlayInfo(
        detail: detail,
        part: detail.parts.single,
        qualityId: 360030,
      );
      expect(info.quality, 480030);
      expect(info.notice, isNotEmpty);
    });

    test('clips page by cursor and search across pages', () async {
      var requests = <Uri>[];
      Map<String, dynamic> clip(String id, String title) => {
        "id": id,
        "title": title,
        "duration": 30,
        "created_at": "2026-10-26T04:14:40Z",
        "started_at": "0001-01-01T00:00:00Z",
      };
      const next = '{"view":0,"id":"clip_2"}';
      var partialOnce = true;
      KickHttp.request = (method, url, headers, body) async {
        requests.add(url);
        expect(url.path, "/api/v2/channels/adinross/clips");
        var cursor = url.queryParameters["cursor"];
        Map<String, dynamic> page;
        if (cursor == null) {
          // 偶尔只返回一部分，游标仍指向完整一页的最后一条
          page = {
            "clips": [
              clip("clip_3", "funny moment"),
              if (!partialOnce) clip("clip_2", "chat reacts"),
            ],
            "nextCursor": next,
          };
          partialOnce = false;
        } else {
          page = {
            "clips": [clip("clip_1", "big win")],
            "nextCursor": null,
          };
        }
        return KickHttpResponse(200, json.encode(page));
      };
      var site = KickSite();
      var p1 = await site.getReplays(
        roomId: "AdinRoss",
        source: LiveReplaySource.upload,
      );
      expect(p1.items.map((e) => e.id), ["clip_3", "clip_2"]);
      expect(p1.hasMore, isTrue);
      expect(requests, hasLength(2));
      var p2 = await site.getReplays(
        roomId: "AdinRoss",
        page: 2,
        source: LiveReplaySource.upload,
      );
      expect(p2.items.map((e) => e.id), ["clip_1"]);
      expect(p2.hasMore, isFalse);
      expect(requests[2].queryParameters["cursor"], next);
      expect(requests.first.queryParameters["sort"], "date");
      // 没读过的页码不发请求
      var p5 = await site.getReplays(
        roomId: "adinross",
        page: 5,
        source: LiveReplaySource.upload,
      );
      expect(p5.items, isEmpty);
      expect(requests, hasLength(3));

      // 第一页没有匹配时接着读下一页，避免列表收到空页就停止
      requests.clear();
      var found = await site.getReplays(
        roomId: "adinross",
        keyword: "WIN",
        source: LiveReplaySource.upload,
      );
      expect(found.items.map((e) => e.id), ["clip_1"]);
      expect(found.hasMore, isFalse);
      expect(requests, hasLength(2));
    });

    test('findReplayUser maps a username to the chat sender id', () async {
      KickHttp.request = (method, url, headers, body) async {
        if (url.path == "/api/v2/channels/stoned-af420") {
          return KickHttpResponse(
            200,
            json.encode({
              "id": 9875818,
              "user_id": 10633409,
              "user": {"id": 10633409, "username": "Stoned_af420"},
            }),
          );
        }
        return KickHttpResponse(404, "{}");
      };
      var site = KickSite();
      expect(await site.findReplayUser("Stoned_af420"), (
        "10633409",
        "Stoned_af420",
      ));
      expect(await site.findReplayUser("nobody-here"), isNull);
      expect(await site.findReplayUser("不是用户名"), isNull);
    });

    test('clip danmaku follow the replay start time', () async {
      var vodStart = DateTime.utc(2026, 10, 16, 23, 46, 35);
      var chat = _FakeChat()
        ..add(vodStart.add(const Duration(seconds: 1896 + 3)), "a", "late");
      var videoCalls = 0;
      KickHttp.request = (method, url, headers, body) async {
        expect(url.path, isNot(startsWith("/api/v1/video")));
        if (url.path == "/api/v2/channels/adinross/videos") {
          videoCalls++;
          return KickHttpResponse(
            200,
            json.encode([
              {
                "start_time": _second(vodStart).replaceFirst("T", " "),
                "video": {"uuid": "ba474046"},
              },
            ]),
          );
        }
        return chat.handle(url);
      };
      var site = KickSite();
      var detail = LiveReplayDetail(
        id: "clip_1",
        title: "",
        cover: "",
        description: "",
        userId: "adinross",
        userName: "",
        userAvatar: "",
        publishTime: vodStart,
        danmakuCount: 0,
        viewCount: 0,
        parts: [
          LiveReplayPart(id: "clip_1", title: "", duration: 23, index: 0),
        ],
        // started_at 比“开播时间 + 剪辑起点”早 2 秒
        data: KickReplayData(
          channelId: 875396,
          origin: vodStart.add(const Duration(seconds: 1894)),
          source: "",
          vodId: "ba474046",
          vodOffset: 1896,
        ),
      );
      var list = await site.getReplayDanmaku(
        detail: detail,
        part: detail.parts.first,
        segmentIndex: 1,
      );
      expect(list.single.progress, 3000);
      await site.getReplayDanmaku(
        detail: detail,
        part: detail.parts.first,
        segmentIndex: 1,
      );
      expect(videoCalls, 1);
    });

    test('clip danmaku use started_at when the replay has expired', () async {
      var started = DateTime.utc(2026, 10, 17, 0, 18, 9);
      var chat = _FakeChat()
        ..add(started.add(const Duration(seconds: 5)), "a", "x");
      KickHttp.request = (method, url, headers, body) async {
        if (url.path == "/api/v2/channels/adinross/videos") {
          return KickHttpResponse(200, json.encode([_listItem("other")]));
        }
        return chat.handle(url);
      };
      var site = KickSite();
      var detail = LiveReplayDetail(
        id: "clip_2",
        title: "",
        cover: "",
        description: "",
        userId: "adinross",
        userName: "",
        userAvatar: "",
        publishTime: started,
        danmakuCount: 0,
        viewCount: 0,
        parts: [
          LiveReplayPart(id: "clip_2", title: "", duration: 23, index: 0),
        ],
        data: KickReplayData(
          channelId: 875396,
          origin: started,
          source: "",
          vodId: "expired",
          vodOffset: 100,
        ),
      );
      var list = await site.getReplayDanmaku(
        detail: detail,
        part: detail.parts.first,
        segmentIndex: 1,
      );
      expect(list.single.progress, 5000);
    });
  });
}
