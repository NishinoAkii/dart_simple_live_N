import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/room_danmaku_menu.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/player/playback_menu.dart';
import 'package:simple_live_tv_app/modules/live_room/player/room_chat_layers.dart';
import 'package:simple_live_tv_app/modules/live_room/room_stats_line.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/card/anchor_card.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';
import 'package:simple_live_tv_app/widgets/status/app_empty_widget.dart';

Widget playerControls(VideoState videoState, LiveRoomController controller) {
  return buildControls(videoState, controller);
}

Widget buildControls(VideoState videoState, LiveRoomController controller) {
  return Stack(
    children: [
      Container(),
      buildVoiceRoomLayer(controller),
      buildDanmuView(videoState, controller),
      ...buildRoomChatLayers(controller),
      // 点击播放器打开设置
      Positioned.fill(
        child: GestureDetector(onTap: () => showPlayerSettings(controller)),
      ),
      Center(
        child: // 中间
            StreamBuilder(
          stream: videoState.widget.controller.player.stream.buffering,
          initialData: videoState.widget.controller.player.state.buffering,
          builder: (_, s) => Visibility(
            visible: s.data ?? false,
            child: SizedBox(
              width: 64.w,
              height: 64.w,
              child: CircularProgressIndicator(
                strokeWidth: 8.w,
                color: Colors.white,
              ),
            ),
          ),
        ),
      ),

      // 顶部
      Obx(
        () => AnimatedPositioned(
          left: 0,
          right: 0,
          top: (controller.showControlsState.value &&
                  !controller.lockControlsState.value)
              ? 0
              : -200.w,
          duration: const Duration(milliseconds: 200),
          child: Container(
            padding: EdgeInsets.only(
              left: 32.w,
              right: 32.w,
              top: 24.w,
              bottom: 24.w,
            ),
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.bottomCenter,
                end: Alignment.topCenter,
                colors: [Colors.transparent, Colors.black87],
              ),
            ),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        controller.detail.value?.title ?? '正在读取直播信息…'.t,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppStyle.textStyleWhite,
                      ),
                      Text(
                        "${controller.detail.value?.userName} · ${controller.followed.value ? "已关注".t : "未关注".t}",
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppStyle.textStyleWhite.copyWith(fontSize: 24.w),
                      ),
                    ],
                  ),
                ),
                RoomStatsLine(controller: controller),
                Obx(
                  () => Text(
                    controller.datetime.value,
                    style: AppStyle.titleStyleWhite,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
      // 底部
      Obx(
        () => AnimatedPositioned(
          left: 0,
          right: 0,
          bottom: (controller.showControlsState.value &&
                  !controller.lockControlsState.value)
              ? 0
              : -300.w,
          duration: const Duration(milliseconds: 200),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black87],
              ),
            ),
            padding: EdgeInsets.only(
              left: 32.w,
              right: 32.w,
              bottom: 24.w,
              top: 24.w,
            ),
            child: Column(
              children: [
                Row(
                  children: [
                    //清晰度
                    Obx(
                      () => Text(
                        "清晰度：{quality}".tf({
                          "quality":
                              qualityName(controller.currentQualityInfo.value),
                        }),
                        style: AppStyle.textStyleWhite,
                      ),
                    ),
                    //线路
                    AppStyle.hGap32,
                    Obx(
                      () => Text(
                        "线路：{line}".tf({"line": controller.currentLineInfo.value}),
                        style: AppStyle.textStyleWhite,
                      ),
                    ),
                    //弹幕开关
                    AppStyle.hGap32,
                    Obx(
                      () => Text(
                        "弹幕：{state}".tf({
                          "state": controller.showDanmakuState.value
                              ? "开".t
                              : "关".t,
                        }),
                        style: AppStyle.textStyleWhite,
                      ),
                    ),
                    //分辨率
                    AppStyle.hGap32,
                    Obx(
                      () => Text(
                        "分辨率：{width}x{height}".tf({
                          "width": controller.width.value,
                          "height": controller.height.value,
                        }),
                        style: AppStyle.textStyleWhite,
                      ),
                    ),
                  ],
                ),
                AppStyle.vGap12,
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    Icon(
                      Icons.arrow_circle_up_rounded,
                      color: Colors.white,
                      size: 40.w,
                    ),
                    AppStyle.hGap16,
                    Text("上一频道".t, style: AppStyle.textStyleWhite),
                    AppStyle.hGap32,
                    Icon(
                      Icons.arrow_circle_down_rounded,
                      color: Colors.white,
                      size: 40.w,
                    ),
                    AppStyle.hGap16,
                    Text("下一频道".t, style: AppStyle.textStyleWhite),
                    AppStyle.hGap32,
                    Icon(
                      Icons.arrow_circle_left_outlined,
                      color: Colors.white,
                      size: 40.w,
                    ),
                    AppStyle.hGap16,
                    Text("关注列表".t, style: AppStyle.textStyleWhite),
                    AppStyle.hGap32,
                    Icon(
                      Icons.arrow_circle_right_outlined,
                      color: Colors.white,
                      size: 40.w,
                    ),
                    AppStyle.hGap16,
                    Icon(Icons.menu, color: Colors.white, size: 44.w),
                    AppStyle.hGap16,
                    Text("设置".t, style: AppStyle.textStyleWhite),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    ],
  );
}

