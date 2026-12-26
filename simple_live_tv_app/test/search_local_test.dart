// 搜索历史和本地匹配（关注、看过的），不联网
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/search/local_search.dart';
import 'package:simple_live_tv_app/modules/search/search_history.dart';

FollowUser follow(String site, String room, String name, {int status = 0}) {
  var f = FollowUser(
    id: "${site}_$room",
    roomId: room,
    siteId: site,
    userName: name,
    face: "",
    addTime: DateTime(2026, 1, 1),
  );
  f.liveStatus.value = status;
  return f;
}

History history(String site, String room, String name, DateTime time) =>
    History(
      id: "${site}_$room",
      roomId: room,
      siteId: site,
      userName: name,
      face: "f$room",
      updateTime: time,
    );

LocalSearchIndex sampleIndex() => LocalSearchIndex.build(
      follows: [
        follow("bilibili", "21852", "老番茄", status: 1),
        follow("huya", "688", "张大仙", status: 2),
        follow("twitch", "shroud", "shroud"),
        follow("bilibili", "100", "番茄炒蛋"),
      ],
      histories: [
        history("bilibili", "8", "東雪蓮Official", DateTime(2026, 10, 1)),
        history("bilibili", "21852", "老番茄", DateTime(2026, 10, 2)),
        history("douyin", "416144012050", "一条小团团OvO", DateTime(2026, 9, 1)),
        history("bilibili", "200", "番茄", DateTime(2026, 10, 3)),
      ],
    );

void main() {
  group("搜索历史", () {
    test("新的在前，规范化后相同的合并，最多 30 条", () {
      var list = addSearchHistory(["老番茄", "张大仙"], " 張大仙 ");
      expect(list, ["張大仙", "老番茄", "张大仙"]);
      list = addSearchHistory(["老番茄", "【老番茄】"], "老番茄");
      expect(list, ["老番茄"]);
      list = addSearchHistory(["xQc"], "XQC");
      expect(list, ["XQC"]);
      var many = [for (var i = 0; i < 40; i++) "k$i"];
      expect(addSearchHistory(many, "new"), hasLength(30));
      expect(addSearchHistory(many, "new").first, "new");
      expect(addSearchHistory(["a"], "  "), ["a"]);
    });

    test("读写、删除、清空", () {
      var stored = "[]";
      var store = SearchHistoryStore(
        read: () => stored,
        write: (v) => stored = v,
      );
      store.add("老番茄");
      store.add("张大仙");
      expect(store.load(), ["张大仙", "老番茄"]);
      store.remove("老番茄");
      expect(store.load(), ["张大仙"]);
      store.clear();
      expect(store.load(), isEmpty);
      stored = "坏掉的数据";
      expect(store.load(), isEmpty);
    });
  });

  group("本地模糊匹配", () {
    test("关注和历史合并，同一个房间只留关注的那条", () {
      var index = sampleIndex();
      var ids = index.items.map((e) => e.id).toList();
      expect(ids.where((e) => e == "bilibili_21852"), hasLength(1));
      var tomato = index.items.firstWhere((e) => e.id == "bilibili_21852");
      expect(tomato.source, LocalSearchSource.follow);
      // 时间取较新的（历史里看过）
      expect(tomato.time, DateTime(2026, 10, 2));
      expect(tomato.liveStatus, isFalse);
      expect(
          index.items.firstWhere((e) => e.id == "huya_688").liveStatus, isTrue);
      expect(index.items.firstWhere((e) => e.id == "twitch_shroud").liveStatus,
          isNull);
    });

    test("默认只看当前平台，按分数排", () {
      var index = sampleIndex();
      var r = index.search("番茄", siteId: "bilibili");
      // 完全相同 > 前缀 > 包含
      expect(r.map((e) => e.item.roomId), ["200", "100", "21852"]);
      expect(r.map((e) => e.score), [100, 80, 60]);
      expect(index.search("番茄", siteId: "huya"), isEmpty);
      // 全部平台
      expect(index.search("zdx").map((e) => e.item.id), ["huya_688"]);
    });

    test("繁简、拼音、首字母、同音错字、拼错字母都能找到", () {
      var index = sampleIndex();
      expect(index.search("东雪莲").first.item.roomId, "8");
      expect(index.search("lfq").first.item.roomId, "21852");
      expect(index.search("laofanqie").first.item.roomId, "21852");
      expect(index.search("老翻茄").first.item.roomId, "21852");
      expect(index.search("一条小团团").first.item.siteId, "douyin");
      expect(index.search("ytxtt").first.item.siteId, "douyin");
      expect(index.search("shrod").first.item.roomId, "shroud");
      expect(index.search("不存在的人"), isEmpty);
    });

    test("同分时关注的在前、在播的在前", () {
      var index = LocalSearchIndex.build(
        follows: [
          follow("a", "1", "小明A", status: 1),
          follow("a", "2", "小明B", status: 2),
        ],
        histories: [history("a", "3", "小明C", DateTime(2026, 10, 28))],
      );
      expect(index.search("小明").map((e) => e.item.roomId), ["2", "1", "3"]);
    });
  });
}
