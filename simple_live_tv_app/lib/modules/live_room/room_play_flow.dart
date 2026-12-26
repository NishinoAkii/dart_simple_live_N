import 'dart:async';

import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/player/line_failover.dart';

/// 直播间读信息、取清晰度、取播放地址（不含播放器，测试里换成假的站点）。
///
/// - 换直播间、重新读取时 [roomGeneration] 加一，之前没读完的结果回来时不用；
///   换直播间时清掉上一个直播间的信息、清晰度、线路和名字
/// - 换清晰度先取地址，取到后清晰度的序号、名字、线路一起换；
///   没取到（出错、没有地址）时原来的照旧播，提示一句
/// - 连着换清晰度时只用最后一次的结果
/// - 平台给的不是选的那一档时显示实际给的，并说明原因
/// - 线路都断了时重新读直播间信息、清晰度和地址（有的平台地址只能用一次）；
///   重连从上次播起来的那条线路开始，打不开过的排在最后（[lineMemory]）
/// - 暂停时（[playbackPaused]）断流不重连
mixin RoomPlayFlow {
  /// 当前平台
  Site get site;

  /// 当前房间号
  String get roomId;

  /// 页面已关闭
  bool get isClosed;

  /// 默认清晰度：0=最低，1=中等，2=最高
  int get qualityLevel;

  /// 提示一句
  void toast(String text);

  /// 读直播间信息时显示、隐藏加载
  void setLoading(bool loading);

  /// 读到当前直播间的信息以后（记历史、连弹幕等）
  void onRoomLoaded(LiveRoomDetail room);

  /// 播放第 [index] 条线路
  void changePlayLine(int index);

  /// 暂停中：断流不重连，也不算失败（继续时重新拉流）
  bool get playbackPaused => false;

  /// 进直播间时选哪一档（可以换成“记住上次”）
  int pickInitialQuality(List<LivePlayQuality> list) =>
      pickByLevel(list, qualityLevel);

  /// 这个直播间（这一档）各条线路的情况，见 line_failover.dart
  final LineMemory lineMemory = LineMemory();

  /// 线路记的是哪个直播间的哪一档
  String get lineKey => "${site.id}|$roomId|$_pickedName";

  Rx<LiveRoomDetail?> detail = Rx<LiveRoomDetail?>(null);
  var liveStatus = false.obs;

  /// 清晰度数据
  RxList<LivePlayQuality> qualites = RxList<LivePlayQuality>();

  /// 当前清晰度：选的那一档
  var currentQuality = -1;

  /// 显示的清晰度名字：平台改给了别的一档时显示实际给的
  var currentQualityInfo = "".obs;

  /// 线路数据
  RxList<String> playUrls = RxList<String>();

  Map<String, String>? playHeaders;

  /// 当前线路
  var currentLineIndex = -1;
  var currentLineInfo = "".obs;

  int _roomGeneration = 0;

  /// 换直播间、重新读取的次数
  int get roomGeneration => _roomGeneration;

  /// 取地址的次数：每次换清晰度加一，回来时已不是最新的一次则不用
  int _playRequest = 0;

  /// 用户自己点的、还没回来的那次取地址（没有时为 0）
  int _manualRequest = 0;

  /// 用户自己点的那次取地址回来时完成
  Completer<void>? _manualDone;

  /// 等用户自己点的那次取地址回来
  Future<void> _waitManual() async {
    while (_manualRequest != 0 && _manualDone != null) {
      await _manualDone!.future;
    }
  }

  /// 用上取到的地址的次数：重连时它变了说明已经换好，重连停下
  int _applied = 0;

  /// 选的那一档的名字，重连时按名字找
  String _pickedName = "";

  /// 已经说明过的“实际给的不是选的”（平台|房间|选的|给的）
  String? _servedNotice;

  /// 断流后最多重新读取几次（播出画面后重新计）
  static const int kMaxRecoverTries = 3;

  bool _recovering = false;
  int _recoverTries = 0;

  /// 暂停、手动换线路时加一：进行中的重连作废
  int _recoverEpoch = 0;

  /// 正在断流重连
  bool get recovering => _recovering;

  /// 重连次数已用完（等手动刷新、换清晰度或播出画面）
  bool get recoverExhausted => _recoverTries >= kMaxRecoverTries;

  /// 进行中的重连作废，次数重新计（暂停、手动换线路时）
  void cancelRecovery() {
    _recoverEpoch++;
    _recovering = false;
    _recoverTries = 0;
  }

  /// 第 [attempt] 次重新读取前等多久（测试里改短）
  Duration recoverDelay(int attempt) => Duration(seconds: 2 << (attempt - 1));

  /// 按默认清晰度选：0=最低，1=中等，2=最高。只在有画面的几档里选
  /// （“仅音频”不算），都没有画面时照整个列表选。码率高、解码重的几档
  /// （[LivePlayQuality.heavy]，YouTube 的 1440p、2160p）不自动选，可以手动选
  static int pickByLevel(List<LivePlayQuality> list, int level) {
    var video = [
      for (var i = 0; i < list.length; i++)
        if (!list[i].audioOnly && !list[i].heavy) i,
    ];
    if (video.isEmpty) {
      video = [
        for (var i = 0; i < list.length; i++)
          if (!list[i].audioOnly) i,
      ];
    }
    if (video.isEmpty) {
      video = [for (var i = 0; i < list.length; i++) i];
    }
    if (level == 2) {
      return video.first;
    }
    if (level == 0) {
      return video.last;
    }
    return video[(video.length / 2).floor()];
  }

  /// 换直播间（播放器已停）：之前的读取作废，清掉上一个直播间的信息、清晰度、
  /// 线路和名字
  void beginRoom() {
    _roomGeneration++;
    _recovering = false;
    _recoverTries = 0;
    _manualRequest = 0;
    _pickedName = "";
    _servedNotice = null;
    lineMemory.clear();
    // 新直播间读不到信息时不显示上一个的标题、主播
    detail.value = null;
    liveStatus.value = false;
    qualites.clear();
    currentQuality = -1;
    currentQualityInfo.value = "";
    playUrls.clear();
    playHeaders = null;
    currentLineIndex = -1;
    currentLineInfo.value = "";
  }

  /// 读直播间信息，在播时接着取清晰度和地址
  Future<void> loadData() async {
    var generation = ++_roomGeneration;
    // 原来的重连作废（它结束时不再改这个标记）
    _recovering = false;
    // 重新读取（刷新）：之前哪条线路打不开不再算
    lineMemory.clear();
    var site = this.site;
    var roomId = this.roomId;
    bool stale() => isClosed || generation != _roomGeneration;
    setLoading(true);
    try {
      var room = await site.liveSite.getRoomDetail(roomId: roomId);
      if (stale()) {
        return;
      }
      detail.value = room;
      liveStatus.value = room.status || room.isRecord;
      onRoomLoaded(room);
      if (liveStatus.value) {
        unawaited(getPlayQualites());
      }
    } catch (e) {
      Log.logPrint(e);
      if (!stale()) {
        toast(e.toString());
      }
    } finally {
      // 之后又开始的读取自己管加载提示
      if (generation == _roomGeneration) {
        setLoading(false);
      }
    }
  }

  /// 读清晰度，按默认清晰度选一档并取地址
  Future<void> getPlayQualites() async {
    var room = detail.value;
    if (room == null) {
      return;
    }
    var generation = _roomGeneration;
    var site = this.site;
    bool stale() => isClosed || generation != _roomGeneration;
    List<LivePlayQuality> list;
    try {
      list = await site.liveSite.getPlayQualites(detail: room);
    } catch (e) {
      Log.logPrint(e);
      if (!stale()) {
        toast("无法读取播放清晰度".t);
      }
      return;
    }
    if (stale()) {
      return;
    }
    if (list.isEmpty) {
      toast("无法读取播放清晰度".t);
      return;
    }
    var index = pickInitialQuality(list);
    if (playUrls.isEmpty) {
      // 还没有在播的：先列出清晰度、标上要的一档，取不到地址时可以换别的
      qualites.value = list;
      currentQuality = index;
      await openQuality(index);
    } else {
      // 原来的还在播：地址取到后清晰度列表和名字一起换
      await openQuality(index, list: list);
    }
  }

  /// 取第 [index] 档的地址并播放，成功返回 true。[list] 不为空时从它里面取，
  /// 成功后清晰度列表换成它；[manual] 是用户自己点的；[quiet] 时失败不提示。
  /// 从第 [line] 条线路开始播；第 [recoverAttempt] 次断流重连时按 [lineMemory] 选线路
  ///
  /// 地址取到后清晰度的序号、名字、线路一起换。没取到时原来的照旧播，名字不变
  Future<bool> openQuality(
    int index, {
    List<LivePlayQuality>? list,
    bool manual = false,
    bool quiet = false,
    int? line,
    int? recoverAttempt,
  }) async {
    var from = list ?? qualites.toList();
    var room = detail.value;
    if (room == null || index < 0 || index >= from.length) {
      return false;
    }
    var request = ++_playRequest;
    var generation = _roomGeneration;
    var site = this.site;
    bool stale() =>
        isClosed || request != _playRequest || generation != _roomGeneration;
    var quality = from[index];
    Completer<void>? done;
    if (manual) {
      _manualRequest = request;
      _manualDone = done = Completer<void>();
    }
    LivePlayUrl playUrl;
    try {
      playUrl = await site.liveSite.getPlayUrls(detail: room, quality: quality);
    } catch (e) {
      Log.logPrint(e);
      if (!stale() && !quiet) {
        toast("无法读取播放地址".t);
      }
      return false;
    } finally {
      if (_manualRequest == request) {
        _manualRequest = 0;
      }
      // 等着的重连在下一个微任务里醒来，那时下面已经用上了地址或放弃了
      done?.complete();
    }
    if (stale()) {
      return false;
    }
    if (playUrl.urls.isEmpty) {
      if (!quiet) {
        toast("无法读取播放地址".t);
      }
      return false;
    }
    if (list != null) {
      qualites.value = list;
    }
    currentQuality = index;
    _applied++;
    // 取到了地址：直播在播（断流时显示的未开播去掉）
    liveStatus.value = true;
    applyPlayUrl(playUrl, quality, manual: manual);
    // 自己换了清晰度：之前哪条线路打不开不再算
    if (manual) {
      lineMemory.clear();
    }
    lineMemory.useFor(lineKey);
    var count = playUrl.urls.length;
    var start = line ??
        (recoverAttempt == null ? 0 : lineMemory.pick(recoverAttempt, count));
    changePlayLine(start < 0 || start >= count ? 0 : start);
    return true;
  }

  /// 重新读直播间信息、清晰度和地址，按选的那一档（按名字找）从第 [line] 条线路打开
  /// （继续播放时：暂停久了可能已经下播，有的平台的地址只能用一次）。
  ///
  /// 返回 false 表示这个直播间这次没读到（交给断流重连）；已下播（显示未开播）、
  /// 换了直播间、中间换好了清晰度、[cancelled] 时返回 true
  Future<bool> reopenCurrent({
    int line = 0,
    bool Function()? cancelled,
  }) async {
    if (detail.value == null) {
      return true;
    }
    var generation = _roomGeneration;
    var applied = _applied;
    var site = this.site;
    var roomId = this.roomId;
    bool stale() =>
        isClosed ||
        generation != _roomGeneration ||
        applied != _applied ||
        (cancelled?.call() ?? false);
    try {
      var room = await site.liveSite.getRoomDetail(roomId: roomId);
      if (stale()) {
        return true;
      }
      if (!room.status && !room.isRecord) {
        detail.value = room;
        liveStatus.value = false;
        return true;
      }
      var list = await site.liveSite.getPlayQualites(detail: room);
      if (stale()) {
        return true;
      }
      if (list.isEmpty) {
        return false;
      }
      await _waitManual();
      if (stale()) {
        return true;
      }
      detail.value = room;
      var index = list.indexWhere((e) => e.quality == _pickedName);
      if (index < 0) {
        index = pickByLevel(list, qualityLevel);
      }
      if (await openQuality(index, list: list, quiet: true, line: line)) {
        return true;
      }
      return stale();
    } catch (e) {
      Log.logPrint(e);
      return stale();
    }
  }

  /// 用上取到的地址：线路、请求头、清晰度的名字。[asked] 是请求的那一档。
  ///
  /// 平台给的不是请求的那一档时（[LivePlayUrl.servedQuality]），名字显示实际给的，
  /// 并提示原因（[LivePlayUrl.servedNote]）：同一直播间、同样的两档只提示一次，
  /// 用户自己点的每次都提示
  void applyPlayUrl(
    LivePlayUrl playUrl,
    LivePlayQuality asked, {
    bool manual = false,
  }) {
    playUrls.value = playUrl.urls;
    playHeaders = playUrl.headers;
    _pickedName = asked.quality;
    var served = playUrl.servedQuality?.trim();
    if (served != null && (served.isEmpty || served == asked.quality)) {
      served = null;
    }
    currentQualityInfo.value = served ?? asked.quality;
    if (served == null) {
      _servedNotice = null;
      return;
    }
    // 说明是核心库、直播源给的：有译文的换成当前语言
    var note = (playUrl.servedNote?.trim() ?? "").t;
    var text = note.isEmpty
        ? "实际播放的是「{served}」，平台没有提供「{asked}」".tf({
            "served": qualityName(served),
            "asked": qualityName(asked.quality),
          })
        : "实际播放的是「{served}」：{note}"
            .tf({"served": qualityName(served), "note": note});
    var notice = "${site.id}|$roomId|${asked.quality}|$served";
    if (manual || notice != _servedNotice) {
      _servedNotice = notice;
      toast(text);
    }
  }

  /// 播出画面了：断流重连的次数重新计
  void playbackStarted() {
    _recoverTries = 0;
  }

  /// 线路都试过了还是断：重新读直播间信息、清晰度和地址再播，选的那一档按名字找。
  /// 已下播时显示未开播；几次都没成功时交给 [giveUp]（原来的处理）。
  ///
  /// 换了直播间、中间换清晰度成功时停下；换清晰度失败时接着重连
  Future<void> recoverPlayback(void Function() giveUp) async {
    // 暂停期间断流不重连，也不算失败
    if (_recovering || playbackPaused) {
      return;
    }
    _recovering = true;
    var generation = _roomGeneration;
    var applied = _applied;
    var epoch = _recoverEpoch;
    var site = this.site;
    var roomId = this.roomId;
    bool stale() =>
        isClosed ||
        generation != _roomGeneration ||
        applied != _applied ||
        epoch != _recoverEpoch;
    try {
      while (_recoverTries < kMaxRecoverTries) {
        _recoverTries++;
        Log.d("断流，重新读取地址（$_recoverTries/$kMaxRecoverTries）");
        toast("正在重新连接（{attempt}/{max}）"
            .tf({"attempt": _recoverTries, "max": kMaxRecoverTries}));
        await Future.delayed(recoverDelay(_recoverTries));
        // 用户正在换清晰度：等它的结果，成功了就不用重连
        await _waitManual();
        if (stale()) {
          return;
        }
        LiveRoomDetail room;
        List<LivePlayQuality> list;
        try {
          room = await site.liveSite.getRoomDetail(roomId: roomId);
          if (stale()) {
            return;
          }
          if (!room.status && !room.isRecord) {
            detail.value = room;
            liveStatus.value = false;
            return;
          }
          list = await site.liveSite.getPlayQualites(detail: room);
        } catch (e) {
          Log.logPrint(e);
          // 等的时候换了直播间或已换好清晰度：不再重试，也不交给 giveUp
          if (stale()) {
            return;
          }
          continue;
        }
        if (stale()) {
          return;
        }
        if (list.isEmpty) {
          continue;
        }
        // 读的时候用户换了清晰度：不盖掉它，等它的结果
        await _waitManual();
        if (stale()) {
          return;
        }
        detail.value = room;
        var index = list.indexWhere((e) => e.quality == _pickedName);
        if (index < 0) {
          index = pickByLevel(list, qualityLevel);
        }
        // 连着断时轮换线路：从上次播起来的那条开始，打不开过的排在最后
        if (await openQuality(
          index,
          list: list,
          quiet: true,
          recoverAttempt: _recoverTries,
        )) {
          return;
        }
        if (stale()) {
          return;
        }
      }
      // 每次 continue 前都查过 stale()，到这里时仍是这个直播间的这次重连
      giveUp();
    } finally {
      if (generation == _roomGeneration && epoch == _recoverEpoch) {
        _recovering = false;
      }
    }
  }
}
