import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/room_chat.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';

/// 直播间控制器里的 [RoomChat]：接上控制器的平台、房间号、播放状态和弹幕组件。
///
/// 另外管着直播间、平台单独设置：读到直播间信息时换成它的设置，离开时换回全局；
/// 弹幕大小、速度这些变了（菜单里调的，或换成单独设置）时更新弹幕组件
class LiveRoomChat extends RoomChat {
  LiveRoomChat(LiveRoomController c)
      : controller = c,
        super(
          siteId: () => c.site.id,
          roomId: () => c.roomId,
          liveSite: () => c.site.liveSite,
          detail: () => c.detail.value,
          playing: () => c.liveStatus.value && !c.isBackground && !c.isClosed,
          background: () => c.isBackground,
          showDanmaku: (item) => c.addDanmaku([item]),
          onOnline: (count) => c.online.value = count,
        );

  final LiveRoomController controller;
  final List<Worker> _workers = [];

  /// 现在用着的直播间设置上下文（读到直播间信息以后才有）
  RoomContext? _context;

  DanmakuSettings get settings => DanmakuSettings.instance;
  AppSettingsController get app => AppSettingsController.instance;

  @override
  void start() {
    super.start();
    var s = settings;
    for (var worker in _workers) {
      worker.dispose();
    }
    _workers
      ..clear()
      ..add(everAll(
        [
          app.danmuSize,
          app.danmuSpeed,
          app.danmuArea,
          app.danmuOpacity,
          s.danmuFontWeight,
        ],
        (_) => applyDanmakuOption(),
      ))
      // 弹幕开关跟着设置（换成单独设置时也跟着换）
      ..add(ever<bool>(app.danmuEnable, (on) {
        controller.showDanmakuState.value = on;
        if (!on) {
          clearDanmaku();
          controller.danmakuController?.clear();
        }
      }))
      ..add(ever<bool>(s.playerShowSuperChat, (on) {
        if (!on) removeNotices(gifts: false);
      }))
      ..add(ever<bool>(s.danmuGiftFly, (on) {
        if (!on) removeNotices(gifts: true);
      }));
  }

  /// 弹幕组件换成现在的大小、速度、区域、不透明度、粗细
  void applyDanmakuOption() {
    var option = controller.danmakuController?.option;
    if (option == null) {
      return;
    }
    var fontSize = app.danmuSize.value.w;
    var duration = app.danmuSpeed.value.toInt();
    var area = app.danmuArea.value;
    var opacity = app.danmuOpacity.value;
    var fontWeight = settings.danmakuFontWeight;
    if (option.fontSize == fontSize &&
        option.duration == duration &&
        option.area == area &&
        option.opacity == opacity &&
        option.fontWeight == fontWeight) {
      return;
    }
    controller.updateDanmuOption(
      option.copyWith(
        fontSize: fontSize,
        duration: duration,
        area: area,
        opacity: opacity,
        fontWeight: fontWeight,
      ),
    );
  }

  @override
  void onRoomLoaded(LiveRoomDetail room) {
    var site = controller.site;
    var context = RoomContext(
      id: "live:${site.id}_${controller.roomId}",
      siteId: site.id,
      siteName: site.name,
      roomId: controller.roomId,
      roomLabel: room.userName,
    );
    if (_context != null && _context!.id != context.id) {
      settings.leaveRoomContext(_context!.id);
    }
    _context = context;
    settings.enterRoomContext(context);
    applyDanmakuOption();
    // 弹幕连接的状态写进聊天栏
    var danmaku = controller.liveDanmaku;
    danmaku.onReady = () => chatPanel.addSys("弹幕服务器已连上".t);
    danmaku.onClose = (msg) => chatPanel.addSys(msg);
    chatPanel.addSys("正在连接弹幕服务器".t);
    super.onRoomLoaded(room);
  }

  @override
  void reset({bool keepChat = false}) {
    super.reset(keepChat: keepChat);
    // 换了直播间：读到新直播间的信息之前用全局设置
    if (!keepChat && _context != null) {
      settings.leaveRoomContext(_context!.id);
      _context = null;
    }
  }

  @override
  void dispose() {
    for (var worker in _workers) {
      worker.dispose();
    }
    _workers.clear();
    if (_context != null) {
      settings.leaveRoomContext(_context!.id);
      _context = null;
    }
    super.dispose();
  }
}
