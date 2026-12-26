import 'dart:async';

import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 一个人在某个榜单上的位置（用户卡片上的“榜单名次”）
class LiveRankSpot {
  final LiveRankBoard board;
  final LiveRankItem item;
  const LiveRankSpot(this.board, this.item);

  @override
  String toString() => "LiveRankSpot(${board.id}, $item)";
}

/// 要在榜单上找出来的人：打开榜单时切到 [boardId]，滚到这个人那一行并标出来
class LiveRankFocus {
  final String boardId;
  final String? userId;
  final String userName;

  /// 每次定位加一：同一个人再点一次也会重新滚过去
  final int seq;

  /// 什么时候要求的：之后再打开榜单时不再滚过去（见 [fresh]）
  final DateTime at;

  const LiveRankFocus({
    required this.boardId,
    required this.userId,
    required this.userName,
    required this.seq,
    required this.at,
  });

  /// 榜单上的这一行就是要找的人（规则同 [sameLiveUser]）
  bool matches(LiveRankItem item) =>
      sameLiveUser(userId, userName, item.userId, item.userName);

  /// 刚要求不久：榜单读得慢时也等得到，过了这段时间再打开榜单不再滚过去，只标出来
  bool fresh(DateTime now) => now.difference(at) < const Duration(seconds: 30);
}

/// 一个榜单读到的内容
class LiveRankData {
  List<LiveRankItem> items = const [];
  int? total;

  /// 最后一次读成功的时间，从没读成功过时为 null
  DateTime? updatedAt;

  /// 最后一次读失败的原因（读成功后清掉）
  String? error;
  bool loading = false;
}

