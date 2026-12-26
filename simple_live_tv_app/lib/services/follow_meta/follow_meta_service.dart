import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_data.dart';

/// 关注的备注、置顶、手动顺序和特别关注（见 [FollowMeta]）。
///
/// 存在单独的 Hive box 里，每个关注一项（键是关注的 id，值是存档里的写法）。
/// 跟着 WebDAV（关注文件的附加项）、局域网同步走，合并规则见 [mergeFollowMeta]。
/// 电视上只接收同步来的，界面只读
class FollowMetaService extends GetxService {
  FollowMetaService({int Function()? clock}) : _clock = clock;

  static FollowMetaService get instance => Get.find<FollowMetaService>();

  /// 没有注册时（测试里）为 null
  static FollowMetaService? get maybe => Get.isRegistered<FollowMetaService>()
      ? Get.find<FollowMetaService>()
      : null;

  static const String boxName = "TVFollowMeta";

  final int Function()? _clock;
  late Box _box;
  final Map<String, FollowMeta> _items = {};

  /// 有变化时加一，界面据此刷新
  final version = 0.obs;

  /// WebDAV 自动同步据此记下本机有新内容
  Stream<BoxEvent> get changes => _box.watch();

  Future<FollowMetaService> init({Box? box}) async {
    _box = box ?? await Hive.openBox(boxName);
    _items.clear();
    for (var key in _box.keys) {
      var meta = FollowMeta.fromJson(_box.get(key));
      if (meta != null && meta.id == key) {
        _items[meta.id] = meta;
      }
    }
    return this;
  }

  int _now() => _clock?.call() ?? DateTime.now().millisecondsSinceEpoch;

  /// 写入时间：比这个字段上次写的晚（系统时间往回调过也一样）
  int _stamp(int last) {
    var now = _now();
    return now > last ? now : last + 1;
  }

  FollowMeta? of(String id) => _items[id];

  /// 备注，没有时为 null
  String? remarkOf(String id) {
    var text = _items[id]?.remark ?? "";
    return text.isEmpty ? null : text;
  }

  bool isPinned(String id) => _items[id]?.pinned ?? false;

  bool isSpecial(String id) => _items[id]?.special ?? false;

  double? orderOf(String id) => _items[id]?.order;

  /// 有没有设了特别关注的（不管还关注着没有）
  bool get hasSpecial => _items.values.any((e) => e.special);

  /// 全部，包括只记着清除时间的
  FollowMetaData snapshot() => FollowMetaData(Map.of(_items));

  /// 写备注；[text] 为空时清除
  Future<void> setRemark(String id, String text) {
    var old = _items[id] ?? FollowMeta(id);
    var value = FollowMeta.cleanRemark(text);
    if (value == old.remark) {
      return Future.value();
    }
    return _write(
        [old.copyWith(remark: value, remarkAt: _stamp(old.remarkAt))]);
  }

  Future<void> setPinned(String id, bool value) {
    var old = _items[id] ?? FollowMeta(id);
    if (value == old.pinned) {
      return Future.value();
    }
    return _write(
        [old.copyWith(pinned: value, pinnedAt: _stamp(old.pinnedAt))]);
  }

  Future<void> setSpecial(String id, bool value) {
    var old = _items[id] ?? FollowMeta(id);
    if (value == old.special) {
      return Future.value();
    }
    return _write(
        [old.copyWith(special: value, specialAt: _stamp(old.specialAt))]);
  }

  /// 手动排序的位置（关注的 id → 位置）
  Future<void> setOrders(Map<String, double> orders) {
    var list = <FollowMeta>[];
    for (var e in orders.entries) {
      var old = _items[e.key] ?? FollowMeta(e.key);
      if (old.order == e.value) {
        continue;
      }
      list.add(old.copyWith(order: e.value, orderAt: _stamp(old.orderAt)));
    }
    return _write(list);
  }

  /// 取消关注：清掉这一项设过的信息，记下时间，同步后别的设备也清掉
  Future<void> forget(String id) {
    var old = _items[id];
    if (old == null || old.isBlank) {
      return Future.value();
    }
    return _write([_cleared(old)]);
  }

  FollowMeta _cleared(FollowMeta old) => FollowMeta(
        old.id,
        remarkAt: old.remark.isEmpty ? old.remarkAt : _stamp(old.remarkAt),
        pinnedAt: old.pinned ? _stamp(old.pinnedAt) : old.pinnedAt,
        specialAt: old.special ? _stamp(old.specialAt) : old.specialAt,
        orderAt: old.order == null ? old.orderAt : _stamp(old.orderAt),
      );

  /// 迁移到其他平台：[from] 设过的信息搬到 [to]（[from] 没设的字段，[to] 原有的留着），
  /// 再清掉 [from]
  Future<void> move(String from, String to) {
    var old = _items[from];
    if (old == null || old.isBlank || from == to) {
      return Future.value();
    }
    var next = _items[to] ?? FollowMeta(to);
    if (old.remark.isNotEmpty) {
      next = next.copyWith(remark: old.remark, remarkAt: _stamp(next.remarkAt));
    }
    if (old.pinned) {
      next = next.copyWith(pinned: true, pinnedAt: _stamp(next.pinnedAt));
    }
    if (old.special) {
      next = next.copyWith(special: true, specialAt: _stamp(next.specialAt));
    }
    if (old.order != null) {
      next = next.copyWith(order: old.order, orderAt: _stamp(next.orderAt));
    }
    return _write([next, _cleared(old)]);
  }

  Future<void> _write(List<FollowMeta> items) async {
    if (items.isEmpty) {
      return;
    }
    for (var e in items) {
      _items[e.id] = e;
    }
    version.value++;
    await _box.putAll({for (var e in items) e.id: e.toJson()});
  }

  // ---------------------------------------------------------------------
  // 同步
  // ---------------------------------------------------------------------

  /// 同步用：全部的项，包括只记着清除时间的
  Map<String, dynamic> exportSync() => snapshot().toJson();

  /// 合进别的设备的（每个字段以写入时间晚的为准）。[replace]：换成对方的（局域网同步选了覆盖）
  Future<FollowMetaMerge> importSync(Object? json, {bool replace = false}) {
    var remote = FollowMetaData.fromJson(json);
    var local = snapshot();
    return _apply(
      replace
          ? replaceFollowMeta(local, remote)
          : mergeFollowMeta(local, remote),
    );
  }

  Future<FollowMetaMerge> _apply(FollowMetaMerge merge) async {
    if (!merge.changed) {
      return merge;
    }
    for (var id in merge.delete) {
      _items.remove(id);
    }
    for (var e in merge.put) {
      _items[e.id] = e;
    }
    version.value++;
    await _box.deleteAll(merge.delete);
    await _box.putAll({for (var e in merge.put) e.id: e.toJson()});
    return merge;
  }
}
