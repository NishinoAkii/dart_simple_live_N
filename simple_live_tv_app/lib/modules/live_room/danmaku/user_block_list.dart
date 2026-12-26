import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_menu_items.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_user.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/chat_users/room_user_blocks.dart';
import 'package:simple_live_tv_app/services/chat_users/user_block_store.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 名单里一条记录的说明：范围和时长，如“全平台 · 永久”“本直播间 · 还剩 25 分钟”（同手机版）
String userBlockDetail(UserBlock block, {bool showRoom = false, int? now}) {
  var scope = block.visit
      ? null
      : block.roomId == null
          ? "全平台".t
          : showRoom
              ? "直播间 {room}".tf({
                  "room": block.roomLabel.isNotEmpty
                      ? block.roomLabel
                      : block.roomId,
                })
              : "本直播间".t;
  var time = switch (block.kind) {
    UserBlockKind.permanent => "永久".t,
    UserBlockKind.visit => "本次进入".t,
    UserBlockKind.timed => "还剩 {time}".tf({
        "time": chatUserRemainingText(
          Duration(
            milliseconds: block.expireAt! -
                (now ?? DateTime.now().millisecondsSinceEpoch),
          ),
        ),
      }),
  };
  return scope == null ? time : "$scope · $time";
}

/// 名单里显示的名字：最近一次用的名字，有备注时后面跟着“(备注)”
String userBlockLabel(UserBlock block) {
  var name = chatUserLabel(
    block.name,
    userId: block.userId,
    midHash: block.midHash,
  );
  var remark = ChatUsersService.maybeInstance?.remarkOf(block.user);
  return remark == null ? name : "$name ($remark)";
}

/// 设置页“弹幕”里的“屏蔽的用户”：本机名单（手机上屏蔽、同步过来的）的人数，
/// 打开后可以查看、解除，以及“被屏蔽的人发的 SC 和礼物也不显示”
Widget userBlockSettingsTile(FocusNodeOf node) {
  var service = ChatUsersService.maybeInstance;
  if (service == null) {
    return const SizedBox.shrink();
  }
  return Obx(() {
    service.version.value;
    var now = service.blocks.now;
    var count = service.blocks.items.where((e) => e.activeAt(now)).length;
    return HighlightListTile(
      focusNode: node("userBlocks"),
      title: "屏蔽的用户".t,
      subtitle: count == 0
          ? "还没有屏蔽的用户，可在手机上屏蔽后同步".t
          : "共 {count} 人，可在这里解除；新增请在手机上屏蔽后同步".tf({"count": count}),
      onTap: () => showUserBlockList(),
    );
  });
}

/// 直播间菜单里的“本直播间屏蔽的人（N）”：在这个直播间生效的人（全平台的、
/// 只在这个直播间的、本次进入的），可以单个解除
Widget roomUserBlocksTile(FocusNodeOf node, RoomUserBlocks blocks) {
  return Obx(() {
    blocks.service?.version.value;
    blocks.visitVersion.value;
    return HighlightListTile(
      focusNode: node("roomUserBlocks"),
      title: "本直播间屏蔽的人（{n}）".tf({"n": blocks.effective().length}),
      subtitle: "在手机上屏蔽的人同步后在这里生效".t,
      onTap: () => showUserBlockList(room: blocks),
    );
  });
}

/// 屏蔽名单：[room] 为空时是本机的全部（按平台分组），否则是这个直播间生效的。
/// 选中一个按确认键解除
Future<void> showUserBlockList({RoomUserBlocks? room}) {
  return Utils.showSystemRightDialog(
    width: 860.w,
    child: _UserBlockListPanel(room: room),
  );
}

class _UserBlockListPanel extends StatefulWidget {
  final RoomUserBlocks? room;
  const _UserBlockListPanel({this.room});

  @override
  State<_UserBlockListPanel> createState() => _UserBlockListPanelState();
}

class _UserBlockListPanelState extends State<_UserBlockListPanel> {
  final FocusNodeTable node = FocusNodeTable();
  final AppFocusNode backNode = AppFocusNode();
  Timer? _timer;

  ChatUsersService? get service =>
      widget.room?.service ?? ChatUsersService.maybeInstance;

  @override
  void initState() {
    super.initState();
    // 剩余时间每半分钟刷新一次
    _timer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    node.dispose();
    backNode.dispose();
    super.dispose();
  }

