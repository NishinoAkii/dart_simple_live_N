import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/name_color.dart';
import 'package:simple_live_tv_app/modules/live_room/chat/chat_panel_state.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_user.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/widgets/emote_text.dart';
import 'package:simple_live_tv_app/widgets/live_badges.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';

/// 直播间右侧半透明的聊天栏（只读）：最近的聊天，最新的在最下面。
///
/// 包括哔哩哔哩进直播间时的最近聊天、粉丝牌（设置里打开）、彩色用户名、表情图片。
/// 文字大小、行距、气泡样式用聊天区的设置（和手机版同一组键，按手机的数值乘 2 显示）。
/// 在菜单里打开、关闭（[DanmakuSettings.chatPanelShow]）
class ChatPanel extends StatelessWidget {
  final ChatPanelState state;

  /// 现在的平台（查备注用）；为空时不显示备注
  final String Function()? siteId;
  const ChatPanel({required this.state, this.siteId, super.key});

  /// 这条消息的人的备注（手机上写的，经同步收到）；没有时为 null
  static String? remarkOf(String siteId, LiveMessage msg) {
    if (siteId.isEmpty || ChatPanelState.isSys(msg)) {
      return null;
    }
    return ChatUsersService.maybeInstance
        ?.remarkOf(ChatUser.ofMessage(siteId, msg));
  }

  /// 聊天栏的宽度
  static double get width => 560.w;

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (!DanmakuSettings.instance.chatPanelShow.value) {
        return const SizedBox.shrink();
      }
      return Container(
        width: width,
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.centerLeft,
            end: Alignment.centerRight,
            colors: [Color(0x00000000), Color(0x99000000), Color(0xb3000000)],
            stops: [0, 0.12, 1],
          ),
        ),
        padding: EdgeInsets.fromLTRB(48.w, 24.w, 32.w, 24.w),
        child: RepaintBoundary(
          child: ShaderMask(
            // 上边缘淡出
            shaderCallback: (rect) => const LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black],
              stops: [0, 0.08],
            ).createShader(rect),
            blendMode: BlendMode.dstIn,
            child: Obx(() {
              state.version.value;
              var items = state.items;
              var app = AppSettingsController.instance;
              var settings = DanmakuSettings.instance;
              var size = app.chatTextSize.value * 2;
              var gap = app.chatTextGap.value * 4;
              var bubble = app.chatBubbleStyle.value;
              var badges = settings.chatShowBadges.value;
              var nameColor = settings.chatNameColor.value;
              // 订阅表情开关：开关变了重新排版
              settings.danmuEmoteImage.value;
              // 备注改了（同步收到）也重新排版
              ChatUsersService.maybeInstance?.version.value;
              var site = siteId?.call() ?? "";
              return ListView.builder(
                reverse: true,
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                itemCount: items.length,
                itemBuilder: (_, i) {
                  var msg = items[items.length - 1 - i];
                  return Padding(
                    padding: EdgeInsets.only(top: gap.w),
                    child: ChatPanelItem(
                      msg,
                      fontSize: size.w,
                      bubble: bubble,
                      badges: badges,
                      nameColor: nameColor,
                      remark: remarkOf(site, msg),
                    ),
                  );
                },
              );
            }),
          ),
        ),
      );
    });
  }
}

/// 聊天栏的一条：头像、牌子、名字和正文
class ChatPanelItem extends StatelessWidget {
  final LiveMessage message;
  final double fontSize;
  final bool bubble;
  final bool badges;
  final bool nameColor;

  /// 备注：名字后面灰色的“(备注)”
  final String? remark;
  const ChatPanelItem(
    this.message, {
    required this.fontSize,
    required this.bubble,
    required this.badges,
    required this.nameColor,
    this.remark,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    if (ChatPanelState.isSys(message)) {
      return Text(
        message.message,
        style: TextStyle(color: Colors.white54, fontSize: fontSize * 0.85),
      );
    }
    var text = Text.rich(span(), style: TextStyle(fontSize: fontSize));
    if (!bubble) {
      return text;
    }
    return Align(
      alignment: Alignment.centerLeft,
      child: Container(
        decoration: BoxDecoration(
          color: Colors.white.withAlpha(30),
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(fontSize * 0.8),
            bottomLeft: Radius.circular(fontSize * 0.8),
            bottomRight: Radius.circular(fontSize * 0.8),
          ),
        ),
        padding: EdgeInsets.symmetric(
          horizontal: fontSize * 0.6,
          vertical: fontSize * 0.2,
        ),
        child: text,
      ),
    );
  }

  InlineSpan span() {
    const bodyStyle = TextStyle(color: Colors.white);
    var color = nameColor
        ? chatNameColor(message.nameColor, dark: true)
        : null;
    var face = message.face ?? "";
    var shownBadges = badges ? LiveBadgeChips.inlineOf(message.badges) : null;
    return TextSpan(
      children: [
        if (face.isNotEmpty)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: fontSize * 0.3),
              child: ClipOval(
                child: NetImage(
                  face,
                  width: fontSize * 1.4,
                  height: fontSize * 1.4,
                ),
              ),
            ),
          ),
        if (shownBadges != null)
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: Padding(
              padding: EdgeInsets.only(right: fontSize * 0.3),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < shownBadges.length; i++)
                    Padding(
                      padding: EdgeInsets.only(left: i == 0 ? 0 : 4.w),
                      child: LiveBadgeChips.chip(
                        shownBadges[i],
                        fontSize: fontSize * 0.75,
                        dark: true,
                        iconOnly: true,
                      ),
                    ),
                ],
              ),
            ),
          ),
        TextSpan(
          text: remark == null
              ? "${message.userName}${"：".t}"
              : message.userName,
          style: TextStyle(color: color ?? Colors.grey.shade400),
          children: [
            if (remark != null) ...[
              TextSpan(
                text: " ($remark)",
                style: const TextStyle(color: Colors.white54),
              ),
              TextSpan(text: "：".t),
            ],
          ],
        ),
        emoteStickerSpan(message.sticker, fontSize: fontSize, style: bodyStyle) ??
            emoteTextSpan(
              message.message,
              message.emotes,
              fontSize: fontSize,
              style: bodyStyle,
            ),
      ],
    );
  }
}
