import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/base_controller.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/modules/replay/replay_source.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/db_service.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/page_list_view.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_app/widgets/floating_header.dart';
import 'package:simple_live_app/widgets/keep_typing.dart';

/// 回放列表的来源、筛选和搜索词。打开回放页时带过去，
/// 回放页的“更多回放”从同一个列表继续
class ReplayListState {
  final LiveReplaySource source;

  final bool clips;

  final String clipMaker;
  final String keyword;
  const ReplayListState({
    this.source = LiveReplaySource.replay,
    this.clips = false,
    this.clipMaker = "",
    this.keyword = "",
  });
}

/// 某个直播间主播的直播回放列表（支持按标题搜索）。
/// 回放来源见 [resolveReplaySource]。
class ReplayListController extends BasePageController<LiveReplayItem> {
  final Site site;
  final String roomId;

  /// 打开时的来源与筛选（回放页沿用打开它的列表）
  final ReplayListState? initialState;
  ReplayListController({
    required this.site,
    required this.roomId,
    this.initialState,
    String anchorName = "",
  }) : _anchorName = anchorName;

  final TextEditingController searchController = TextEditingController();
  var keyword = "".obs;

  /// 平台生成的直播回放 / 主播上传的直播录像
  var source = LiveReplaySource.replay.obs;

  var clips = false.obs;
  var clipMakerFilter = "".obs;

  String _anchorName;

  bool get clipsSupported => false;

  /// 主播名：打开列表时传入，否则从观看记录或关注里读取
  String get anchorName {
    if (_anchorName.isEmpty) {
      var id = "${site.id}_$roomId";
      try {
        _anchorName = DBService.instance.getHistory(id)?.userName ??
            DBService.instance.followBox.get(id)?.userName ??
            "";
      } catch (_) {}
    }
    return _anchorName;
  }


  /// 当前的来源与筛选（打开回放页时带过去）
  ReplayListState get state => ReplayListState(
        source: source.value,
        clips: clips.value,
        clipMaker: clipMakerFilter.value,
        keyword: keyword.value,
      );

  /// 回放来源；为空表示这个直播间没有回放
  Rx<ReplaySourceInfo?> replaySource = Rx<ReplaySourceInfo?>(null);


  /// 直播间所在平台自己有回放
  bool get nativeReplay => siteHasNativeReplay(site);

  /// 两个来源的名称（如“直播回放/直播录像”“直播回放/精彩片段”）
  Map<LiveReplaySource, String> get sourceNames =>
      replaySource.value?.replaySite.replaySourceNames ?? const {};

  @override
  void onInit() {
    var initial = initialState;
    if (initial != null) {
      source.value = initial.source;
      clips.value = initial.clips;
      clipMakerFilter.value = initial.clipMaker;
      keyword.value = initial.keyword;
      searchController.text = initial.keyword;
    }
    _resolve();
    super.onInit();
  }

  /// 设置可能在其他页面里改过，每次刷新时重新读取
  void _resolve() {
    var resolved = resolveReplaySource(site, roomId);
    replaySource.value = resolved;
  }

  /// 平台已返回全部回放，不再请求（减少请求次数，避免触发频率限制）
  bool _ended = false;

  /// 还能加载更多（连续播放到列表末尾时接着读取）
  bool get hasMorePages => !_ended && canLoadMore.value;

  /// 每次切换来源、筛选或搜索加一；读取中途切换时丢弃旧的结果
  int _generation = 0;
  bool _reloadPending = false;

  /// 正在读取时又要刷新（切换了来源或筛选）：先清空列表，等这次读完后重新读取，
  /// 否则基类会忽略这次刷新，把旧来源的结果显示出来
  @override
  Future refreshData() async {
    _generation++;
    if (loadding) {
      _reloadPending = true;
      currentPage = 1;
      list.value = [];
      return;
    }
    await super.refreshData();
  }

  @override
  Future loadData() async {
    await super.loadData();
    if (_reloadPending && !loadding) {
      _reloadPending = false;
      await super.refreshData();
    }
  }

  /// 等正在进行的读取结束（连续播放时读取更多用）
  Future<void> waitIdle() async {
    for (var i = 0; i < 300 && (loadding || _reloadPending); i++) {
      await Future.delayed(const Duration(milliseconds: 100));
    }
  }

  @override
  Future<List<LiveReplayItem>> getData(int page, int pageSize) async {
    var generation = _generation;
    if (page <= 1) {
      _ended = false;
      _resolve();
    }
    var replaySite = replaySource.value?.replaySite;
    if (_ended || replaySite == null) {
      return [];
    }
    var result = await replaySite.getReplays(
      roomId: roomId,
      page: page,
      keyword: keyword.value,
      source: source.value,
    );
    if (generation != _generation) {
      return [];
    }
    _ended = !result.hasMore;
    return result.items;
  }


