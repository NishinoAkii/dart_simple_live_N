// 关注、观看记录的 Hive 记录加了新字段（关注：标签、开播提醒；记录：封面、标题、分区），
// 放在新的序号上：旧电视版存的记录照样读（新字段取默认值），退回旧版也读得了新记录。
// 同步的 JSON 和手机的写法一样。
//   flutter test --no-pub test/db_models_test.dart
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/services/db_service.dart';

/// 1.28.6 电视版的关注适配器：6 个字段
class _OldFollowAdapter extends TypeAdapter<FollowUser> {
  @override
  final int typeId = 1;

  @override
  FollowUser read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return FollowUser(
      id: fields[0] as String,
      roomId: fields[1] as String,
      siteId: fields[2] as String,
      userName: fields[3] as String,
      face: fields[4] as String,
      addTime: fields[5] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, FollowUser obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.roomId)
      ..writeByte(2)
      ..write(obj.siteId)
      ..writeByte(3)
      ..write(obj.userName)
      ..writeByte(4)
      ..write(obj.face)
      ..writeByte(5)
      ..write(obj.addTime);
  }
}

/// 1.28.6 电视版的观看记录适配器：6 个字段
class _OldHistoryAdapter extends TypeAdapter<History> {
  @override
  final int typeId = 2;

  @override
  History read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return History(
      id: fields[0] as String,
      roomId: fields[1] as String,
      siteId: fields[2] as String,
      userName: fields[3] as String,
      face: fields[4] as String,
      updateTime: fields[5] as DateTime,
    );
  }

  @override
  void write(BinaryWriter writer, History obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.roomId)
      ..writeByte(2)
      ..write(obj.siteId)
      ..writeByte(3)
      ..write(obj.userName)
      ..writeByte(4)
      ..write(obj.face)
      ..writeByte(5)
      ..write(obj.updateTime);
  }
}

FollowUser follow({String tag = "全部", bool notify = false}) => FollowUser(
      id: "douyu_1",
      roomId: "1",
      siteId: "douyu",
      userName: "主播",
      face: "f",
      addTime: DateTime(2026, 11, 17, 15, 16),
      tag: tag,
      notify: notify,
    );

History record({String? area, String? cover, String? title}) => History(
      id: "douyu_1",
      roomId: "1",
      siteId: "douyu",
      userName: "主播",
      face: "f",
      updateTime: DateTime(2026, 11, 17, 15, 16),
      cover: cover,
      title: title,
      area: area,
    );

