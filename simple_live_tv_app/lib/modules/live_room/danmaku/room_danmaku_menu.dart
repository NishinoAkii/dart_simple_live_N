import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/modules/live_room/chat/gift_rank_dialog.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_menu_items.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/user_block_list.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 遥控器快捷键（直播间里，菜单没打开时）：
/// - 0 键、红色键、信息键：收起视频左下角的 SC 和礼物卡片
/// - 1 键、绿色键：开关右侧的聊天栏
/// - 2 键、黄色键：打开“SC、礼物与榜单”
///
/// 处理了返回 true
bool handleRoomChatKey(LiveRoomController controller, KeyEvent key) {
  if (key is! KeyDownEvent) {
    return false;
  }
  var k = key.logicalKey;
  if (k == LogicalKeyboardKey.digit0 ||
      k == LogicalKeyboardKey.numpad0 ||
      k == LogicalKeyboardKey.colorF0Red ||
      k == LogicalKeyboardKey.info) {
    dismissRoomNotices(controller);
    return true;
  }
  if (k == LogicalKeyboardKey.digit1 ||
      k == LogicalKeyboardKey.numpad1 ||
      k == LogicalKeyboardKey.colorF1Green) {
    var s = DanmakuSettings.instance;
    s.setChatPanelShow(!s.chatPanelShow.value);
    return true;
  }
  if (k == LogicalKeyboardKey.digit2 ||
      k == LogicalKeyboardKey.numpad2 ||
      k == LogicalKeyboardKey.colorF2Yellow) {
    controller.focusNode.unfocus();
    showGiftRankDialog(controller.roomChat)
        .then((_) => controller.focusNode.requestFocus());
    return true;
  }
  return false;
}

/// 收起视频左下角的 SC、礼物卡片和连麦标签（之后收到的照常显示）
void dismissRoomNotices(LiveRoomController controller) {
  var chat = controller.roomChat;
  if (!chat.hasNotices && !chat.linkMicShown) {
    SmartDialog.showToast("没有要收起的卡片".t);
    return;
  }
  chat.dismissNotices();
}

enum RoomMenuSection {
  /// 菜单开头：聊天栏、收起卡片、SC 礼物与榜单
  quick,

  /// “弹幕”下面：本直播间、本平台特别设置
  specific,

  /// 弹幕各项后面：更多弹幕设置、SC 和礼物、聊天栏、语聊房
  more,
}

/// 直播间设置菜单里加的几项
class RoomMenuItems extends StatefulWidget {
  final LiveRoomController controller;
  final RoomMenuSection section;
  const RoomMenuItems(this.controller, this.section, {super.key});

  @override
  State<RoomMenuItems> createState() => _RoomMenuItemsState();
}

class _RoomMenuItemsState extends State<RoomMenuItems> {
  final FocusNodeTable node = FocusNodeTable();

  LiveRoomController get controller => widget.controller;
  DanmakuSettings get settings => DanmakuSettings.instance;

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    switch (widget.section) {
      case RoomMenuSection.quick:
        return Column(children: _quick());
      case RoomMenuSection.specific:
        return _specific();
      case RoomMenuSection.more:
        return Column(children: _more());
    }
  }

  List<Widget> _quick() {
    return [
      AppStyle.vGap24,
      chatPanelSwitch(node, subtitle: "遥控器的 1 键也可开关".t),
      AppStyle.vGap24,
      HighlightListTile(
        focusNode: node("dismiss"),
        title: "收起 SC 和礼物".t,
        subtitle: "收起视频左下角的卡片，遥控器的 0 键也可收起".t,
        onTap: () {
          Get.back();
          dismissRoomNotices(controller);
        },
      ),
      AppStyle.vGap24,
      HighlightListTile(
        focusNode: node("giftRank"),
        title: "SC、礼物与榜单".t,
        subtitle: "本场的 SC、礼物和平台榜单，遥控器的 2 键也可打开".t,
        onTap: () => showGiftRankDialog(controller.roomChat),
      ),
    ];
  }

  Widget _specific() {
    var s = settings;
    return Obx(() {
      if (s.specificRoomLabel.value.isEmpty) {
        return const SizedBox.shrink();
      }
      var onOff = {false: "关".t, true: "开".t};
      return Column(
        children: [
          SettingsItemWidget(
            foucsNode: node("roomSpecific"),
            title: "本直播间特别设置".t,
            subtitle: "开启后，以下修改仅对本直播间生效".t,
            items: onOff,
            value: s.roomSpecific.value,
            onChanged: (e) => s.setRoomSpecific(e as bool),
          ),
          if (s.roomSpecificHasValues.value) ...[
            AppStyle.vGap24,
            HighlightListTile(
              focusNode: node("clearRoom"),
              title: "清除本直播间特别设置".t,
              onTap: () {
                s.clearRoomSpecific();
                node("roomSpecific").requestFocus();
                SmartDialog.showToast("已清除".t);
              },
            ),
          ],
          AppStyle.vGap24,
          SettingsItemWidget(
            foucsNode: node("siteSpecific"),
            title: "本平台特别设置".t,
            subtitle: "开启后，以下修改对本平台所有直播间生效；直播间设置优先".t,
            items: onOff,
            value: s.siteSpecific.value,
            onChanged: (e) => s.setSiteSpecific(e as bool),
          ),
          if (s.siteSpecificHasValues.value) ...[
            AppStyle.vGap24,
            HighlightListTile(
              focusNode: node("clearSite"),
              title: "清除本平台特别设置".t,
              onTap: () {
                s.clearSiteSpecific();
                node("siteSpecific").requestFocus();
                SmartDialog.showToast("已清除".t);
              },
            ),
          ],
          AppStyle.vGap24,
        ],
      );
    });
  }

  List<Widget> _more() {
    var chat = controller.roomChat;
    return [
      AppStyle.vGap24,
      ...danmakuMoreItems(node),
      AppStyle.vGap24,
      danmakuDelayItem(node, controller.site.id, controller.site.name),
      AppStyle.vGap24,
      roomUserBlocksTile(node, controller.userBlocks),
      settingsDivider(),
      settingsHeader("SC 与礼物".t),
      AppStyle.vGap24,
      ...noticeItems(node),
      settingsDivider(),
      settingsHeader("聊天栏".t),
      AppStyle.vGap24,
      ...chatPanelItems(node, withSwitch: false),
      Obx(
        () => chat.voiceRoom.value == null
            ? const SizedBox.shrink()
            : Column(
                children: [
                  settingsDivider(),
                  SettingsItemWidget(
                    foucsNode: node("voiceView"),
                    title: "语聊房画面".t,
                    subtitle: "显示房主、麦位和字幕；关闭后看平台的原画面".t,
                    items: {false: "关".t, true: "开".t},
                    value: chat.voiceView.value,
                    onChanged: (e) => chat.voiceView.value = e as bool,
                  ),
                ],
              ),
      ),
    ];
  }
}