  void search(String text) {
    keyword.value = text.trim();
    refreshData();
  }

  /// 换成另一个列表的来源与筛选（已在回放页时从别处打开）
  void applyState(ReplayListState value) {
    source.value = value.source;
    clips.value = value.clips && clipsSupported;
    clipMakerFilter.value = value.clipMaker;
    keyword.value = value.keyword;
    searchController.text = value.keyword;
    refreshData();
  }


  void changeSource(LiveReplaySource value) {
    if (source.value == value && !clips.value) {
      return;
    }
    source.value = value;
    clips.value = false;
    refreshData();
  }

  @override
  void onClose() {
    searchController.dispose();
    super.onClose();
  }
}

/// 回放列表：顶部搜索框，下面是回放卡片（封面、时长、日期、弹幕数）
class ReplayListView extends StatelessWidget {
  final ReplayListController controller;
  final void Function(LiveReplayItem item) onTap;

  /// 当前正在播放的回放，高亮显示
  final String? currentId;

  /// 显示在当前回放卡片下面的内容（回放页的分P列表）；
  /// 当前回放不在已加载的列表里时，固定显示在来源切换下面
  final Widget? currentFooter;
  const ReplayListView({
    required this.controller,
    required this.onTap,
    this.currentId,
    this.currentFooter,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return Obx(() {
      if (controller.replaySource.value == null) {
        if (currentFooter == null) {
          return _buildNoSource(context);
        }
        return LayoutBuilder(
          builder: (context, constraints) => Column(
            children: [
              _buildPinnedFooter(constraints),
              Expanded(child: _buildNoSource(context)),
            ],
          ),
        );
      }
      // 读取列表状态（Obx 记录依赖）：第一页加载完后，当前回放不在列表里
      // （较早的回放、搜索结果、另一种来源）时固定显示在上方；加载中先不显示，避免跳动
      var pinned = false;
      if (currentFooter != null) {
        var list = controller.list;
        var settled = list.isNotEmpty ||
            controller.pageEmpty.value ||
            controller.pageError.value;
        pinned = settled && !list.any((e) => e.id == currentId);
      }
      return _buildList(context, pinnedFooter: pinned);
    });
  }

  /// 固定在列表上方的分P列表，最多占可用高度的一半左右，避免挤掉回放列表
  Widget _buildPinnedFooter(BoxConstraints constraints) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 4, 12, 4),
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: max(120.0, constraints.maxHeight * 0.45),
        ),
        child: currentFooter,
      ),
    );
  }

  /// 这个直播间没有回放
  Widget _buildNoSource(BuildContext context) {
    return Center(
      child: Padding(
        padding: AppStyle.edgeInsetsA24,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Icon(Icons.video_library_outlined,
                size: 48, color: Colors.grey),
            AppStyle.vGap12,
            Text(
              "{name}没有直播回放".tf({"name": controller.site.name}),
              style: const TextStyle(fontSize: 15),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildList(BuildContext context, {bool pinnedFooter = false}) {
    return LayoutBuilder(
      builder: (context, constraints) => _buildListColumn(
        context,
        constraints,
        pinnedFooter: pinnedFooter,
      ),
    );
  }

  Widget _buildListColumn(
    BuildContext context,
    BoxConstraints constraints, {
    required bool pinnedFooter,
  }) {
    // 搜索框是不透明的一条，在列表上方；来源切换和筛选浮在列表上面
    // （顺序和排法不变），列表从它们下面滚过
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
          child: _buildSearchField(context),
        ),
        Expanded(
          child: _buildFloatingList(context, constraints, pinnedFooter),
        ),
      ],
    );
  }

  Widget _buildFloatingList(
    BuildContext context,
    BoxConstraints constraints,
    bool pinnedFooter,
  ) {
    return FloatingHeader(
      header: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 6, 6, 0),
            child: Obx(
              () => _buildSourceRow(),
            ),
          ),
          const SizedBox(height: 6),
        ],
      ),
      body: (context, top) => Obx(() {
        // 需要说明时盖住列表；
        // 列表只是隐藏，保留状态，避免重新创建时再读一次
        var overlay = _buildClipOverlay(context);
        // 分P列表固定在列表上方时，留白加在它上面
        var inset = pinnedFooter ? 0.0 : top;
        var list = Stack(
          children: [
            Positioned.fill(
              child: Visibility(
                visible: overlay == null,
                maintainState: true,
                child: _buildPageList(pinnedFooter, top: inset),
              ),
            ),
            if (overlay != null)
              Positioned.fill(
                child: Padding(
                  padding: EdgeInsets.only(top: inset),
                  child: overlay,
                ),
              ),
          ],
        );
        if (!pinnedFooter) {
          return list;
        }
        return Column(
          children: [
            SizedBox(height: top),
            _buildPinnedFooter(constraints),
            Expanded(child: list),
          ],
        );
      }),
    );
  }

  /// 搜索框（和原来一样的输入框，不浮在列表上）
  Widget _buildSearchField(BuildContext context) {
    return Obx(
      () => TextField(
        controller: controller.searchController,
        textInputAction: TextInputAction.search,
        // 搜完光标留在输入框里；手机上点别处收起键盘
        onEditingComplete: keepTyping(controller.searchController),
        onTapOutside: (_) => FocusManager.instance.primaryFocus?.unfocus(),
        decoration: InputDecoration(
          isDense: true,
          hintText: "搜索直播回放标题".t,
          prefixIcon: const Icon(Icons.search, size: 20),
          border: const OutlineInputBorder(),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          suffixIcon: IconButton(
            tooltip: "清空".t,
            icon: const Icon(Icons.clear, size: 18),
            onPressed: () {
              controller.searchController.clear();
              controller.search("");
            },
          ),
        ),
        onSubmitted: controller.search,
      ),
    );
  }

  /// 回放来源：平台生成的直播回放、剪辑等
  Widget _buildSourceRow() {
    return Row(
      children: [
          for (var MapEntry(key: value, value: label)
              in controller.sourceNames.entries) ...[
            FloatingChip(
              selected: controller.source.value == value,
              child: ChoiceChip(
                label: Text(label),
                selected: controller.source.value == value,
                onSelected: (_) => controller.changeSource(value),
              ),
            ),
            AppStyle.hGap8,
          ],
      ],
    );
  }


  /// 需要说明时返回说明（盖住列表），否则为 null
  Widget? _buildClipOverlay(BuildContext context) {
    return null;
  }


  Widget _buildPageList(bool pinnedFooter, {double top = 0}) {
    return PageListView(
      pageController: controller,
      firstRefresh: true,
      // 一页回放可能要好几次请求，不自动连着读；滚到底、点加载更多时再读
      autoFill: false,
      padding: AppStyle.edgeInsetsA12.copyWith(top: 8 + top),
      separatorBuilder: (_, __) => AppStyle.vGap12,
      itemBuilder: (_, i) {
        var item = controller.list[i];
        var selected = item.id == currentId;
        var clips = controller.clips.value;
        DateTime timeOf(LiveReplayItem e) =>
            clips ? e.publishTime : e.displayTime;
        Widget card = ReplayItemCard(
          item: item,
          siteId: controller.site.id,
          selected: selected,
          usePublishTime: clips,
          badge: clips ? "" : controller.sourceNames[controller.source.value],
          onTap: () => onTap(item),
        );
        // 分P列表紧跟在当前回放下面
        if (selected && !pinnedFooter && currentFooter != null) {
          card = Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              card,
              AppStyle.vGap8,
              currentFooter!,
            ],
          );
        }
        // 按月分组：每个月的第一条上方显示月份
        var month = ReplayFormat.month(timeOf(item));
        var showHeader = controller.keyword.value.isEmpty &&
            (i == 0 ||
                ReplayFormat.month(timeOf(controller.list[i - 1])) != month);
        if (!showHeader) {
          return card;
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: EdgeInsets.only(top: i == 0 ? 0 : 8, bottom: 8),
              child: Text(
                month,
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                  color: Colors.grey,
                ),
              ),
            ),
            card,
          ],
        );
      },
    );
  }
}

