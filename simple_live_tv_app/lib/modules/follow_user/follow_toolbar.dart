import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/follow_view_settings.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_view_state.dart';
import 'package:simple_live_tv_app/modules/search/search_merge.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';
import 'package:simple_live_tv_app/widgets/action_dialog.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';
import 'package:simple_live_tv_app/widgets/status/app_empty_widget.dart';

/// 关注列表标题栏上的按钮：筛选（全部、直播中、未开播、标签）、显示方式、按名字搜、最近的开播提醒
class FollowToolbar extends StatefulWidget {
  const FollowToolbar({super.key});

  static Map<String, String> get groupLabels => {
        "": "不分组".t,
        FollowViewSettings.groupSite: "按直播源".t,
        FollowViewSettings.groupTag: "按标签".t,
        FollowViewSettings.groupStatus: "按状态".t,
      };

  static Map<String, String> get sortLabels => {
        FollowViewSettings.sortLive: "直播中在前".t,
        FollowViewSettings.sortWatched: "最近看过".t,
        FollowViewSettings.sortStarted: "最近开播".t,
        FollowViewSettings.sortAdded: "最近关注".t,
        FollowViewSettings.sortName: "按名字".t,
        FollowViewSettings.sortManual: "手动##sort".t,
      };

  static Map<String, String> get styleLabels => {
        FollowViewSettings.styleList: "列表".t,
        FollowViewSettings.styleCompact: "紧凑".t,
        FollowViewSettings.styleCard: "卡片".t,
      };

  @override
  State<FollowToolbar> createState() => _FollowToolbarState();

  static Future<void> pickFilter() async {
    var state = FollowViewState.instance;
    var options = state.filterOptions;
    await showActionDialog(
      title: "筛选".t,
      actions: [
        for (var e in options.entries)
          DialogAction(
            e.value,
            () => state.filter.value = e.key,
            icon: e.key == state.filter.value
                ? Icons.radio_button_checked
                : Icons.radio_button_unchecked,
          ),
      ],
    );
  }

  /// 按名字搜：中文名可以只输拼音首字母（如 lfq），备注也能搜到；清空则显示全部
  static Future<void> search() async {
    var state = FollowViewState.instance;
    var text = await showTextInputDialog(
      title: "搜索关注".t,
      initial: state.keyword.value,
      hint: "名字、备注或拼音首字母，留空显示全部".t,
    );
    if (text != null) {
      state.keyword.value = text.trim();
    }
  }

  static void showViewPanel() {
    Utils.showSystemRightDialog(
      width: 800.w,
      child: const _FollowViewPanel(),
    ).then((_) {
      // 排序、置顶变了：播放时换台的顺序跟着变
      FollowUserService.maybe?.updateLivingList();
    });
  }

  static void showNotices() {
    Utils.showSystemRightDialog(
      width: 800.w,
      child: const _NoticePanel(),
    );
  }
}

class _FollowToolbarState extends State<FollowToolbar> {
  // 按钮上的字会变，焦点要固定，关掉对话框后回到原来的按钮
  final _filter = AppFocusNode();
  final _view = AppFocusNode();
  final _search = AppFocusNode();
  final _notice = AppFocusNode();

  @override
  void dispose() {
    for (var e in [_filter, _view, _search, _notice]) {
      e.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var state = FollowViewState.instance;
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Obx(
          () => HighlightButton(
            focusNode: _filter,
            iconData: Icons.filter_list,
            text: state.filterLabel,
            selected: state.filter.value != FollowFilter.all,
            onTap: () {
              FollowToolbar.pickFilter();
            },
          ),
        ),
        AppStyle.hGap32,
        HighlightButton(
          focusNode: _view,
          iconData: Icons.tune,
          text: "显示".t,
          onTap: FollowToolbar.showViewPanel,
        ),
        AppStyle.hGap32,
        Obx(
          () => HighlightButton(
            focusNode: _search,
            iconData: Icons.search,
            text: state.keyword.value.isEmpty
                ? "搜索".t
                : "“${state.keyword.value}”",
            selected: state.keyword.value.isNotEmpty,
            onTap: () {
              FollowToolbar.search();
            },
          ),
        ),
        Obx(() {
          var notices = LiveNoticeService.maybe;
          if (notices == null || notices.recent.isEmpty) {
            return const SizedBox();
          }
          return Padding(
            padding: EdgeInsets.only(left: 32.w),
            child: HighlightButton(
              focusNode: _notice,
              iconData: Icons.notifications_active_outlined,
              text: "开播提醒 {count}".tf({"count": notices.recent.length}),
              onTap: FollowToolbar.showNotices,
            ),
          );
        }),
      ],
    );
  }
}

