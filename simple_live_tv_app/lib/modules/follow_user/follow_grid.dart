import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_actions.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_card.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_view_state.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';

/// 关注列表：按 [FollowViewState] 筛选、搜索、排序、分组，按选的样式排成网格。
/// 放在能滚动的列表里（自己不滚动）
class FollowGrid extends StatelessWidget {
  final EdgeInsets? padding;

  /// 焦点的范围：首页和“我的关注”页同时在页面栈里时各用各的
  final String scope;
  const FollowGrid({this.padding, this.scope = "home", super.key});

  /// 卡片的焦点按“组|关注”记下，列表刷新（开播状态、排序变了）时焦点不丢。
  /// 分组时一个关注可能在几组里，焦点各自一份
  static final Map<String, AppFocusNode> _nodes = {};

  static AppFocusNode _node(String key) =>
      _nodes.putIfAbsent(key, AppFocusNode.new);

  @override
  Widget build(BuildContext context) {
    var padding = this.padding ?? AppStyle.edgeInsetsH48;
    return Obx(() {
      var state = FollowViewState.instance;
      var source = FollowUserService.instance.list.toList();
      var items = state.present(source);
      var style = state.view.style.value;
      if (items.isEmpty && source.isNotEmpty) {
        return Padding(
          padding: padding.copyWith(top: 24.w, bottom: 24.w),
          child: Text(
            "没有符合条件的关注".t,
            textAlign: TextAlign.center,
            style: AppStyle.textStyleWhite.copyWith(color: Colors.white70),
          ),
        );
      }
      var groups = state.groupsOf(items);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (var group in groups) ...[
            if (group.title.isNotEmpty)
              Padding(
                padding: padding.copyWith(top: 24.w, bottom: 24.w),
                child: Row(
                  children: [
                    if (group.siteId != null) ...[
                      SiteIcon(Sites.allSites[group.siteId], size: 40.w),
                      AppStyle.hGap12,
                    ],
                    Text(
                      group.title,
                      style: AppStyle.textStyleWhite.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    AppStyle.hGap12,
                    Text(
                      "${group.members.length}",
                      style: AppStyle.textStyleWhite.copyWith(
                        color: Colors.white54,
                        fontSize: 28.w,
                      ),
                    ),
                  ],
                ),
              ),
            MasonryGridView.count(
              padding: padding,
              itemCount: group.members.length,
              crossAxisCount: followColumns(style),
              crossAxisSpacing: 48.w,
              mainAxisSpacing: 48.w,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              itemBuilder: (_, i) {
                var item = group.members[i];
                var key = "${group.key}|${item.id}";
                return FollowCard(
                  key: ValueKey(key),
                  item: item,
                  style: style,
                  focusNode: _node("$scope|$key"),
                  onMenu: () => FollowActions.show(item),
                );
              },
            ),
          ],
        ],
      );
    });
  }
}
