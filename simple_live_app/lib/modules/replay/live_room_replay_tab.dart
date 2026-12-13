import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/modules/replay/replay_list.dart';

/// 直播间里的“回放”页签：列出主播的直播回放和剪辑
class LiveRoomReplayTab extends StatefulWidget {
  final Site site;
  final String roomId;

  /// 打开回放前调用（例如暂停直播）
  final VoidCallback? beforeOpen;
  const LiveRoomReplayTab({
    required this.site,
    required this.roomId,
    this.beforeOpen,
    super.key,
  });

  @override
  State<LiveRoomReplayTab> createState() => _LiveRoomReplayTabState();
}

class _LiveRoomReplayTabState extends State<LiveRoomReplayTab>
    with AutomaticKeepAliveClientMixin {
  late final String tag = "replay_room_${widget.site.id}_${widget.roomId}";
  late final ReplayListController controller;

  @override
  void initState() {
    controller = Get.put(
      ReplayListController(site: widget.site, roomId: widget.roomId),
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
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return ReplayListView(
      controller: controller,
      onTap: (item) async {
        widget.beforeOpen?.call();
        await openReplay(
          site: widget.site,
          roomId: widget.roomId,
          item: item,
          sourceSiteId: controller.replaySource.value?.site.id,
          // 回放页沿用这个列表
          listState: controller.state,
        );
        controller.list.refresh();
      },
    );
  }
}