class ReplayItemCard extends StatelessWidget {
  final LiveReplayItem item;
  final String siteId;
  final bool selected;
  final VoidCallback onTap;

  /// 封面左上角的标签，默认按是否平台生成显示“直播回放/直播录像”；空字符串时不显示
  final String? badge;

  /// 上传这个视频的人（有时显示）
  final String? uploader;

  /// 显示发布时间而不是标题里的开播时间
  final bool usePublishTime;
  const ReplayItemCard({
    required this.item,
    required this.siteId,
    required this.onTap,
    this.selected = false,
    this.badge,
    this.uploader,
    this.usePublishTime = false,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    var time = usePublishTime ? item.publishTime : item.displayTime;
    var badgeText = badge ?? (item.official ? "直播回放".t : "直播录像".t);
    var relative = ReplayFormat.relativeDay(time);
    var theme = Theme.of(context);
    return Material(
      color: selected
          ? theme.colorScheme.primary.withAlpha(25)
          : Colors.transparent,
      borderRadius: AppStyle.radius8,
      child: InkWell(
        borderRadius: AppStyle.radius8,
        onTap: onTap,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 150,
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: NetImage(item.cover, borderRadius: 8),
                    ),
                    Positioned(
                      right: 4,
                      bottom: 4,
                      child: _badge(ReplayFormat.duration(item.duration)),
                    ),
                    if (badgeText.isNotEmpty)
                      Positioned(
                        left: 4,
                        top: 4,
                        child: _badge(badgeText),
                      ),
                  ],
                ),
              ),
            ),
            AppStyle.hGap12,
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    ReplayFormat.cleanTitle(item.title),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 14, height: 1.3),
                  ),
                  AppStyle.vGap4,
                  Row(
                    children: [
                      const Icon(Icons.event, size: 14, color: Colors.grey),
                      AppStyle.hGap4,
                      Flexible(
                        child: Text(
                          [
                            ReplayFormat.dateTime(time),
                            if (relative.isNotEmpty) relative,
                          ].join(" · "),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style:
                              const TextStyle(fontSize: 12, color: Colors.grey),
                        ),
                      ),
                    ],
                  ),
                  if (uploader != null && uploader!.isNotEmpty) ...[
                    AppStyle.vGap4,
                    Row(
                      children: [
                        const Icon(Icons.person_outline,
                            size: 14, color: Colors.grey),
                        AppStyle.hGap4,
                        Flexible(
                          child: Text(
                            uploader!,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                                fontSize: 12, color: Colors.grey),
                          ),
                        ),
                      ],
                    ),
                  ],
                  AppStyle.vGap4,
                  Text(
                    [
                      // 有的列表里没有弹幕数
                      if (item.danmakuCount > 0)
                        "弹幕 {count}".tf(
                            {"count": ReplayFormat.count(item.danmakuCount)}),
                      "播放 {count}"
                          .tf({"count": ReplayFormat.count(item.viewCount)}),
                    ].join(" · "),
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _badge(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: Colors.black.withAlpha(150),
        borderRadius: AppStyle.radius4,
      ),
      child: Text(
        text,
        style: const TextStyle(fontSize: 11, color: Colors.white),
      ),
    );
  }
}

