import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/search/local_search.dart';
import 'package:simple_live_tv_app/modules/search/search_history.dart';
import 'package:simple_live_tv_app/modules/search/search_list_controller.dart';
import 'package:simple_live_tv_app/modules/search/search_result_page.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/menu_key_listener.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';

/// 搜索的输入页：遥控器打字慢，所以输入框下面先给最近搜过的词（OK 直接搜，菜单键删除），
/// 输入时马上列出关注和看过的主播里对得上的（名字、全拼、拼音首字母都行，OK 直接进直播间）
class SearchInputController extends GetxController {
  final textController = TextEditingController();
  final query = "".obs;

  /// 搜索模式，见 [SearchMode]，默认综合
  final mode = SearchMode.all.obs;

  final historyStore = SearchHistoryStore();
  final history = <String>[].obs;

  /// 关注和看过的主播（打开页面时生成一次）
  late final LocalSearchIndex localIndex;

  /// 按钮的焦点固定下来，列表刷新时焦点不丢
  final _nodes = <String, AppFocusNode>{};
  AppFocusNode node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  @override
  void onInit() {
    history.assignAll(historyStore.load());
    localIndex = LocalSearchIndex.build(
      follows: FollowUserService.maybe?.list.toList() ??
          DBService.instance.getFollowList(),
      histories: DBService.instance.getHistores(),
    );
    textController.addListener(() => query.value = textController.text);
    super.onInit();
  }

  @override
  void onClose() {
    textController.dispose();
    for (var e in _nodes.values) {
      e.dispose();
    }
    super.onClose();
  }

  List<LocalSearchMatch> get localMatches =>
      localIndex.search(query.value, limit: 12);

  /// 搜 [keyword]：记进搜索历史，打开结果页
  void submit(String keyword) {
    var text = keyword.trim();
    if (text.isEmpty) {
      return;
    }
    history.assignAll(historyStore.add(text));
    Get.to(
      () => const SearchResultPage(),
      binding: BindingsBuilder.put(
        () => SearchResultController(text, mode.value),
      ),
      preventDuplicates: false,
    );
  }

  Future<void> removeHistory(String keyword) async {
    var ok = await Utils.showAlertDialog(
      "从搜索历史中删除“{keyword}”？".tf({"keyword": keyword}),
      title: "删除搜索历史".t,
    );
    if (ok) {
      history.assignAll(historyStore.remove(keyword));
    }
  }

  Future<void> clearHistory() async {
    var ok = await Utils.showAlertDialog("确定清空搜索历史吗？".t, title: "清空".t);
    if (ok) {
      historyStore.clear();
      history.clear();
    }
  }

  void openLocal(LocalSearchItem item) {
    var site = Sites.allSites[item.siteId];
    if (site == null) {
      return;
    }
    AppNavigator.toLiveRoomDetail(site: site, roomId: item.roomId);
  }
}

class SearchPage extends GetView<SearchInputController> {
  const SearchPage({super.key});

  static Map<int, String> get modeLabels => {
        SearchMode.all: "综合".t,
        SearchMode.rooms: "直播间".t,
        SearchMode.anchors: "主播".t,
      };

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
                focusNode: AppFocusNode(),
                iconData: Icons.arrow_back,
                text: "返回".t,
                onTap: () => Get.back(),
              ),
              AppStyle.hGap32,
              Text(
                "搜索直播".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              AppStyle.hGap48,
            ],
          ),
          AppStyle.vGap32,
          Padding(
            padding: AppStyle.edgeInsetsH48,
            child: Row(
              children: [
                Expanded(child: _SearchField(controller: controller)),
                for (var e in modeLabels.entries) ...[
                  AppStyle.hGap32,
                  Obx(
                    () => HighlightButton(
                      focusNode: controller.node("mode:${e.key}"),
                      text: e.value,
                      selected: controller.mode.value == e.key,
                      onTap: () {
                        controller.mode.value = e.key;
                      },
                    ),
                  ),
                ],
              ],
            ),
          ),
          Expanded(
            child: Obx(() {
              var text = controller.query.value.trim();
              return ListView(
                padding: AppStyle.edgeInsetsA48,
                children: text.isEmpty
                    ? _buildHistory()
                    : _buildLocal(controller.localMatches, text),
              );
            }),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildHistory() {
    var list = controller.history.toList();
    if (list.isEmpty) {
      return [
        Text(
          "输入主播名字、关键词或房间号。搜过的词会留在这里，下次不用再输入".t,
          style: AppStyle.textStyleWhite.copyWith(color: Colors.white70),
        ),
      ];
    }
    return [
      Row(
        children: [
          Text(
            "最近搜索".t,
            style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
          ),
          AppStyle.hGap24,
          Expanded(
            child: Text(
              "OK 搜索，菜单键删除".t,
              style: AppStyle.subTextStyleWhite,
            ),
          ),
          HighlightButton(
            focusNode: controller.node("clear"),
            iconData: Icons.delete_outline,
            text: "清空".t,
            onTap: () {
              controller.clearHistory();
            },
          ),
        ],
      ),
      AppStyle.vGap32,
      Wrap(
        spacing: 32.w,
        runSpacing: 32.w,
        children: [
          for (var i = 0; i < list.length; i++)
            MenuKeyListener(
              onMenu: () => controller.removeHistory(list[i]),
              child: HighlightButton(
                focusNode: controller.node("history:${list[i]}"),
                autofocus: i == 0,
                iconData: Icons.history,
                text: list[i],
                onTap: () => controller.submit(list[i]),
              ),
            ),
        ],
      ),
    ];
  }

  List<Widget> _buildLocal(List<LocalSearchMatch> matches, String text) {
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: HighlightButton(
          focusNode: controller.node("submit"),
          iconData: Icons.search,
          text: "搜索“{keyword}”".tf({"keyword": text}),
          onTap: () => controller.submit(text),
        ),
      ),
      if (matches.isNotEmpty) ...[
        AppStyle.vGap48,
        Text(
          "关注和看过的".t,
          style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
        ),
        AppStyle.vGap32,
        MasonryGridView.count(
          itemCount: matches.length,
          crossAxisCount: 4,
          crossAxisSpacing: 32.w,
          mainAxisSpacing: 32.w,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          itemBuilder: (_, i) => _LocalCard(
            item: matches[i].item,
            focusNode: controller.node("local:${matches[i].item.id}"),
            onTap: () => controller.openLocal(matches[i].item),
          ),
        ),
      ],
    ];
  }
}