/// 右侧面板的标题行
Widget _panelHeader(String title, {List<Widget> actions = const []}) {
  return Row(
    children: [
      AppStyle.hGap48,
      HighlightButton(
        focusNode: AppFocusNode(),
        iconData: Icons.arrow_back,
        text: "返回".t,
        onTap: () => Get.back(),
      ),
      AppStyle.hGap32,
      Expanded(
        child: Text(
          title,
          style: AppStyle.titleStyleWhite.copyWith(
            fontSize: 36.w,
            fontWeight: FontWeight.bold,
          ),
        ),
      ),
      ...actions,
      AppStyle.hGap48,
    ],
  );
}

/// 显示方式：排序、分组、样式、只看特别关注（存在本机，键名同手机）
class _FollowViewPanel extends StatefulWidget {
  const _FollowViewPanel();

  @override
  State<_FollowViewPanel> createState() => _FollowViewPanelState();
}

class _FollowViewPanelState extends State<_FollowViewPanel> {
  final _sort = AppFocusNode();
  final _group = AppFocusNode();
  final _style = AppFocusNode();
  final _special = AppFocusNode();

  @override
  void dispose() {
    for (var e in [_sort, _group, _style, _special]) {
      e.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var state = FollowViewState.instance;
    var view = state.view;
    return Column(
      children: [
        AppStyle.vGap24,
        _panelHeader("显示方式".t),
        Expanded(
          child: ListView(
            padding: AppStyle.edgeInsetsA48,
            children: [
              Obx(
                () => SettingsItemWidget(
                  foucsNode: _sort,
                  autofocus: true,
                  title: "排序".t,
                  subtitle: view.sortMode.value == FollowViewSettings.sortManual
                      ? "按手机上排好的顺序".t
                      : null,
                  items: FollowToolbar.sortLabels,
                  value: view.sortMode.value,
                  onChanged: (e) => view.setSortMode(e),
                ),
              ),
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: _group,
                  title: "分组显示".t,
                  items: FollowToolbar.groupLabels,
                  value: view.grouped.value ? view.groupMode.value : "",
                  onChanged: (e) {
                    if (e == "") {
                      view.setGrouped(false);
                    } else {
                      view.setGroupMode(e);
                      view.setGrouped(true);
                    }
                  },
                ),
              ),
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: _style,
                  title: "显示样式".t,
                  subtitle: view.style.value == FollowViewSettings.styleCard
                      ? "在播的显示封面和标题".t
                      : null,
                  items: FollowToolbar.styleLabels,
                  value: view.style.value,
                  onChanged: (e) => view.setStyle(e),
                ),
              ),
              Obx(
                () => Visibility(
                  visible:
                      state.hasSpecial(FollowUserService.instance.list.toList()),
                  child: Padding(
                    padding: AppStyle.edgeInsetsT24,
                    child: SettingsItemWidget(
                      foucsNode: _special,
                      title: "只看特别关注".t,
                      items: {false: "关".t, true: "开".t},
                      value: view.specialOnly.value,
                      onChanged: (e) => view.setSpecialOnly(e),
                    ),
                  ),
                ),
              ),
              AppStyle.vGap24,
              Padding(
                padding: AppStyle.edgeInsetsH20,
                child: Text(
                  "备注、置顶、特别关注、标签和手动顺序在手机上设置，同步后在这里显示".t,
                  style: AppStyle.textStyleWhite.copyWith(
                    fontSize: 24.w,
                    color: Colors.white70,
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// 最近的开播提醒：OK 打开直播间
class _NoticePanel extends StatelessWidget {
  const _NoticePanel();

  @override
  Widget build(BuildContext context) {
    var notices = LiveNoticeService.instance;
    return Column(
      children: [
        AppStyle.vGap24,
        _panelHeader(
          "开播提醒".t,
          actions: [
            HighlightButton(
              focusNode: AppFocusNode(),
              iconData: Icons.delete_outline,
              text: "清空".t,
              onTap: notices.clearRecent,
            ),
          ],
        ),
        Expanded(
          child: Obx(() {
            var list = notices.recent.toList();
            if (list.isEmpty) {
              return AppEmptyWidget(text: "没有开播提醒".t);
            }
            return ListView.separated(
              itemCount: list.length,
              separatorBuilder: (_, __) => AppStyle.vGap24,
              padding: AppStyle.edgeInsetsA40,
              itemBuilder: (_, i) {
                var e = list[i];
                var time = searchTimeAgo(e.time);
                return HighlightListTile(
                  autofocus: i == 0,
                  focusNode: AppFocusNode(),
                  leading: NetImage(
                    e.face,
                    width: 64.w,
                    height: 64.w,
                    borderRadius: 64.w,
                  ),
                  title: "{name} 开播了".tf({"name": e.name}),
                  subtitle: e.title.isEmpty ? time : "$time · ${e.title}",
                  onTap: () {
                    Get.back();
                    notices.open(e);
                  },
                );
              },
            );
          }),
        ),
      ],
    );
  }
}
