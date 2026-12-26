import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/room_chat.dart';
import 'package:simple_live_tv_app/modules/live_room/live_gifts.dart';
import 'package:simple_live_tv_app/modules/live_room/rank/live_rank_state.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/emote_text.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/live_badges.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';
import 'package:simple_live_tv_app/widgets/superchat_card.dart';

/// 右侧的“SC、礼物与榜单”：本场的 SC、礼物（连击合成一行），
/// 平台的榜单（贡献榜、大航海等）和本场礼物榜。上下键翻看，左右键换页
Future<void> showGiftRankDialog(RoomChat chat) {
  return Utils.showSystemRightDialog(
    width: 800.w,
    child: GiftRankPanel(chat: chat),
  );
}

/// 大数的简写（1.2万），见 [Utils.compactNumber]
String compactNumber(num value) => Utils.compactNumber(value);

class GiftRankPanel extends StatefulWidget {
  final RoomChat chat;
  const GiftRankPanel({required this.chat, super.key});

  /// SC、礼物两页的 id（其余是榜单的 id）
  static const String kSuperChats = "_sc";
  static const String kGifts = "_gifts";

  @override
  State<GiftRankPanel> createState() => _GiftRankPanelState();
}

class _GiftRankPanelState extends State<GiftRankPanel> {
  RoomChat get chat => widget.chat;
  LiveRankState get rank => chat.rank;

  /// 选中的页
  String _tab = GiftRankPanel.kSuperChats;

  /// 只看付费礼物
  final _paidOnly = false.obs;

  final Map<String, AppFocusNode> _tabNodes = {};

  /// 列表每一行的焦点（按内容认，列表更新时焦点不跳）
  final Map<Object, AppFocusNode> _rowNodes = {};
  final AppFocusNode _paidNode = AppFocusNode();
  final AppFocusNode _backNode = AppFocusNode();
  final AppFocusNode _refreshNode = AppFocusNode();

  AppFocusNode _tabNode(String id) => _tabNodes.putIfAbsent(id, AppFocusNode.new);
  AppFocusNode _rowNode(Object key) => _rowNodes.putIfAbsent(key, AppFocusNode.new);

  @override
  void initState() {
    super.initState();
    // 有 SC 时先看 SC，否则看礼物
    if (chat.superChatHistory.isEmpty) {
      _tab = GiftRankPanel.kGifts;
    }
  }

  @override
  void dispose() {
    for (var node in [
      ..._tabNodes.values,
      ..._rowNodes.values,
      _paidNode,
      _backNode,
      _refreshNode,
    ]) {
      node.dispose();
    }
    super.dispose();
  }

  void _select(String id) {
    if (_tab == id) {
      return;
    }
    setState(() => _tab = id);
    if (id != GiftRankPanel.kSuperChats && id != GiftRankPanel.kGifts) {
      rank.select(id);
      rank.ensureLoaded();
    }
  }

  bool get _isRank =>
      _tab != GiftRankPanel.kSuperChats && _tab != GiftRankPanel.kGifts;

