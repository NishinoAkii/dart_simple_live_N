import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/site_settings.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/search/search_direct.dart';
import 'package:simple_live_tv_app/modules/search/search_list_controller.dart';
import 'package:simple_live_tv_app/modules/search/search_merge.dart';
import 'package:simple_live_tv_app/modules/search/search_page.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/card/live_room_card.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';
import 'package:simple_live_tv_app/widgets/status/app_empty_widget.dart';
import 'package:simple_live_tv_app/widgets/status/app_error_widget.dart';

/// 搜索结果：上面选平台（只列显示的、能搜索的平台，见 SiteSettings）和模式，
/// 下面是结果。综合模式把直播间和主播合在一起（同一房间号只留一个）；
/// 输入像房间号时最前面放一张“直达”卡片。抖音直接调接口，要登录时提示在手机上填好 Cookie 后同步
class SearchResultController extends GetxController {
  final String keyword;
  final mode = SearchMode.all.obs;
  SearchResultController(this.keyword, int mode) {
    this.mode.value = mode;
  }

  final sites = SiteSettings.instance.searchSites;
  late final siteId = (sites.isEmpty ? "" : sites.first.id).obs;

  /// 当前平台的搜索
  final current = Rxn<SearchListController>();

  final _nodes = <String, AppFocusNode>{};
  AppFocusNode node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  @override
  void onInit() {
    _open();
    super.onInit();
  }

  void setSite(String id) {
    if (siteId.value == id) {
      return;
    }
    siteId.value = id;
    _open();
  }

  void setMode(int value) {
    if (mode.value == value) {
      return;
    }
    mode.value = value;
    _open();
  }

  void _open() {
    var old = current.value;
    if (old != null) {
      old.clear();
      // 列表换成新的以后再释放
      WidgetsBinding.instance
          .addPostFrameCallback((_) => old.scrollController.dispose());
    }
    var first = _firstOpen;
    _firstOpen = false;
    var site = Sites.allSites[siteId.value];
    if (site == null) {
      current.value = null;
      return;
    }
    var c = SearchListController(site)
      ..keyword = keyword
      ..searchMode.value = mode.value;
    c.scrollController.addListener(() {
      var position = c.scrollController.position;
      if (position.pixels >= position.maxScrollExtent - 200.w &&
          c.canLoadMore.value) {
        c.loadData();
      }
    });
    current.value = c;
    c.refreshData().then((_) {
      // 刚打开时第一页出来后焦点放到第一个结果上；换平台、换模式时焦点留在按钮上
      if (!first || current.value != c || c.list.isEmpty) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        var direct = c.direct.value;
        var key = direct != null
            ? "direct:${direct.roomId}"
            : "item:${searchItemRoomId(c.list.first)}";
        _nodes[key]?.requestFocus();
      });
    });
  }

  bool _firstOpen = true;

  void open(String roomId) {
    var site = Sites.allSites[siteId.value];
    if (site == null) {
      return;
    }
    AppNavigator.toLiveRoomDetail(site: site, roomId: roomId);
  }

  @override
  void onClose() {
    current.value?.scrollController.dispose();
    for (var e in _nodes.values) {
      e.dispose();
    }
    super.onClose();
  }
}

