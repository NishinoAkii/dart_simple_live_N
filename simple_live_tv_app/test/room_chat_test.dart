// 电视直播间收到的消息：关键词屏蔽、重复过滤、屏蔽的人、历史消息、SC 和礼物卡片、
// 收起卡片、连麦标签、在线人数。用固定的设置，不读本地存储、不连网络。
//   flutter test --no-pub test/room_chat_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/danmaku_dedupe.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/room_chat.dart';

/// 进直播间时读 SC 列表给固定结果的站点
class _FakeSite extends LiveSite {
  List<LiveSuperChatMessage> superChats = [];

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) async =>
      superChats;
}

class _Clock {
  int ms = 1000000;
  int call() => ms;
}

LiveMessage chat(
  String text, {
  String user = "甲",
  String? userId,
  bool history = false,
}) =>
    LiveMessage(
      type: LiveMessageType.chat,
      userName: user,
      userId: userId,
      message: text,
      color: LiveMessageColor.white,
      history: history,
    );

LiveSuperChatMessage sc(String id, {String user = "乙", int seconds = 60}) {
  var start = DateTime.now();
  return LiveSuperChatMessage(
    id: id,
    backgroundBottomColor: "#000000",
    backgroundColor: "#000000",
    endTime: start.add(Duration(seconds: seconds)),
    face: "",
    message: "SC $id",
    price: 30,
    startTime: start,
    userName: user,
  );
}

LiveMessage scMessage(LiveSuperChatMessage s) => LiveMessage(
      type: LiveMessageType.superChat,
      userName: s.userName,
      message: s.message,
      color: LiveMessageColor.white,
      data: s,
    );

LiveMessage giftMessage({
  bool paid = true,
  bool history = false,
  String user = "丙",
}) =>
    LiveMessage(
      type: LiveMessageType.gift,
      userName: user,
      message: "",
      color: LiveMessageColor.white,
      history: history,
      data: LiveGiftMessage(
        userName: user,
        action: "投喂",
        giftName: "小心心",
        count: 1,
        paid: paid,
      ),
    );

class _Harness {
  final clock = _Clock();
  final site = _FakeSite();
  final shown = <String>[];
  final online = <int>[];
  var shield = <String>[];
  var dedupe = DanmakuDedupeOptions.off;
  var playing = true;
  var showSuperChat = true;
  var giftFly = true;

  late final RoomChat chat = RoomChat(
    siteId: () => "bilibili",
    roomId: () => "1",
    liveSite: () => site,
    detail: () => null,
    playing: () => playing,
    showDanmaku: (item) => shown.add(item.text),
    onOnline: online.add,
    now: clock.call,
    options: RoomChatOptions(
      shieldWords: () => shield,
      dedupe: () => dedupe,
      delayMs: (_) => 0,
      smoothing: () => false,
      minRate: () => 2,
      colorful: () => false,
      showSuperChat: () => showSuperChat,
      giftFly: () => giftFly,
      emoteImages: () => false,
    ),
  );

  /// 一条弹幕，时钟往前走一秒（弹幕缓冲不攒）
  void send(LiveMessage msg) {
    clock.ms += 1000;
    chat.onMessage(msg);
  }

  List<String> get panel =>
      chat.chatPanel.items.map((e) => e.message).toList();
}

