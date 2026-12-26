import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_menu_items.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/user_block_list.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';

/// 设置页“弹幕”里加的几项：更多弹幕设置、各平台的弹幕延迟、SC 和礼物、
/// 聊天栏，以及屏蔽词列表（只能查看和删除，添加靠同步）
class DanmakuMoreSettings extends StatefulWidget {
  const DanmakuMoreSettings({super.key});

  @override
  State<DanmakuMoreSettings> createState() => _DanmakuMoreSettingsState();
}

class _DanmakuMoreSettingsState extends State<DanmakuMoreSettings> {
  final FocusNodeTable node = FocusNodeTable();

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var shield = AppSettingsController.instance.shieldList;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        AppStyle.vGap24,
        ...danmakuMoreItems(node),
        for (var site in Sites.supportSites) ...[
          AppStyle.vGap24,
          danmakuDelayItem(node, site.id, site.name),
        ],
        AppStyle.vGap24,
        Obx(
          () => HighlightListTile(
            focusNode: node("shield"),
            title: "关键词屏蔽".t,
            subtitle: shield.isEmpty
                ? "还没有屏蔽词，可从手机同步".t
                : "共 {count} 个，可在这里删除；新增请从手机同步".tf(
                    {"count": shield.length},
                  ),
            onTap: () => showShieldListDialog(),
          ),
        ),
        // 屏蔽的用户（手机上屏蔽，经同步收到）
        AppStyle.vGap24,
        userBlockSettingsTile(node),
        settingsDivider(),
        settingsHeader("SC 与礼物".t),
        AppStyle.vGap24,
        ...noticeItems(node),
        settingsDivider(),
        settingsHeader("聊天栏".t),
        AppStyle.vGap24,
        ...chatPanelItems(node),
      ],
    );
  }
}

/// 屏蔽词列表：选中一个按确认键删除
Future<void> showShieldListDialog() {
  return Utils.showSystemRightDialog(
    width: 800.w,
    child: const _ShieldListPanel(),
  );
}

class _ShieldListPanel extends StatefulWidget {
  const _ShieldListPanel();

  @override
  State<_ShieldListPanel> createState() => _ShieldListPanelState();
}

class _ShieldListPanelState extends State<_ShieldListPanel> {
  final FocusNodeTable node = FocusNodeTable();
  final AppFocusNode backNode = AppFocusNode();

  @override
  void dispose() {
    node.dispose();
    backNode.dispose();
    super.dispose();
  }

  Future<void> _remove(String word, int index) async {
    var ok = await Utils.showAlertDialog(
      word,
      title: "删除这个屏蔽词？".t,
      confirm: "删除".t,
    );
    if (!ok) {
      return;
    }
    var settings = AppSettingsController.instance;
    settings.removeShieldList(word);
    // 焦点移到下一个（删的是最后一个时移到上一个，删光了回到返回）
    var words = settings.shieldList.toList();
    if (words.isEmpty) {
      backNode.requestFocus();
    } else {
      var next = words[index.clamp(0, words.length - 1)];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        node("word:$next").requestFocus();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    var shield = AppSettingsController.instance.shieldList;
    return Column(
      children: [
        AppStyle.vGap24,
        Row(
          children: [
            AppStyle.hGap48,
            HighlightButton(
              focusNode: backNode,
              iconData: Icons.arrow_back,
              text: "返回".t,
              onTap: () => Get.back(),
            ),
            AppStyle.hGap32,
            Text(
              "关键词屏蔽".t,
              style: AppStyle.titleStyleWhite.copyWith(
                fontSize: 36.w,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        Expanded(
          child: Obx(() {
            var words = shield.toList();
            if (words.isEmpty) {
              return Center(
                child: Padding(
                  padding: AppStyle.edgeInsetsA48,
                  child: Text(
                    "还没有屏蔽词。在手机上添加后，同步到电视即可".t,
                    textAlign: TextAlign.center,
                    style: AppStyle.textStyleWhite
                        .copyWith(color: Colors.white54),
                  ),
                ),
              );
            }
            return ListView.separated(
              padding: AppStyle.edgeInsetsA48,
              itemCount: words.length,
              separatorBuilder: (_, __) => AppStyle.vGap12,
              itemBuilder: (_, i) {
                var word = words[i];
                return HighlightListTile(
                  focusNode: node("word:$word"),
                  autofocus: i == 0,
                  title: word,
                  subtitle: Utils.isRegexFormat(word) ? "正则".t : null,
                  trailing: const Icon(Icons.delete_outline),
                  onTap: () => _remove(word, i),
                );
              },
            );
          }),
        ),
      ],
    );
  }
}
