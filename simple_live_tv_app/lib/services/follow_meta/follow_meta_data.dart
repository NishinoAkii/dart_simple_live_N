/// 关注的扩展信息：备注、置顶、手动顺序、特别关注。
///
/// 单独存放，关注记录的格式不变（官方版和旧版的备份照常读写）。每一项按关注的 id
/// （“平台_房间号”）记，每个字段各带写入时间（毫秒）。合并时每个字段取写入时间晚的，
/// 时间相同时按值的大小取（见 [FollowMeta.merge]），所以合并几次、按什么顺序合并，
/// 结果都一样。清除一个字段也记下时间（值为空），同步后别的设备也清除
class FollowMeta {
  /// 备注最长多少个字
  static const int maxRemark = 30;

  final String id;
  final String remark;
  final int remarkAt;
  final bool pinned;
  final int pinnedAt;
  final bool special;
  final int specialAt;

  /// 手动排序的位置，小的在前；null 表示没有排过
  final double? order;
  final int orderAt;

  const FollowMeta(
    this.id, {
    this.remark = "",
    this.remarkAt = 0,
    this.pinned = false,
    this.pinnedAt = 0,
    this.special = false,
    this.specialAt = 0,
    this.order,
    this.orderAt = 0,
  });

  /// 没有任何信息（全部清除了，或者从没设过）
  bool get isBlank => remark.isEmpty && !pinned && !special && order == null;

  /// 最近一次写入的时间
  int get lastAt =>
      [remarkAt, pinnedAt, specialAt, orderAt].fold(0, (a, b) => a > b ? a : b);

  FollowMeta copyWith({
    String? remark,
    int? remarkAt,
    bool? pinned,
    int? pinnedAt,
    bool? special,
    int? specialAt,
    double? order,
    bool clearOrder = false,
    int? orderAt,
  }) =>
      FollowMeta(
        id,
        remark: remark ?? this.remark,
        remarkAt: remarkAt ?? this.remarkAt,
        pinned: pinned ?? this.pinned,
        pinnedAt: pinnedAt ?? this.pinnedAt,
        special: special ?? this.special,
        specialAt: specialAt ?? this.specialAt,
        order: clearOrder ? null : (order ?? this.order),
        orderAt: orderAt ?? this.orderAt,
      );

  /// 换成另一个 id（迁移到其他平台时用），字段和时间不变
  FollowMeta withId(String newId) => FollowMeta(
        newId,
        remark: remark,
        remarkAt: remarkAt,
        pinned: pinned,
        pinnedAt: pinnedAt,
        special: special,
        specialAt: specialAt,
        order: order,
        orderAt: orderAt,
      );

  static int _compareBool(bool a, bool b) => a == b ? 0 : (a ? 1 : -1);

  static int _compareOrder(double? a, double? b) {
    if (a == null || b == null) {
      return a == null ? (b == null ? 0 : -1) : 1;
    }
    return a.compareTo(b);
  }

  /// 写入时间晚的为准；时间相同时取值大的，两边算出来一样
  static bool _takeB<T>(T a, int at, T b, int bt, int Function(T, T) compare) {
    if (at != bt) {
      return bt > at;
    }
    return compare(b, a) > 0;
  }

  /// 两边合在一起（[a] 和 [b] 是同一个关注）
  static FollowMeta merge(FollowMeta a, FollowMeta b) {
    var remarkB = _takeB(
        a.remark, a.remarkAt, b.remark, b.remarkAt, (x, y) => x.compareTo(y));
    var pinnedB =
        _takeB(a.pinned, a.pinnedAt, b.pinned, b.pinnedAt, _compareBool);
    var specialB =
        _takeB(a.special, a.specialAt, b.special, b.specialAt, _compareBool);
    var orderB = _takeB(a.order, a.orderAt, b.order, b.orderAt, _compareOrder);
    return FollowMeta(
      a.id,
      remark: remarkB ? b.remark : a.remark,
      remarkAt: remarkB ? b.remarkAt : a.remarkAt,
      pinned: pinnedB ? b.pinned : a.pinned,
      pinnedAt: pinnedB ? b.pinnedAt : a.pinnedAt,
      special: specialB ? b.special : a.special,
      specialAt: specialB ? b.specialAt : a.specialAt,
      order: orderB ? b.order : a.order,
      orderAt: orderB ? b.orderAt : a.orderAt,
    );
  }

  bool sameAs(FollowMeta other) =>
      id == other.id &&
      remark == other.remark &&
      remarkAt == other.remarkAt &&
      pinned == other.pinned &&
      pinnedAt == other.pinnedAt &&
      special == other.special &&
      specialAt == other.specialAt &&
      order == other.order &&
      orderAt == other.orderAt;

  /// 存档里的写法：只写设过的字段（时间不为 0），清除了的字段只有时间
  Map<String, dynamic> toJson() => {
        "id": id,
        if (remarkAt > 0) ...{"r": remark, "rt": remarkAt},
        if (pinnedAt > 0) ...{"p": pinned, "pt": pinnedAt},
        if (specialAt > 0) ...{"s": special, "st": specialAt},
        if (orderAt > 0) ...{"o": order, "ot": orderAt},
      };

  /// 时间（毫秒）最大到 2286 年
  static const int _maxTime = 9999999999999;