void main() {
  test("普通弹幕上视频也进聊天栏", () {
    var h = _Harness();
    h.send(chat("你好"));
    expect(h.shown, ["你好"]);
    expect(h.panel, ["你好"]);
  });

  test("关键词屏蔽：普通词和 /正则/ 都整条不显示", () {
    var h = _Harness()..shield = ["广告", r"/^\d+$/"];
    h.send(chat("这是广告"));
    h.send(chat("12345"));
    h.send(chat("123 好"));
    expect(h.shown, ["123 好"]);
    expect(h.panel, ["123 好"]);
  });

  test("重复弹幕默认只是不上视频，聊天栏里还在", () {
    var h = _Harness()
      ..dedupe = const DanmakuDedupeOptions(
        enabled: true,
        windowSeconds: 10,
        maxCount: 1,
        byUser: false,
      );
    h.send(chat("666", user: "甲"));
    h.send(chat("666", user: "乙"));
    expect(h.shown, ["666"]);
    expect(h.panel, ["666", "666"]);
  });

  test("补发的历史消息只进聊天栏；没在播放时也只进聊天栏", () {
    var h = _Harness();
    h.send(chat("以前的", history: true));
    h.playing = false;
    h.send(chat("没播放"));
    expect(h.shown, isEmpty);
    expect(h.panel, ["以前的", "没播放"]);
  });

  test("hideMessage 一行接上：弹幕、SC、礼物、进房读到的 SC 都不显示", () async {
    var h = _Harness();
    h.chat.hideMessage = (msg) => msg.userName == "坏人";
    h.send(chat("看不到", user: "坏人"));
    h.send(chat("看得到", user: "好人"));
    h.send(scMessage(sc("1", user: "坏人")));
    h.send(giftMessage(user: "坏人"));
    h.site.superChats = [sc("2", user: "坏人"), sc("3", user: "好人")];
    await h.chat.loadSuperChats("1");
    expect(h.shown, ["看得到"]);
    expect(h.panel, ["看得到"]);
    expect(h.chat.superChatHistory.map((e) => e.id), ["3"]);
    expect(h.chat.giftBook.records, isEmpty);
  });

  test("同一条 SC 只记一次，没结束的弹出卡片", () async {
    var h = _Harness();
    var s = sc("1");
    h.send(scMessage(s));
    h.site.superChats = [s, sc("2", seconds: -5)];
    await h.chat.loadSuperChats("1");
    expect(h.chat.superChatHistory.map((e) => e.id), ["1", "2"]);
    // 已经结束的不弹出
    expect(h.chat.notices.shown.length, 1);
  });

  test("关掉 SC 卡片时只记下不弹出", () {
    var h = _Harness()..showSuperChat = false;
    h.send(scMessage(sc("1")));
    expect(h.chat.superChatHistory.length, 1);
    expect(h.chat.hasNotices, isFalse);
  });

  test("付费礼物弹出卡片；免费的、补发的、关掉礼物卡片时只记下", () {
    var h = _Harness();
    h.send(giftMessage(paid: false));
    h.send(giftMessage(history: true));
    expect(h.chat.hasNotices, isFalse);
    h.send(giftMessage());
    expect(h.chat.notices.shown.length, 1);
    h.giftFly = false;
    h.send(giftMessage(user: "丁"));
    expect(h.chat.notices.shown.length + h.chat.notices.queued.length, 1);
    expect(h.chat.giftBook.records.length, 4);
  });

  test("收起卡片：SC、礼物和连麦标签都收起，之后新来的照常弹出", () {
    var h = _Harness();
    h.send(scMessage(sc("1")));
    h.send(giftMessage());
    h.chat.setLinkMic(const LiveLinkMicState(
      linked: [LiveLinkMicUser(name: "主播乙")],
    ));
    expect(h.chat.hasNotices, isTrue);
    h.chat.dismissNotices();
    expect(h.chat.hasNotices, isFalse);
    expect(h.chat.linkMicShown, isFalse);
    // 收起后同一条 SC 不再弹出，新的照常
    h.send(scMessage(sc("1")));
    expect(h.chat.hasNotices, isFalse);
    h.send(scMessage(sc("2")));
    expect(h.chat.notices.shown.length, 1);
    // 连麦的人变了，标签再出来
    h.chat.setLinkMic(const LiveLinkMicState(
      linked: [LiveLinkMicUser(name: "主播丙")],
    ));
    expect(h.chat.linkMicShown, isTrue);
  });

  test("在线人数只认大于 0 的", () {
    var h = _Harness();
    for (var n in [0, 120, -1]) {
      h.send(LiveMessage(
        type: LiveMessageType.online,
        userName: "",
        message: "",
        color: LiveMessageColor.white,
        data: n,
      ));
    }
    expect(h.online, [120]);
  });

  test("换直播间清掉 SC、礼物、卡片和聊天栏；刷新时聊天栏留着", () {
    var h = _Harness();
    h.send(chat("留着"));
    h.send(scMessage(sc("1")));
    h.send(giftMessage());
    h.chat.reset(keepChat: true);
    expect(h.panel, ["留着"]);
    expect(h.chat.superChatHistory, isEmpty);
    expect(h.chat.giftBook.records, isEmpty);
    expect(h.chat.hasNotices, isFalse);
    h.chat.reset();
    expect(h.panel, isEmpty);
    h.chat.dispose();
  });
}
