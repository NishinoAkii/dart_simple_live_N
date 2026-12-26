import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/app/volume_boost.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/room_auto_exit.dart';
import 'package:simple_live_tv_app/modules/replay/replay_entry.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 直播间右侧设置菜单“播放器”一栏里的播放选项：暂停、刷新、音量增强、视频信息、
/// 追帧加速、这次观看的硬件解码、定时关闭
List<Widget> playbackMenuItems(LiveRoomController controller) {
  var settings = PlaybackSettings.instance;
  var pauseNode = AppFocusNode();
  var refreshNode = AppFocusNode();
  var boostNode = AppFocusNode();
  var statsNode = AppFocusNode();
  var catchUpNode = AppFocusNode();
  var decodeNode = AppFocusNode();
  var exitNode = AppFocusNode();
  const onOff = {false: "关", true: "开"};
  return [
    AppStyle.vGap24,
    Obx(
      () => HighlightListTile(
        focusNode: pauseNode,
        title: controller.livePause.paused.value ? "继续播放".t : "暂停".t,
        subtitle: controller.livePause.paused.value
            ? "回到最新画面".t
            : "暂停时断流不重连，继续时回到最新画面".t,
        onTap: () {
          Get.back();
          controller.toggleLivePause();
        },
      ),
    ),
    AppStyle.vGap24,
    HighlightListTile(
      focusNode: refreshNode,
      title: "刷新".t,
      subtitle: "重新读取直播间和播放地址".t,
      onTap: () {
        Get.back();
        controller.refreshRoom();
      },
    ),
    // 直播回放（只有 Kick）
    ...replayMenuItems(controller),
    AppStyle.vGap24,
    Obx(
      () => SettingsItemWidget(
        foucsNode: boostNode,
        title: "音量增强".t,
        items: {
          for (var e in VolumeBoost.options) e: e == 100 ? "关".t : "$e%",
        },
        value: VolumeBoost.gain,
        onChanged: (e) {
          settings.setVolumeBoost(e);
          VolumeBoost.apply(controller.player);
        },
      ),
    ),
    AppStyle.vGap24,
    Obx(
      () => SettingsItemWidget(
        foucsNode: statsNode,
        title: "视频信息".t,
        items: onOff.map((k, v) => MapEntry(k, v.t)),
        value: settings.playerVideoStats.value,
        onChanged: (e) => settings.setPlayerVideoStats(e),
      ),
    ),
    AppStyle.vGap24,
    Obx(
      () => SettingsItemWidget(
        foucsNode: catchUpNode,
        title: "追帧加速".t,
        items: onOff.map((k, v) => MapEntry(k, v.t)),
        value: settings.liveCatchUp.value,
        onChanged: (e) => settings.setLiveCatchUp(e),
      ),
    ),
    // 只改这次观看；花屏一直不好时也会自动关掉
    if (controller.canToggleDecoder) ...[
      AppStyle.vGap24,
      Obx(
        () => SettingsItemWidget(
          foucsNode: decodeNode,
          title: "硬件解码".t,
          subtitle: "只对这次观看有效，画面花屏时可以关掉试试".t,
          items: onOff.map((k, v) => MapEntry(k, v.t)),
          value: !controller.softwareDecode.value,
          onChanged: (e) => controller.setSoftwareDecode(!(e as bool)),
        ),
      ),
    ],
    AppStyle.vGap24,
    Obx(
      () => SettingsItemWidget(
        foucsNode: exitNode,
        title: "定时关闭".t,
        subtitle: controller.autoExitEnable.value
            ? "{time} 后关闭".tf({"time": controller.autoExitLeftText})
            : null,
        items: RoomAutoExit.autoExitItems(
          controller.autoExitEnable.value ? controller.autoExitMinutes.value : 0,
        ),
        value: controller.autoExitEnable.value
            ? controller.autoExitMinutes.value
            : 0,
        onChanged: (e) => controller.setRoomAutoExit(e),
      ),
    ),
  ];
}
