import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/follow_view_settings.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/menu_key_listener.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';

/// 每种样式一行放几个
int followColumns(String style) => switch (style) {
      FollowViewSettings.styleCompact => 4,
      FollowViewSettings.styleCard => 4,
      _ => 3,
    };

/// 打开关注的直播间；平台没有了（删掉的直播源）时提示
void openFollowRoom(FollowUser item) {
  var site = Sites.allSites[item.siteId];
  if (site == null) {
    SmartDialog.showToast("平台未安装（{id}）".tf({"id": item.siteId}));
    return;
  }
  AppNavigator.toLiveRoomDetail(site: site, roomId: item.roomId);
}

/// 关注的一张卡片：列表（原来的样子）、紧凑、卡片（在播时显示封面和标题）三种样式。
/// 有备注时名字显示备注，后面小字是原名；特别关注、置顶、开播提醒各有一个小图标。
/// 备注、置顶、特别关注在手机上设置，经同步收到。按菜单键时调用 [onMenu]
class FollowCard extends StatelessWidget {
  final FollowUser item;
  final String style;
  final bool autofocus;
  final AppFocusNode? focusNode;
  final Function()? onTap;
  final Function()? onMenu;
  const FollowCard({
    required this.item,
    this.style = FollowViewSettings.styleList,
    this.autofocus = false,
    this.focusNode,
    this.onTap,
    this.onMenu,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    var node = focusNode ?? AppFocusNode();
    var card = Obx(() {
      var meta = FollowMetaService.maybe;
      meta?.version.value;
      var focused = node.isFoucsed.value;
      var info = _CardInfo(
        item: item,
        site: Sites.allSites[item.siteId],
        remark: meta?.remarkOf(item.id),
        special: meta?.isSpecial(item.id) ?? false,
        pinned: meta?.isPinned(item.id) ?? false,
        notify: item.notifyRx.value,
        live: item.liveStatus.value == 2,
        focused: focused,
      );
      return HighlightWidget(
        onTap: onTap ?? () => openFollowRoom(item),
        focusNode: node,
        autofocus: autofocus,
        borderRadius: AppStyle.radius16,
        color: Colors.white10,
        child: switch (style) {
          FollowViewSettings.styleCompact => _compact(info),
          FollowViewSettings.styleCard => _card(info),
          _ => _list(info),
        },
      );
    });
    // 菜单键：卡片自己不处理，冒泡到这里
    return MenuKeyListener(onMenu: onMenu, child: card);
  }

  Widget _list(_CardInfo info) {
    return Stack(
      children: [
        Padding(
          padding: AppStyle.edgeInsetsA20,
          child: Row(
            children: [
              NetImage(
                item.face,
                width: 100.w,
                height: 100.w,
                borderRadius: 100.w,
                cacheWidth: 100,
              ),
              AppStyle.hGap16,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    _name(info, 36.w),
                    _siteLine(info, 24.w),
                  ],
                ),
              ),
            ],
          ),
        ),
        if (info.live) _liveBadge(info),
      ],
    );
  }

  Widget _compact(_CardInfo info) {
    return Padding(
      padding: AppStyle.edgeInsetsA12.copyWith(left: 16.w, right: 16.w),
      child: Row(
        children: [
          NetImage(
            item.face,
            width: 64.w,
            height: 64.w,
            borderRadius: 64.w,
            cacheWidth: 64,
          ),
          AppStyle.hGap12,
          Expanded(child: _name(info, 28.w)),
          AppStyle.hGap8,
          SiteIcon(info.site, size: 28.w),
          if (info.live) ...[
            AppStyle.hGap8,
            Container(
              width: 16.w,
              height: 16.w,
              decoration: const BoxDecoration(
                color: Colors.green,
                shape: BoxShape.circle,
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _card(_CardInfo info) {
    var cover = info.live ? (item.liveCover ?? "") : "";
    var title = info.live ? (item.liveTitle ?? "") : "";
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.only(
            topLeft: Radius.circular(16.w),
            topRight: Radius.circular(16.w),
          ),
          child: AspectRatio(
            aspectRatio: 16 / 9,
            child: Stack(
              fit: StackFit.expand,
              children: [
                if (cover.isNotEmpty)
                  NetImage(cover, cacheWidth: 400)
                else
                  Container(
                    color: Colors.black26,
                    alignment: Alignment.center,
                    child: NetImage(
                      item.face,
                      width: 96.w,
                      height: 96.w,
                      borderRadius: 96.w,
                      cacheWidth: 100,
                    ),
                  ),
                Positioned(
                  right: 8.w,
                  top: 8.w,
                  child: Container(
                    padding:
                        AppStyle.edgeInsetsH8.copyWith(top: 4.w, bottom: 4.w),
                    decoration: BoxDecoration(
                      color: info.live ? Colors.green : Colors.black54,
                      borderRadius: AppStyle.radius8,
                    ),
                    child: Text(
                      info.live
                          ? (item.liveOnline > 0
                              ? Utils.onlineToString(item.liveOnline)
                              : "直播中".t)
                          : (item.liveStatus.value == 1
                              ? "未开播".t
                              : "读取中".t),
                      style: TextStyle(fontSize: 20.w, color: Colors.white),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
        Padding(
          padding: AppStyle.edgeInsetsA12.copyWith(left: 20.w, right: 20.w),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                title.isEmpty ? " " : title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 28.w,
                  color: info.focused ? Colors.black : Colors.white,
                ),
              ),
              AppStyle.vGap4,
              Row(
                children: [
                  SiteIcon(info.site, size: 28.w),
                  AppStyle.hGap8,
                  Expanded(child: _name(info, 24.w)),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  /// 名字：特别关注的星标、备注（后面小字原名）、置顶和提醒的图标
  Widget _name(_CardInfo info, double size) {
    var color = info.focused ? Colors.black : Colors.white;
    var sub = info.focused ? Colors.black54 : Colors.white54;
    return Text.rich(
      TextSpan(
        children: [
          if (info.special)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: AppStyle.edgeInsetsR4,
                child: Icon(Icons.star, size: size * 0.9, color: Colors.amber),
              ),
            ),
          TextSpan(text: info.remark ?? item.userName),
          if (info.remark != null)
            TextSpan(
              text: "  ${item.userName}",
              style: TextStyle(fontSize: size * 0.65, color: sub),
            ),
          if (info.pinned)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: AppStyle.edgeInsetsL8,
                child: Icon(Icons.push_pin, size: size * 0.7, color: sub),
              ),
            ),
          if (info.notify)
            WidgetSpan(
              alignment: PlaceholderAlignment.middle,
              child: Padding(
                padding: AppStyle.edgeInsetsL8,
                child: Icon(
                  Icons.notifications_active_outlined,
                  size: size * 0.7,
                  color: sub,
                ),
              ),
            ),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: size, color: color),
    );
  }

  Widget _siteLine(_CardInfo info, double size) {
    return Text.rich(
      TextSpan(
        children: [
          WidgetSpan(
            alignment: PlaceholderAlignment.middle,
            child: SiteIcon(info.site, size: size + 8.w),
          ),
          TextSpan(text: " ${info.site?.name ?? item.siteId}"),
        ],
      ),
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: size,
        color: info.focused ? Colors.black : Colors.white,
      ),
    );
  }

  Widget _liveBadge(_CardInfo info) {
    return Positioned(
      right: 0,
      top: 0,
      child: Container(
        padding: AppStyle.edgeInsetsH16.copyWith(top: 4.w, bottom: 4.w),
        decoration: BoxDecoration(
          color: Colors.green,
          borderRadius: BorderRadius.only(
            topRight: Radius.circular(12.w),
            bottomLeft: Radius.circular(12.w),
          ),
        ),
        child: Text(
          "直播中".t,
          style: TextStyle(fontSize: 24.w, color: Colors.white),
        ),
      ),
    );
  }
}

class _CardInfo {
  final FollowUser item;
  final Site? site;
  final String? remark;
  final bool special;
  final bool pinned;
  final bool notify;
  final bool live;
  final bool focused;
  const _CardInfo({
    required this.item,
    required this.site,
    required this.remark,
    required this.special,
    required this.pinned,
    required this.notify,
    required this.live,
    required this.focused,
  });
}
