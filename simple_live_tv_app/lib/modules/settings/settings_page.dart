import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/play_prefs.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/account/account_settings_view.dart';
import 'package:simple_live_tv_app/modules/settings/about_settings.dart';
import 'package:simple_live_tv_app/modules/settings/appearance_settings_view.dart';
import 'package:simple_live_tv_app/modules/settings/danmaku_more_settings.dart';
import 'package:simple_live_tv_app/modules/settings/kernel_relay_settings.dart';
import 'package:simple_live_tv_app/modules/settings/playback_settings_page.dart';
import 'package:simple_live_tv_app/modules/settings/settings_controller.dart';
import 'package:simple_live_tv_app/modules/settings/sync_entry_tiles.dart';
import 'package:simple_live_tv_app/modules/watch_time/watch_time_page.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

class SettingsPage extends GetView<SettingsController> {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: AppFocusNode(),
                iconData: Icons.arrow_back,
                text: "返回".t,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "设置".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              AppStyle.hGap24,
              const Spacer(),
            ],
          ),
          AppStyle.vGap48,
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Obx(
                () => HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.play_circle_outline,
                  text: "播放".t,
                  selected: controller.tabIndex.value == 0,
                  onTap: () {
                    controller.tabController.animateTo(0);
                  },
                ),
              ),
              AppStyle.hGap32,
              Obx(
                () => HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.subtitles_outlined,
                  text: "弹幕".t,
                  selected: controller.tabIndex.value == 1,
                  onTap: () {
                    controller.tabController.animateTo(1);
                  },
                ),
              ),
              AppStyle.hGap32,
              Obx(
                () => HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.favorite_border,
                  text: "关注".t,
                  selected: controller.tabIndex.value == 2,
                  onTap: () {
                    controller.tabController.animateTo(2);
                  },
                ),
              ),
              AppStyle.hGap32,
              Obx(
                () => HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.account_circle_outlined,
                  selected: controller.tabIndex.value == 3,
                  text: "账号".t,
                  onTap: () {
                    controller.tabController.animateTo(3);
                  },
                ),
              ),
              AppStyle.hGap32,
              Obx(
                () => HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.palette_outlined,
                  selected: controller.tabIndex.value == 4,
                  text: "界面".t,
                  onTap: () {
                    controller.tabController.animateTo(4);
                  },
                ),
              ),
              AppStyle.hGap32,
              Obx(
                () => HighlightButton(
                  focusNode: AppFocusNode(),
                  iconData: Icons.info_outline,
                  selected: controller.tabIndex.value == 5,
                  text: "关于".t,
                  onTap: () {
                    controller.tabController.animateTo(5);
                  },
                ),
              ),
            ],
          ),
          Expanded(
              child: SizedBox(
            width: 800.w,
            child: TabBarView(
              controller: controller.tabController,
              children: [
                buildPlayerSettings(),
                buildDanmakuSettings(),
                buildFollowSettings(),
                buildAccountSettings(),
                const AppearanceSettingsView(),
                buildAbout(),
              ],
            ),
          )),
        ],
      ),
    );
  }

  Widget buildPlayerSettings() {
    return ListView(
      padding: AppStyle.edgeInsetsA48,
      children: [
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.hardwareDecodeFocusNode,
            autofocus: controller.hardwareDecodeFocusNode.isFoucsed.value,
            title: "硬件解码".t,
            items: {
              0: "关".t,
              1: "开".t,
            },
            value: AppSettingsController.instance.hardwareDecode.value ? 1 : 0,
            onChanged: (e) {
              AppSettingsController.instance
                  .setHardwareDecode(e == 1 ? true : false);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.compatibleModeFocusNode,
            autofocus: controller.compatibleModeFocusNode.isFoucsed.value,
            title: "兼容模式".t,
            items: {
              0: "关".t,
              1: "开".t,
            },
            value:
                AppSettingsController.instance.playerCompatMode.value ? 1 : 0,
            onChanged: (e) {
              AppSettingsController.instance
                  .setPlayerCompatMode(e == 1 ? true : false);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.scaleFoucsNode,
            autofocus: controller.scaleFoucsNode.isFoucsed.value,
            title: "画面比例".t,
            items: {
              0: "适应".t,
              1: "拉伸".t,
              2: "铺满".t,
              3: "16:9",
              4: "4:3",
            },
            value: AppSettingsController.instance.scaleMode.value,
            onChanged: (e) {
              AppSettingsController.instance.setScaleMode(e);
            },
          ),
        ),
        // 播放内核、Kick 直播加速
        const KernelRelaySettings(),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.defaultQualityFocusNode,
            autofocus: controller.defaultQualityFocusNode.isFoucsed.value,
            title: "默认清晰度".t,
            items: {
              0: "最低画质".t,
              1: "中等画质".t,
              2: "最高画质".t,
              3: "记住上次".t,
            },
            // 选了记住上次时，没记过的平台还按原来选的档位
            value: PlayPrefs.instance.rememberQuality.value
                ? 3
                : AppSettingsController.instance.qualityLevel.value,
            onChanged: (e) {
              PlayPrefs.instance.setRememberQuality(e == 3);
              if (e != 3) {
                AppSettingsController.instance.setQualityLevel(e);
              }
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.playWithLoginFocusNode,
            autofocus: controller.playWithLoginFocusNode.isFoucsed.value,
            title: "播放时使用登录账号".t,
            subtitle:
                "开启时按登录账号获取清晰度和播放地址，可观看需登录的清晰度。关闭后按游客获取，弹幕仍使用登录账号"
                    .t,
            items: {
              0: "关".t,
              1: "开".t,
            },
            value: AppSettingsController.instance.playWithLogin.value ? 1 : 0,
            onChanged: (e) {
              AppSettingsController.instance.setPlayWithLogin(e == 1);
            },
          ),
        ),
        AppStyle.vGap24,
        HighlightListTile(
          focusNode: AppFocusNode(),
          title: "更多播放设置".t,
          subtitle: "后台暂停、追帧加速、音量增强、视频信息、定时关闭、播放器高级设置".t,
          onTap: () => Get.to(() => const PlaybackSettingsPage()),
        ),
      ],
    );
  }

  Widget buildFollowSettings() {
    return ListView(
      padding: AppStyle.edgeInsetsA48,
      children: [
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.autoUpdateFollowEnableFocusNode,
            autofocus:
                controller.autoUpdateFollowEnableFocusNode.isFoucsed.value,
            title: "自动更新关注".t,
            items: {
              0: "关".t,
              1: "开".t,
            },
            value: AppSettingsController.instance.autoUpdateFollowEnable.value
                ? 1
                : 0,
            onChanged: (e) {
              AppSettingsController.instance
                  .setAutoUpdateFollowEnable(e == 1 ? true : false);
              FollowUserService.instance.initTimer();
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.autoUpdateFollowDurationFocusNode,
            autofocus:
                controller.autoUpdateFollowDurationFocusNode.isFoucsed.value,
            title: "自动更新间隔".t,
            items: {
              for (var m in const [5, 10, 15, 20, 25, 30])
                m: "{m} 分钟".tf({"m": m}),
              60: "{h} 小时".tf({"h": 1}),
            },
            value:
                AppSettingsController.instance.autoUpdateFollowDuration.value,
            onChanged: (e) {
              AppSettingsController.instance.setAutoUpdateFollowDuration(e);
              FollowUserService.instance.initTimer();
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.updateFollowThreadFocusNode,
            autofocus: controller.updateFollowThreadFocusNode.isFoucsed.value,
            title: "更新线程数".t,
            items: const {
              1: "1",
              2: "2",
              3: "3",
              4: "4",
              6: "6",
              8: "8",
              10: "10",
              12: "12",
            },
            value: AppSettingsController.instance.updateFollowThreadCount.value,
            onChanged: (e) {
              AppSettingsController.instance.setUpdateFollowThreadCount(e);
            },
          ),
        ),
        // 开播提醒、观看时长
        ...buildLiveNoticeSettings(),
      ],
    );
  }

  List<Widget> buildLiveNoticeSettings() {
    var notice = LiveNoticeService.maybe;
    return [
      if (notice != null) ...[
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.liveNotifyFocusNode,
            autofocus: controller.liveNotifyFocusNode.isFoucsed.value,
            title: "开播提醒".t,
            subtitle: "在手机或关注卡片上（菜单键）订阅的主播开播时，在画面右上角提示，按菜单键观看".t,
            items: {0: "关".t, 1: "开".t},
            value: notice.enabled.value ? 1 : 0,
            onChanged: (e) => notice.setEnabled(e == 1),
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.liveNotifyIntervalFocusNode,
            autofocus: controller.liveNotifyIntervalFocusNode.isFoucsed.value,
            title: "开播检查间隔".t,
            items: {
              for (var m in LiveNoticeService.intervals)
                m: "{m} 分钟".tf({"m": m}),
            },
            value: notice.interval.value,
            onChanged: (e) => notice.setInterval(e as int),
          ),
        ),
      ],
      AppStyle.vGap24,
      HighlightListTile(
        focusNode: controller.watchTimeFocusNode,
        title: "观看时长".t,
        subtitle: "各直播间看了多久，按本周、本月、今年或累计统计".t,
        trailing: const Icon(Icons.chevron_right),
        onTap: WatchTimePage.open,
      ),
    ];
  }

  Widget buildDanmakuSettings() {
    return ListView(
      padding: AppStyle.edgeInsetsA48,
      children: [
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.danmakuFoucsNode,
            autofocus: controller.danmakuFoucsNode.isFoucsed.value,
            title: "弹幕开关".t,
            items: {
              0: "关".t,
              1: "开".t,
            },
            value: AppSettingsController.instance.danmuEnable.value ? 1 : 0,
            onChanged: (e) {
              AppSettingsController.instance.setDanmuEnable(e == 1);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.danmakuSizeFoucsNode,
            autofocus: controller.danmakuSizeFoucsNode.isFoucsed.value,
            title: "弹幕大小".t,
            items: {
              24.0: "24",
              32.0: "32",
              40.0: "40",
              48.0: "48",
              56.0: "56",
              64.0: "64",
              72.0: "72",
            },
            value: AppSettingsController.instance.danmuSize.value,
            onChanged: (e) {
              AppSettingsController.instance.setDanmuSize(e);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.danmakuSpeedFoucsNode,
            autofocus: controller.danmakuSpeedFoucsNode.isFoucsed.value,
            title: "弹幕速度".t,
            items: {
              18.0: "很慢".t,
              14.0: "较慢".t,
              12.0: "慢".t,
              10.0: "正常".t,
              8.0: "快".t,
              6.0: "较快".t,
              4.0: "很快".t,
            },
            value: AppSettingsController.instance.danmuSpeed.value,
            onChanged: (e) {
              AppSettingsController.instance.setDanmuSpeed(e);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.danmakuAreaFoucsNode,
            autofocus: controller.danmakuAreaFoucsNode.isFoucsed.value,
            title: "显示区域".t,
            items: {
              0.25: "1/4",
              0.5: "1/2",
              0.75: "3/4",
              1.0: "全屏".t,
            },
            value: AppSettingsController.instance.danmuArea.value,
            onChanged: (e) {
              AppSettingsController.instance.setDanmuArea(e);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.danmakuOpacityFoucsNode,
            autofocus: controller.danmakuOpacityFoucsNode.isFoucsed.value,
            title: "不透明度".t,
            items: {
              0.1: "10%",
              0.2: "20%",
              0.3: "30%",
              0.4: "40%",
              0.5: "50%",
              0.6: "60%",
              0.7: "70%",
              0.8: "80%",
              0.9: "90%",
              1.0: "100%",
            },
            value: AppSettingsController.instance.danmuOpacity.value,
            onChanged: (e) {
              AppSettingsController.instance.setDanmuOpacity(e);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: controller.danmakuStorkeFoucsNode,
            autofocus: controller.danmakuStorkeFoucsNode.isFoucsed.value,
            title: "描边宽度".t,
            items: {
              2.0: "2",
              4.0: "4",
              6.0: "6",
              8.0: "8",
              10.0: "10",
              12.0: "12",
              14.0: "14",
              16.0: "16",
            },
            value: AppSettingsController.instance.danmuStrokeWidth.value,
            onChanged: (e) {
              AppSettingsController.instance.setDanmuStrokeWidth(e);
            },
          ),
        ),
        const DanmakuMoreSettings(),
      ],
    );
  }

  Widget buildAccountSettings() {
    return AccountSettingsView(
      firstFocusNode: controller.bilibiliFoucsNode,
      onBilibiliTap: controller.bilibiliTap,
    );
  }

  Widget buildAbout() {
    return ListView(
      padding: AppStyle.edgeInsetsA48,
      children: [
        HighlightListTile(
          focusNode: controller.versionFocusNode,
          title: "版本".t,
          subtitle: "v${Utils.packageInfo.version}",
          onTap: ()=>{},
        ),
        const SyncEntryTiles(),
        // 检查更新、调试日志
        const AboutMoreSettings(),
      ],
    );
  }
}
