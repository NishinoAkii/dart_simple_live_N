import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/capture/capture_scope.dart';
import 'package:simple_live_app/app/capture/capture_settings.dart';
import 'package:simple_live_app/app/capture/capture_widgets.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';
import 'package:simple_live_app/modules/replay/replay_controls.dart';
import 'package:simple_live_app/modules/replay/replay_danmaku_panel.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/modules/replay/replay_list.dart';
import 'package:simple_live_app/modules/replay/replay_parts.dart';
import 'package:simple_live_app/widgets/adaptive_tab_bar.dart';
import 'package:simple_live_app/widgets/collapsible_block.dart';
import 'package:simple_live_app/widgets/keep_alive_wrapper.dart';
import 'package:simple_live_app/widgets/ios_pip_placeholder.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/resizable_side_panel.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 直播回放播放页
class ReplayPage extends GetView<ReplayController> {
  const ReplayPage({super.key});

  @override
  Widget build(BuildContext context) {
    var wide = MediaQuery.of(context).size.width >= 900;
    // 焦点在侧栏（弹幕、评论、回放列表）时，方向键、空格等仍交给播放器
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) =>
          controller.pageKeyHandler?.call(event) ?? KeyEventResult.ignored,
      child: _buildScaffold(context, wide),
    );
  }

  Widget _buildScaffold(BuildContext context, bool wide) {
    var scope = controller.capture.scope;
    // 截图范围选“完整窗口”时截整个页面
    return CaptureLayerBox(
      scope: scope,
      layer: CaptureLayer.page,
      child: Scaffold(
        appBar: AppBar(
          // 返回键右边：显示、隐藏视频信息
          leadingWidth: CaptureLeading.widthOf(context),
          leading: CaptureLeading(controller: controller.capture),
          title: Obx(
            () => Text(
              [
                ReplayFormat.cleanTitle(
                    controller.detail.value?.title ?? "直播回放".t),
                // 多P时标出当前第几P
                if ((controller.detail.value?.parts.length ?? 0) > 1)
                  "P${controller.partIndex.value + 1}/${controller.detail.value!.parts.length}",
              ].join(" · "),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 16),
            ),
          ),
          actions: [
            // 截图、录屏（点一下开始，再点一下停止）
            CaptureScreenshotButton(controller: controller.capture),
            CaptureRecordButton(controller: controller.capture),
            if (wide)
              Obx(
                () => IconButton(
                  tooltip: controller.showPanel.value ? "收起侧栏".t : "展开侧栏".t,
                  icon: Icon(
                    controller.showPanel.value
                        ? Icons.keyboard_double_arrow_right
                        : Icons.keyboard_double_arrow_left,
                  ),
                  onPressed: controller.togglePanel,
                ),
              ),
          ],
        ),
        body: wide
            ? Row(
                // 必须拉伸：否则播放器高度不受约束，画面和弹幕会被压成 0 高度
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: _buildPlayer(context)),
                  Obx(
                    () => Visibility(
                      visible: controller.showPanel.value,
                      maintainState: true,
                      child: CaptureLayerBox(
                        scope: scope,
                        layer: CaptureLayer.sidePanel,
                        child: ResizableSidePanel(
                          storageKey: "ReplaySidePanelWidth",
                          defaultWidth: 400,
                          child: _buildPanel(context),
                        ),
                      ),
                    ),
                  ),
                ],
              )
            : Column(
                children: [
                  AspectRatio(
                    aspectRatio: 16 / 9,
                    child: _buildPlayer(context),
                  ),
                  Expanded(
                    child: CaptureLayerBox(
                      scope: scope,
                      layer: CaptureLayer.sidePanel,
                      child: _buildPanel(context),
                    ),
                  ),
                ],
              ),
      ),
    );
  }

  // ---------------- 播放器 ----------------

  Widget _buildPlayer(BuildContext context) {
    return Container(
      color: Colors.black,
      child: Stack(
        fit: StackFit.passthrough,
        children: [
          // 截完整窗口时视频换成截到的那一帧（纹理截不了）
          CaptureVideoMask(
            scope: controller.capture.scope,
            child: Obx(
              () => Video(
                key: controller.videoKey,
                controller: controller.videoController,
                // 画中画时切到后台不能暂停
                pauseUponEnteringBackgroundMode:
                    AppSettingsController.instance.playerAutoPause.value &&
                        !(controller.iosPip?.active.value ?? false),
                resumeUponEnteringForegroundMode:
                    AppSettingsController.instance.playerAutoPause.value,
                // 全屏页面会复用这里的控制层（含弹幕层）
                controls: (state) =>
                    ReplayPlayerControls(controller: controller),
                onEnterFullscreen: () {
                  controller.fullscreenShown = true;
                  return controller.replayFullscreen.enter();
                },
                onExitFullscreen: () {
                  controller.fullscreenShown = false;
                  return controller.replayFullscreen.exit();
                },
              ),
            ),
          ),
          // iOS 画中画开着时应用内显示黑屏和提示
          IosPipPlaceholder(session: controller.iosPip),
        ],
      ),
    );
  }

  // ---------------- 信息与列表 ----------------

  /// 侧栏：弹幕（随播放滚动、可搜索）/ 评论（平台支持时）/ 回放（信息、分P、更多回放）
  Widget _buildPanel(BuildContext context) {
    return Obx(() {
      controller.detail.value;
      var tabs = <(String, Widget)>[
        ("弹幕".t, ReplayDanmakuPanel(controller: controller)),
        ("回放".t, _buildReplayTab(context)),
      ];
      return ReplayPanelTabs(
        names: [for (var tab in tabs) tab.$1],
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            AdaptiveTabBar(
              tabs: [for (var tab in tabs) Tab(text: tab.$1)],
            ),
            Expanded(
              child: TabBarView(
                children: [
                  for (var tab in tabs) KeepAliveWrapper(child: tab.$2),
                ],
              ),
            ),
          ],
        ),
      );
    });
  }

  Widget _buildReplayTab(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 视频信息可以折叠成一行，给下面的回放列表腾地方（各种布局都是这一块）
        Obx(() {
          var detail = controller.detail.value;
          var settings = AppSettingsController.instance;
          if (detail == null) {
            return const SizedBox(height: 8);
          }
          return CollapsibleBlock(
            isCollapsed: settings.replayInfoCollapsed.value,
            onChanged: settings.setReplayInfoCollapsed,
            expanded: _buildInfo(context, detail),
            collapsed: Text(
              ReplayFormat.cleanTitle(detail.title),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
            ),
          );
        }),
        const Divider(height: 1),
        Padding(
          padding: AppStyle.edgeInsetsA12.copyWith(bottom: 0),
          child: Text(
            "更多回放".t,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
        ),
        Expanded(
          child: Obx(() {
            var detail = controller.detail.value;
            return ReplayListView(
              controller: controller.listController,
              currentId: controller.replayId.value,
              onTap: controller.switchReplay,
              // 多P回放：分P列表跟在列表里当前回放的下面
              currentFooter: detail != null && detail.parts.length > 1
                  ? ReplayPartList(
                      detail: detail,
                      partIndex: controller.partIndex,
                      positions: controller.partPositions,
                      onSelect: controller.playPart,
                    )
                  : null,
            );
          }),
        ),
      ],
    );
  }

  Widget _buildInfo(BuildContext context, LiveReplayDetail detail) {
    const grey = TextStyle(fontSize: 12, color: Colors.grey);
    var liveTime = detail.liveTime;
    var relative = ReplayFormat.relativeDay(detail.displayTime);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 4),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ReplayFormat.cleanTitle(detail.title),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold),
          ),
          AppStyle.vGap8,
          Row(
            children: [
              NetImage(detail.userAvatar,
                  width: 20, height: 20, borderRadius: 10),
              AppStyle.hGap8,
              Flexible(
                child: Text(
                  detail.userName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13),
                ),
              ),
            ],
          ),
          AppStyle.vGap8,
          Row(
            children: [
              const Icon(Icons.event, size: 14, color: Colors.grey),
              AppStyle.hGap4,
              Flexible(
                child: Text(
                  [
                    "${liveTime != null ? "直播于".t : "发布于".t} ${ReplayFormat.dateTime(detail.displayTime)}",
                    if (relative.isNotEmpty) relative,
                  ].join(" · "),
                  style: grey,
                ),
              ),
            ],
          ),
          if (liveTime != null) ...[
            AppStyle.vGap4,
            Text(
              "上传于 {dateTime}".tf({"dateTime": ReplayFormat.dateTime(detail.publishTime)}),
              style: grey,
            ),
          ],
          AppStyle.vGap4,
          Text(
            "弹幕 {count} · 播放 {count2}".tf({"count": ReplayFormat.count(detail.danmakuCount), "count2": ReplayFormat.count(detail.viewCount)}),
            style: grey,
          ),
        ],
      ),
    );
  }
}

