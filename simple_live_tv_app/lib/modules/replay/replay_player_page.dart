import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/replay/replay_format.dart';
import 'package:simple_live_tv_app/modules/replay/replay_player_controller.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 回放播放页。遥控器：左右键快退快进（按住越来越快），OK 或播放键暂停、继续，
/// 上键显示或收起信息栏，下键或菜单键打开设置（清晰度、倍速、弹幕、分段），返回键退出
class ReplayPlayerPage extends StatefulWidget {
  const ReplayPlayerPage({
    required this.site,
    required this.roomId,
    required this.item,
    super.key,
  });

  final Site site;
  final String roomId;
  final LiveReplayItem item;

  @override
  State<ReplayPlayerPage> createState() => _ReplayPlayerPageState();
}

class _ReplayPlayerPageState extends State<ReplayPlayerPage> {
  late final String tag = "replay_player_${identityHashCode(this)}";
  late final ReplayPlayerController controller;
  Widget? _danmakuView;

  @override
  void initState() {
    super.initState();
    controller = Get.put(
      ReplayPlayerController(
        site: widget.site,
        roomId: widget.roomId,
        item: widget.item,
      ),
      tag: tag,
    );
  }

  @override
  void dispose() {
    Get.delete<ReplayPlayerController>(tag: tag);
    super.dispose();
  }

  static final _okKeys = {
    LogicalKeyboardKey.select,
    LogicalKeyboardKey.enter,
    LogicalKeyboardKey.numpadEnter,
    LogicalKeyboardKey.space,
    LogicalKeyboardKey.gameButtonA,
  };

