import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:simple_live_tv_app/widgets/emote_text.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// SC 卡片（手机版 widgets/superchat_card.dart 的电视版，尺寸按 .w）。
///
/// 倒计时由外部传入，卡片本身不计时
class SuperChatCard extends StatelessWidget {
  final LiveSuperChatMessage message;

  /// 剩余显示秒数
  final int remaining;

  /// 是否显示“直播间显示中 / 已结束”
  final bool showStatus;

  /// 备注（手机上写的，经同步收到）：名字后面的“(备注)”
  final String? remark;

  const SuperChatCard(
    this.message, {
    required this.remaining,
    this.showStatus = true,
    this.remark,
    super.key,
  });

  bool get active => remaining > 0;

  /// 平台给的颜色（#RRGGBB 或 #AARRGGBB，同手机版 Utils.convertHexColor），
  /// 认不出时为白色
  static Color parseColor(String hex) {
    var text = hex.replaceAll("#", "").trim();
    if (text.length == 4) {
      text = "00$text";
    }
    if (text.length == 6) {
      text = "ff$text";
    }
    var value = text.length == 8 ? int.tryParse(text, radix: 16) : null;
    return value == null ? Colors.white : Color(value);
  }

  @override
  Widget build(BuildContext context) {
    var nameSize = 26.w;
    var bodySize = 26.w;
    return Opacity(
      opacity: active ? 1 : 0.55,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(12.w),
        child: Container(
          color: parseColor(message.backgroundColor),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: EdgeInsets.all(12.w),
                child: Row(
                  children: [
                    if (message.face.isNotEmpty)
                      NetImage(
                        message.face,
                        width: 64.w,
                        height: 64.w,
                        borderRadius: 64.w,
                      ),
                    SizedBox(width: 16.w),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            remark == null
                                ? message.userName
                                : "${message.userName} ($remark)",
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: const Color(0xff333333),
                              fontSize: nameSize,
                            ),
                          ),
                          Text(
                            // 境外平台带币种（如“$5.00”），国内平台按人民币显示
                            message.priceText ?? "￥${message.price}",
                            style: TextStyle(
                              fontSize: 22.w,
                              color: Colors.black54,
                            ),
                          ),
                        ],
                      ),
                    ),
                    Column(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        Text(
                          active ? "${remaining}s" : "已结束".t,
                          style: TextStyle(
                            fontSize: 22.w,
                            color: Colors.black54,
                          ),
                        ),
                        if (showStatus)
                          Text(
                            active ? "直播间显示中".t : "直播间已不显示".t,
                            style: TextStyle(
                              fontSize: 20.w,
                              color: Colors.black54,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              Container(
                color: parseColor(message.backgroundBottomColor),
                padding: EdgeInsets.all(12.w),
                // 付费贴纸显示图片，留言里的表情显示为图片
                child: Text.rich(
                  emoteStickerSpan(
                        message.sticker,
                        fontSize: bodySize,
                        style: const TextStyle(color: Colors.white),
                      ) ??
                      emoteTextSpan(
                        message.message,
                        message.emotes,
                        fontSize: bodySize,
                        style: const TextStyle(color: Colors.white),
                      ),
                  maxLines: 4,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: bodySize),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