/// 侧栏的标签页。标签增减时（换到支持或不支持评论的平台）留在原来所在的标签上：
/// [DefaultTabController] 只按序号保留，在前面插入“评论”后会停到别的标签，
/// 所以标签变了就按名字找回原来的标签，重新建一个从那里开始的 [DefaultTabController]
/// （只会构建要显示的那一页，不会顺带打开评论页发出请求）
class ReplayPanelTabs extends StatefulWidget {
  final List<String> names;

  /// 标签栏和标签页（使用上层的 [DefaultTabController]）
  final Widget child;
  const ReplayPanelTabs({
    required this.names,
    required this.child,
    super.key,
  });

  @override
  State<ReplayPanelTabs> createState() => _ReplayPanelTabsState();
}

class _ReplayPanelTabsState extends State<ReplayPanelTabs> {
  /// 当前所在标签的名字
  String _selected = "";

  @override
  Widget build(BuildContext context) {
    var names = widget.names;
    return DefaultTabController(
      key: ValueKey(names.join("|")),
      length: names.length,
      initialIndex: math.max(0, names.indexOf(_selected)),
      child: _TabIndexListener(
        onChanged: (index) {
          if (index < names.length) {
            _selected = names[index];
          }
        },
        child: widget.child,
      ),
    );
  }
}

/// 把 [DefaultTabController] 的当前序号报给上层
class _TabIndexListener extends StatefulWidget {
  final ValueChanged<int> onChanged;
  final Widget child;
  const _TabIndexListener({required this.onChanged, required this.child});

  @override
  State<_TabIndexListener> createState() => _TabIndexListenerState();
}

class _TabIndexListenerState extends State<_TabIndexListener> {
  TabController? _tabs;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    var tabs = DefaultTabController.of(context);
    if (tabs != _tabs) {
      _tabs?.removeListener(_notify);
      _tabs = tabs..addListener(_notify);
      _notify();
    }
  }

  @override
  void dispose() {
    _tabs?.removeListener(_notify);
    super.dispose();
  }

  void _notify() {
    var tabs = _tabs;
    if (tabs != null) {
      widget.onChanged(tabs.index);
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
