import 'dart:math' as math;

/// 直播间观看时长的数据：每个直播间记下看直播的时间段。
///
/// 时间段以秒为单位、左闭右开，排好序且互不重叠。合并两台设备的记录时取并集：
/// 同一时间在两台设备上开着同一个直播间只算一次，不同时间看的相加，
/// 不同的直播间分别统计。删除记为“某个时间以前的不要了”（[WatchTimeRoom.cut]、
/// [WatchTimeData.cut]），同步后别的设备也照此删除。合并几次、按什么顺序合并，结果都一样
class WatchRuns {
  WatchRuns._();

  /// 一个直播间最多留这么多段（约几年的量），再多时合并最早的几段之间的空隙
  static const int maxRuns = 20000;

  /// 读存档里的 [开始, 结束, 开始, 结束, ...]：不是整数、不成对、结束不晚于开始的段不要
  static List<int> parse(Object? value) {
    if (value is! List) {
      return const [];
    }
    var flat = <int>[];
    for (var i = 0; i + 1 < value.length; i += 2) {
      var start = value[i];
      var end = value[i + 1];
      if (start is num && end is num) {
        flat
          ..add(start.toInt())
          ..add(end.toInt());
      }
    }
    return normalize(flat);
  }

  /// 整理成排好序、不重叠、不相接的 [开始, 结束, ...]
  static List<int> normalize(List<int> flat) {
    var pairs = <(int, int)>[];
    for (var i = 0; i + 1 < flat.length; i += 2) {
      if (flat[i] < flat[i + 1]) {
        pairs.add((flat[i], flat[i + 1]));
      }
    }
    pairs.sort((a, b) => a.$1.compareTo(b.$1));
    var out = <int>[];
    for (var (start, end) in pairs) {
      if (out.isNotEmpty && start <= out.last) {
        if (end > out.last) {
          out[out.length - 1] = end;
        }
      } else {
        out
          ..add(start)
          ..add(end);
      }
    }
    return _limit(out);
  }

  /// 段数太多时把最早的相邻两段连起来（多算中间的空隙，只影响很久以前的）
  static List<int> _limit(List<int> runs) {
    if (runs.length <= maxRuns * 2) {
      return runs;
    }
    var extra = runs.length ~/ 2 - maxRuns;
    return [runs.first, ...runs.sublist(1 + extra * 2)];
  }

  static List<int> union(List<int> a, List<int> b) {
    if (a.isEmpty) {
      return b;
    }
    if (b.isEmpty) {
      return a;
    }
    return normalize([...a, ...b]);
  }

  /// 去掉 [from] 以前的部分（跨过 [from] 的段从 [from] 算起）
  static List<int> cutBefore(List<int> runs, int from) {
    if (from <= 0 || runs.isEmpty || runs.first >= from) {
      return runs;
    }
    var out = <int>[];
    for (var i = 0; i + 1 < runs.length; i += 2) {
      var start = runs[i];
      var end = runs[i + 1];
      if (end <= from) {
        continue;
      }
      out
        ..add(math.max(start, from))
        ..add(end);
    }
    return out;
  }

  /// 一共多少秒
  static int total(List<int> runs) {
    var sum = 0;
    for (var i = 0; i + 1 < runs.length; i += 2) {
      sum += runs[i + 1] - runs[i];
    }
    return sum;
  }

  static bool same(List<int> a, List<int> b) {
    if (a.length != b.length) {
      return false;
    }
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) {
        return false;
      }
    }
    return true;
  }
}

/// 记时长时用的直播间信息
class WatchTimeRoomInfo {
  /// 和观看记录一样是“平台_房间号”
  final String id;
  final String siteId;
  final String roomId;
  final String userName;
  final String face;

  const WatchTimeRoomInfo({
    required this.id,
    required this.siteId,
    required this.roomId,
    this.userName = "",
    this.face = "",
  });

  Map<String, dynamic> toJson() => {
        "id": id,
        "siteId": siteId,
        "roomId": roomId,
        "userName": userName,
        "face": face,
      };
}

/// 一个直播间的观看时长
class WatchTimeRoom {
  /// 和观看记录一样是“平台_房间号”
  final String id;
  final String siteId;
  final String roomId;
  final String userName;
  final String face;

  /// 名字和头像是什么时候记的（秒）。合并时用新的
  final int seen;

  /// 看直播的时间段（秒），见 [WatchRuns]
  final List<int> runs;

  /// 这个时间（秒）以前的删掉了，0 表示没有单独删过
  final int cut;

  const WatchTimeRoom({
    required this.id,
    required this.siteId,
    required this.roomId,
    this.userName = "",
    this.face = "",
    this.seen = 0,
    this.runs = const [],
    this.cut = 0,
  });

