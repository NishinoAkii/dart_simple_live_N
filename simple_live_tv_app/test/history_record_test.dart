// 进直播间时存的观看记录：封面、标题、分区
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/history/history_record.dart';

LiveRoomDetail detail({String cover = "http://i0/c.jpg", String? area}) =>
    LiveRoomDetail(
      roomId: "21852",
      title: "今天玩什么",
      cover: cover,
      userName: "老番茄",
      userAvatar: "face",
      online: 0,
      status: true,
      url: "",
      area: area,
    );

void main() {
  var now = DateTime(2026, 12, 26, 20);

  test("新记录带上封面、标题、分区；哔哩哔哩的封面用 400 宽的", () {
    var h = historyFromRoom(
      old: null,
      siteId: "bilibili",
      roomId: "21852",
      room: detail(area: "单机游戏"),
      now: now,
    );
    expect(h.id, "bilibili_21852");
    expect(h.cover, "http://i0/c.jpg@400w.jpg");
    expect(h.title, "今天玩什么");
    expect(h.area, "单机游戏");
    expect(h.updateTime, now);
    var douyu = historyFromRoom(
        old: null, siteId: "douyu", roomId: "1", room: detail(), now: now);
    expect(douyu.cover, "http://i0/c.jpg");
  });

  test("更新已有的记录：这次没读到分区时留着上次的", () {
    var old = History(
      id: "huya_21852",
      roomId: "21852",
      siteId: "huya",
      userName: "旧名字",
      face: "",
      updateTime: DateTime(2026),
      area: "王者荣耀",
    );
    var h = historyFromRoom(
        old: old, siteId: "huya", roomId: "21852", room: detail(), now: now);
    expect(identical(h, old), isTrue);
    expect(h.userName, "老番茄");
    expect(h.area, "王者荣耀");
    expect(h.updateTime, now);
    historyFromRoom(
        old: old,
        siteId: "huya",
        roomId: "21852",
        room: detail(area: "英雄联盟"),
        now: now);
    expect(old.area, "英雄联盟");
  });
}
