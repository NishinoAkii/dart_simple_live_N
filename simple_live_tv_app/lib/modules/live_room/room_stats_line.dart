import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';

/// 控制栏顶部的直播间数据：热度（平台推送的在线人数），以及在线人数、贵宾数、
/// 多少人看过、点赞数（平台给了才显示，同手机版 room_stats_line.dart）
class RoomStatsLine extends StatelessWidget {
  final LiveRoomController controller;
  const RoomStatsLine({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      var online = controller.online.value;
      var stats = controller.roomChat.roomStats.value;
      var items = [
        if (online > 0) _item(Remix.fire_line, online),
        if (stats.viewers case var n?) _item(Remix.user_line, n),
        if (stats.nobles case var n?) _item(Remix.vip_crown_line, n),
        if (stats.watched case var n?) _item(Remix.eye_line, n),
        if (stats.likes case var n?) _item(Remix.thumb_up_line, n),
      ];
      if (items.isEmpty) {
        return const SizedBox.shrink();
      }
      return Padding(
        padding: EdgeInsets.only(top: 8.w, right: 32.w),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < items.length; i++) ...[
              if (i > 0) SizedBox(width: 24.w),
              items[i],
            ],
          ],
        ),
      );
    });
  }

  Widget _item(IconData icon, int count) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 32.w, color: Colors.white70),
        SizedBox(width: 6.w),
        Text(
          Utils.onlineToString(count),
          style: TextStyle(fontSize: 28.w, color: Colors.white70),
        ),
      ],
    );
  }
}
