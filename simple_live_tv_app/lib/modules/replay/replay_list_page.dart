import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_staggered_grid_view/flutter_staggered_grid_view.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/modules/replay/replay_format.dart';
import 'package:simple_live_tv_app/modules/replay/replay_player_page.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';

/// 列表里的一项（带焦点）
class ReplayEntry {
  ReplayEntry(this.item);
  final LiveReplayItem item;
  final AppFocusNode focusNode = AppFocusNode();
}

/// 一个频道的直播回放、精彩片段（Kick 的剪辑）
class ReplayListController extends GetxController {
  ReplayListController({required this.site, required this.roomId});

  final Site site;
  final String roomId;

  LiveReplaySite get replaySite => site.liveSite as LiveReplaySite;

  final source = LiveReplaySource.replay.obs;
  final items = <ReplayEntry>[].obs;
  final loading = false.obs;
  final errorMsg = "".obs;

  /// 第一页读完时把焦点放到第一项
  final firstLoaded = false.obs;

  int _page = 1;
  bool _hasMore = true;

  /// 每次切换来源加一：读取中途切换时丢掉旧的结果
  int _generation = 0;

  Map<LiveReplaySource, String> get sourceNames => replaySite.replaySourceNames;

  @override
  void onInit() {
    super.onInit();
    reload();
  }

  void setSource(LiveReplaySource value) {
    if (source.value == value) {
      return;
    }
    source.value = value;
    reload();
  }

  Future<void> reload() async {
    _generation++;
    _page = 1;
    _hasMore = true;
    items.clear();
    errorMsg.value = "";
    loading.value = false;
    await loadMore();
  }

  Future<void> loadMore() async {
    if (loading.value || !_hasMore) {
      return;
    }
    var generation = _generation;
    loading.value = true;
    try {
      var result = await replaySite.getReplays(
        roomId: roomId,
        page: _page,
        source: source.value,
      );
      if (generation != _generation) {
        return;
      }
      items.addAll(result.items.map(ReplayEntry.new));
      _page++;
      _hasMore = result.hasMore && result.items.isNotEmpty;
      if (_page == 2) {
        firstLoaded.value = true;
      }
    } catch (e) {
      if (generation != _generation) {
        return;
      }
      Log.w("回放列表读取失败：$e");
      if (items.isEmpty) {
        errorMsg.value = e is CoreError && e.toString().isNotEmpty
            ? e.toString()
            : "读取失败".t;
      }
    } finally {
      if (generation == _generation) {
        loading.value = false;
      }
    }
  }

  /// 焦点到了靠后的项：接着读下一页
  void onFocusItem(int index) {
    if (index >= items.length - 8) {
      loadMore();
    }
  }
}

/// 回放列表页
class ReplayListPage extends StatefulWidget {
  const ReplayListPage({
    required this.site,
    required this.roomId,
    this.userName = "",
    super.key,
  });

  final Site site;
  final String roomId;
  final String userName;

  @override
  State<ReplayListPage> createState() => _ReplayListPageState();
}

class _ReplayListPageState extends State<ReplayListPage> {
  late final String tag = "replay_list_${identityHashCode(this)}";
  late final ReplayListController controller;
  final backNode = AppFocusNode();
  final retryNode = AppFocusNode();
  late final Map<LiveReplaySource, AppFocusNode> sourceNodes;
  Worker? _firstWorker;