/// 输入框：按 OK 弹出输入法，输完按“搜索”。上下键离开输入框（单行输入框默认会吃掉上下键）
class _SearchField extends StatefulWidget {
  final SearchInputController controller;
  const _SearchField({required this.controller});

  @override
  State<_SearchField> createState() => _SearchFieldState();
}

class _SearchFieldState extends State<_SearchField> {
  late final FocusNode _node = FocusNode(onKeyEvent: _onKey);

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowDown) {
      node.focusInDirection(TraversalDirection.down);
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp) {
      node.focusInDirection(TraversalDirection.up);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  void dispose() {
    _node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var c = widget.controller;
    return TextField(
      controller: c.textController,
      focusNode: _node,
      // 没有搜索历史时直接输入
      autofocus: c.history.isEmpty,
      style: AppStyle.textStyleWhite,
      textInputAction: TextInputAction.search,
      onSubmitted: c.submit,
      decoration: InputDecoration(
        hintText: "主播名字、关键词或房间号".t,
        hintStyle: AppStyle.textStyleWhite.copyWith(color: Colors.white54),
        prefixIcon: Icon(Icons.search, size: 40.w, color: Colors.white),
        border: OutlineInputBorder(
          borderRadius: AppStyle.radius16,
          borderSide: BorderSide(width: 4.w),
        ),
        focusedBorder: OutlineInputBorder(
          borderRadius: AppStyle.radius16,
          borderSide: BorderSide(width: 4.w, color: Colors.white),
        ),
        filled: true,
        isDense: true,
        fillColor: Colors.white10,
        contentPadding: AppStyle.edgeInsetsA24,
      ),
    );
  }
}

/// 关注和看过里对得上的一个主播：头像、名字（有备注时是备注）、平台、在播
class _LocalCard extends StatelessWidget {
  final LocalSearchItem item;
  final AppFocusNode focusNode;
  final void Function() onTap;
  const _LocalCard({
    required this.item,
    required this.focusNode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    var node = focusNode;
    var site = Sites.allSites[item.siteId];
    var name =
        FollowMetaService.maybe?.remarkOf(item.id) ?? item.userName;
    return HighlightWidget(
      focusNode: node,
      onTap: onTap,
      borderRadius: AppStyle.radius16,
      color: Colors.white10,
      child: Obx(() {
        var focused = node.isFoucsed.value;
        var color = focused ? Colors.black : Colors.white;
        var live = item.follow?.liveStatus.value == 2;
        return Padding(
          padding: AppStyle.edgeInsetsA16,
          child: Row(
            children: [
              NetImage(
                item.face,
                width: 72.w,
                height: 72.w,
                borderRadius: 72.w,
                cacheWidth: 72,
              ),
              AppStyle.hGap16,
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 30.w, color: color),
                    ),
                    AppStyle.vGap4,
                    Row(
                      children: [
                        SiteIcon(site, size: 28.w),
                        AppStyle.hGap8,
                        Flexible(
                          child: Text(
                            item.source == LocalSearchSource.follow
                                ? "已关注".t
                                : "看过".t,
                            style: TextStyle(fontSize: 24.w, color: color),
                          ),
                        ),
                        if (live) ...[
                          AppStyle.hGap8,
                          Text(
                            "直播中".t,
                            style:
                                TextStyle(fontSize: 24.w, color: Colors.green),
                          ),
                        ],
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}
