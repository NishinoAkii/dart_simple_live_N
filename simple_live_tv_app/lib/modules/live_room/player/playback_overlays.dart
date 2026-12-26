import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/widgets/video_stats_overlay.dart';

/// 遥控器的播放/暂停键，以及暂停时按 OK 继续。处理了返回 true
bool handlePauseKey(LiveRoomController controller, LogicalKeyboardKey key) {
  var paused = controller.livePause.paused.value;
  if (key == LogicalKeyboardKey.mediaPlayPause) {
    controller.toggleLivePause();
    return true;
  }
  if (key == LogicalKeyboardKey.mediaPlay) {
    if (paused) {
      controller.resumeLive();
    }
    return true;
  }
  if (key == LogicalKeyboardKey.mediaPause) {
    if (!paused) {
      controller.pauseLive();
    }
    return true;
  }
  if (paused &&
      (key == LogicalKeyboardKey.select ||
          key == LogicalKeyboardKey.enter ||
          key == LogicalKeyboardKey.space)) {
    controller.resumeLive();
    return true;
  }
  return false;
}

/// 直播间画面上的视频信息（左上角）和暂停提示（中间）
List<Widget> playbackOverlays(LiveRoomController controller) {
  return [
    Positioned(
      left: 32.w,
      // 让开顶部的标题栏
      top: 160.w,
      child: VideoStatsOverlay(
        player: controller.player,
        address: () {
          var i = controller.currentLineIndex;
          return i >= 0 && i < controller.playUrls.length
              ? controller.playUrls[i]
              : null;
        },
      ),
    ),
    Obx(
      () => controller.livePause.paused.value
          ? Center(
              child: IgnorePointer(
                child: Container(
                  padding: AppStyle.edgeInsetsA32,
                  decoration: BoxDecoration(
                    color: Colors.black.withAlpha(140),
                    borderRadius: AppStyle.radius16,
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.pause_rounded,
                        color: Colors.white,
                        size: 96.w,
                      ),
                      AppStyle.vGap12,
                      Text(
                        "已暂停，按 OK 键继续".t,
                        style: AppStyle.textStyleWhite,
                      ),
                    ],
                  ),
                ),
              ),
            )
          : const SizedBox.shrink(),
    ),
  ];
}