  /// 读存档里的一项，不对时返回 null。不对的字段当作没设过
  static FollowMeta? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    var id = json["id"];
    // 和关注记录一样当作 Hive 的键：ASCII，最长 255 个字符
    if (id is! String ||
        id.isEmpty ||
        id.length > 255 ||
        id.codeUnits.any((c) => c > 127)) {
      return null;
    }
    int time(Object? value) =>
        value is int && value > 0 && value <= _maxTime ? value : 0;
    var remark = json["r"];
    var remarkAt = remark is String ? time(json["rt"]) : 0;
    var pinned = json["p"];
    var pinnedAt = pinned is bool ? time(json["pt"]) : 0;
    var special = json["s"];
    var specialAt = special is bool ? time(json["st"]) : 0;
    var order = json["o"];
    var orderOk = order == null || (order is num && order.isFinite);
    var orderAt = orderOk ? time(json["ot"]) : 0;
    var meta = FollowMeta(
      id,
      remark: remarkAt > 0 ? cleanRemark(remark as String) : "",
      remarkAt: remarkAt,
      pinned: pinnedAt > 0 && pinned == true,
      pinnedAt: pinnedAt,
      special: specialAt > 0 && special == true,
      specialAt: specialAt,
      order: orderAt > 0 && order is num ? order.toDouble() : null,
      orderAt: orderAt,
    );
    return meta.lastAt > 0 ? meta : null;
  }

  /// 去掉首尾空白，超出 [maxRemark] 的截掉
  static String cleanRemark(String text) {
    var value = text.trim();
    return value.length > maxRemark ? value.substring(0, maxRemark) : value;
  }
}

/// 全部关注的扩展信息
class FollowMetaData {
  final Map<String, FollowMeta> items;
  const FollowMetaData([this.items = const {}]);

  static const empty = FollowMetaData();

  Map<String, dynamic> toJson() => {
        "items": [for (var e in items.values) e.toJson()],
      };

  /// 读同步来的数据：不对的项跳过，同一个 id 出现几次时合在一起
  static FollowMetaData fromJson(Object? json) {
    var list = json is Map ? json["items"] : null;
    if (list is! List) {
      return empty;
    }
    var items = <String, FollowMeta>{};
    for (var e in list) {
      var meta = FollowMeta.fromJson(e);
      if (meta == null) {
        continue;
      }
      var old = items[meta.id];
      items[meta.id] = old == null ? meta : FollowMeta.merge(old, meta);
    }
    return FollowMetaData(items);
  }
}

/// 合并的结果
class FollowMetaMerge {
  /// 本机要写入的（新增的、变了的）
  final List<FollowMeta> put;

  /// 本机要删掉的（只在覆盖时有）
  final List<String> delete;

  /// 本机有对方没有的或者更新的，对方还要再拿一次
  final bool localKept;

  const FollowMetaMerge({
    this.put = const [],
    this.delete = const [],
    this.localKept = false,
  });

  bool get changed => put.isNotEmpty || delete.isNotEmpty;
}

/// 把对方（[remote]）的合进本机（[local]）
FollowMetaMerge mergeFollowMeta(FollowMetaData local, FollowMetaData remote) {
  var put = <FollowMeta>[];
  var localKept = false;
  for (var id in {...local.items.keys, ...remote.items.keys}) {
    var mine = local.items[id];
    var theirs = remote.items[id];
    var merged = mine != null && theirs != null
        ? FollowMeta.merge(mine, theirs)
        : (mine ?? theirs)!;
    if (mine == null || !merged.sameAs(mine)) {
      put.add(merged);
    }
    if (theirs == null || !merged.sameAs(theirs)) {
      localKept = true;
    }
  }
  return FollowMetaMerge(put: put, localKept: localKept);
}

/// 换成对方的（局域网同步选了覆盖）
FollowMetaMerge replaceFollowMeta(
        FollowMetaData local, FollowMetaData remote) =>
    FollowMetaMerge(
      put: [
        for (var e in remote.items.values)
          if (!(local.items[e.id]?.sameAs(e) ?? false)) e,
      ],
      delete: [
        for (var id in local.items.keys)
          if (!remote.items.containsKey(id)) id,
      ],
    );

/// 手动排序：在 [block]（同一块，置顶的或者没置顶的，按显示的顺序）里把第 [from] 个
/// 挪到第 [to] 个（[to] 是拿掉以后的位置），返回这一个的新位置。
/// 这一块里有没排过的、或者两边挨得太近时返回 null，这时要整个重新编号（见 [renumberFollows]）
double? manualOrderAfterMove(
  List<String> block,
  double? Function(String id) orderOf,
  int from,
  int to,
) {
  if (from < 0 || from >= block.length || to < 0 || to >= block.length) {
    return null;
  }
  var ids = [...block];
  var moved = ids.removeAt(from);
  ids.insert(to, moved);
  if (ids.any((e) => e != moved && orderOf(e) == null)) {
    return null;
  }
  var prev = to > 0 ? orderOf(ids[to - 1]) : null;
  var next = to + 1 < ids.length ? orderOf(ids[to + 1]) : null;
  if (prev == null && next == null) {
    return orderOf(moved) ?? 1;
  }
  if (prev == null) {
    return next! - 1;
  }
  if (next == null) {
    return prev + 1;
  }
  if (next - prev < 1e-6) {
    return null;
  }
  return (prev + next) / 2;
}

/// 按 [ids] 的顺序重新编号：1、2、3……
Map<String, double> renumberFollows(List<String> ids) => {
      for (var (i, id) in ids.indexed) id: (i + 1).toDouble(),
    };