Widget buildDanmuView(VideoState videoState, LiveRoomController controller) {
  var padding = MediaQuery.of(videoState.context).padding;
  controller.danmakuView ??= DanmakuScreen(
    key: controller.globalDanmuKey,
    createdController: controller.initDanmakuController,
    option: DanmakuOption(
      fontSize: AppSettingsController.instance.danmuSize.value.w,
      area: AppSettingsController.instance.danmuArea.value,
      duration: AppSettingsController.instance.danmuSpeed.value.toInt(),
      opacity: AppSettingsController.instance.danmuOpacity.value,
      fontWeight: DanmakuSettings.instance.danmakuFontWeight,
    ),
  );
  return Positioned.fill(
    top: padding.top,
    bottom: padding.bottom,
    child: Obx(
      () => Offstage(
        offstage: !controller.showDanmakuState.value,
        child: Padding(
          // 电视始终全屏（fullScreenState 不会变成 true）；边距按手机的数值放大一倍
          padding: EdgeInsets.only(
            top: (AppSettingsController.instance.danmuTopMargin.value * 2).w,
            bottom:
                (AppSettingsController.instance.danmuBottomMargin.value * 2).w,
          ),
          child: controller.danmakuView!,
        ),
      ),
    ),
  );
}

// void showLinesInfo(LiveRoomController controller) {
//   Utils.showRightDialog(
//     title: "线路",
//     useSystem: true,
//     child: ListView.builder(
//       padding: EdgeInsets.zero,
//       itemCount: controller.playUrls.length,
//       itemBuilder: (_, i) {
//         return ListTile(
//           selected: controller.currentLineIndex == i,
//           title: Text.rich(
//             TextSpan(
//               text: "线路${i + 1}",
//               children: [
//                 WidgetSpan(
//                     child: Container(
//                   decoration: BoxDecoration(
//                     borderRadius: AppStyle.radius4,
//                     border: Border.all(
//                       color: Colors.grey,
//                     ),
//                   ),
//                   padding: AppStyle.edgeInsetsH4,
//                   margin: AppStyle.edgeInsetsL8,
//                   child: Text(
//                     controller.playUrls[i].contains(".flv") ? "FLV" : "HLS",
//                     style: const TextStyle(
//                       fontSize: 12,
//                     ),
//                   ),
//                 )),
//               ],
//             ),
//             style: const TextStyle(fontSize: 14),
//           ),
//           minLeadingWidth: 16,
//           onTap: () {
//             Utils.hideRightDialog();
//             //controller.currentLineIndex = i;
//             //controller.setPlayer();
//             controller.changePlayLine(i);
//           },
//         );
//       },
//     ),
//   );
// }

// void showQualitesInfo(LiveRoomController controller) {
//   Utils.showRightDialog(
//     title: "清晰度",
//     useSystem: true,
//     child: ListView.builder(
//       padding: EdgeInsets.zero,
//       itemCount: controller.qualites.length,
//       itemBuilder: (_, i) {
//         var item = controller.qualites[i];
//         return ListTile(
//           selected: controller.currentQuality == i,
//           title: Text(
//             item.quality,
//             style: const TextStyle(fontSize: 14),
//           ),
//           minLeadingWidth: 16,
//           onTap: () {
//             Utils.hideRightDialog();
//             controller.currentQuality = i;
//             controller.getPlayUrl();
//           },
//         );
//       },
//     ),
//   );
// }

