import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/controller/playback_settings.dart';
import 'package:simple_live_tv_app/app/volume_boost.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/room_auto_exit.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 更多播放设置：后台暂停、追帧加速、音量增强、视频信息、HTTPS 链接、定时关闭、
/// 播放器高级设置（自定义 vo、ao、hwdec，都从列表里选）
class PlaybackSettingsPage extends StatefulWidget {
  const PlaybackSettingsPage({super.key});

  @override
  State<PlaybackSettingsPage> createState() => _PlaybackSettingsPageState();
}

class _PlaybackSettingsPageState extends State<PlaybackSettingsPage> {
  final _nodes = <String, AppFocusNode>{};

  AppFocusNode _node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  /// 追帧最高倍速、目标缓冲的选项（手机上是滑块，电视用列表）
  static const _maxRates = [1.1, 1.2, 1.3, 1.5, 1.75, 2.0];
  static const _targets = [1.0, 1.5, 2.0, 3.0, 4.0, 5.0, 8.0, 10.0];

  /// 设置里的定时关闭时间（分钟）
  static const _exitMinutes = [15, 30, 45, 60, 90, 120, 180, 240];

  @override
  void dispose() {
    for (var node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Map<bool, String> get _onOff => {false: "关".t, true: "开".t};

  Widget _title(String text) => Padding(
        padding: AppStyle.edgeInsetsH20.copyWith(top: 24.w, bottom: 24.w),
        child: Text(
          text,
          style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
        ),
      );

  @override
  Widget build(BuildContext context) {
    var settings = PlaybackSettings.instance;
    var app = AppSettingsController.instance;
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: _node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                onTap: () => Get.back(),
              ),
              AppStyle.hGap32,
              Text(
                "更多播放设置".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
            ],
          ),
          Expanded(
            child: SizedBox(
              width: 900.w,
              child: ListView(
                padding: AppStyle.edgeInsetsA48,
                children: [
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("autoPause"),
                      autofocus: true,
                      title: "进入后台自动暂停".t,
                      subtitle: "回到直播间时重新拉流，回到最新画面".t,
                      items: _onOff,
                      value: app.playerAutoPause.value,
                      onChanged: (e) => app.setPlayerAutoPause(e),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("catchUp"),
                      title: "追帧加速".t,
                      subtitle: "画面落后时加快播放，卡住加载时恢复正常速度".t,
                      items: _onOff,
                      value: settings.liveCatchUp.value,
                      onChanged: (e) => settings.setLiveCatchUp(e),
                    ),
                  ),
                  Obx(
                    () => Visibility(
                      visible: settings.liveCatchUp.value,
                      child: Column(
                        children: [
                          AppStyle.vGap24,
                          SettingsItemWidget(
                            foucsNode: _node("maxRate"),
                            title: "最高倍速".t,
                            items: {
                              for (var e in _maxRates)
                                e: "${e.toStringAsFixed(2)}x",
                            },
                            value: PlaybackSettings.nearest(
                              _maxRates,
                              settings.liveCatchUpMaxRate.value,
                            ),
                            onChanged: (e) =>
                                settings.setLiveCatchUpMaxRate(e),
                          ),
                          AppStyle.vGap24,
                          SettingsItemWidget(
                            foucsNode: _node("target"),
                            title: "目标缓冲".t,
                            subtitle:
                                "缓冲超过这个值 1 秒以上就加速。越小越接近实时，也越容易卡；HLS 线路最少按 4 秒算"
                                    .t,
                            items: {
                              for (var e in _targets)
                                e: "{liveCatchUpTarget}秒".tf({
                                  "liveCatchUpTarget": e.toStringAsFixed(1),
                                }),
                            },
                            value: PlaybackSettings.nearest(
                              _targets,
                              settings.liveCatchUpTarget.value,
                            ),
                            onChanged: (e) => settings.setLiveCatchUpTarget(e),
                          ),
                        ],
                      ),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("boost"),
                      title: "音量增强".t,
                      subtitle: "电视音量开到最大还嫌小时，放大播放器的声音".t,
                      items: {
                        for (var e in VolumeBoost.options)
                          e: e == 100 ? "关".t : "$e%",
                      },
                      value: VolumeBoost.gain,
                      onChanged: (e) => settings.setVolumeBoost(e),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("stats"),
                      title: "显示视频信息（帧率、码率等）".t,
                      subtitle: "在画面左上角显示分辨率、帧率、码率、丢帧、缓冲、网速和节点".t,
                      items: _onOff,
                      value: settings.playerVideoStats.value,
                      onChanged: (e) => settings.setPlayerVideoStats(e),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("https"),
                      title: "使用HTTPS链接".t,
                      subtitle: "把 http 链接换成 https".t,
                      items: _onOff,
                      value: settings.playerForceHttps.value,
                      onChanged: (e) => settings.setPlayerForceHttps(e),
                    ),
                  ),
                  _title("定时关闭".t),
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("autoExit"),
                      title: "启用定时关闭".t,
                      subtitle: "到时间后停止播放并关闭应用，关闭前可以延迟".t,
                      items: _onOff,
                      value: app.autoExitEnable.value,
                      onChanged: (e) => app.setAutoExitEnable(e),
                    ),
                  ),
                  Obx(
                    () => Visibility(
                      visible: app.autoExitEnable.value,
                      child: Padding(
                        padding: AppStyle.edgeInsetsT24,
                        child: SettingsItemWidget(
                          foucsNode: _node("autoExitTime"),
                          title: "自动关闭时间".t,
                          subtitle: "从进入直播间开始倒计时".t,
                          items: {
                            for (var e in {
                              ..._exitMinutes,
                              app.autoExitDuration.value,
                            }.toList()
                              ..sort())
                              e: RoomAutoExit.durationText(e),
                          },
                          value: app.autoExitDuration.value,
                          onChanged: (e) => app.setAutoExitDuration(e),
                        ),
                      ),
                    ),
                  ),
                  _title("播放器高级设置".t),
                  Padding(
                    padding: AppStyle.edgeInsetsH20.copyWith(bottom: 24.w),
                    child: Text(
                      "不清楚这些选项的作用就先别改。重新进入直播间后生效；"
                              "画面黑屏、卡顿时可以换几种组合试试"
                          .t,
                      style: AppStyle.textStyleWhite.copyWith(
                        fontSize: 24.w,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("custom"),
                      title: "自定义输出驱动与硬件加速".t,
                      subtitle: "关闭时按上一页的“硬件解码”“兼容模式”".t,
                      items: _onOff,
                      value: settings.customPlayerOutput.value,
                      onChanged: (e) => settings.setCustomPlayerOutput(e),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("vo"),
                      title: "视频输出驱动(--vo)".t,
                      subtitle:
                          "mediacodec_embed 要配合硬件解码器 mediacodec".t,
                      items: _withCurrent(
                        PlaybackSettings.videoOutputDrivers,
                        settings.videoOutputDriver.value,
                      ),
                      value: settings.videoOutputDriver.value,
                      onChanged: (e) => settings.setVideoOutputDriver(e),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("ao"),
                      title: "音频输出驱动(--ao)".t,
                      items: _withCurrent(
                        PlaybackSettings.audioOutputDrivers,
                        settings.audioOutputDriver.value,
                      ),
                      value: settings.audioOutputDriver.value,
                      onChanged: (e) => settings.setAudioOutputDriver(e),
                    ),
                  ),
                  AppStyle.vGap24,
                  Obx(
                    () => SettingsItemWidget(
                      foucsNode: _node("hwdec"),
                      title: "硬件解码器(--hwdec)".t,
                      subtitle: "no 是软件解码".t,
                      items: _withCurrent(
                        PlaybackSettings.hardwareDecoders,
                        settings.videoHardwareDecoder.value,
                      ),
                      value: settings.videoHardwareDecoder.value,
                      onChanged: (e) => settings.setVideoHardwareDecoder(e),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// 选项里加上现在存的值（同步来的、列表里没有的），左右键切换时不出错
  Map<String, String> _withCurrent(Map<String, String> items, String current) =>
      items.containsKey(current) ? items : {...items, current: current};
}
