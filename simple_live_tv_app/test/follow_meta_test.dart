// 照手机的 follow_meta_test（去掉了多开和 WebDAV 的部分）：合并规则、存档写法、
// 手动顺序、保存和局域网同步。
//   flutter test --no-pub test/follow_meta_test.dart
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_data.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';

/// 关注的备注、置顶、手动顺序和特别关注：合并规则、存储、同步
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  String show(FollowMeta m) => "${m.toJson()}";

  /// 全部的项，按 id 排好
  List<String> canon(FollowMetaService s) =>
      [for (var e in s.snapshot().items.values) show(e)]..sort();

  group("合并", () {
    // 同一个关注在几台设备上的各种写法，包括时间相同、值不同的
    const samples = [
      FollowMeta("x"),
      FollowMeta("x", remark: "甲", remarkAt: 10),
      FollowMeta("x", remark: "乙", remarkAt: 10),
      FollowMeta("x", remarkAt: 20),
      FollowMeta("x", remark: "丙", remarkAt: 30, specialAt: 4),
      FollowMeta("x", pinned: true, pinnedAt: 5, order: 2, orderAt: 7),
      FollowMeta("x", pinnedAt: 5, order: 1, orderAt: 7),
      FollowMeta("x", special: true, specialAt: 3, orderAt: 9),
      FollowMeta("x", special: true, specialAt: 4, order: 0.5, orderAt: 9),
    ];

    test("按什么顺序合并、合并几次，结果都一样", () {
      for (var a in samples) {
        expect(show(FollowMeta.merge(a, a)), show(a));
        for (var b in samples) {
          var ab = FollowMeta.merge(a, b);
          expect(show(ab), show(FollowMeta.merge(b, a)),
              reason: "${show(a)} ${show(b)}");
          expect(show(FollowMeta.merge(ab, b)), show(ab));
          for (var c in samples) {
            expect(show(FollowMeta.merge(ab, c)),
                show(FollowMeta.merge(a, FollowMeta.merge(b, c))));
          }
        }
      }
    });

    test("每个字段各自取写入时间晚的", () {
      var m = FollowMeta.merge(
        const FollowMeta("x", remark: "甲", remarkAt: 10, pinnedAt: 30),
        const FollowMeta("x",
            remark: "乙",
            remarkAt: 20,
            pinned: true,
            pinnedAt: 25,
            special: true,
            specialAt: 1),
      );
      expect(m.remark, "乙");
      expect(m.pinned, isFalse);
      expect(m.pinnedAt, 30);
      expect(m.special, isTrue);
    });

    test("清除也记下时间：晚于设置的清除胜出，之后再设的又胜出", () {
      const set =
          FollowMeta("x", remark: "甲", remarkAt: 10, order: 3, orderAt: 10);
      const cleared = FollowMeta("x", remarkAt: 20, orderAt: 20);
      var m = FollowMeta.merge(set, cleared);
      expect(m.remark, isEmpty);
      expect(m.order, isNull);
      expect(m.isBlank, isTrue);
      m = FollowMeta.merge(m, const FollowMeta("x", remark: "乙", remarkAt: 30));
      expect(m.remark, "乙");
      expect(m.order, isNull);
    });

    test("两边合并：本机缺的、旧的写入；本机有对方没有的或者更新的要再传", () {
      var local = const FollowMetaData({
        "a": FollowMeta("a", remark: "甲", remarkAt: 10),
        "c": FollowMeta("c", pinned: true, pinnedAt: 10),
      });
      var remote = const FollowMetaData({
        "a": FollowMeta("a", remark: "乙", remarkAt: 20),
        "b": FollowMeta("b", special: true, specialAt: 5),
      });
      var m = mergeFollowMeta(local, remote);
      expect(m.put.map((e) => e.id), unorderedEquals(["a", "b"]));
      expect(m.put.firstWhere((e) => e.id == "a").remark, "乙");
      expect(m.delete, isEmpty);
      expect(m.localKept, isTrue);
      // 对方已经全有：不用再传
      var same = mergeFollowMeta(remote, remote);
      expect(same.changed, isFalse);
      expect(same.localKept, isFalse);
      // 换成对方的
      var r = replaceFollowMeta(local, remote);
      expect(r.put.map((e) => e.id), unorderedEquals(["a", "b"]));
      expect(r.delete, ["c"]);
    });
  });

  group("存档的写法", () {
    test("只写设过的字段；读回来一样，清除了的字段只有时间", () {
      const m = FollowMeta("douyu_1",
          remark: "甲", remarkAt: 10, pinnedAt: 11, order: 1.5, orderAt: 12);
      var json = m.toJson();
      expect(json, {
        "id": "douyu_1",
        "r": "甲",
        "rt": 10,
        "p": false,
        "pt": 11,
        "o": 1.5,
        "ot": 12,
      });
      expect(FollowMeta.fromJson(json)!.sameAs(m), isTrue);
      // 整数的位置读成小数
      expect(FollowMeta.fromJson({"id": "a", "o": 2, "ot": 1})!.order, 2.0);
    });

    test("不对的不要：不是对象、id 不对、什么都没设；不对的字段当作没设过", () {
      expect(FollowMeta.fromJson("x"), isNull);
      expect(FollowMeta.fromJson({"r": "甲", "rt": 1}), isNull);
      expect(FollowMeta.fromJson({"id": "", "r": "甲", "rt": 1}), isNull);
      expect(FollowMeta.fromJson({"id": "斗鱼_1", "r": "甲", "rt": 1}), isNull);
      expect(FollowMeta.fromJson({"id": "a" * 256, "r": "甲", "rt": 1}), isNull);
      expect(FollowMeta.fromJson({"id": "a"}), isNull);
      var m = FollowMeta.fromJson({
        "id": "a",
        "r": 5,
        "rt": 1,
        "p": true,
        "pt": "2",
        "s": true,
        "st": -1,
        "o": "1",
        "ot": 3,
        "x": 1,
      });
      expect(m, isNull);
      m = FollowMeta.fromJson({
        "id": "a",
        "r": "  ${"字" * 40}  ",
        "rt": 1,
        "s": true,
        "st": 99999999999999,
      })!;
      expect(m.remark, "字" * FollowMeta.maxRemark);
      expect(m.specialAt, 0);
      expect(m.special, isFalse);
    });

    test("整份：不对的项跳过，同一个 id 出现几次时合在一起", () {
      var d = FollowMetaData.fromJson({
        "items": [
          {"id": "a", "r": "甲", "rt": 10},
          "bad",
          {"id": "a", "p": true, "pt": 3},
          {"id": "a", "r": "乙", "rt": 5},
        ],
      });
      expect(d.items.keys, ["a"]);
      expect(d.items["a"]!.remark, "甲");
      expect(d.items["a"]!.pinned, isTrue);
      expect(FollowMetaData.fromJson(null).items, isEmpty);
      expect(FollowMetaData.fromJson({"items": "x"}).items, isEmpty);
    });
  });

  group("手动顺序", () {
    var orders = {"a": 1.0, "b": 2.0, "c": 3.0};
    double? orderOf(String id) => orders[id];

    test("挪到两个之间取中间；挪到头尾在旁边那个前后各差 1", () {
      expect(manualOrderAfterMove(["a", "b", "c"], orderOf, 0, 1), 2.5);
      expect(manualOrderAfterMove(["a", "b", "c"], orderOf, 0, 2), 4);
      expect(manualOrderAfterMove(["a", "b", "c"], orderOf, 2, 0), 0);
      expect(manualOrderAfterMove(["a"], orderOf, 0, 0), 1);
      expect(manualOrderAfterMove(["z"], orderOf, 0, 0), 1);
    });

    test("有没排过的、挨得太近、位置不对：返回 null，整个重新编号", () {
      expect(manualOrderAfterMove(["a", "z", "c"], orderOf, 0, 2), isNull);
      expect(
          manualOrderAfterMove(["a", "b", "c"],
              (id) => {"a": 1.0, "b": 1.0, "c": 1.0}[id], 2, 1),
          isNull);
      expect(manualOrderAfterMove(["a", "b"], orderOf, 0, 5), isNull);
      // 挪的这个自己没排过不要紧
      expect(manualOrderAfterMove(["z", "a", "b"], orderOf, 0, 1), 1.5);
      expect(renumberFollows(["c", "a", "b"]), {"c": 1.0, "a": 2.0, "b": 3.0});
    });
  });

  group("保存", () {
    late Directory temp;
    late int now;
    late FollowMetaService service;

    setUp(() async {
      Get.testMode = true;
      temp = await Directory.systemTemp.createTemp("follow_meta");
      Hive.init(temp.path);
      now = 1800000000000;
      service = Get.put(FollowMetaService(clock: () => now));
      await service.init();
    });

    tearDown(() async {
      Get.reset();
      await Hive.close();
      await temp.delete(recursive: true);
    });

    test("设备注、置顶、特别关注；空的备注是清除；重新打开还在", () async {
      var before = service.version.value;
      await service.setRemark("douyu_1", "  小甲  ");
      await service.setPinned("douyu_1", true);
      await service.setSpecial("huya_2", true);
      expect(service.remarkOf("douyu_1"), "小甲");
      expect(service.isPinned("douyu_1"), isTrue);
      expect(service.isSpecial("huya_2"), isTrue);
      expect(service.hasSpecial, isTrue);
      expect(service.version.value, before + 3);
      // 没变时不写
      await service.setPinned("douyu_1", true);
      expect(service.version.value, before + 3);
      await service.setRemark("douyu_1", "");
      expect(service.remarkOf("douyu_1"), isNull);
      // 同一毫秒里再写一次：时间比上次的晚 1
      expect(service.of("douyu_1")!.remarkAt, now + 1);

      var again = FollowMetaService();
      await again.init(box: Hive.box(FollowMetaService.boxName));
      expect(again.isPinned("douyu_1"), isTrue);
      expect(again.isSpecial("huya_2"), isTrue);
      expect(again.of("douyu_1")!.remarkAt, now + 1);
    });

    test("系统时间往回调：写入时间照样比上次的晚", () async {
      await service.setRemark("douyu_1", "甲");
      now -= 100000;
      await service.setRemark("douyu_1", "乙");
      expect(service.of("douyu_1")!.remarkAt, 1800000000001);
    });

    test("取消关注：清掉设过的，记下时间；同步后别的设备也清掉", () async {
      await service.setRemark("douyu_1", "甲");
      await service.setSpecial("douyu_1", true);
      await service.setOrders({"douyu_1": 2});
      var other = service.snapshot();
      now += 50;
      await service.forget("douyu_1");
      var m = service.of("douyu_1")!;
      expect(m.isBlank, isTrue);
      expect(
          [m.remarkAt, m.specialAt, m.orderAt, m.pinnedAt], [now, now, now, 0]);
      var merged = mergeFollowMeta(other, service.snapshot());
      expect(merged.put.single.isBlank, isTrue);
      // 什么都没设的不记
      await service.forget("huya_9");
      expect(service.of("huya_9"), isNull);
    });

    test("迁移：设过的搬到新的 id，新的原有的留着，旧的清掉", () async {
      await service.setRemark("douyu_1", "甲");
      await service.setPinned("douyu_1", true);
      await service.setOrders({"douyu_1": 3});
      await service.setSpecial("huya_2", true);
      await service.setRemark("huya_2", "旧备注");
      now += 10;
      await service.move("douyu_1", "huya_2");
      expect(service.remarkOf("huya_2"), "甲");
      expect(service.isPinned("huya_2"), isTrue);
      expect(service.isSpecial("huya_2"), isTrue);
      expect(service.orderOf("huya_2"), 3);
      expect(service.of("douyu_1")!.isBlank, isTrue);
    });

    test("两台设备各改各的，互相同步一次以后完全一样", () async {
      var other = FollowMetaService(clock: () => now + 5);
      await other.init(box: await Hive.openBox("FollowMetaOther"));
      await service.setRemark("douyu_1", "甲");
      await service.setPinned("douyu_1", true);
      await other.setRemark("douyu_1", "乙");
      await other.setSpecial("huya_2", true);
      now += 100;
      await service.setPinned("douyu_1", false);

      var a = await service.importSync(other.exportSync());
      expect(a.localKept, isTrue);
      var b = await other.importSync(service.exportSync());
      expect(b.localKept, isFalse);
      expect(canon(service), canon(other));
      expect(service.remarkOf("douyu_1"), "乙");
      expect(service.isPinned("douyu_1"), isFalse);
      expect(service.isSpecial("huya_2"), isTrue);
      // 再同步一次：没有变化
      expect((await service.importSync(other.exportSync())).changed, isFalse);
    });

    test("局域网同步选了覆盖：换成对方的", () async {
      await service.setRemark("douyu_1", "甲");
      var remote = const FollowMetaData({
        "huya_2": FollowMeta("huya_2", pinned: true, pinnedAt: 1),
      });
      await service.importSync(remote.toJson(), replace: true);
      expect(service.of("douyu_1"), isNull);
      expect(service.isPinned("huya_2"), isTrue);
      expect(Hive.box(FollowMetaService.boxName).keys, ["huya_2"]);
    });
  });
}