void showPlayerSettings(LiveRoomController controller) {
  // 移除焦点
  controller.focusNode.unfocus();

  var followFocusNode = AppFocusNode()..isFoucsed.value = true;
  var qualityFoucsNode = AppFocusNode();
  var lineFoucsNode = AppFocusNode();
  var scaleFoucsNode = AppFocusNode();
  var danmakuFoucsNode = AppFocusNode();
  var danmakuSizeFoucsNode = AppFocusNode();
  var danmakuSpeedFoucsNode = AppFocusNode();
  var danmakuAreaFoucsNode = AppFocusNode();
  var danmakuOpacityFoucsNode = AppFocusNode();
  Utils.showSystemRightDialog(
    width: 800.w,
    child: Column(
      children: [
        AppStyle.vGap24,
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            AppStyle.hGap48,
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.arrow_back,
              text: "返回".t,
              onTap: () {
                //Utils.hideRightDialog();
                Get.back();
              },
            ),
            AppStyle.hGap32,
            Text(
              "设置".t,
              style: AppStyle.titleStyleWhite.copyWith(
                fontSize: 36.w,
                fontWeight: FontWeight.bold,
              ),
            ),
            AppStyle.hGap24,
            const Spacer(),
          ],
        ),
        Expanded(
          child: ListView(
            padding: AppStyle.edgeInsetsA48,
            children: [
              Obx(
                () => SettingsItemWidget(
                  foucsNode: followFocusNode,
                  autofocus: followFocusNode.isFoucsed.value,
                  title: "关注用户".t,
                  items: {false: "否".t, true: "是".t},
                  value: controller.followed.value,
                  onChanged: (e) {
                    if (e) {
                      controller.followUser();
                    } else {
                      controller.removeFollowUser();
                    }
                  },
                ),
              ),
              RoomMenuItems(controller, RoomMenuSection.quick),

              Divider(color: Colors.grey.withAlpha(50), height: 36.w),
              AppStyle.vGap24,
              Padding(
                padding: AppStyle.edgeInsetsH20,
                child: Text(
                  "清晰度与线路".t,
                  style: AppStyle.textStyleWhite.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              AppStyle.vGap24,

              // 清晰度切换
              Obx(
                () => SettingsItemWidget(
                  title: "清晰度".t,
                  foucsNode: qualityFoucsNode,
                  autofocus: qualityFoucsNode.isFoucsed.value,
                  items: controller.qualites
                      .asMap()
                      .map((i, e) => MapEntry(i, qualityName(e.quality)))
                      .cast<int, String>(),
                  value: controller.currentQuality,
                  onChanged: (e) {
                    Get.back();
                    // 地址取到后清晰度的名字和线路一起换（换成了记下来，“记住上次”用）
                    controller.switchQualityManually(e);
                  },
                ),
              ),

              AppStyle.vGap32,
              // 线路切换
              Obx(
                () => SettingsItemWidget(
                  title: "线路".t,
                  foucsNode: lineFoucsNode,
                  autofocus: lineFoucsNode.isFoucsed.value,
                  items: controller.playUrls
                      .asMap()
                      .map((i, e) => MapEntry(i, "线路{p}".tf({"p": i + 1})))
                      .cast<int, String>(),
                  value: controller.currentLineIndex,
                  onChanged: (e) {
                    Get.back();
                    controller.selectLine(e);
                  },
                ),
              ),
              Divider(color: Colors.grey.withAlpha(50), height: 36.w),
              Padding(
                padding: AppStyle.edgeInsetsH20,
                child: Text(
                  "播放器".t,
                  style: AppStyle.textStyleWhite.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: scaleFoucsNode,
                  autofocus: scaleFoucsNode.isFoucsed.value,
                  title: "画面比例".t,
                  items: {0: "适应".t, 1: "拉伸".t, 2: "铺满".t, 3: "16:9", 4: "4:3"},
                  value: AppSettingsController.instance.scaleMode.value,
                  onChanged: (e) {
                    AppSettingsController.instance.setScaleMode(e);
                    controller.updateScaleMode();
                  },
                ),
              ),
              // 暂停、刷新、音量增强、视频信息、追帧、硬件解码、定时关闭
              ...playbackMenuItems(controller),
              Divider(color: Colors.grey.withAlpha(50), height: 36.w),
              Padding(
                padding: AppStyle.edgeInsetsH20,
                child: Text(
                  "弹幕".t,
                  style: AppStyle.textStyleWhite.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              AppStyle.vGap24,
              RoomMenuItems(controller, RoomMenuSection.specific),
              Obx(
                () => SettingsItemWidget(
                  foucsNode: danmakuFoucsNode,
                  autofocus: danmakuFoucsNode.isFoucsed.value,
                  title: "弹幕开关".t,
                  items: {0: "关".t, 1: "开".t},
                  value: controller.showDanmakuState.value ? 1 : 0,
                  onChanged: (e) {
                    controller.showDanmakuState.value = e == 1;
                    DanmakuSettings.instance.setDanmuEnable(e == 1);
                  },
                ),
              ),
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: danmakuSizeFoucsNode,
                  autofocus: danmakuSizeFoucsNode.isFoucsed.value,
                  title: "弹幕大小".t,
                  items: {
                    24.0: "24",
                    32.0: "32",
                    40.0: "40",
                    48.0: "48",
                    56.0: "56",
                    64.0: "64",
                    72.0: "72",
                  },
                  value: AppSettingsController.instance.danmuSize.value,
                  onChanged: (e) {
                    DanmakuSettings.instance.setDanmuSize(e);
                    controller.updateDanmuOption(
                      controller.danmakuController?.option.copyWith(
                        fontSize: (e as double).w,
                      ),
                    );
                  },
                ),
              ),
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: danmakuSpeedFoucsNode,
                  autofocus: danmakuSpeedFoucsNode.isFoucsed.value,
                  title: "弹幕速度".t,
                  items: {
                    18.0: "很慢".t,
                    14.0: "较慢".t,
                    12.0: "慢".t,
                    10.0: "正常".t,
                    8.0: "快".t,
                    6.0: "较快".t,
                    4.0: "很快".t,
                  },
                  value: AppSettingsController.instance.danmuSpeed.value,
                  onChanged: (e) {
                    DanmakuSettings.instance.setDanmuSpeed(e);
                    controller.updateDanmuOption(
                      controller.danmakuController?.option.copyWith(
                        duration: (e as double).toInt(),
                      ),
                    );
                  },
                ),
              ),

              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: danmakuAreaFoucsNode,
                  autofocus: danmakuAreaFoucsNode.isFoucsed.value,
                  title: "显示区域".t,
                  items: {0.25: "1/4", 0.5: "1/2", 0.75: "3/4", 1.0: "全屏".t},
                  value: AppSettingsController.instance.danmuArea.value,
                  onChanged: (e) {
                    DanmakuSettings.instance.setDanmuArea(e);
                    controller.updateDanmuOption(
                      controller.danmakuController?.option.copyWith(
                        area: e as double,
                      ),
                    );
                  },
                ),
              ),
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: danmakuOpacityFoucsNode,
                  autofocus: danmakuOpacityFoucsNode.isFoucsed.value,
                  title: "不透明度".t,
                  items: {
                    0.1: "10%",
                    0.2: "20%",
                    0.3: "30%",
                    0.4: "40%",
                    0.5: "50%",
                    0.6: "60%",
                    0.7: "70%",
                    0.8: "80%",
                    0.9: "90%",
                    1.0: "100%",
                  },
                  value: AppSettingsController.instance.danmuOpacity.value,
                  onChanged: (e) {
                    DanmakuSettings.instance.setDanmuOpacity(e);
                    controller.updateDanmuOption(
                      controller.danmakuController?.option.copyWith(
                        opacity: e as double,
                      ),
                    );
                  },
                ),
              ),
              RoomMenuItems(controller, RoomMenuSection.more),
            ],
          ),
        ),
      ],
    ),
  ).then((value) {
    // 还原焦点
    controller.focusNode.requestFocus();
  });
}

