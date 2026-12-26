import 'dart:async';
import 'dart:math';

import 'package:canvas_danmaku/models/danmaku_content_item.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/danmaku_dedupe.dart';
import 'package:simple_live_tv_app/app/danmaku_delay.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/name_color.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/modules/live_room/chat/chat_panel_state.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/modules/live_room/live_gifts.dart';
import 'package:simple_live_tv_app/modules/live_room/player/danmaku_pacer.dart';
import 'package:simple_live_tv_app/modules/live_room/player/notice_queue.dart';
import 'package:simple_live_tv_app/modules/live_room/rank/live_rank_state.dart';
import 'package:simple_live_tv_app/services/danmaku_emotes.dart';

/// 直播间里用到的设置。每次用时读，改了马上生效（测试里换成固定的值）
class RoomChatOptions {
  const RoomChatOptions({
    required this.shieldWords,
    required this.dedupe,
    required this.delayMs,
    required this.smoothing,
    required this.minRate,
    required this.colorful,
    required this.showSuperChat,
    required this.giftFly,
    required this.emoteImages,
  });

  /// 关键词屏蔽（“/…/”写法按正则）
  final Iterable<String> Function() shieldWords;
  final DanmakuDedupeOptions Function() dedupe;

  /// 这个平台的弹幕延迟（毫秒）
  final int Function(String siteId) delayMs;

  /// 弹幕缓冲增强、起始弹幕量
  final bool Function() smoothing;
  final double Function() minRate;
  final bool Function() colorful;
  final bool Function() showSuperChat;
  final bool Function() giftFly;
  final bool Function() emoteImages;

  static RoomChatOptions fromSettings() => RoomChatOptions(
        shieldWords: () => AppSettingsController.instance.shieldList,
        dedupe: () => DanmakuSettings.instance.danmakuDedupeOptions,
        delayMs: (siteId) => DanmakuSettings.instance.danmuDelayMs(siteId),
        smoothing: () => DanmakuSettings.instance.danmuBufferBoost.value,
        minRate: () =>
            DanmakuSettings.instance.danmuBufferMinRate.value.toDouble(),
        colorful: () => DanmakuSettings.instance.danmuColorful.value,
        showSuperChat: () =>
            DanmakuSettings.instance.playerShowSuperChat.value,
        giftFly: () => DanmakuSettings.instance.danmuGiftFly.value,
        emoteImages: () => DanmakuSettings.instance.danmuEmoteImage.value,
      );
}

/// 直播间收到的消息怎么处理：视频弹幕、SC 和礼物卡片、聊天栏、榜单、连麦、语聊房。
///
/// 聊天消息的流程和手机版相同：屏蔽的人（[hideMessage]）→ 关键词屏蔽 →
/// 重复过滤 → 聊天栏 → 弹幕延迟（按平台）→ 表情图片 → 弹幕缓冲 → 视频。
/// 进直播间时补发的历史消息（哔哩哔哩的最近聊天）只进聊天栏
class RoomChat {
  RoomChat({
    required this.siteId,
    required this.roomId,
    required this.liveSite,
    required this.detail,
    required this.playing,
    required this.showDanmaku,
    required this.onOnline,
    this.background = _never,
    RoomChatOptions? options,
    int Function()? now,
  }) : options = options ?? RoomChatOptions.fromSettings() {
    _dedupe = DanmakuDedupeFilter(
      options: () => this.options.dedupe(),
      siteId: siteId,
      now: now,
    );
    _delay = DanmakuDelayQueue<LiveMessage>(
      (msg) {
        if (playing()) {
          _addVideoDanmaku(msg);
        }
      },
      delayMs: () => this.options.delayMs(siteId()),
      now: now,
    );
    _pacer = DanmakuPacer<DanmakuContentItem>(
      showDanmaku,
      smoothing: () => this.options.smoothing(),
      minRateOf: () => this.options.minRate(),
      now: now,
    );
  }

  static bool _never() => false;

  final String Function() siteId;
  final String Function() roomId;
  final LiveSite Function() liveSite;
  final LiveRoomDetail? Function() detail;

  /// 视频上能放弹幕：主播在播（或轮播）、不在后台、页面没关
  final bool Function() playing;

  /// 在后台（不弹礼物卡片）
  final bool Function() background;

  /// 放一条弹幕到视频上
  final void Function(DanmakuContentItem item) showDanmaku;

  /// 平台推送的在线人数（热度）
  final void Function(int count) onOnline;
  final RoomChatOptions options;

  /// 这条消息要不要藏起来（屏蔽的人）。聊天、SC、礼物刚进来时问一次，
  /// 返回 true 的不进聊天栏、视频弹幕、SC 和礼物卡片；进直播间时读到的 SC 列表
  /// 也问（包成 superChat 类型的消息，data 是 LiveSuperChatMessage）。
  /// 为 null 时都不藏
  bool Function(LiveMessage msg)? hideMessage;