/// 直播间的“榜单”页：平台的榜单加上本场礼物榜。
///
/// 打开时读一次；下拉或点刷新再读，显示更新时间。平台推送的前几名
/// （[LiveRankUpdate]）并进已经读到的榜单。换直播间时 [reset]
class LiveRankState {
  LiveRankState({
    required this.platformBoards,
    required this.fetch,
    required this.giftRanking,
    this.ready = _always,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now;

  static bool _always() => true;

  /// 平台的榜单（没有时为空，只有本场礼物榜）
  final List<LiveRankBoard> Function() platformBoards;

  /// 读平台的一个榜单
  final Future<LiveRankList> Function(String boardId) fetch;

  /// 本场礼物榜（按收到的礼物算）
  final List<LiveRankItem> Function() giftRanking;

  /// 能读了（直播间信息已经读到）。在 Obx 里调用，读到后界面会刷新
  final bool Function() ready;

  final DateTime Function() _now;

  /// 有变化时加一，界面据此刷新
  final version = 0.obs;

  /// 选中的榜单，为空时是第一个
  final selectedId = "".obs;

  /// 只看前十
  final topTen = false.obs;

  /// 只看有粉丝牌的
  final medalOnly = false.obs;

  /// 用户卡片上点了“榜单名次”里的一项：要找出来的人，没有时为 null
  final focus = Rxn<LiveRankFocus>();
  int _focusSeq = 0;

  /// 已经提示过“没找到”的定位（两个榜单同时开着时只提示一次）
  int _missedSeq = -1;

  final Map<String, LiveRankData> _data = {};

  /// 换直播间时加一：读的时候换了直播间，结果不要
  int _generation = 0;

  List<LiveRankBoard> get boards => [...platformBoards(), kGiftRankBoard];

  LiveRankBoard get current {
    var all = boards;
    return all.firstWhere(
      (e) => e.id == selectedId.value,
      orElse: () => all.first,
    );
  }

  LiveRankData dataOf(String boardId) =>
      _data.putIfAbsent(boardId, LiveRankData.new);

  LiveRankData get currentData => dataOf(current.id);

  /// 当前榜单按“只看前十”“只看有粉丝牌”筛过以后的
  List<LiveRankItem> get visible {
    Iterable<LiveRankItem> list = currentData.items;
    if (medalOnly.value) {
      list = list.where((e) => e.hasMedal);
    }
    if (topTen.value) {
      list = list.where((e) => e.rank <= 10);
    }
    return list.toList();
  }

  void _changed() => version.value++;

  void select(String boardId) {
    if (selectedId.value == boardId) {
      return;
    }
    // 换到别的榜单：之前要找的人不再标出来
    if (focus.value?.boardId != boardId) {
      focus.value = null;
    }
    selectedId.value = boardId;
    _changed();
    ensureLoaded();
  }

  /// [userId]、[userName] 这个人在哪些榜单上：读到过的平台榜单，加上本场礼物榜（现算）。
  /// 按榜单的顺序，一个榜单一项。在 Obx 里调用，榜单有变化时会刷新
  List<LiveRankSpot> spotsOf({String? userId, required String userName}) {
    version.value;
    var spots = <LiveRankSpot>[];
    for (var board in boards) {
      var data = _data[board.id];
      var items = board.id == kGiftRankBoard.id
          ? giftRanking()
          : data?.updatedAt == null
              ? const <LiveRankItem>[]
              : data!.items;
      for (var item in items) {
        if (sameLiveUser(userId, userName, item.userId, item.userName)) {
          spots.add(LiveRankSpot(board, item));
          break;
        }
      }
    }
    return spots;
  }

  /// 平台的榜单里还没读过（也没有读失败）的都读一次：打开用户卡片时看这个人在不在榜上
  void loadAll() {
    if (!ready()) {
      return;
    }
    for (var board in platformBoards()) {
      var data = dataOf(board.id);
      if (data.updatedAt == null && data.error == null && !data.loading) {
        unawaited(_load(board));
      }
    }
  }

  /// 切到 [board] 并找出 [item] 这个人（用户卡片上的“榜单名次”）：
  /// 筛选会把他藏起来时先关掉那个筛选
  void focusOn(LiveRankBoard board, LiveRankItem item) {
    if (topTen.value && item.rank > 10) {
      topTen.value = false;
    }
    if (medalOnly.value && !item.hasMedal) {
      medalOnly.value = false;
    }
    focus.value = LiveRankFocus(
      boardId: board.id,
      userId: item.userId,
      userName: item.userName,
      seq: ++_focusSeq,
      at: _now(),
    );
    select(board.id);
    if (board.id == kGiftRankBoard.id) {
      // 礼物榜现算，和卡片上的名次一致
      refresh();
    } else {
      ensureLoaded();
    }
    _changed();
  }

  /// 要找的人这次没在榜单上找到（榜单刷新过）：第一次问时返回 true，只提示一次
  bool missed(LiveRankFocus target) {
    if (_missedSeq == target.seq) {
      return false;
    }
    _missedSeq = target.seq;
    return true;
  }

  /// 当前榜单还没读过（也没有读失败）时读一次
  void ensureLoaded() {
    var data = currentData;
    if (data.updatedAt == null &&
        data.error == null &&
        !data.loading &&
        ready()) {
      refresh();
    }
  }

  /// 重新读当前榜单（本场礼物榜重新算）
  Future<void> refresh() => _load(current);

  Future<void> _load(LiveRankBoard board) async {
    var data = dataOf(board.id);
    if (board.id == kGiftRankBoard.id) {
      data
        ..items = giftRanking()
        ..total = null
        ..updatedAt = _now()
        ..error = null;
      _changed();
      return;
    }
    if (data.loading) {
      return;
    }
    var generation = _generation;
    data.loading = true;
    _changed();
    try {
      var list = await fetch(board.id);
      if (generation != _generation) return;
      data
        ..items = list.items
        ..total = list.total
        ..updatedAt = _now()
        ..error = null;
    } catch (e) {
      if (generation != _generation) return;
      data.error = e.toString();
    } finally {
      if (generation == _generation) {
        data.loading = false;
        _changed();
      }
    }
  }

  /// 弹幕连接推送的前几名：这个榜单读到过时并进去（更新时间不变）
  void applyUpdate(LiveRankUpdate update) {
    var data = _data[update.boardId];
    if (data == null || data.updatedAt == null) {
      return;
    }
    data.items = mergeRankTop(data.items, update.items);
    _changed();
  }

  /// 换直播间：清掉读到的内容，回到第一个榜单（筛选保留）
  void reset() {
    _generation++;
    _data.clear();
    selectedId.value = "";
    focus.value = null;
    _changed();
  }
}