void main() {
  late Directory dir;

  setUp(() {
    dir = Directory.systemTemp.createTempSync("tv_db_models_");
    Hive.init(dir.path);
  });

  tearDown(() async {
    Get.reset();
    await Hive.close();
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {}
  });

  Future<Box<T>> open<T>(TypeAdapter<T> adapter, String name) {
    Hive.registerAdapter(adapter, override: true);
    return Hive.openBox<T>(name);
  }

  test("关注：旧记录读出来是“全部”、没订阅；写了新字段以后旧版照样读", () async {
    var box = await open(_OldFollowAdapter(), "TVFollowUser");
    await box.put("douyu_1", follow());
    await box.close();

    box = await open(FollowUserAdapter(), "TVFollowUser");
    var item = box.get("douyu_1")!;
    expect(item.tag, "全部");
    expect(item.notify, isFalse);
    expect(item.userName, "主播");
    expect(item.addTime, DateTime(2026, 11, 17, 15, 16));
    item.tag = "游戏";
    item.notify = true;
    await box.put(item.id, item);
    await box.close();

    box = await open(FollowUserAdapter(), "TVFollowUser");
    expect(box.get("douyu_1")!.tag, "游戏");
    expect(box.get("douyu_1")!.notify, isTrue);
    await box.close();

    // 退回旧版：不认识的字段跳过
    box = await open(_OldFollowAdapter(), "TVFollowUser");
    var back = box.get("douyu_1")!;
    expect(back.userName, "主播");
    expect(back.addTime, DateTime(2026, 11, 17, 15, 16));
    await box.close();
  });

  test("观看记录：旧记录没有封面、标题、分区；写了以后旧版照样读", () async {
    var box = await open(_OldHistoryAdapter(), "TVHostiry");
    await box.put("douyu_1", record());
    await box.close();

    box = await open(HistoryAdapter(), "TVHostiry");
    var item = box.get("douyu_1")!;
    expect(item.cover, isNull);
    expect(item.title, isNull);
    expect(item.area, isNull);
    item
      ..cover = "c"
      ..title = "标题"
      ..area = "主机游戏";
    await box.put(item.id, item);
    await box.close();

    box = await open(HistoryAdapter(), "TVHostiry");
    var again = box.get("douyu_1")!;
    expect([again.cover, again.title, again.area], ["c", "标题", "主机游戏"]);
    await box.close();

    box = await open(_OldHistoryAdapter(), "TVHostiry");
    expect(box.get("douyu_1")!.userName, "主播");
    await box.close();
  });

  test("关注的 JSON：标签、提醒和手机一样写；没有这两项（官方版）读出默认值", () {
    var json = follow(tag: "游戏", notify: true).toJson();
    expect(json["tag"], "游戏");
    expect(json["notify"], isTrue);
    expect(json["addTimeMs"], DateTime(2026, 11, 17, 15, 16).millisecondsSinceEpoch);
    var plain = follow().toJson();
    expect(plain["tag"], "全部");
    expect(plain.containsKey("notify"), isFalse);
    var official = Map<String, dynamic>.from(plain)
      ..remove("tag")
      ..remove("addTimeMs");
    var read = FollowUser.fromJson(official);
    expect(read.tag, "全部");
    expect(read.notify, isFalse);
    expect(read.addTime, DateTime(2026, 11, 17, 15, 16));
    var back = FollowUser.fromJson(
        Map<String, dynamic>.from(jsonDecode(jsonEncode(json))));
    expect(back.tag, "游戏");
    expect(back.notify, isTrue);
  });

  test("记录的 JSON：有才写封面、标题、分区；空的分区当没有", () {
    var plain = record().toJson();
    for (var key in ["cover", "title", "area"]) {
      expect(plain.containsKey(key), isFalse);
    }
    var json = record(area: "主机游戏", cover: "c", title: "t").toJson();
    var back = History.fromJson(
        Map<String, dynamic>.from(jsonDecode(jsonEncode(json))));
    expect([back.cover, back.title, back.area], ["c", "t", "主机游戏"]);
    expect(History.fromJson({...json, "area": " "}).area, isNull);
    // 官方版只读这几个键
    expect(DateTime.parse(json["updateTime"]), DateTime(2026, 11, 17, 15, 16));
  });

  test("标签：JSON 来回不变，存进 Hive 读得回", () async {
    var tag = FollowUserTag(id: "t1", tag: "游戏", userId: ["douyu_1", "x_2"]);
    var json = jsonDecode(jsonEncode(tag.toJson()));
    var back = FollowUserTag.fromJson(json);
    expect(back.userId, ["douyu_1", "x_2"]);
    var box = await open(FollowUserTagAdapter(), "TVFollowUserTag");
    await box.put(tag.id, tag);
    await box.close();
    box = await open(FollowUserTagAdapter(), "TVFollowUserTag");
    expect(box.get("t1")!.tag, "游戏");
    await box.close();
  });

  test("合并观看记录：同步来的没有分区时留着本机的", () async {
    Hive.registerAdapter(HistoryAdapter(), override: true);
    Hive.registerAdapter(FollowUserAdapter(), override: true);
    Hive.registerAdapter(FollowUserTagAdapter(), override: true);
    var db = Get.put(DBService());
    await db.init();
    await db.addOrUpdateHistory(record(area: "主机游戏"));
    await db.addOrUpdateHistory(record());
    expect(db.getHistory("douyu_1")!.area, "主机游戏");
    await db.addOrUpdateHistory(record(area: "单机"));
    expect(db.getHistory("douyu_1")!.area, "单机");
  });
}