  late final DanmakuDedupeFilter _dedupe;
  late final DanmakuDelayQueue<LiveMessage> _delay;
  late final DanmakuPacer<DanmakuContentItem> _pacer;

  /// 换直播间、刷新时加一：之前没读完的 SC、表情回来时不用
  int _generation = 0;
  bool _disposed = false;
  Timer? _timer;

  /// 聊天栏
  final ChatPanelState chatPanel = ChatPanelState();

  bool _hides(LiveMessage msg) => hideMessage?.call(msg) ?? false;

  /// 接收到弹幕连接的消息
  void onMessage(LiveMessage msg) {
    if (_disposed || _hides(msg)) {
      return;
    }
    switch (msg.type) {
      case LiveMessageType.chat:
        _onChat(msg);
      case LiveMessageType.online:
        var count = msg.data;
        if (count is int && count > 0) {
          onOnline(count);
        }
      case LiveMessageType.superChat:
        var sc = msg.data;
        if (sc is LiveSuperChatMessage) {
          addSuperChats([sc]);
        }
      case LiveMessageType.gift:
        var gift = msg.data;
        if (gift is LiveGiftMessage) {
          _addGift(gift, history: msg.history);
        }
      case LiveMessageType.linkMic:
        var state = msg.data;
        if (state is LiveLinkMicState) {
          setLinkMic(state);
        }
      case LiveMessageType.stats:
        var stats = msg.data;
        if (stats is LiveRoomStats) {
          roomStats.value = roomStats.value.merge(stats);
        }
      case LiveMessageType.voiceRoom:
        var room = msg.data;
        if (room is LiveVoiceRoom) {
          setVoiceRoom(room);
        }
      case LiveMessageType.voiceCaption:
        var caption = msg.data;
        if (caption is LiveVoiceCaption) {
          voiceCaption.value = (caption, DateTime.now());
        }
      case LiveMessageType.rank:
        var update = msg.data;
        if (update is LiveRankUpdate) {
          rank.applyUpdate(update);
        }
    }
  }

  void _onChat(LiveMessage msg) {
    if (shielded(msg.message)) {
      return;
    }
    // 重复弹幕：默认只是不上视频；开了“聊天栏也去掉重复”时整条不显示
    var repeat = _dedupe.check(msg);
    if (repeat == DanmakuRepeat.all) {
      return;
    }
    chatPanel.add(msg);
    // 补发的历史消息不上视频，不然会一起飞过去
    if (msg.history || repeat != DanmakuRepeat.none || !playing()) {
      return;
    }
    _delay.add(msg);
  }

  final Map<String, Pattern?> _patterns = {};

  Pattern? _patternOf(String keyword) => _patterns.putIfAbsent(keyword, () {
        if (!Utils.isRegexFormat(keyword)) {
          return keyword;
        }
        try {
          return RegExp(Utils.removeRegexFormat(keyword));
        } catch (e) {
          Log.d("关键词：$keyword 正则格式错误");
          return null;
        }
      });

  /// 关键词屏蔽
  bool shielded(String text) {
    for (var keyword in options.shieldWords()) {
      var pattern = _patternOf(keyword);
      if (pattern != null && text.contains(pattern)) {
        Log.d("关键词：$keyword\n已屏蔽消息内容：$text");
        return true;
      }
    }
    return false;
  }

  /// 视频上的弹幕：表情图片已解码好时直接显示，否则等一小会儿
  /// （没加载好的表情显示为文字）
  void _addVideoDanmaku(LiveMessage msg) {
    // 关掉“彩色弹幕”时全部为白色。Twitch、Kick 的颜色是名字的颜色，
    // 太暗的在视频上看不清，提亮
    var color = !options.colorful()
        ? Colors.white
        : chatNameColor(msg.nameColor, dark: true) ??
            Color.fromARGB(255, msg.color.r, msg.color.g, msg.color.b);
    if (!msg.hasEmotes || !options.emoteImages()) {
      _pacer.add(DanmakuContentItem(msg.message, color: color));
      return;
    }
    var cache = DanmakuEmotes.instance;
    DanmakuContentItem build() => cache.build(
          msg.message,
          emotes: msg.emotes,
          sticker: msg.sticker,
          color: color,
        );
    if (cache.isReady(msg.message, emotes: msg.emotes, sticker: msg.sticker)) {
      _pacer.add(build());
      return;
    }
    var generation = _generation;
    cache
        .prepare(msg.message, emotes: msg.emotes, sticker: msg.sticker)
        .then((_) {
      if (_disposed || generation != _generation || !playing()) {
        return;
      }
      _pacer.add(build());
    });
  }