  void _onKey(KeyEvent e) {
    var key = e.logicalKey;
    var c = controller;
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight ||
        key == LogicalKeyboardKey.mediaRewind ||
        key == LogicalKeyboardKey.mediaFastForward) {
      if (e is KeyUpEvent) {
        c.commitSeek();
      } else {
        c.pressSeek(
          forward: key == LogicalKeyboardKey.arrowRight ||
              key == LogicalKeyboardKey.mediaFastForward,
          repeat: e is KeyRepeatEvent,
        );
      }
      return;
    }
    // 其余按键按住不放时只算一次
    if (e is! KeyDownEvent) {
      return;
    }
    if (c.errorMsg.value.isNotEmpty && _okKeys.contains(key)) {
      c.load();
      return;
    }
    if (_okKeys.contains(key) || key == LogicalKeyboardKey.mediaPlayPause) {
      c.togglePlay();
      return;
    }
    if (key == LogicalKeyboardKey.mediaPlay) {
      c.player.play();
      return;
    }
    if (key == LogicalKeyboardKey.mediaPause) {
      c.player.pause();
      return;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      c.toggleOverlay();
      return;
    }
    if (key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.contextMenu ||
        key == LogicalKeyboardKey.keyM) {
      _showSettings();
      return;
    }
  }

  Future<void> _showSettings() async {
    var c = controller;
    c.focusNode.unfocus();
    await Utils.showSystemRightDialog(
      width: 800.w,
      child: _ReplaySettingsPanel(controller: c),
    );
    if (mounted) {
      c.focusNode.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return KeyboardListener(
      focusNode: controller.focusNode,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          children: [
            Positioned.fill(
              child: Video(
                controller: controller.videoController,
                controls: NoVideoControls,
                fit: BoxFit.contain,
                pauseUponEnteringBackgroundMode: true,
                resumeUponEnteringForegroundMode: false,
              ),
            ),
            _buildDanmaku(),
            _buildState(),
            Obx(() => _buildSeekTip()),
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              child: Obx(() => _buildOverlay()),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildDanmaku() {
    _danmakuView ??= DanmakuScreen(
      createdController: controller.attachDanmaku,
      option: controller.danmakuOption,
    );
    var settings = AppSettingsController.instance;
    return Positioned.fill(
      child: Obx(
        () => Offstage(
          offstage: !controller.showDanmaku.value,
          child: Padding(
            // 与直播间相同：边距按手机的数值放大一倍
            padding: EdgeInsets.only(
              top: (settings.danmuTopMargin.value * 2).w,
              bottom: (settings.danmuBottomMargin.value * 2).w,
            ),
            child: _danmakuView!,
          ),
        ),
      ),
    );
  }

  /// 读取中、缓冲中、出错
  Widget _buildState() {
    return Positioned.fill(
      child: Obx(() {
        var c = controller;
        if (c.errorMsg.value.isNotEmpty) {
          return Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  c.errorMsg.value,
                  textAlign: TextAlign.center,
                  style: AppStyle.textStyleWhite,
                ),
                AppStyle.vGap24,
                Text(
                  "按 OK 键重试，返回键退出".t,
                  style: AppStyle.subTextStyleWhite,
                ),
              ],
            ),
          );
        }
        if (c.loading.value || c.buffering.value) {
          return Center(
            child: SizedBox(
              width: 64.w,
              height: 64.w,
              child: CircularProgressIndicator(
                color: Colors.white,
                strokeWidth: 4.w,
              ),
            ),
          );
        }
        return const SizedBox();
      }),
    );
  }

  Widget _buildSeekTip() {
    var target = controller.seekTarget.value;
    if (target == null) {
      return const SizedBox();
    }
    var total = controller.duration.value.inSeconds;
    var forward = target >= controller.position.value.inMilliseconds;
    return Align(
      alignment: const Alignment(0, -0.6),
      child: Container(
        padding: AppStyle.edgeInsetsA24.copyWith(left: 40.w, right: 40.w),
        decoration: BoxDecoration(
          color: Colors.black54,
          borderRadius: AppStyle.radius16,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              forward ? Icons.fast_forward : Icons.fast_rewind,
              color: Colors.white,
              size: 56.w,
            ),
            AppStyle.hGap16,
            Text(
              "${ReplayFormat.duration(target ~/ 1000, withHours: total >= 3600)}"
              " / ${ReplayFormat.duration(total)}",
              style: TextStyle(fontSize: 40.w, color: Colors.white),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildOverlay() {
    var c = controller;
    var visible = c.overlay.value ||
        !c.playing.value ||
        c.seekTarget.value != null;
    if (!visible) {
      return const SizedBox();
    }
    var total = c.duration.value.inMilliseconds;
    var shown = c.seekTarget.value ?? c.position.value.inMilliseconds;
    var withHours = total >= 3600 * 1000;
    var d = c.detail.value;
    var title = ReplayFormat.cleanTitle(d?.title ?? c.item.title);
    var parts = d?.parts.length ?? 0;
    return Container(
      padding: AppStyle.edgeInsetsA48.copyWith(top: 96.w),
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.transparent, Colors.black87],
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            parts > 1
                ? "$title · ${ReplayFormat.partLabel(d!.parts[c.partIndex.value].title, c.partIndex.value, d.title)}"
                : title,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: AppStyle.titleStyleWhite.copyWith(fontSize: 36.w),
          ),
          AppStyle.vGap8,
          Text(
            [
              if ((d?.userName ?? c.item.userName).isNotEmpty)
                d?.userName ?? c.item.userName,
              ReplayFormat.dateTime(d?.displayTime ?? c.item.displayTime),
            ].join(" · "),
            style: AppStyle.subTextStyleWhite,
          ),
          AppStyle.vGap24,
          ClipRRect(
            borderRadius: AppStyle.radius4,
            child: LinearProgressIndicator(
              value: total > 0 ? (shown / total).clamp(0.0, 1.0) : 0,
              minHeight: 8.w,
              color: Colors.white,
              backgroundColor: Colors.white24,
            ),
          ),
          AppStyle.vGap16,
          Row(
            children: [
              Icon(
                c.playing.value ? Icons.play_arrow : Icons.pause,
                color: Colors.white,
                size: 40.w,
              ),
              AppStyle.hGap12,
              Text(
                "${ReplayFormat.duration(shown ~/ 1000, withHours: withHours)}"
                " / ${ReplayFormat.duration(total ~/ 1000)}",
                style: AppStyle.textStyleWhite,
              ),
              if (c.rate.value != 1.0) ...[
                AppStyle.hGap16,
                Text("${c.rate.value}x", style: AppStyle.textStyleWhite),
              ],
              const Spacer(),
              Text(
                "左右键快退快进，按住更快 · OK 暂停 · 下键设置".t,
                style: AppStyle.subTextStyleWhite,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

/// 回放的设置：清晰度、倍速、弹幕开关、分段
class _ReplaySettingsPanel extends StatelessWidget {
  const _ReplaySettingsPanel({required this.controller});

  final ReplayPlayerController controller;

  @override
  Widget build(BuildContext context) {
    var c = controller;
    var qualityNode = AppFocusNode();
    var rateNode = AppFocusNode();
    var danmakuNode = AppFocusNode();
    var partNode = AppFocusNode();
    const onOff = {false: "关", true: "开"};
    return Column(
      children: [
        AppStyle.vGap24,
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
              "设置".t,
              style: AppStyle.titleStyleWhite.copyWith(
                fontSize: 36.w,
                fontWeight: FontWeight.bold,
              ),
            ),
            const Spacer(),
          ],
        ),
        Expanded(
          child: ListView(
            padding: AppStyle.edgeInsetsA48,
            children: [
              Obx(
                () => SettingsItemWidget(
                  foucsNode: danmakuNode,
                  autofocus: true,
                  title: "弹幕".t,
                  items: onOff.map((k, v) => MapEntry(k, v.t)),
                  value: c.showDanmaku.value,
                  onChanged: (e) => c.setShowDanmaku(e as bool),
                ),
              ),
              if (c.qualities.length > 1) ...[
                AppStyle.vGap24,
                Obx(
                  () => SettingsItemWidget(
                    foucsNode: qualityNode,
                    title: "清晰度".t,
                    items: {
                      for (var q in c.qualities)
                        if (q.available || q.id == c.quality.value)
                          q.id: qualityName(q.name),
                    },
                    value: c.quality.value,
                    onChanged: (e) => c.setQuality(e as int),
                  ),
                ),
              ],
              AppStyle.vGap24,
              Obx(
                () => SettingsItemWidget(
                  foucsNode: rateNode,
                  title: "播放速度".t,
                  items: {
                    for (var r in ReplayPlayerController.rates)
                      r: r == 1.0 ? "正常".t : "${r}x",
                  },
                  value: c.rate.value,
                  onChanged: (e) => c.setRate(e as double),
                ),
              ),
              if ((c.detail.value?.parts.length ?? 0) > 1) ...[
                AppStyle.vGap24,
                Obx(
                  () => SettingsItemWidget(
                    foucsNode: partNode,
                    title: "分段".t,
                    items: {
                      for (var i = 0; i < c.detail.value!.parts.length; i++)
                        i: ReplayFormat.partLabel(
                          c.detail.value!.parts[i].title,
                          i,
                          c.detail.value!.title,
                        ),
                    },
                    value: c.partIndex.value,
                    onChanged: (e) => c.setPart(e as int),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