class SearchResultPage extends GetView<SearchResultController> {
  const SearchResultPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: controller.node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                autofocus: true,
                onTap: () => Get.back(),
              ),
              AppStyle.hGap32,
              Expanded(
                child: Text(
                  "搜索：{keyword}".tf({"keyword": controller.keyword}),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppStyle.titleStyleWhite.copyWith(
                    fontSize: 36.w,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              Obx(() {
                var c = controller.current.value;
                var busy =
                    c != null && (c.loadding.value || c.rescuing.value);
                return Visibility(
                  visible: busy,
                  child: SizedBox(
                    width: 48.w,
                    height: 48.w,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 4.w,
                    ),
                  ),
                );
              }),
              for (var e in SearchPage.modeLabels.entries) ...[
                AppStyle.hGap32,
                Obx(
                  () => HighlightButton(
                    focusNode: controller.node("mode:${e.key}"),
                    text: e.value,
                    selected: controller.mode.value == e.key,
                    onTap: () => controller.setMode(e.key),
                  ),
                ),
              ],
              AppStyle.hGap48,
            ],
          ),
          AppStyle.vGap24,
          Wrap(
            alignment: WrapAlignment.center,
            spacing: 36.w,
            runSpacing: 24.w,
            children: [
              for (var site in controller.sites)
                Obx(
                  () => HighlightButton(
                    focusNode: controller.node("site:${site.id}"),
                    icon: SiteIcon(site, size: 48.w),
                    text: site.name,
                    selected: controller.siteId.value == site.id,
                    onTap: () => controller.setSite(site.id),
                  ),
                ),
            ],
          ),
          AppStyle.vGap24,
          Expanded(
            child: Obx(() {
              var c = controller.current.value;
              if (c == null) {
                return AppEmptyWidget(
                  text: "没有可以搜索的平台，请在 设置 → 界面 中打开".t,
                );
              }
              return _buildResults(c);
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildResults(SearchListController c) {
    return Obx(() {
      var direct = c.direct.value;
      var items = c.list.toList();
      var correction = c.correction.value;
      var count = items.length + (direct == null ? 0 : 1);
      return Stack(
        children: [
          CustomScrollView(
            controller: c.scrollController,
            slivers: [
              if (correction != null)
                SliverPadding(
                  padding: AppStyle.edgeInsetsH48,
                  sliver: SliverToBoxAdapter(
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: HighlightButton(
                        focusNode: controller.node("correction:$correction"),
                        iconData: Icons.lightbulb_outline,
                        text: "你是不是要找：{name}".tf({"name": correction}),
                        onTap: () => Get.find<SearchInputController>()
                            .submit(correction),
                      ),
                    ),
                  ),
                ),
              SliverPadding(
                padding: AppStyle.edgeInsetsA48,
                sliver: SliverMasonryGrid.count(
                  crossAxisCount: 5,
                  crossAxisSpacing: 48.w,
                  mainAxisSpacing: 40.w,
                  childCount: count,
                  itemBuilder: (_, i) {
                    if (direct != null) {
                      if (i == 0) {
                        return _directCard(direct);
                      }
                      i--;
                    }
                    return _itemCard(items[i]);
                  },
                ),
              ),
            ],
          ),
          if (count == 0 && !c.loadding.value && !c.pageError.value)
            AppEmptyWidget(onRefresh: () {
              c.refreshData();
            }),
          if (c.pageError.value && !c.loadding.value && count == 0)
            AppErrorWidget(
              errorMsg: c.errorMsg.value,
              onRefresh: c.needLogin.value
                  ? null
                  : () {
                      c.refreshData();
                    },
            ),
        ],
      );
    });
  }

  /// 输入像房间号、能打开时的“直达”卡片
  Widget _directCard(SearchDirectResult direct) {
    var detail = direct.detail;
    return LiveRoomCard(
      cover: detail.cover,
      title: "{label} · {title}".tf({"label": direct.label, "title": detail.title}),
      anchor: detail.userName,
      roomId: detail.roomId,
      online: detail.online,
      focusNode: controller.node("direct:${detail.roomId}"),
      onTap: () => controller.open(detail.roomId),
    );
  }

  Widget _itemCard(Object? item) {
    var roomId = searchItemRoomId(item ?? "");
    var node = controller.node("item:$roomId");
    LiveRoomItem? room;
    LiveAnchorItem? anchor;
    String? tag;
    if (item is SearchEntry) {
      room = item.room;
      anchor = item.anchor;
      tag = item.tag;
    } else if (item is LiveRoomItem) {
      room = item;
    } else if (item is LiveAnchorItem) {
      anchor = item;
    }
    if (room != null) {
      return LiveRoomCard(
        cover: room.cover,
        title: tag == null ? room.title : "[$tag] ${room.title}",
        anchor: room.userName,
        roomId: room.roomId,
        online: room.online,
        focusNode: node,
        onTap: () => controller.open(room!.roomId),
      );
    }
    if (anchor != null) {
      return _AnchorResultCard(
        anchor: anchor,
        tag: tag,
        focusNode: node,
        onTap: () => controller.open(anchor!.roomId),
      );
    }
    return const SizedBox();
  }
}

/// 主播结果：头像、名字、直播中 / 轮播 / 未开播，未开播时写上次直播
class _AnchorResultCard extends StatelessWidget {
  final LiveAnchorItem anchor;
  final String? tag;
  final AppFocusNode focusNode;
  final void Function() onTap;
  const _AnchorResultCard({
    required this.anchor,
    required this.tag,
    required this.focusNode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    var status = searchStatusText(anchor.liveStatus, anchor.isRecord);
    var last = searchLastLiveText(anchor);
    return HighlightWidget(
      focusNode: focusNode,
      onTap: onTap,
      borderRadius: AppStyle.radius16,
      color: Colors.white10,
      child: Obx(() {
        var focused = focusNode.isFoucsed.value;
        var color = focused ? Colors.black : Colors.white;
        var sub = focused ? Colors.black54 : Colors.white54;
        return Padding(
          padding: AppStyle.edgeInsetsA20,
          child: Column(
            children: [
              NetImage(
                anchor.avatar,
                width: 120.w,
                height: 120.w,
                borderRadius: 120.w,
                cacheWidth: 120,
              ),
              AppStyle.vGap12,
              Text(
                anchor.userName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(fontSize: 30.w, color: color),
              ),
              AppStyle.vGap4,
              Text(
                tag == null ? status : "$status · $tag",
                style: TextStyle(
                  fontSize: 24.w,
                  color: anchor.liveStatus ? Colors.green : sub,
                ),
              ),
              if (last != null) ...[
                AppStyle.vGap4,
                Text(
                  last,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(fontSize: 22.w, color: sub),
                ),
              ],
            ],
          ),
        );
      }),
    );
  }
}
