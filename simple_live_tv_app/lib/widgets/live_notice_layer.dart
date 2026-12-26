import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';

/// 开播提醒的提示层，包在整个应用外面：右上角显示提示，不接收焦点和点击，
/// 不影响正在操作的页面；提示显示时按菜单键打开最新的一条
class LiveNoticeLayer extends StatelessWidget {
  final Widget child;
  const LiveNoticeLayer({required this.child, super.key});

  /// 正在输入框里打字（键盘的 M 是字母，不当菜单键）
  static bool _typing() {
    var context = FocusManager.instance.primaryFocus?.context;
    return context?.findAncestorStateOfType<EditableTextState>() != null;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent ||
            !LiveNoticeService.isMenuKey(event.logicalKey) ||
            _typing()) {
          return KeyEventResult.ignored;
        }
        var handled = LiveNoticeService.maybe?.handleMenuKey() ?? false;
        return handled ? KeyEventResult.handled : KeyEventResult.ignored;
      },
      child: Stack(
        children: [
          child,
          Positioned(
            top: 32.w,
            right: 32.w,
            child: IgnorePointer(
              child: Obx(() {
                var service = LiveNoticeService.maybe;
                if (service == null) {
                  return const SizedBox();
                }
                var list = service.banners.toList();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    for (var (i, e) in list.indexed)
                      _NoticeBanner(notice: e, showHint: i == 0),
                  ],
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}

class _NoticeBanner extends StatelessWidget {
  final LiveNotice notice;
  final bool showHint;
  const _NoticeBanner({required this.notice, required this.showHint});

  @override
  Widget build(BuildContext context) {
    var site = Sites.allSites[notice.siteId];
    var name =
        FollowMetaService.maybe?.remarkOf(notice.followId) ?? notice.name;
    return Material(
      type: MaterialType.transparency,
      child: Container(
        width: 560.w,
        margin: EdgeInsets.only(bottom: 16.w),
        padding: AppStyle.edgeInsetsA20,
        decoration: BoxDecoration(
          color: Colors.black.withAlpha(220),
          borderRadius: AppStyle.radius16,
          border: Border.all(color: Colors.white24, width: 2.w),
        ),
        child: Row(
          children: [
            NetImage(
              notice.face,
              width: 80.w,
              height: 80.w,
              borderRadius: 80.w,
              cacheWidth: 80,
            ),
            AppStyle.hGap20,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Row(
                    children: [
                      if (site != null) ...[
                        SiteIcon(site, size: 32.w),
                        AppStyle.hGap8,
                      ],
                      Flexible(
                        child: Text(
                          "{name} 开播了".tf({"name": name}),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 30.w,
                            color: Colors.white,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (notice.title.isNotEmpty) ...[
                    AppStyle.vGap4,
                    Text(
                      notice.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 24.w, color: Colors.white70),
                    ),
                  ],
                  if (showHint) ...[
                    AppStyle.vGap4,
                    Text(
                      "按菜单键观看".t,
                      style: TextStyle(fontSize: 22.w, color: Colors.white54),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
