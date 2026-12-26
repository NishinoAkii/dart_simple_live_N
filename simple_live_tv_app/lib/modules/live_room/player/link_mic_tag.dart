import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 视频左下角的连麦、PK 标签（手机版 player/link_mic_tag.dart 的电视版）。
///
/// 有人连麦时一直显示，和 SC、礼物卡片一个样式；遥控器“收起”后隐藏，
/// 连麦的人变了会再出来。有人排队时显示排队人数
class LinkMicTag extends StatelessWidget {
  /// 连麦状态和是否被收起
  final Rx<LiveLinkMicState> state;
  final RxBool hidden;

  const LinkMicTag({required this.state, required this.hidden, super.key});

  static const gold = Color(0xffffc857);

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      var value = state.value;
      if (!value.active || hidden.value) {
        return const SizedBox.shrink();
      }
      var waiting = value.waiting;
      var names = value.linked.map((e) => e.name).join("、".t);
      return SizedBox(
        width: 400.w,
        child: Opacity(
          opacity: 0.85,
          child: Container(
            padding: EdgeInsets.fromLTRB(8.w, 8.w, 16.w, 8.w),
            decoration: BoxDecoration(
              color: Colors.black.withAlpha(150),
              borderRadius: BorderRadius.circular(12.w),
            ),
            child: Row(
              children: [
                _faces(value.linked),
                SizedBox(width: 12.w),
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        value.kind.t,
                        style: TextStyle(
                          color: gold,
                          fontSize: 22.w,
                          height: 1.2,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      Text(
                        names,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 24.w,
                          height: 1.25,
                        ),
                      ),
                    ],
                  ),
                ),
                if (waiting > 0)
                  Padding(
                    padding: EdgeInsets.only(left: 8.w),
                    child: Text(
                      "排队 {waiting}".tf({"waiting": waiting}),
                      style: TextStyle(color: Colors.white70, fontSize: 22.w),
                    ),
                  ),
              ],
            ),
          ),
        ),
      );
    });
  }

  /// 连麦的人的头像，最多叠三个
  Widget _faces(List<LiveLinkMicUser> users) {
    var shown = users.take(3).toList();
    var size = 44.w;
    var step = 24.w;
    return SizedBox(
      width: size + step * (shown.length - 1),
      height: size,
      child: Stack(
        children: [
          for (var i = 0; i < shown.length; i++)
            Positioned(
              left: step * i,
              child: Container(
                decoration: const BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.black,
                ),
                padding: EdgeInsets.all(2.w),
                child: _avatar(shown[i], size - 4.w),
              ),
            ),
        ],
      ),
    );
  }

  Widget _avatar(LiveLinkMicUser user, double size) => ClipOval(
        child: SizedBox(
          width: size,
          height: size,
          child: user.face.isEmpty
              ? ColoredBox(
                  color: Colors.white24,
                  child: Icon(Icons.person, size: size * 0.6, color: Colors.white),
                )
              : NetImage(user.face, width: size, height: size),
        ),
      );
}