  /// 清掉排着队的弹幕（视频上的由调用方清）
  void clearDanmaku() {
    _delay.clear();
    _pacer.clear();
    _dedupe.clear();
  }

  // ---------------- SC ----------------

  /// 本场收到的 SC（按收到的顺序）
  final List<LiveSuperChatMessage> superChatHistory = [];
  final Set<String> _superChatKeys = {};

  /// SC 有变化时加一
  final superChatVersion = 0.obs;

  /// 当前时间（秒），每秒更新，SC 倒计时以它为准
  final scNow = (DateTime.now().millisecondsSinceEpoch ~/ 1000).obs;

  /// 本场最多留多少条 SC
  static const int kMaxSuperChats = 2000;

  String superChatKey(LiveSuperChatMessage sc) =>
      sc.id ??
      "${sc.userName}_${sc.startTime.millisecondsSinceEpoch}_${sc.message}";

  /// 在直播间里还剩多少秒，已结束为 0
  int superChatRemaining(LiveSuperChatMessage sc) =>
      max(0, sc.endTime.millisecondsSinceEpoch ~/ 1000 - scNow.value);

  /// 加入 SC，按 id 去重（进房时读到的和弹幕连接收到的可能重复）。
  /// 还没结束的在视频左下角弹出
  void addSuperChats(Iterable<LiveSuperChatMessage> list) {
    var added = list.where((e) => _superChatKeys.add(superChatKey(e))).toList();
    if (added.isEmpty) {
      return;
    }
    superChatHistory.addAll(added);
    if (superChatHistory.length > kMaxSuperChats) {
      var drop = superChatHistory.length - kMaxSuperChats;
      for (var sc in superChatHistory.take(drop)) {
        _superChatKeys.remove(superChatKey(sc));
      }
      superChatHistory.removeRange(0, drop);
    }
    superChatVersion.value++;
    if (options.showSuperChat()) {
      for (var sc in added) {
        if (superChatRemaining(sc) > 0) {
          notices.pushSuperChat(sc, superChatKey(sc));
        }
      }
      tickNotices(force: true);
    }
  }

  /// 进直播间时读一次 SC 列表
  Future<void> loadSuperChats(String roomId) async {
    var generation = _generation;
    try {
      var list = await liveSite().getSuperChatMessage(roomId: roomId);
      if (_disposed || generation != _generation) {
        return;
      }
      addSuperChats(list.where((sc) => !_hides(superChatMessage(sc))));
    } catch (e) {
      Log.logPrint(e);
    }
  }

  /// 读到的 SC 包成弹幕连接的消息（给 [hideMessage] 问）
  static LiveMessage superChatMessage(LiveSuperChatMessage sc) => LiveMessage(
        type: LiveMessageType.superChat,
        userName: sc.userName,
        message: sc.message,
        color: LiveMessageColor.white,
        data: sc,
        userId: sc.userId,
      );

  // ---------------- 视频左下角的 SC 和礼物卡片 ----------------

  /// SC 和礼物共用的卡片队列（电视上同时最多 3 张，少挡画面）
  final NoticeQueue notices = NoticeQueue(maxVisible: 3);

  /// 卡片有变化时加一
  final noticeVersion = 0.obs;

  /// 收起到时的、放上排队的
  void tickNotices({bool force = false}) {
    var changed = notices.tick(DateTime.now(), superChatRemaining);
    if (changed || force) {
      noticeVersion.value++;
    }
  }

  /// 左下角有卡片或连麦标签
  bool get hasNotices =>
      notices.shown.isNotEmpty || notices.queued.isNotEmpty || linkMicShown;

  /// 遥控器收起左下角的 SC、礼物卡片和连麦标签（排着队的也不再弹出；
  /// 之后新来的照常显示，连麦的人变了标签会再出来）
  void dismissNotices() {
    notices.removeWhere((_) => true);
    if (linkMic.value.active) {
      linkMicHidden.value = true;
    }
    noticeVersion.value++;
  }

  /// 关掉了某一类卡片：马上收起
  void removeNotices({required bool gifts}) {
    notices.removeWhere((e) => e.isGift == gifts);
    noticeVersion.value++;
  }

  // ---------------- 礼物与榜单 ----------------

  /// 本场收到的礼物（连击合成一行）
  final GiftBook giftBook = GiftBook();

  /// 礼物有变化时加一
  final giftVersion = 0.obs;

  /// 记下礼物；付费礼物在视频左下角弹出。进直播间时补发的之前的礼物只记下
  void _addGift(LiveGiftMessage gift, {bool history = false}) {
    var (record, _) = giftBook.add(gift);
    giftVersion.value++;
    if (gift.paid && !history && !background() && options.giftFly()) {
      notices.pushGift(record, DateTime.now());
      tickNotices(force: true);
    }
  }

