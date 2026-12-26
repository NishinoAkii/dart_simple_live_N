import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart' show PlayerLog;
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/live_room_chat.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_kernel.dart';
import 'package:simple_live_tv_app/modules/live_room/player/stream_tuning.dart';
import 'package:simple_live_tv_app/modules/live_room/room_play_flow.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_playback.dart';
import 'package:simple_live_tv_app/modules/live_room/player/live_catch_up.dart';
import 'package:simple_live_tv_app/modules/history/history_record.dart';
import 'package:simple_live_tv_app/modules/live_room/room_auto_exit.dart';
import 'package:simple_live_tv_app/modules/live_room/room_watch_time.dart';
import 'package:simple_live_tv_app/services/chat_users/room_user_blocks.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';

class LiveRoomController extends PlayerController
    with
        WidgetsBindingObserver,
        RoomPlayFlow,
        LiveRoomPlayback,
        LiveCatchUp,
        RoomAutoExit {
  final Site pSite;
  final String pRoomId;
  late LiveDanmaku liveDanmaku;
  LiveRoomController({
    required this.pSite,
    required this.pRoomId,
  }) {
    rxSite = pSite.obs;
    rxRoomId = pRoomId.obs;
    liveDanmaku = site.liveSite.getDanmaku();
  }
  final FocusNode focusNode = FocusNode();
  late Rx<Site> rxSite;
  @override
  Site get site => rxSite.value;
  late Rx<String> rxRoomId;
  @override
  String get roomId => rxRoomId.value;

  var online = 0.obs;
  var followed = false.obs;

  /// 是否处于后台
  var isBackground = false;

  /// 弹幕、SC、礼物、聊天栏和榜单（见 RoomChat）
  late final LiveRoomChat roomChat = LiveRoomChat(this);

  /// 屏蔽的人：本机名单（手机上屏蔽、同步过来的）里在这个直播间生效的
  late final RoomUserBlocks userBlocks = RoomUserBlocks(
    siteId: () => site.id,
    roomId: () => roomId,
    roomLabel: () => detail.value?.userName ?? "",
  );

  var datetime = "00:00".obs;

  void initTimer() {
    Timer.periodic(const Duration(seconds: 1), (timer) {
      var now = DateTime.now();
      datetime.value =
          "${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}";
    });
  }

  /// 双击退出Flag
  bool doubleClickExit = false;

  /// 双击退出Timer
  Timer? doubleClickTimer;

  /// 观看时长
  late final _watchTime = RoomWatchTime(this);

  @override
  void onInit() {
    initTimer();
    roomChat.hideMessage = userBlocks.drops;
    roomChat.start();
    showDanmakuState.value = AppSettingsController.instance.danmuEnable.value;
    followed.value = DBService.instance.getFollowExist("${site.id}_$roomId");
    // 播出画面后断流重连的次数重新计
    ever(width, (int w) {
      if (w > 0) {
        playbackStarted();
      }
    });

    kernel.attach();
    loadData();

    // 播放处理（换线路、花屏、卡住、暂停）、追帧、定时关闭、进入后台
    WidgetsBinding.instance.addObserver(this);
    initPlaybackGuard();
    initCatchUp();
    initAutoExit();
    _watchTime.start();

    super.onInit();
  }

  void refreshRoom() {
    //messages.clear();
    resetPlaybackGuard();

    liveDanmaku.stop();
    roomChat.reset(keepChat: true);
    kernel.relays.reset();

    loadData();
  }

  /// 初始化弹幕接收事件
  void initDanmau() {
    liveDanmaku.onMessage = onWSMessage;
  }

  /// 接收到WebSocket信息
  void onWSMessage(LiveMessage msg) {
    // 屏蔽、重复过滤、弹幕、SC、礼物、聊天栏等见 RoomChat.onMessage
    roomChat.onMessage(msg);
  }

  // 读信息、取清晰度和地址见 RoomPlayFlow

  @override
  int get qualityLevel => AppSettingsController.instance.qualityLevel.value;

  @override
  void toast(String text) {
    SmartDialog.showToast(text);
  }

  @override
  void setLoading(bool loading) {
    if (loading) {
      SmartDialog.showLoading(msg: "");
    } else {
      SmartDialog.dismiss(status: SmartStatus.loading);
    }
    pageLoadding.value = loading;
  }

  @override
  void onRoomLoaded(LiveRoomDetail room) {
    roomChat.onRoomLoaded(room);
    addHistory();
    online.value = room.online;
    if (room.isRecord) {
      SmartDialog.showToast("主播没开播，正在放轮播录像".t);
    }

    initDanmau();
    liveDanmaku.start(room.danmakuData);
  }

  @override
  void changePlayLine(int index) {
    currentLineIndex = index;
    //重置错误次数
    mediaErrorRetryCount = 0;
    setPlayer();
  }

  /// 播放内核：本机中转，出问题时换用 ExoPlayer（见 PlayKernel）
  late final PlayKernel kernel = PlayKernel(
    player: () => player,
    onError: mediaError,
    onEnded: mediaEnd,
    onVideoSize: (w, h) {
      width.value = w;
      height.value = h;
    },
    toast: toast,
    reopen: () {
      if (!recovering && liveStatus.value && !livePause.paused.value) {
        setPlayer();
      }
    },
  );

  /// 这次打开是断流后重新取了地址（Kick 中转按它算连着几次重连）
  bool _openReconnect = false;

  /// 交给 mpv 的地址：B 站的 HLS 线路、Kick 换成本机中转的地址
  @override
  Future<String> prepareAddress(String url) async => kernel.relayAddress(
        await super.prepareAddress(url),
        siteId: site.id,
        headers: playHeaders,
        reconnect: _openReconnect,
      );

  /// HLS 与 FLV 用不同的网络参数
  @override
  Future<void> tunePlayer(String target) =>
      StreamTuning.apply(player, [target]);

  @override
  void playlistOpening(String target) => kernel.mediaKitOpened(target);

  @override
  bool get otherKernelActive => kernel.usingExo.value;

  @override
  Future<void> pauseOtherKernel() => kernel.pause();

  @override
  Future<void> resumeOtherKernel() => kernel.resume();

  /// mpv 日志：花屏处理之外，也看要不要换用 ExoPlayer
  @override
  void onPlayerLog(PlayerLog event) {
    super.onPlayerLog(event);
    kernel.onPlayerLog(event);
  }

  @override
  void onProgressStalled(Duration stalled) {
    super.onProgressStalled(stalled);
    kernel.onStalled();
  }

  @override
  void onPictureGiveUp() {
    super.onPictureGiveUp();
    kernel.onPictureGiveUp();
  }

  void setPlayer() async {
    // 没有这条线路（还没取到地址）：不播
    if (currentLineIndex < 0 || currentLineIndex >= playUrls.length) {
      return;
    }
    var url = playUrls[currentLineIndex];
    var generation = roomGeneration;
    // 断流重连时打开的（重连一结束就清掉，先记下）
    var reconnect = recovering;
    // 这次运行换用了 ExoPlayer（或选了它）：交给它播
    if (await kernel.openExo(
      playAddress(url),
      siteId: site.id,
      headers: playHeaders,
      reconnect: reconnect,
      stale: () => isClosed || generation != roomGeneration,
    )) {
      currentLineInfo.value = "线路{p}".tf({"p": currentLineIndex + 1});
      errorMsg.value = "";
      return;
    }
    // 几条线路作为播放列表打开，打不开的一条直接换下一条（见 LiveRoomPlayback）
    _openReconnect = reconnect;
    try {
      await openPlaylist(startIndex: currentLineIndex);
    } finally {
      _openReconnect = false;
    }
  }

  @override
  void mediaEnd() async {
    // 还没有地址（换了直播间）、暂停中：不用重连
    if (playUrls.isEmpty || livePause.paused.value) {
      return;
    }
    Log.d("播放结束");
    // 断开了：重新读取地址再播（有的平台地址只能用一次），从上次播起来的线路开始；
    // 已下播或几次都没成功时显示未开播
    recoverPlayback(() => liveStatus.value = false);
  }

  /// 兼容旧的重试计数，换线路时清零
  int mediaErrorRetryCount = 0;
  @override
  void mediaError(String error) async {
    if (playUrls.isEmpty) {
      return;
    }
    Log.d("播放失败：$error");
    // 还没播起来就打不开：直接换下一条线路
    if (tryNextLine(error)) {
      return;
    }
    // 播起来以后断的、线路都打不开：重新读取地址再播，几次都没成功时提示播放失败
    recoverPlayback(() {
      errorMsg.value = "播放失败".t;
      SmartDialog.showToast("播放失败：{error}".tf({"error": error}));
    });
  }

  /// 添加历史记录
  void addHistory() {
    if (detail.value == null) {
      return;
    }
    var id = "${site.id}_$roomId";
    // 封面、标题、分区也存下（同手机）
    var history = historyFromRoom(
      old: DBService.instance.getHistory(id),
      siteId: site.id,
      roomId: roomId,
      room: detail.value!,
    );

    DBService.instance.addOrUpdateHistory(history);
  }

  /// 关注用户
  void followUser() {
    if (detail.value == null) {
      return;
    }
    var id = "${site.id}_$roomId";
    DBService.instance.addFollow(
      FollowUser(
        id: id,
        roomId: roomId,
        siteId: site.id,
        userName: detail.value?.userName ?? "",
        face: detail.value?.userAvatar ?? "",
        addTime: DateTime.now(),
      ),
    );
    followed.value = true;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
    SmartDialog.showToast("已关注".t);
  }

  /// 取消关注用户
  void removeFollowUser() async {
    if (detail.value == null) {
      return;
    }
    // if (!await Utils.showAlertDialog("确定要取消关注该用户吗？", title: "取消关注")) {
    //   return;
    // }

    var id = "${site.id}_$roomId";
    DBService.instance.deleteFollow(id);
    followed.value = false;
    EventBus.instance.emit(Constant.kUpdateFollow, id);
    SmartDialog.showToast("已取消关注".t);
  }

  void resetRoom(Site site, String roomId) async {
    if (this.site == site && this.roomId == roomId) {
      return;
    }

    // 上一个直播间没读完的结果作废，信息、清晰度、线路和名字清掉
    beginRoom();
    resetPlaybackGuard();
    // 停播放器、读新信息时不显示未开播
    pageLoadding.value = true;
    rxSite.value = site;
    rxRoomId.value = roomId;

    // 清除全部消息
    liveDanmaku.stop();

    danmakuController?.clear();
    roomChat.reset();
    userBlocks.leaveRoom();

    // 重新设置LiveDanmaku
    liveDanmaku = site.liveSite.getDanmaku();

    // 停止播放
    await kernel.leaveRoom();
    await player.stop();

    // 刷新信息
    loadData();
  }

  void nextChannel() {
    //读取正在直播的频道
    var liveChannels = FollowUserService.instance.livingList;
    if (liveChannels.isEmpty) {
      SmartDialog.showToast("没有正在直播的频道".t);
      return;
    }
    var index = liveChannels
        .indexWhere((element) => element.id == "${site.id}_$roomId");
    // if (index == -1) {
    //   //当前频道不在列表中

    //   return;
    // }
    index += 1;
    if (index >= liveChannels.length) {
      index = 0;
    }
    var nextChannel = liveChannels[index];

    resetRoom(Sites.allSites[nextChannel.siteId]!, nextChannel.roomId);
  }

  void prevChannel() {
    //读取正在直播的频道
    var liveChannels = FollowUserService.instance.livingList;
    if (liveChannels.isEmpty) {
      SmartDialog.showToast("没有正在直播的频道".t);
      return;
    }
    var index = liveChannels
        .indexWhere((element) => element.id == "${site.id}_$roomId");
    // if (index == -1) {
    //   //当前频道不在列表中

    //   return;
    // }
    index -= 1;
    if (index < 0) {
      index = liveChannels.length - 1;
    }
    var nextChannel = liveChannels[index];

    resetRoom(Sites.allSites[nextChannel.siteId]!, nextChannel.roomId);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    // 进入后台自动暂停，回来时回到最新画面
    onLifecycleForPause(state);

    if (state == AppLifecycleState.paused) {
      Log.d("进入后台");
      //进入后台，关闭弹幕
      danmakuController?.clear();
      isBackground = true;
    } else
    //返回前台
    if (state == AppLifecycleState.resumed) {
      Log.d("返回前台");
      isBackground = false;
    }
  }

  @override
  void onClose() {
    liveDanmaku.stop();
    WidgetsBinding.instance.removeObserver(this);
    disposePlaybackGuard();
    disposeCatchUp();
    disposeAutoExit();
    roomChat.dispose();
    unawaited(kernel.dispose());
    _watchTime.dispose();

    danmakuController = null;
    super.onClose();
  }
}
