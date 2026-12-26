import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/modules/history/history_controller.dart';
import 'package:simple_live_tv_app/modules/watch_time/watch_time_page.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/menu_key_listener.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';
import 'package:simple_live_tv_app/widgets/status/app_empty_widget.dart';

/// 观看记录：封面、标题、主播、平台、分区和时间（旧记录没有封面时显示头像）。
/// 按菜单键删除一条；遥控器没有菜单键时打开“管理”，再按 OK 删除
class HistoryPage extends GetView<HistoryController> {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: controller.node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                autofocus: true,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "观看记录".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              AppStyle.hGap24,
              Obx(
                () => Text(
                  controller.manage.value
                      ? "按 OK 删除".t
                      : "菜单键删除一条".t,
                  style: TextStyle(fontSize: 24.w, color: Colors.white54),
                ),
              ),
              const Spacer(),
              HighlightButton(
                focusNode: controller.node("watchTime"),
                iconData: Icons.timer_outlined,
                text: "观看时长".t,
                onTap: WatchTimePage.open,
              ),
              AppStyle.hGap24,
              Obx(
                () => HighlightButton(
                  focusNode: controller.node("manage"),
                  iconData: controller.manage.value
                      ? Icons.check
                      : Icons.edit_outlined,
                  text: controller.manage.value ? "完成".t : "管理".t,
                  selected: controller.manage.value,
                  onTap: () {
                    controller.manage.toggle();
                  },
                ),
              ),
              AppStyle.hGap24,
              HighlightButton(
                focusNode: controller.node("clear"),
                iconData: Icons.delete_outline_rounded,
                text: "清空".t,
                onTap: () {
                  controller.clean();
                },
              ),
              AppStyle.hGap48,
            ],
          ),
          AppStyle.vGap48,
          Expanded(
            child: Obx(() {
              var items = controller.list.toList();
              if (items.isEmpty && !controller.loadding.value) {
                return AppEmptyWidget(text: "暂无观看记录".t);
              }
              return MasonryGridView.count(
                padding: AppStyle.edgeInsetsH48.copyWith(bottom: 48.w),
                itemCount: items.length,
                crossAxisCount: 4,
                crossAxisSpacing: 40.w,
                mainAxisSpacing: 40.w,
                itemBuilder: (_, i) {
                  var item = items[i];
                  return MenuKeyListener(
                    onMenu: () => controller.removeItem(item),
                    child: HistoryCard(
                      item: item,
                      focusNode: controller.node("item:${item.id}"),
                      manage: controller.manage.value,
                      onTap: () => controller.open(item),
                    ),
                  );
                },
              );
            }),
          ),
        ],
      ),
    );
  }
}

/// 一条观看记录
class HistoryCard extends StatelessWidget {
  final History item;
  final AppFocusNode focusNode;
  final bool manage;
  final void Function() onTap;
  const HistoryCard({
    required this.item,
    required this.focusNode,
    required this.onTap,
    this.manage = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    var site = Sites.allSites[item.siteId];
    var cover = item.cover ?? "";
    var title = (item.title ?? "").trim();
    var name = FollowMetaService.maybe?.remarkOf(item.id) ?? item.userName;
    var info = [
      site?.name ?? item.siteId,
      if ((item.area ?? "").isNotEmpty) item.area!,
      Utils.parseTime(item.updateTime),
    ].join(" · ");
    return HighlightWidget(
      focusNode: focusNode,
      onTap: onTap,
      borderRadius: AppStyle.radius16,
      color: Colors.white10,
      child: Obx(() {
        var focused = focusNode.isFoucsed.value;
        var color = focused ? Colors.black : Colors.white;
        var sub = focused ? Colors.black54 : Colors.white54;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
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
                          width: 120.w,
                          height: 120.w,
                          borderRadius: 120.w,
                          cacheWidth: 120,
                        ),
                      ),
                    if (manage)
                      Container(
                        color: Colors.black45,
                        alignment: Alignment.center,
                        child: Icon(
                          Icons.delete_outline_rounded,
                          size: 72.w,
                          color: Colors.white,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            Padding(
              padding: AppStyle.edgeInsetsA16,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title.isEmpty ? name : title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 28.w, color: color),
                  ),
                  AppStyle.vGap8,
                  Row(
                    children: [
                      NetImage(
                        item.face,
                        width: 36.w,
                        height: 36.w,
                        borderRadius: 36.w,
                        cacheWidth: 36,
                      ),
                      AppStyle.hGap12,
                      Expanded(
                        child: Text(
                          name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 24.w, color: color),
                        ),
                      ),
                    ],
                  ),
                  AppStyle.vGap8,
                  Row(
                    children: [
                      if (site != null) ...[
                        SiteIcon(site, size: 28.w),
                        AppStyle.hGap8,
                      ],
                      Expanded(
                        child: Text(
                          info,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(fontSize: 22.w, color: sub),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
