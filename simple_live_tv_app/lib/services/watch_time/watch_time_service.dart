import 'dart:async';
import 'dart:math' as math;

import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_data.dart';

/// 直播间观看时长，只统计本 App 里开着直播间的时间（见 [WatchTimeRecorder]）。
///
/// 存在单独的 Hive box 里：每个直播间一项（键和观看记录一样是“平台_房间号”），
/// 另有一项全部清空的时间。同步时和别的设备的取并集，见 [WatchRuns]
class WatchTimeService extends GetxService {
  static WatchTimeService get instance => Get.find<WatchTimeService>();

  static WatchTimeService? get maybeInstance =>
      Get.isRegistered<WatchTimeService>()
          ? Get.find<WatchTimeService>()
          : null;

  static const String boxName = "TVWatchTime";

  /// 全部清空的时间存在这一项；直播间的键是“平台_房间号”，不会以 # 开头
  static const String _cutKey = "#cut";

  late Box _box;

  /// 时长有变化时加一，页面据此刷新
  final version = 0.obs;

  final StreamController<void> _uploads = StreamController<void>.broadcast();

  /// 该把时长传到云端的时候（看完一个直播间、收到局域网同步来的时长）。WebDAV 自动同步用
  Stream<void> get uploadRequests => _uploads.stream;

  /// 上次请求上传之后又记了时长
  bool _pending = false;

  /// 正在计时的直播间页面
  final Set<WatchTimeRecorder> _recorders = {};

  Future<WatchTimeService> init({Box? box}) async {
    _box = box ?? await Hive.openBox(boxName);
    return this;
  }

  @override
  void onClose() {
    _uploads.close();
    super.onClose();
  }

  static int nowSeconds() => DateTime.now().millisecondsSinceEpoch ~/ 1000;

  /// 全部清空的时间（秒），0 表示没有清空过
  int get cut {
    var value = _box.get(_cutKey);
    return value is int ? value : 0;
  }

  WatchTimeRoom? room(String id) =>
      id == _cutKey ? null : WatchTimeRoom.fromJson(_box.get(id));

  /// 全部直播间，包括只记着删除时间、没有时长的
  WatchTimeData snapshot() {
    var rooms = <String, WatchTimeRoom>{};
    for (var key in _box.keys) {
      if (key == _cutKey) {
        continue;
      }
      var room = WatchTimeRoom.fromJson(_box.get(key));
      if (room != null && room.id == key) {
        rooms[room.id] = room;
      }
    }
    return WatchTimeData(cut: cut, rooms: rooms);
  }

  /// 有时长的直播间，时长多的在前（一样多时最近看的在前）。
  /// 给了 [since]（秒）时只算这以后看的
  List<WatchTimeRoom> ranking({int since = 0}) =>
      rankWatchTime(snapshot().rooms.values, since: since);

  /// 记下看过的一段 [start]～[end]（秒）；[ended] 表示这次看完了
  Future<void> record(
    WatchTimeRoomInfo info,
    int start,
    int end, {
    bool ended = false,
  }) async {
    if (info.id == _cutKey) {
      return;
    }
    Future<void>? write;
    if (end > start) {
      var old = room(info.id) ??
          WatchTimeRoom(id: info.id, siteId: info.siteId, roomId: info.roomId);
      var next = old.add(info, start, end).tidy(cut);
      if (next != null && !next.sameAs(old)) {
        write = _box.put(info.id, next.toJson());
        _pending = true;
        version.value++;
      }
    }
    if (ended) {
      requestUpload();
    }
    await write;
  }

  /// 删掉一个直播间（[id]）或全部（[id] 为空）在 [at]（秒，默认现在）以前的时长。
  /// 记下删除的时间，同步后别的设备也删掉
  Future<void> remove(String id, {int? at}) async {
    var time = at ?? nowSeconds();
    if (id.isEmpty) {
      var allCut = math.max(cut, time);
      await _box.put(_cutKey, allCut);
      for (var room in snapshot().rooms.values) {
        var next = room.tidy(allCut);
        if (next == null) {
          await _box.delete(room.id);
        } else if (!next.sameAs(room)) {
          await _box.put(room.id, next.toJson());
        }
      }
    } else if (id != _cutKey) {
      var old = room(id) ?? WatchTimeRoom(id: id, siteId: "", roomId: "");
      var next = old.copyWith(cut: math.max(old.cut, time)).tidy(cut);
      if (next == null) {
        await _box.delete(id);
      } else {
        await _box.put(id, next.toJson());
      }
    }
    _pending = true;
    version.value++;
    requestUpload();
  }

  // ---------------------------------------------------------------------
  // 同步
  // ---------------------------------------------------------------------

  /// 同步用：全部直播间的时长和删除时间
  Map<String, dynamic> exportSync() => snapshot().toJson();

