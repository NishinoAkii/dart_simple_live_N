import 'package:flutter/material.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_card.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_view_state.dart';
import 'package:simple_live_tv_app/modules/replay/replay_entry.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';
import 'package:simple_live_tv_app/widgets/action_dialog.dart';

/// 在关注卡片上按菜单键：打开直播间、看回放（Kick）、开关开播提醒、取消关注。
/// 备注、置顶、标签在手机上编辑，经同步收到
class FollowActions {
  FollowActions._();

  static Future<void> show(FollowUser item) {
    var notices = LiveNoticeService.maybe;
    var site = Sites.allSites[item.siteId];
    return showActionDialog(
      title: FollowViewState.instance.nameOf(item),
      actions: [
        DialogAction(
          "打开直播间".t,
          () => openFollowRoom(item),
          icon: Icons.live_tv,
        ),
        if (site != null && siteHasReplay(site))
          DialogAction(
            "直播回放".t,
            () => openReplayList(
              site: site,
              roomId: item.roomId,
              userName: item.userName,
            ),
            icon: Icons.history,
          ),
        if (notices != null)
          DialogAction(
            item.notify ? "关闭开播提醒".t : "开启开播提醒".t,
            () => notices.setNotify(item, !item.notify),
            icon: item.notify
                ? Icons.notifications_off_outlined
                : Icons.notifications_active_outlined,
          ),
        DialogAction(
          "取消关注".t,
          () => FollowUserService.instance.removeItem(item, refresh: false),
          icon: Icons.delete_outline,
        ),
      ],
    );
  }
}
