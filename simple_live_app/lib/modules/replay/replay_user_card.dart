import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:simple_live_app/modules/live_room/user_card/chat_user_card.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/services/chat_users/chat_user.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 点一条回放弹幕弹出的卡片：跳到这里播放、只看这个人的弹幕、屏蔽这个人 ›、备注、
/// 复制弹幕、搜索这条弹幕。
/// 认人方式和回放里的“只看这个人”一样（发送者标识，见 [ChatUser.ofReplay]）；
/// 屏蔽以后已经读到的这个人的弹幕也去掉
void showReplayDanmakuCard({
  required ReplayController controller,
  required LiveReplayDanmaku item,
  required VoidCallback onSearch,
}) {
  var time = ReplayFormat.duration(item.progress ~/ 1000);
  showChatUserCard(
    user: ChatUser.ofReplay(controller.sourceSite.id, item),
    blocks: controller.userBlocks,
    visitHint: "关闭回放后解除".t,
    onBlocked: controller.dropBlockedDanmaku,
    body: (_) => Text(
      "${item.content}  $time",
      maxLines: 5,
      overflow: TextOverflow.ellipsis,
    ),
    before: [
      ChatUserCardAction(
        Icons.play_arrow,
        "跳到 {time} 播放".tf({"time": time}),
        () => controller.seekTo(item.progress),
      ),
      ChatUserCardAction(
        Icons.person_search,
        "只看这个人的弹幕".t,
        item.sender.isNotEmpty
            ? () => controller.showSenderDanmaku(item)
            : null,
      ),
    ],
    after: [
      ChatUserCardAction(Icons.copy, "复制弹幕".t, () {
        Clipboard.setData(ClipboardData(text: item.content));
        SmartDialog.showToast("已复制".t);
      }),
      ChatUserCardAction(Icons.search, "搜索这条弹幕".t, onSearch),
    ],
  );
}