  /// 看直播多少秒
  int get liveTotal => WatchRuns.total(runs);

  /// 一共多少秒
  int get total => liveTotal;

  /// 最后一次看到什么时候（秒），没看过时是 0
  int get lastEnd => runs.isEmpty ? 0 : runs.last;

  WatchTimeRoom copyWith({
    String? userName,
    String? face,
    int? seen,
    List<int>? runs,
    int? cut,
  }) =>
      WatchTimeRoom(
        id: id,
        siteId: siteId,
        roomId: roomId,
        userName: userName ?? this.userName,
        face: face ?? this.face,
        seen: seen ?? this.seen,
        runs: runs ?? this.runs,
        cut: cut ?? this.cut,
      );

  /// 加上看过的一段。名字和头像换成这次的（空的不换）
  WatchTimeRoom add(WatchTimeRoomInfo info, int start, int end) {
    var run = WatchRuns.normalize([start, end]);
    return WatchTimeRoom(
      id: id,
      siteId: siteId.isNotEmpty ? siteId : info.siteId,
      roomId: roomId.isNotEmpty ? roomId : info.roomId,
      userName: info.userName.isNotEmpty ? info.userName : userName,
      face: info.face.isNotEmpty ? info.face : face,
      seen: math.max(seen, end),
      runs: WatchRuns.union(runs, run),
      cut: cut,
    );
  }

  /// 按删除的时间整理：去掉以前的部分；单独删除的时间不晚于全部清空的时间时不用再记。
  /// 什么都不剩、也没有要同步的删除时返回 null
  WatchTimeRoom? tidy(int allCut) {
    var ownCut = cut > allCut ? cut : 0;
    var from = math.max(cut, allCut);
    var left = WatchRuns.cutBefore(runs, from);
    if (left.isEmpty && ownCut == 0) {
      return null;
    }
    if (ownCut == cut && identical(left, runs)) {
      return this;
    }
    return copyWith(runs: left, cut: ownCut);
  }

  /// 两边的合在一起（时间段取并集，名字和头像用新的）
  static WatchTimeRoom merge(WatchTimeRoom a, WatchTimeRoom b) {
    var newer = b.seen > a.seen ? b : a;
    return WatchTimeRoom(
      id: a.id,
      // 只记着删除时间的一项（主窗口没有这个直播间时）没有平台和房间号
      siteId: a.siteId.isNotEmpty ? a.siteId : b.siteId,
      roomId: a.roomId.isNotEmpty ? a.roomId : b.roomId,
      userName: newer.userName.isNotEmpty ? newer.userName : a.userName,
      face: newer.face.isNotEmpty ? newer.face : a.face,
      seen: math.max(a.seen, b.seen),
      runs: WatchRuns.union(a.runs, b.runs),
      cut: math.max(a.cut, b.cut),
    );
  }

  /// 只留 [from]（秒）以后看的部分，按本周、本月等统计时用
  WatchTimeRoom since(int from) {
    var left = WatchRuns.cutBefore(runs, from);
    if (identical(left, runs)) {
      return this;
    }
    return copyWith(runs: left);
  }

  /// 时间段和删除时间都一样（不看名字和头像）
  bool sameTime(WatchTimeRoom other) =>
      cut == other.cut && WatchRuns.same(runs, other.runs);

  bool sameAs(WatchTimeRoom other) =>
      sameTime(other) &&
      userName == other.userName &&
      face == other.face &&
      seen == other.seen &&
      siteId == other.siteId &&
      roomId == other.roomId;

  Map<String, dynamic> toJson() => {
        "id": id,
        "siteId": siteId,
        "roomId": roomId,
        "userName": userName,
        "face": face,
        "seen": seen,
        "runs": runs,
        if (cut > 0) "cut": cut,
      };

  /// 读存档里的一项，不对时返回 null
  static WatchTimeRoom? fromJson(Object? json) {
    if (json is! Map) {
      return null;
    }
    var id = json["id"];
    var siteId = json["siteId"];
    var roomId = json["roomId"];
    if (id is! String ||
        id.isEmpty ||
        id.length > 512 ||
        siteId is! String ||
        roomId is! String) {
      return null;
    }
    String text(Object? value) =>
        value is String && value.length <= 2048 ? value : "";
    int number(Object? value) => value is num && value > 0 ? value.toInt() : 0;
    return WatchTimeRoom(
      id: id,
      siteId: siteId,
      roomId: roomId,
      userName: text(json["userName"]),
      face: text(json["face"]),
      seen: number(json["seen"]),
      runs: WatchRuns.parse(json["runs"]),
      cut: number(json["cut"]),
    );
  }
}