  /// 榜单：平台的榜单在打开时读一次，本场礼物榜按 [giftBook] 算
  late final LiveRankState rank = LiveRankState(
    platformBoards: () {
      Object site = liveSite();
      return site is LiveRankSite ? site.rankBoards : const [];
    },
    fetch: (boardId) {
      Object site = liveSite();
      var room = detail();
      if (site is! LiveRankSite || room == null) {
        throw CoreError("还没有读取到直播间信息".t);
      }
      return site.getRank(boardId, detail: room);
    },
    giftRanking: giftBook.ranking,
    ready: () => detail() != null,
  );

  // ---------------- 直播间数据、连麦、语聊房 ----------------

  /// 在线人数、贵宾数、多少人看过、点赞数（平台有才有）
  final roomStats = Rx<LiveRoomStats>(LiveRoomStats.none);

  /// 连麦状态；没有在连麦时 linked 为空
  final linkMic = Rx<LiveLinkMicState>(LiveLinkMicState.none);

  /// 收起了连麦标签；连麦的人变了会重新显示
  final linkMicHidden = false.obs;

  bool get linkMicShown => linkMic.value.active && !linkMicHidden.value;

  void setLinkMic(LiveLinkMicState state) {
    var old = linkMic.value;
    if (state == old) {
      return;
    }
    var oldNames = old.linked.map((e) => e.name).toSet();
    var newNames = state.linked.map((e) => e.name).toSet();
    if (oldNames.length != newNames.length || !oldNames.containsAll(newNames)) {
      linkMicHidden.value = false;
    }
    linkMic.value = state;
  }

  void clearLinkMic() {
    linkMic.value = LiveLinkMicState.none;
    linkMicHidden.value = false;
  }

  /// 语聊房的房主和麦位（哔哩哔哩“聊天室”分区）；不是语聊房时为 null
  final voiceRoom = Rxn<LiveVoiceRoom>();

  /// 语聊房画上自己画的房主和麦位（false 时看平台给的原画面）
  final voiceView = true.obs;

  /// 语聊房里最近一句话（语音转文字）和收到的时间
  final voiceCaption = Rxn<(LiveVoiceCaption, DateTime)>();

  Timer? _voiceRoomTimer;

  /// 麦位变化没有推送，开着语聊房画面时隔一会儿重新读一次
  static const voiceRoomRefresh = Duration(seconds: 30);

  void setVoiceRoom(LiveVoiceRoom? room) {
    if (room != voiceRoom.value) {
      voiceRoom.value = room;
    }
    if (room == null) {
      _voiceRoomTimer?.cancel();
      _voiceRoomTimer = null;
      return;
    }
    _voiceRoomTimer ??=
        Timer.periodic(voiceRoomRefresh, (_) => _refreshVoiceRoom());
  }

  Future<void> _refreshVoiceRoom() async {
    var site = liveSite();
    if (_disposed || background() || !voiceView.value || site is! BiliBiliSite) {
      return;
    }
    var generation = _generation;
    try {
      var room = await site.getVoiceRoom(roomId());
      if (_disposed || generation != _generation || voiceRoom.value == null) {
        return;
      }
      if (room != null) {
        setVoiceRoom(room);
      }
    } catch (e) {
      Log.d("读取语聊房麦位失败：$e");
    }
  }

  void clearVoiceRoom() {
    setVoiceRoom(null);
    voiceCaption.value = null;
    voiceView.value = true;
  }

  // ---------------- 进出直播间 ----------------

  /// 进直播间时调用一次：SC 倒计时、卡片按秒更新
  void start() {
    _timer?.cancel();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      scNow.value = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      tickNotices();
    });
  }

  /// 读到直播间信息以后
  void onRoomLoaded(LiveRoomDetail room) {
    roomStats.value = room.stats ?? LiveRoomStats.none;
    setVoiceRoom(room.voiceRoom);
    loadSuperChats(room.roomId);
    if (room.isRecord) {
      chatPanel.addSys("主播没开播，正在放轮播录像".t);
    }
  }

  /// 换直播间（[keepChat] 为 true 时是刷新，聊天栏留着）
  void reset({bool keepChat = false}) {
    _generation++;
    clearDanmaku();
    superChatHistory.clear();
    _superChatKeys.clear();
    superChatVersion.value++;
    notices.clear();
    noticeVersion.value++;
    giftBook.clear();
    giftVersion.value++;
    rank.reset();
    clearLinkMic();
    roomStats.value = LiveRoomStats.none;
    clearVoiceRoom();
    if (!keepChat) {
      chatPanel.clear();
    }
  }

  void dispose() {
    _disposed = true;
    _timer?.cancel();
    _timer = null;
    _voiceRoomTimer?.cancel();
    _voiceRoomTimer = null;
    clearDanmaku();
    chatPanel.dispose();
  }
}