  @override
  void initState() {
    super.initState();
    controller = Get.put(
      ReplayListController(site: widget.site, roomId: widget.roomId),
      tag: tag,
    );
    sourceNodes = {
      for (var s in controller.sourceNames.keys) s: AppFocusNode(),
    };
    _firstWorker = ever<bool>(controller.firstLoaded, (loaded) {
      if (!loaded || controller.items.isEmpty) {
        return;
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && controller.items.isNotEmpty) {
          controller.items.first.focusNode.requestFocus();
        }
      });
    });
  }

  @override
  void dispose() {
    _firstWorker?.dispose();
    Get.delete<ReplayListController>(tag: tag);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var title = widget.userName.isEmpty
        ? "直播回放".t
        : "{userName} 的直播回放".tf({"userName": widget.userName});
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: backNode,
                iconData: Icons.arrow_back,
                text: "返回".t,
                autofocus: true,
                onTap: () => Get.back(),
              ),
              AppStyle.hGap32,
              Flexible(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppStyle.titleStyleWhite.copyWith(
                    fontSize: 36.w,
                    fontWeight: FontWeight.bold,
                  ),
                ),
              ),
              AppStyle.hGap32,
              for (var e in controller.sourceNames.entries) ...[
                Obx(
                  () => HighlightButton(
                    focusNode: sourceNodes[e.key]!,
                    text: e.value.t,
                    selected: controller.source.value == e.key,
                    onTap: () => controller.setSource(e.key),
                  ),
                ),
                AppStyle.hGap24,
              ],
              Obx(
                () => Visibility(
                  visible: controller.loading.value,
                  child: SizedBox(
                    width: 48.w,
                    height: 48.w,
                    child: CircularProgressIndicator(
                      color: Colors.white,
                      strokeWidth: 4.w,
                    ),
                  ),
                ),
              ),
              AppStyle.hGap48,
            ],
          ),
          AppStyle.vGap24,
          Expanded(
            child: Obx(() {
              if (controller.items.isEmpty) {
                return _buildEmpty();
              }
              return MasonryGridView.count(
                padding: AppStyle.edgeInsetsA48,
                itemCount: controller.items.length,
                crossAxisCount: 4,
                crossAxisSpacing: 48.w,
                mainAxisSpacing: 40.w,
                itemBuilder: (_, i) {
                  var entry = controller.items[i];
                  return ReplayItemCard(
                    entry: entry,
                    onFocus: () => controller.onFocusItem(i),
                    onTap: () => _open(entry.item),
                  );
                },
              );
            }),
          ),
        ],
      ),
    );
  }

  Widget _buildEmpty() {
    if (controller.loading.value) {
      return const SizedBox();
    }
    var error = controller.errorMsg.value;
    return Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            error.isNotEmpty
                ? error
                : "{name}没有{source}".tf({
                    "name": widget.userName.isEmpty
                        ? widget.site.name
                        : widget.userName,
                    "source":
                        (controller.sourceNames[controller.source.value] ?? "")
                            .t,
                  }),
            textAlign: TextAlign.center,
            style: AppStyle.textStyleWhite,
          ),
          if (error.isNotEmpty) ...[
            AppStyle.vGap24,
            HighlightButton(
              focusNode: retryNode,
              iconData: Icons.refresh,
              text: "重试".t,
              onTap: () => controller.reload(),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _open(LiveReplayItem item) async {
    await Get.to(
      () => ReplayPlayerPage(
        site: widget.site,
        roomId: widget.roomId,
        item: item,
      ),
    );
  }
}

/// 回放卡片：封面、时长、标题、日期、播放量
class ReplayItemCard extends StatelessWidget {
  const ReplayItemCard({
    required this.entry,
    required this.onTap,
    this.onFocus,
    super.key,
  });

  final ReplayEntry entry;
  final VoidCallback onTap;
  final VoidCallback? onFocus;

  @override
  Widget build(BuildContext context) {
    var item = entry.item;
    var focusNode = entry.focusNode;
    var time = item.displayTime;
    var relative = ReplayFormat.relativeDay(time);
    return HighlightWidget(
      focusNode: focusNode,
      color: Colors.white10,
      borderRadius: AppStyle.radius16,
      onTap: onTap,
      onFocusChange: (focused) {
        if (focused) {
          onFocus?.call();
        }
      },
      child: Obx(() {
        var focused = focusNode.isFoucsed.value;
        var sub = focused ? AppStyle.subTextStyleBlack : AppStyle.subTextStyleWhite;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            ClipRRect(
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(16.w),
                topRight: Radius.circular(16.w),
              ),
              child: Stack(
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: NetImage(item.cover, cacheWidth: 400),
                  ),
                  Positioned(
                    right: 8.w,
                    bottom: 8.w,
                    child: Container(
                      padding:
                          AppStyle.edgeInsetsH8.copyWith(top: 4.w, bottom: 4.w),
                      decoration: BoxDecoration(
                        color: Colors.black54,
                        borderRadius: AppStyle.radius8,
                      ),
                      child: Text(
                        ReplayFormat.duration(item.duration),
                        style: TextStyle(fontSize: 20.w, color: Colors.white),
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: AppStyle.edgeInsetsA20.copyWith(top: 12.w, bottom: 16.w),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    height: 72.w,
                    child: Text(
                      ReplayFormat.cleanTitle(item.title),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 26.w,
                        height: 1.35,
                        color: focused ? Colors.black : Colors.white,
                      ),
                    ),
                  ),
                  AppStyle.vGap8,
                  Text(
                    [
                      ReplayFormat.dateTime(time),
                      if (relative.isNotEmpty) relative,
                    ].join(" · "),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: sub,
                  ),
                  if (item.viewCount > 0) ...[
                    AppStyle.vGap4,
                    Text(
                      "播放 {count}".tf({
                        "count": ReplayFormat.count(item.viewCount),
                      }),
                      style: sub,
                    ),
                  ],
                ],
              ),
            ),
          ],
        );
      }),
    );
  }
}