/// 独立的回放列表页（直播间未开播时进入）
class ReplayListPage extends StatefulWidget {
  const ReplayListPage({super.key});

  @override
  State<ReplayListPage> createState() => _ReplayListPageState();
}

class _ReplayListPageState extends State<ReplayListPage> {
  late final Site site;
  late final String roomId;
  late final String userName;
  late final String tag;
  late final ReplayListController controller;

  @override
  void initState() {
    var args = Get.arguments as Map;
    site = args["site"];
    roomId = args["roomId"].toString();
    userName = args["userName"]?.toString() ?? "";
    tag = "replay_list_${site.id}_$roomId";
    controller = Get.put(
      ReplayListController(site: site, roomId: roomId, anchorName: userName),
      tag: tag,
    );
    super.initState();
  }

  @override
  void dispose() {
    Get.delete<ReplayListController>(tag: tag);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: Text(userName.isEmpty
            ? "直播回放".t
            : "{userName} 的直播回放".tf({"userName": userName})),
      ),
      body: ReplayListView(
        controller: controller,
        onTap: (item) async {
          await openReplay(
            site: site,
            roomId: roomId,
            item: item,
            sourceSiteId: controller.replaySource.value?.site.id,
            listState: controller.state,
          );
        },
      ),
    );
  }
}


/// 打开某个直播间的回放列表
void openReplayList({
  required Site site,
  required String roomId,
  String userName = "",
}) {
  Get.toNamed(RoutePath.kReplayList, arguments: {
    "site": site,
    "roomId": roomId,
    "userName": userName,
  });
}

/// 打开回放播放页；已在播放页时直接切换，不再叠加页面。
/// 返回的 Future 在离开播放页后完成，便于刷新列表上的进度。
Future<void> openReplay({
  required Site site,
  required String roomId,
  LiveReplayItem? item,
  String? replayId,
  int? partIndex,
  int? positionMs,

  /// 读取回放的平台；为空时按直播间当前设置
  String? sourceSiteId,

  /// 从哪个列表打开（来源、筛选、搜索词）：回放页的“更多回放”沿用这个列表
  ReplayListState? listState,
}) async {
  var id = item?.id ?? replayId ?? "";
  if (Get.currentRoute == RoutePath.kReplay &&
      Get.isRegistered<ReplayController>()) {
    var current = Get.find<ReplayController>();
    if (current.site.id == site.id &&
        current.roomId == roomId &&
        (sourceSiteId == null || current.sourceSite.id == sourceSiteId)) {
      current.openFromOutside(
        id,
        item: item,
        listState: listState,
        partIndex: partIndex,
        positionMs: positionMs,
      );
      return;
    }
  }
  await Get.toNamed(RoutePath.kReplay, arguments: {
    "site": site,
    "roomId": roomId,
    "replayId": id,
    "partIndex": partIndex,
    "positionMs": positionMs,
    "sourceSiteId": sourceSiteId,
    "listState": listState,
    // 连续播放时按发布时间找前后的视频
    "publishTime": item?.publishTime.millisecondsSinceEpoch,
  });
}