  /// 现在名单上的记录（新的在前）
  List<UserBlock> _items() {
    var room = widget.room;
    if (room != null) {
      return room.effective();
    }
    var store = service?.blocks;
    if (store == null) {
      return const [];
    }
    // 按平台分组（平台的顺序同首页），组里新的在前
    var sites = Sites.allSites.keys.toList();
    int siteOrder(String id) {
      var i = sites.indexOf(id);
      return i < 0 ? sites.length : i;
    }

    var now = store.now;
    return store.items.where((e) => e.activeAt(now)).toList()
      ..sort((a, b) {
        var bySite = siteOrder(a.siteId).compareTo(siteOrder(b.siteId));
        if (bySite != 0) return bySite;
        bySite = a.siteId.compareTo(b.siteId);
        if (bySite != 0) return bySite;
        return b.createdAt.compareTo(a.createdAt);
      });
  }

  String _key(UserBlock e) =>
      "block:${e.siteId}|${e.userId ?? e.midHash}|${e.roomId}|${e.visit}";

  Future<void> _remove(UserBlock block, int index) async {
    var ok = await Utils.showAlertDialog(
      userBlockLabel(block),
      title: "解除屏蔽？".t,
      confirm: "解除".t,
    );
    if (!ok) {
      return;
    }
    var room = widget.room;
    if (room != null) {
      room.remove(block);
    } else {
      service?.blocks.remove([block]);
    }
    // 焦点移到下一个（删的是最后一个时移到上一个，删光了回到返回）
    var rest = _items();
    if (rest.isEmpty) {
      backNode.requestFocus();
    } else {
      var next = rest[index.clamp(0, rest.length - 1)];
      WidgetsBinding.instance.addPostFrameCallback((_) {
        node(_key(next)).requestFocus();
      });
    }
  }

  void _removeTemporary() {
    var room = widget.room;
    if (room != null) {
      room.removeTemporary();
    } else {
      service?.blocks.removeTemporary();
    }
    backNode.requestFocus();
  }

  @override
  Widget build(BuildContext context) {
    var room = widget.room;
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
            Expanded(
              child: Text(
                room == null ? "屏蔽的用户".t : "本直播间屏蔽的人".t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            AppStyle.hGap24,
          ],
        ),
        Expanded(
          child: Obx(() {
            service?.version.value;
            room?.visitVersion.value;
            var items = _items();
            var hasTemporary = items.any((e) => !e.permanent);
            var children = <Widget>[
              if (service != null)
                SettingsItemWidget(
                  foucsNode: node("hidePaid"),
                  title: "被屏蔽的人发的 SC 和礼物也不显示".t,
                  items: {false: "关".t, true: "开".t},
                  value: service!.hidePaid.value,
                  onChanged: (e) => service!.setHidePaid(e as bool),
                ),
              AppStyle.vGap24,
              if (items.isEmpty)
                Padding(
                  padding: AppStyle.edgeInsetsA24,
                  child: Text(
                    "没有屏蔽的人。在手机上屏蔽后，同步到电视即可".t,
                    textAlign: TextAlign.center,
                    style: AppStyle.textStyleWhite
                        .copyWith(color: Colors.white54),
                  ),
                ),
              ..._tiles(items, groupBySite: room == null),
              if (hasTemporary) ...[
                AppStyle.vGap24,
                HighlightListTile(
                  focusNode: node("removeTemporary"),
                  title: "解除全部临时屏蔽".t,
                  subtitle: "定时的和本次进入的，永久屏蔽保留".t,
                  onTap: _removeTemporary,
                ),
              ],
            ];
            return ListView(
              padding: AppStyle.edgeInsetsA48,
              children: children,
            );
          }),
        ),
      ],
    );
  }

  /// 名单的每一行；全部名单时按平台分组
  List<Widget> _tiles(List<UserBlock> items, {required bool groupBySite}) {
    var out = <Widget>[];
    String? lastSite;
    for (var i = 0; i < items.length; i++) {
      var e = items[i];
      if (groupBySite && e.siteId != lastSite) {
        lastSite = e.siteId;
        out.add(Padding(
          padding: EdgeInsets.only(top: 12.w, bottom: 8.w),
          child: settingsHeader(Sites.allSites[e.siteId]?.name ?? e.siteId),
        ));
      }
      out.add(Padding(
        padding: EdgeInsets.only(bottom: 12.w),
        child: HighlightListTile(
          focusNode: node(_key(e)),
          title: userBlockLabel(e),
          subtitle: userBlockDetail(e, showRoom: groupBySite),
          trailing: const Icon(Icons.close),
          onTap: () => _remove(e, i),
        ),
      ));
    }
    return out;
  }
}