void showFollowUser(LiveRoomController controller) {
  var currentIndex = 0;
  if (controller.followed.value) {
    currentIndex = FollowUserService.instance.livingList.indexWhere(
      (e) =>
          e.id ==
          "${controller.rxSite.value.id}_${controller.detail.value?.roomId}",
    );
    if (currentIndex == -1) {
      currentIndex = 0;
    }
  }

  Utils.showSystemRightDialog(
    width: 800.w,
    child: Column(
      children: [
        AppStyle.vGap24,
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            AppStyle.hGap48,
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.arrow_back,
              text: "返回".t,
              autofocus: currentIndex == 0 &&
                  FollowUserService.instance.livingList.isEmpty,
              onTap: () {
                // Utils.hideRightDialog();
                Get.back();
              },
            ),
            AppStyle.hGap32,
            Text(
              "我的关注".t,
              style: AppStyle.titleStyleWhite.copyWith(
                fontSize: 36.w,
                fontWeight: FontWeight.bold,
              ),
            ),
            AppStyle.hGap24,
            const Spacer(),
          ],
        ),
        Expanded(
          child: Stack(
            children: [
              Obx(
                () => ListView.separated(
                  itemCount: FollowUserService.instance.livingList.length,
                  separatorBuilder: (context, index) => AppStyle.vGap32,
                  padding: AppStyle.edgeInsetsA40.copyWith(
                    left: 48.w,
                    right: 48.w,
                  ),
                  itemBuilder: (_, i) {
                    var item = FollowUserService.instance.livingList[i];
                    var site = Sites.allSites[item.siteId]!;
                    return AnchorCard(
                      face: item.face,
                      name: item.userName,
                      siteId: item.siteId,
                      liveStatus: item.liveStatus.value,
                      roomId: item.roomId,
                      autofocus: i == currentIndex,
                      onTap: () {
                        controller.resetRoom(site, item.roomId);
                        Get.back();
                      },
                    );
                  },
                ),
              ),
              Obx(
                () => Visibility(
                  visible: FollowUserService.instance.list.isEmpty,
                  child: AppEmptyWidget(text: "关注列表为空，快去关注一些主播吧".t),
                ),
              ),
            ],
          ),
        ),
      ],
    ),
  ).then((value) {
    // 还原焦点
    controller.focusNode.requestFocus();
  });
}
