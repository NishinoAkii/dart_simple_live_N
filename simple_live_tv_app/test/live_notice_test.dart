// 开播提醒：什么时候提示、提示和最近的提醒怎么留（不开定时器、不联网）
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';

FollowUser follow(String room, {bool notify = true}) => FollowUser(
      id: "huya_$room",
      roomId: room,
      siteId: "huya",
      userName: "主播$room",
      face: "f$room",
      addTime: DateTime(2026, 12, 1),
      notify: notify,
    );

LiveRoomDetail detail(String room) => LiveRoomDetail(
      roomId: room,
      title: "标题$room",
      cover: "",
      userName: "新名字$room",
      userAvatar: "a$room",
      online: 0,
      status: true,
      url: "",
    );

LiveNoticeService service() => LiveNoticeService()
  ..timers = false
  ..onInit();

void main() {
  test("第一次查到只记下；从没开播变成开播时提示", () {
    var s = service();
    var item = follow("1");
    s.observe(item, true, detail("1"));
    expect(s.banners, isEmpty, reason: "刚打开时已经在播的不提示");
    s.observe(item, false, null);
    s.observe(item, true, detail("1"));
    expect(s.banners.single.name, "新名字1");
    expect(s.banners.single.title, "标题1");
    expect(s.recent.single.roomId, "1");
    s.observe(item, true, detail("1"));
    expect(s.recent, hasLength(1), reason: "一直在播不再提示");
    s.onClose();
  });

  test("没订阅、关掉开播提醒时不提示", () {
    var s = service();
    var off = follow("2", notify: false);
    s.observe(off, false, null);
    s.observe(off, true, null);
    expect(s.banners, isEmpty);
    s.setEnabled(false);
    var on = follow("3");
    s.observe(on, false, null);
    s.observe(on, true, null);
    expect(s.banners, isEmpty);
    s.onClose();
  });

  test("房间信息读不到时用关注里存的名字和头像", () {
    var notice = LiveNotice.of(follow("4"), null);
    expect(notice.name, "主播4");
    expect(notice.face, "f4");
    expect(notice.title, "");
  });

  test("提示最多三条，新的在前；同一个直播间只留最新的", () {
    var s = service();
    for (var i = 0; i < 5; i++) {
      s.push(LiveNotice.of(follow("$i"), null));
    }
    expect(s.banners.map((e) => e.roomId), ["4", "3", "2"]);
    s.push(LiveNotice.of(follow("2"), null));
    expect(s.banners.map((e) => e.roomId), ["2", "4", "3"]);
    expect(s.recent.map((e) => e.roomId), ["2", "4", "3", "1", "0"]);
    s.clearRecent();
    expect(s.recent, isEmpty);
    s.onClose();
  });

  test("菜单键打开最新的一条，提示清掉", () {
    var s = service();
    LiveNotice? opened;
    s.openOverride = (n) => opened = n;
    expect(s.handleMenuKey(), isFalse, reason: "没有提示时不处理");
    s.push(LiveNotice.of(follow("1"), null));
    s.push(LiveNotice.of(follow("2"), null));
    expect(s.handleMenuKey(), isTrue);
    expect(opened?.roomId, "2");
    expect(s.banners, isEmpty);
    s.onClose();
  });
}
