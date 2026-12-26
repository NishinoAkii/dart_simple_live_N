import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/modules/live_room/chat/chat_panel.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_notice_overlay.dart';
import 'package:simple_live_tv_app/modules/live_room/player/voice_room_view.dart';

/// 语聊房画面：盖在视频上、弹幕下面
Widget buildVoiceRoomLayer(LiveRoomController controller) =>
    VoiceRoomLayer(chat: controller.roomChat);

/// 弹幕上面的几层：左下角的 SC、礼物卡片和连麦标签，右侧的聊天栏。
/// 控制栏出来时卡片往上让开
List<Widget> buildRoomChatLayers(LiveRoomController controller) {
  return [
    Obx(
      () => AnimatedPositioned(
        left: 48.w,
        bottom: controller.showControlsState.value &&
                !controller.lockControlsState.value
            ? 180.w
            : 48.w,
        duration: const Duration(milliseconds: 200),
        child: PlayerNoticeOverlay(chat: controller.roomChat),
      ),
    ),
    Positioned(
      top: 0,
      right: 0,
      bottom: 0,
      child: ChatPanel(
        state: controller.roomChat.chatPanel,
        siteId: () => controller.site.id,
      ),
    ),
  ];
}
