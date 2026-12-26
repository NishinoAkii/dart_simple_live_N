import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/room_chat.dart';
import 'package:simple_live_tv_app/modules/live_room/player/link_mic_tag.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/widgets/emote_text.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/superchat_card.dart';

/// 视频左下角的连麦标签、SC 和礼物卡片：共用一个位置和队列（见 [RoomChat.notices]）。
///
/// SC 每条弹出一次（最多 15 秒，不超过它剩下的时间）；付费礼物弹出 5 秒，
/// 连击时更新数量。遥控器收起见 [RoomChat.dismissNotices]
class PlayerNoticeOverlay extends StatelessWidget {
  final RoomChat chat;
  const PlayerNoticeOverlay({required this.chat, super.key});

  @override
  Widget build(BuildContext context) {
    // 卡片滑入、倒计时只重画这一层
    return RepaintBoundary(
      child: Obx(() {
        chat.noticeVersion.value;
        chat.scNow.value;
        return Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            LinkMicTag(state: chat.linkMic, hidden: chat.linkMicHidden),
            for (var entry in chat.notices.shown)
              Padding(
                key: ValueKey(entry.key),
                padding: EdgeInsets.only(top: 12.w),
                child: _SlideIn(
                  child: SizedBox(
                    // 礼物卡片比 SC 窄一些，少挡画面
                    width: entry.isGift ? 400.w : 460.w,
                    child: entry.isGift
                        ? GiftNoticeCard(entry.gift!.gift)
                        : Opacity(
                            opacity: 0.8,
                            child: SuperChatCard(
                              entry.superChat!,
                              remaining:
                                  chat.superChatRemaining(entry.superChat!),
                              showStatus: false,
                              remark: ChatUsersService.remarkFor(
                                chat.siteId(),
                                userId: entry.superChat!.userId,
                                name: entry.superChat!.userName,
                              ),
                            ),
                          ),
                  ),
                ),
              ),
          ],
        );
      }),
    );
  }
}

/// 从左边滑进来
class _SlideIn extends StatelessWidget {
  final Widget child;
  const _SlideIn({required this.child});

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: -1, end: 0),
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOutCubic,
      builder: (_, value, child) => FractionalTranslation(
        translation: Offset(value, 0),
        child: Opacity(opacity: 1 + value, child: child),
      ),
      child: child,
    );
  }
}

/// 视频上的礼物卡片：头像、名字、“投喂 小心心”、礼物图标、×数量
class GiftNoticeCard extends StatelessWidget {
  final LiveGiftMessage gift;
  const GiftNoticeCard(this.gift, {super.key});

  @override
  Widget build(BuildContext context) {
    const gold = Color(0xffffc857);
    var icon = gift.icon;
    return Opacity(
      opacity: 0.85,
      child: Container(
        padding: EdgeInsets.fromLTRB(8.w, 8.w, 16.w, 8.w),
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(150),
          borderRadius: BorderRadius.circular(12.w),
        ),
        child: Row(
          children: [
            ClipOval(
              child: SizedBox(
                width: 48.w,
                height: 48.w,
                child: gift.face.isEmpty
                    ? ColoredBox(
                        color: Colors.white24,
                        child: Icon(Icons.person,
                            size: 32.w, color: Colors.white),
                      )
                    : NetImage(gift.face, width: 48.w, height: 48.w),
              ),
            ),
            SizedBox(width: 12.w),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    gift.userName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 24.w,
                      height: 1.2,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  Text(
                    "${gift.action.t} ${"${gift.giftName}##gift".t}",
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white70,
                      fontSize: 22.w,
                      height: 1.2,
                    ),
                  ),
                ],
              ),
            ),
            if (icon != null) ...[
              SizedBox(width: 8.w),
              EmoteImage(icon, height: 48.w, maxWidth: 72.w),
            ],
            SizedBox(width: 8.w),
            Text(
              "×${gift.count}",
              style: TextStyle(
                color: gold,
                fontSize: 28.w,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