/// 排名：只算 [since]（秒）以后看的，没有时长的不要；
/// 时长多的在前，一样多时最近看的在前
List<WatchTimeRoom> rankWatchTime(
  Iterable<WatchTimeRoom> rooms, {
  int since = 0,
}) {
  var list =
      rooms.map((e) => e.since(since)).where((e) => e.total > 0).toList();
  list.sort((a, b) {
    var byTotal = b.total.compareTo(a.total);
    return byTotal != 0 ? byTotal : b.lastEnd.compareTo(a.lastEnd);
  });
  return list;
}

/// 观看时长页统计的时间范围
enum WatchPeriod {
  week,
  month,
  year,
  all;

  /// 从什么时候（秒）算起，按本机时间：本周从周一 0 点，本月从 1 日 0 点，
  /// 今年从 1 月 1 日 0 点；累计是 0
  int start(DateTime now) {
    var from = switch (this) {
      WatchPeriod.week =>
        DateTime(now.year, now.month, now.day - (now.weekday - 1)),
      WatchPeriod.month => DateTime(now.year, now.month),
      WatchPeriod.year => DateTime(now.year),
      WatchPeriod.all => null,
    };
    return from == null ? 0 : from.millisecondsSinceEpoch ~/ 1000;
  }

  /// 读设置里存的名字，不认识的当作累计
  static WatchPeriod parse(Object? name) => WatchPeriod.values
      .firstWhere((e) => e.name == name, orElse: () => WatchPeriod.all);
}

/// 全部直播间的观看时长
class WatchTimeData {
  /// 全部清空的时间（秒），这以前的都不要了；0 表示没有清空过
  final int cut;
  final Map<String, WatchTimeRoom> rooms;

  const WatchTimeData({this.cut = 0, this.rooms = const {}});

  static const empty = WatchTimeData();

  Map<String, dynamic> toJson() => {
        "cut": cut,
        "rooms": [for (var room in rooms.values) room.toJson()],
      };

  /// 读同步来的数据：不对的项跳过，按删除的时间整理好
  static WatchTimeData fromJson(Object? json) {
    if (json is! Map) {
      return empty;
    }
    var cut = json["cut"] is num && json["cut"] > 0
        ? (json["cut"] as num).toInt()
        : 0;
    var rooms = <String, WatchTimeRoom>{};
    var list = json["rooms"];
    if (list is List) {
      for (var item in list) {
        var room = WatchTimeRoom.fromJson(item);
        if (room == null) {
          continue;
        }
        var old = rooms[room.id];
        var merged = old == null ? room : WatchTimeRoom.merge(old, room);
        var tidy = merged.tidy(cut);
        if (tidy == null) {
          rooms.remove(room.id);
        } else {
          rooms[room.id] = tidy;
        }
      }
    }
    return WatchTimeData(cut: cut, rooms: rooms);
  }
}

/// 合并的结果
class WatchTimeMerge {
  /// 全部清空的时间
  final int cut;

  /// 本机要写入的直播间（新增的、变了的）
  final List<WatchTimeRoom> put;

  /// 本机要删掉的直播间
  final List<String> delete;

  /// 本机有对方没有的时长或删除，对方还要再拿一次
  final bool localKept;

  /// 全部清空的时间变了
  final bool cutChanged;

  const WatchTimeMerge({
    required this.cut,
    required this.put,
    required this.delete,
    required this.localKept,
    required this.cutChanged,
  });

  bool get changed => cutChanged || put.isNotEmpty || delete.isNotEmpty;
}

/// 把对方（[remote]）的观看时长合进本机（[local]）
WatchTimeMerge mergeWatchTime(WatchTimeData local, WatchTimeData remote) {
  var cut = math.max(local.cut, remote.cut);
  var put = <WatchTimeRoom>[];
  var delete = <String>[];
  var localKept = local.cut > remote.cut;
  for (var id in {...local.rooms.keys, ...remote.rooms.keys}) {
    var mine = local.rooms[id];
    var theirs = remote.rooms[id];
    var merged = mine != null && theirs != null
        ? WatchTimeRoom.merge(mine, theirs)
        : (mine ?? theirs)!;
    var result = merged.tidy(cut);
    if (result == null) {
      if (mine != null) {
        delete.add(id);
      }
    } else if (mine == null || !result.sameAs(mine)) {
      put.add(result);
    }
    if (!localKept && result != null) {
      var remoteNow = theirs?.tidy(cut);
      if (remoteNow == null || !result.sameTime(remoteNow)) {
        localKept = true;
      }
    }
  }
  return WatchTimeMerge(
    cut: cut,
    put: put,
    delete: delete,
    localKept: localKept,
    cutChanged: cut != local.cut,
  );
}
