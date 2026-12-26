// 电视直播间里的屏蔽的人和备注：手机同步来的名单接到 RoomChat.hideMessage 上
// （永久、定时、本次进入），“被屏蔽的人发的 SC 和礼物也不显示”，名单的说明文字，
// 聊天栏的备注。用固定的设置，不读本地存储、不连网络。
//   flutter test --no-pub test/user_blocks_room_test.dart
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/danmaku_dedupe.dart';
import 'package:simple_live_tv_app/modules/live_room/chat/chat_panel.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/room_chat.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/user_block_list.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_user.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/chat_users/room_user_blocks.dart';
import 'package:simple_live_tv_app/services/chat_users/user_block_store.dart';

class _Site extends LiveSite {
  List<LiveSuperChatMessage> superChats = [];

  @override
  Future<List<LiveSuperChatMessage>> getSuperChatMessage({
    required String roomId,
  }) async =>
      superChats;
}

LiveMessage chat(String name, String id, String text) => LiveMessage(
      type: LiveMessageType.chat,
      userName: name,
      userId: id,
      message: text,
      color: LiveMessageColor.white,
    );

LiveSuperChatMessage sc(String id, String userId) => LiveSuperChatMessage(
      id: id,
      backgroundBottomColor: "#000000",
      backgroundColor: "#000000",
      endTime: DateTime.now().add(const Duration(minutes: 1)),
      face: "",
      message: "SC $id",
      price: 30,
      startTime: DateTime.now(),
      userName: "用户$userId",
      userId: userId,
    );

void main() {
  late ChatUsersService service;
  late RoomUserBlocks blocks;
  late RoomChat room;
  late _Site site;
  var clock = 1000000;

  setUp(() async {
    Get.testMode = true;
    service = Get.put(
      ChatUsersService(storage: MemoryChatUsersStorage(), purgeInterval: null),
    );
    await service.init();
    site = _Site();
    blocks = RoomUserBlocks(
      siteId: () => "douyu",
      roomId: () => "100",
      roomLabel: () => "主播",
    );
    room = RoomChat(
      siteId: () => "douyu",
      roomId: () => "100",
      liveSite: () => site,
      detail: () => null,
      playing: () => true,
      showDanmaku: (_) {},
      onOnline: (_) {},
      now: () => clock += 1000,
      options: RoomChatOptions(
        shieldWords: () => const [],
        dedupe: () => DanmakuDedupeOptions.off,
        delayMs: (_) => 0,
        smoothing: () => false,
        minRate: () => 2,
        colorful: () => false,
        showSuperChat: () => true,
        giftFly: () => true,
        emoteImages: () => false,
      ),
    );
    // 直播间控制器里的一行
    room.hideMessage = blocks.drops;
  });

  tearDown(() {
    room.dispose();
    Get.reset();
  });

  List<String> panel() => room.chatPanel.items.map((e) => e.message).toList();

  test("手机同步来的永久屏蔽：聊天、SC、进房读到的 SC 都不显示", () async {
    service.importSync({
      "blocks": [
        {"s": "douyu", "i": "1", "n": "坏人", "c": 1},
        // 别的平台的同一个 ID 不受影响
        {"s": "huya", "i": "2", "n": "别处", "c": 1},
      ],
    }, replace: true);
    room.onMessage(chat("坏人改名了", "1", "看不到"));
    room.onMessage(chat("别处", "2", "看得到"));
    room.onMessage(RoomChat.superChatMessage(sc("a", "1")));
    site.superChats = [sc("b", "1"), sc("c", "3")];
    await room.loadSuperChats("100");
    expect(panel(), ["看得到"]);
    expect(room.superChatHistory.map((e) => e.id), ["c"]);
  });

  test("关掉“SC 和礼物也不显示”：被屏蔽的人的 SC 照常显示，聊天仍然不显示", () {
    service.importSync({
      "blocks": [
        {"s": "douyu", "i": "1", "n": "坏人", "c": 1},
      ],
    }, replace: true);
    service.setHidePaid(false);
    room.onMessage(chat("坏人", "1", "看不到"));
    room.onMessage(RoomChat.superChatMessage(sc("a", "1")));
    expect(panel(), isEmpty);
    expect(room.superChatHistory.map((e) => e.id), ["a"]);
  });

  test("定时的到期后、本次进入的离开后不再屏蔽；在名单里解除后马上显示", () {
    var user = const ChatUser("douyu", userId: "5", name: "甲");
    service.blocks.add(UserBlock(
      siteId: "douyu",
      userId: "5",
      name: "甲",
      expireAt: DateTime.now().millisecondsSinceEpoch - 1,
    ));
    room.onMessage(chat("甲", "5", "到期了"));
    blocks.block(user, visitOnly: true);
    room.onMessage(chat("甲", "5", "本次进入"));
    blocks.leaveRoom();
    room.onMessage(chat("甲", "5", "离开后"));
    blocks.block(user);
    room.onMessage(chat("甲", "5", "永久"));
    expect(blocks.effective(), hasLength(1));
    blocks.remove(blocks.effective().single);
    room.onMessage(chat("甲", "5", "解除后"));
    expect(panel(), ["到期了", "离开后", "解除后"]);
  });

  test("名单的说明：范围和时长", () {
    var now = DateTime(2026, 12, 26, 20).millisecondsSinceEpoch;
    expect(
      userBlockDetail(UserBlock(siteId: "douyu", userId: "1", name: "a")),
      "全平台 · 永久",
    );
    expect(
      userBlockDetail(
        UserBlock(
          siteId: "douyu",
          userId: "1",
          name: "a",
          roomId: "100",
          roomLabel: "主播",
          expireAt: now + const Duration(minutes: 25).inMilliseconds,
        ),
        showRoom: true,
        now: now,
      ),
      "直播间 主播 · 还剩 25 分钟",
    );
    expect(
      userBlockDetail(
          UserBlock(siteId: "douyu", userId: "1", name: "a", visit: true)),
      "本次进入",
    );
  });

  test("备注：聊天栏和名单显示同步来的备注，按 ID 认人", () {
    service.importSync({
      "remarks": [
        {"s": "douyu", "i": "9", "n": "原名", "r": "老朋友", "t": 1},
      ],
    }, replace: true);
    expect(ChatPanel.remarkOf("douyu", chat("改名了", "9", "hi")), "老朋友");
    expect(ChatPanel.remarkOf("douyu", chat("原名", "10", "hi")), isNull);
    expect(ChatPanel.remarkOf("", chat("原名", "9", "hi")), isNull);
    expect(
      userBlockLabel(UserBlock(siteId: "douyu", userId: "9", name: "原名")),
      "原名 (老朋友)",
    );
  });
}
