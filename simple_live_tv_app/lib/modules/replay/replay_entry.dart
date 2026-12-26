import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/modules/replay/replay_list_page.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 只有 Kick 的回放
const String kReplaySiteId = Constant.kKick;

/// 这个平台能看回放（目前只有 Kick）
bool siteHasReplay(Site site) =>
    site.id == kReplaySiteId && site.liveSite is LiveReplaySite;

/// 打开频道的回放列表
Future<void> openReplayList({
  required Site site,
  required String roomId,
  String userName = "",
}) async {
  if (!siteHasReplay(site)) {
    return;
  }
  await Get.to(
    () => ReplayListPage(site: site, roomId: roomId, userName: userName),
  );
}

/// 直播间菜单里的“直播回放”：先暂停直播，回来时接着播（回到最新画面）
List<Widget> replayMenuItems(LiveRoomController controller) {
  if (!siteHasReplay(controller.site)) {
    return const [];
  }
  var node = AppFocusNode();
  return [
    AppStyle.vGap24,
    HighlightListTile(
      focusNode: node,
      title: "直播回放".t,
      subtitle: "看这个频道的直播回放和精彩片段".t,
      onTap: () {
        Get.back();
        _openFromRoom(controller);
      },
    ),
  ];
}

Future<void> _openFromRoom(LiveRoomController controller) async {
  var wasPaused = controller.livePause.paused.value;
  if (!wasPaused) {
    await controller.pauseLive();
  }
  await openReplayList(
    site: controller.site,
    roomId: controller.roomId,
    userName: controller.detail.value?.userName ?? "",
  );
  if (controller.isClosed) {
    return;
  }
  // 播放页退出时关了屏幕常亮
  WakelockPlus.enable();
  if (!wasPaused && controller.livePause.paused.value) {
    controller.resumeLive();
  }
}