  /// 合进别的设备的观看时长（并集）。[replace]：换成对方的（局域网同步选了覆盖）。
  /// [quiet]：WebDAV 拉取时用，要不要再上传由同步自己决定
  Future<WatchTimeMerge> importSync(
    Object? json, {
    bool replace = false,
    bool quiet = false,
  }) async {
    var remote = WatchTimeData.fromJson(json);
    var local = snapshot();
    var merge =
        replace ? _replaceWith(local, remote) : mergeWatchTime(local, remote);
    if (merge.cutChanged) {
      await _box.put(_cutKey, merge.cut);
    }
    await _box.deleteAll(merge.delete);
    await _box.putAll({for (var room in merge.put) room.id: room.toJson()});
    if (merge.changed) {
      version.value++;
      if (!quiet) {
        _pending = true;
        requestUpload();
      }
    }
    return merge;
  }

  static WatchTimeMerge _replaceWith(
          WatchTimeData local, WatchTimeData remote) =>
      WatchTimeMerge(
        cut: remote.cut,
        put: [
          for (var room in remote.rooms.values)
            if (!(local.rooms[room.id]?.sameAs(room) ?? false)) room,
        ],
        delete: [
          for (var id in local.rooms.keys)
            if (!remote.rooms.containsKey(id)) id,
        ],
        localKept: false,
        cutChanged: remote.cut != local.cut,
      );

  /// 上次请求上传之后记过时长：请求上传
  void requestUpload() {
    if (!_pending || _uploads.isClosed) {
      return;
    }
    _pending = false;
    _uploads.add(null);
  }

  /// 要上传之前（退出、切到后台）：正在看的直播间记到现在。
  /// 上次请求上传之后记过时长时返回 true
  Future<bool> settle() async {
    for (var recorder in [..._recorders]) {
      await recorder.checkpoint();
    }
    var pending = _pending;
    _pending = false;
    return pending;
  }

  /// 没传上去：下次再传
  void markPending() => _pending = true;
}

/// 一个直播间页面的计时。在看的时候每 30 秒记到现在
/// （程序被结束时最多少记 30 秒），停下、换直播间、关掉页面时记完这一段。
///
/// 电脑睡眠、手机挂起时计时器不走：两次之间隔得太久，就当中间没在看
class WatchTimeRecorder {
  WatchTimeRecorder({
    WatchTimeService? service,
    int Function()? clock,
    this.interval = const Duration(seconds: 30),
  })  : _fixedService = service,
        _clock = clock;

  final WatchTimeService? _fixedService;
  final int Function()? _clock;
  final Duration interval;

  WatchTimeService? get _service =>
      _fixedService ?? WatchTimeService.maybeInstance;

  int _now() => _clock?.call() ?? WatchTimeService.nowSeconds();

  /// 两次之间隔这么久（秒）以上，算中间停过
  int get _maxGap => interval.inSeconds * 3;

  WatchTimeRoomInfo? _room;
  int? _start;
  int _last = 0;
  Timer? _timer;

  bool get watching => _start != null;

  /// 现在在看哪个直播间；null 表示没在看（没开播、暂停了、还没读到直播间信息）
  void update(WatchTimeRoomInfo? room) {
    if (room != null && _start != null && _room?.id == room.id) {
      // 还是这个直播间，名字、头像可能变了
      _room = room;
      return;
    }
    _finish();
    if (room == null) {
      return;
    }
    var now = _now();
    _room = room;
    _start = now;
    _last = now;
    _service?._recorders.add(this);
    _timer = Timer.periodic(interval, (_) => unawaited(checkpoint()));
  }

  /// 记到现在，接着看
  Future<void> checkpoint() async {
    var room = _room;
    var start = _start;
    if (room == null || start == null) {
      return;
    }
    var now = _now();
    if (_stopped(now)) {
      // 睡眠、挂起过（或者改了系统时间）：之前的记到上一次，从现在重新算
      var end = _last;
      _start = now;
      _last = now;
      await _save(room, start, end);
      return;
    }
    _last = now;
    await _save(room, start, now);
  }

  bool _stopped(int now) => now < _last || now - _last > _maxGap;

  void _finish() {
    _timer?.cancel();
    _timer = null;
    var room = _room;
    var start = _start;
    _room = null;
    _start = null;
    _service?._recorders.remove(this);
    if (room == null || start == null) {
      return;
    }
    var now = _now();
    unawaited(_save(room, start, _stopped(now) ? _last : now, ended: true));
  }

  Future<void> _save(
    WatchTimeRoomInfo room,
    int start,
    int end, {
    bool ended = false,
  }) async {
    try {
      await _service?.record(
        room,
        start,
        end,
        ended: ended,
      );
    } catch (e, stackTrace) {
      Log.e("记录观看时长失败：$e", stackTrace);
    }
  }

  /// 关掉直播间页面时调用：记完这一段
  void dispose() => _finish();
}