  @override
  Widget build(BuildContext context) {
    var tabs = <(String, String)>[
      (GiftRankPanel.kSuperChats, "SC".t),
      (GiftRankPanel.kGifts, "礼物".t),
      for (var board in rank.boards) (board.id, board.label.t),
    ];
    return Column(
      children: [
        AppStyle.vGap24,
        Row(
          children: [
            AppStyle.hGap48,
            HighlightButton(
              focusNode: _backNode,
              iconData: Icons.arrow_back,
              text: "返回".t,
              onTap: () => Get.back(),
            ),
            AppStyle.hGap32,
            Expanded(
              child: Text(
                "SC、礼物与榜单".t,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            if (_isRank) ...[
              HighlightButton(
                focusNode: _refreshNode,
                iconData: Icons.refresh,
                text: "刷新".t,
                onTap: () => rank.refresh(),
              ),
              AppStyle.hGap48,
            ],
          ],
        ),
        AppStyle.vGap24,
        SizedBox(
          height: 88.w,
          child: ListView(
            scrollDirection: Axis.horizontal,
            padding: EdgeInsets.symmetric(horizontal: 48.w, vertical: 12.w),
            children: [
              for (var i = 0; i < tabs.length; i++) ...[
                if (i > 0) AppStyle.hGap24,
                HighlightButton(
                  focusNode: _tabNode(tabs[i].$1),
                  autofocus: tabs[i].$1 == _tab,
                  text: tabs[i].$2,
                  selected: tabs[i].$1 == _tab,
                  onTap: () => _select(tabs[i].$1),
                ),
              ],
            ],
          ),
        ),
        Expanded(child: _content()),
      ],
    );
  }

  Widget _content() {
    switch (_tab) {
      case GiftRankPanel.kSuperChats:
        return _superChats();
      case GiftRankPanel.kGifts:
        return _gifts();
      default:
        return _rank();
    }
  }

  Widget _empty(String text) => Center(
        child: Padding(
          padding: AppStyle.edgeInsetsA48,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppStyle.textStyleWhite.copyWith(color: Colors.white54),
          ),
        ),
      );

  /// 一行：能拿到焦点（上下键翻看），没有点击动作
  Widget _row(Object key, Widget Function(bool focused) builder) {
    var node = _rowNode(key);
    return HighlightWidget(
      focusNode: node,
      borderRadius: AppStyle.radius16,
      color: Colors.white10,
      child: Obx(() => builder(node.isFoucsed.value)),
    );
  }

  Widget _superChats() {
    return Obx(() {
      chat.superChatVersion.value;
      chat.scNow.value;
      var active = chat.superChatHistory
          .where((e) => chat.superChatRemaining(e) > 0)
          .toList()
        ..sort((a, b) => a.endTime.compareTo(b.endTime));
      var ended = chat.superChatHistory
          .where((e) => chat.superChatRemaining(e) <= 0)
          .toList()
        ..sort((a, b) => b.startTime.compareTo(a.startTime));
      var list = [...active, ...ended];
      if (list.isEmpty) {
        return _empty("还没有收到 SC".t);
      }
      return ListView.separated(
        padding: AppStyle.edgeInsetsA48,
        itemCount: list.length,
        separatorBuilder: (_, __) => AppStyle.vGap24,
        itemBuilder: (_, i) {
          var sc = list[i];
          return _row(
            "sc:${chat.superChatKey(sc)}",
            (_) => Padding(
              padding: AppStyle.edgeInsetsA8,
              child: SuperChatCard(
                sc,
                remaining: chat.superChatRemaining(sc),
                remark: ChatUsersService.remarkFor(
                  chat.siteId(),
                  userId: sc.userId,
                  name: sc.userName,
                ),
              ),
            ),
          );
        },
      );
    });
  }

  Widget _gifts() {
    return Obx(() {
      chat.giftVersion.value;
      var paidOnly = _paidOnly.value;
      var records = chat.giftBook.records.reversed
          .where((e) => !paidOnly || e.gift.paid)
          .toList();
      return ListView.separated(
        padding: AppStyle.edgeInsetsA48,
        // 第一行是“只看付费礼物”
        itemCount: records.length + 1,
        separatorBuilder: (_, __) => AppStyle.vGap24,
        itemBuilder: (_, i) {
          if (i == 0) {
            return Column(
              children: [
                SettingsItemWidget(
                  foucsNode: _paidNode,
                  title: "只看付费礼物".t,
                  items: {false: "否".t, true: "是".t},
                  value: paidOnly,
                  onChanged: (e) => _paidOnly.value = e,
                ),
                if (records.isEmpty) _empty("还没有收到礼物".t),
              ],
            );
          }
          var record = records[i - 1];
          return _row(record, (focused) => _giftRow(record, focused));
        },
      );
    });
  }

  Widget _giftRow(GiftRecord record, bool focused) {
    var gift = record.gift;
    var color = focused ? Colors.black : Colors.white;
    var grey = focused ? Colors.black54 : Colors.white54;
    var icon = gift.icon;
    return Padding(
      padding: AppStyle.edgeInsetsA20,
      child: Row(
        children: [
          ClipOval(
            child: SizedBox(
              width: 64.w,
              height: 64.w,
              child: gift.face.isEmpty
                  ? ColoredBox(
                      color: Colors.white24,
                      child: Icon(Icons.person, size: 40.w, color: Colors.white),
                    )
                  : NetImage(gift.face, width: 64.w, height: 64.w),
            ),
          ),
          AppStyle.hGap16,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  gift.userName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 28.w, color: color),
                ),
                Text(
                  "${gift.action.t} ${"${gift.giftName}##gift".t} ×${gift.count}",
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 24.w, color: grey),
                ),
              ],
            ),
          ),
          if (icon != null) ...[
            AppStyle.hGap12,
            EmoteImage(icon, height: 56.w, maxWidth: 84.w),
          ],
          AppStyle.hGap16,
          Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              if (gift.priceText?.isNotEmpty ?? false)
                Text(
                  gift.priceText!,
                  style: TextStyle(
                    fontSize: 24.w,
                    color: focused ? Colors.deepOrange : Colors.amber,
                  ),
                ),
              Text(
                Utils.parseTime(record.time),
                style: TextStyle(fontSize: 22.w, color: grey),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _rank() {
    return Obx(() {
      rank.version.value;
      var board = rank.current;
      var data = rank.currentData;
      var items = rank.visible;
      var info = <String>[
        if (data.updatedAt != null)
          "更新于 {time}".tf({"time": Utils.parseTime(data.updatedAt)}),
        if (data.total != null && data.total! > 0)
          "共 {n} 人".tf({"n": data.total}),
        "按{label}排名".tf({"label": board.scoreLabel.t}),
      ];
      Widget body;
      if (!rank.ready()) {
        body = _empty("还没有读取到直播间信息".t);
      } else if (data.loading && items.isEmpty) {
        body = _empty("正在读取…".t);
      } else if (data.error != null && items.isEmpty) {
        body = _empty("读取失败：{error}".tf({"error": data.error}));
      } else if (items.isEmpty) {
        body = _empty("榜单上还没有人".t);
      } else {
        body = ListView.separated(
          padding: AppStyle.edgeInsetsA48.copyWith(top: 24.w),
          itemCount: items.length,
          separatorBuilder: (_, __) => AppStyle.vGap16,
          itemBuilder: (_, i) {
            var item = items[i];
            return _row(
              "${board.id}:${item.rank}:${item.userId ?? item.userName}",
              (focused) => _rankRow(item, focused),
            );
          },
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.symmetric(horizontal: 48.w),
            child: Text(
              [
                info.join(" · "),
                if (board.note case var note?) note.t,
              ].join("\n"),
              style: AppStyle.subTextStyleWhite.copyWith(height: 1.4),
            ),
          ),
          Expanded(child: body),
        ],
      );
    });
  }

  Widget _rankRow(LiveRankItem item, bool focused) {
    var color = focused ? Colors.black : Colors.white;
    var grey = focused ? Colors.black54 : Colors.white54;
    var score = item.scoreText?.isNotEmpty ?? false
        ? item.scoreText!
        : item.score == null
            ? ""
            : compactNumber(item.score!);
    var badges = LiveBadgeChips.inlineOf(item.badges);
    return Padding(
      padding: AppStyle.edgeInsetsA16,
      child: Row(
        children: [
          SizedBox(
            width: 64.w,
            child: Text(
              "${item.rank}",
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 32.w,
                fontWeight: FontWeight.bold,
                color: item.rank <= 3
                    ? (focused ? Colors.deepOrange : Colors.amber)
                    : color,
              ),
            ),
          ),
          AppStyle.hGap12,
          ClipOval(
            child: SizedBox(
              width: 56.w,
              height: 56.w,
              child: item.face.isEmpty
                  ? ColoredBox(
                      color: Colors.white24,
                      child: Icon(Icons.person, size: 36.w, color: Colors.white),
                    )
                  : NetImage(item.face, width: 56.w, height: 56.w),
            ),
          ),
          AppStyle.hGap16,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    if (badges != null)
                      for (var b in badges)
                        Padding(
                          padding: EdgeInsets.only(right: 8.w),
                          child: LiveBadgeChips.chip(
                            b,
                            fontSize: 20.w,
                            dark: !focused,
                            iconOnly: true,
                          ),
                        ),
                    Flexible(
                      child: Text(
                        item.userName,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 28.w, color: color),
                      ),
                    ),
                  ],
                ),
                if (item.detail?.isNotEmpty ?? false)
                  Text(
                    item.detail!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(fontSize: 22.w, color: grey),
                  ),
              ],
            ),
          ),
          if (score.isNotEmpty) ...[
            AppStyle.hGap16,
            Text(score, style: TextStyle(fontSize: 26.w, color: grey)),
          ],
        ],
      ),
    );
  }
}
