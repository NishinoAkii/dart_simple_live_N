import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/player/kick_relay.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_kernel.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 设置 > 播放里的“播放内核”和 Kick 的两个开关（文字同手机版的播放设置）
class KernelRelaySettings extends StatefulWidget {
  const KernelRelaySettings({super.key});

  @override
  State<KernelRelaySettings> createState() => _KernelRelaySettingsState();
}

class _KernelRelaySettingsState extends State<KernelRelaySettings> {
  final kernelFocusNode = AppFocusNode();
  final kickRelayFocusNode = AppFocusNode();
  final kickDnsFocusNode = AppFocusNode();

  @override
  void dispose() {
    kernelFocusNode.dispose();
    kickRelayFocusNode.dispose();
    kickDnsFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var onOff = {0: "关".t, 1: "开".t};
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: kernelFocusNode,
            autofocus: kernelFocusNode.isFoucsed.value,
            title: "播放内核".t,
            subtitle: "自动：平时用 media_kit，出问题时换用 ExoPlayer，直到下次启动".t,
            items: {
              PlayerKernelSetting.auto: "自动".t,
              PlayerKernelSetting.mediaKit: "media_kit",
              PlayerKernelSetting.exo: "ExoPlayer",
            },
            value: PlayerKernelSetting.instance.kernel.value,
            onChanged: (e) {
              PlayerKernelSetting.instance.set(e as int);
            },
          ),
        ),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: kickRelayFocusNode,
            autofocus: kickRelayFocusNode.isFoucsed.value,
            title: "Kick 直播加速".t,
            subtitle:
                "经本机中转播放 Kick 直播：提前下载分段，连接中断时自动续传。刷新或重新进入直播间后生效".t,
            items: onOff,
            value: KickRelaySetting.instance.enabled.value ? 1 : 0,
            onChanged: (e) {
              KickRelaySetting.instance.set(e == 1);
            },
          ),
        ),
        // 只在走中转时有用：直播加速关着就不显示
        Obx(
          () => KickRelaySetting.instance.enabled.value
              ? Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AppStyle.vGap24,
                    SettingsItemWidget(
                      foucsNode: kickDnsFocusNode,
                      autofocus: kickDnsFocusNode.isFoucsed.value,
                      title: "Kick 节点优选".t,
                      subtitle: "比较多家 DNS 返回的节点，选用连接最快的下载视频。仅直连时生效".t,
                      items: onOff,
                      value: KickRelaySetting.instance.smartDns.value ? 1 : 0,
                      onChanged: (e) {
                        KickRelaySetting.instance.setSmartDns(e == 1);
                      },
                    ),
                  ],
                )
              : const SizedBox.shrink(),
        ),
      ],
    );
  }
}
