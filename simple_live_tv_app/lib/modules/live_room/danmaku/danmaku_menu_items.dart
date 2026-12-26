import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/controller/danmaku_filter_settings.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_settings.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 按名字取一个焦点（同一个名字每次给同一个）
typedef FocusNodeOf = AppFocusNode Function(String id);

/// 焦点表：设置项多，按名字建，用完一起释放
class FocusNodeTable {
  final Map<String, AppFocusNode> _nodes = {};

  AppFocusNode call(String id) => _nodes.putIfAbsent(id, AppFocusNode.new);

  void dispose() {
    for (var node in _nodes.values) {
      node.dispose();
    }
    _nodes.clear();
  }
}

/// 存着的值不在选项里时（如手机同步来的）按最接近的一项显示，左右键从那里开始
T snapOption<T extends num>(Iterable<T> keys, num value) {
  var best = keys.first;
  for (var k in keys) {
    if ((k - value).abs() < (best - value).abs()) {
      best = k;
    }
  }
  return best;
}

Widget settingsHeader(String text) => Padding(
      padding: AppStyle.edgeInsetsH20,
      child: Text(
        text,
        style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
      ),
    );

Widget settingsDivider() =>
    Divider(color: Colors.grey.withAlpha(50), height: 36.w);

Map<bool, String> get _onOff => {false: "关".t, true: "开".t};

/// 字体粗细：FontWeight 的下标 1～8（手机版的“极粗”超出范围，电视不提供）
Map<int, String> get _fontWeights => {
      1: "极细".t,
      2: "很细".t,
      3: "细".t,
      4: "正常".t,
      5: "小粗".t,
      6: "偏粗".t,
      7: "粗".t,
      8: "很粗".t,
    };

const List<int> _minRates = [1, 2, 3, 4, 5, 6, 8, 10, 15, 20, 30, 50];
const List<int> _dedupeWindows = [3, 5, 10, 15, 20, 30, 45, 60];
const List<double> _margins = [0, 4, 8, 12, 16, 20, 24, 28, 32, 36, 40, 44, 48];
const List<int> _delayTenths = [0, 5, 10, 15, 20, 25, 30, 40, 50];
const List<double> _chatSizes = [10, 12, 14, 16, 18, 20, 22, 24];
const List<double> _chatGaps = [0, 2, 4, 6, 8, 10, 12];

String delayText(int tenths) => tenths == 0
    ? "不延迟".t
    : "{seconds} 秒".tf({"seconds": (tenths / 10).toStringAsFixed(1)});

Widget _gap() => AppStyle.vGap24;

/// 弹幕的更多设置：粗细、彩色、表情、缓冲增强、重复过滤、边距。
/// 直播间菜单和设置页共用；直播间里开着单独设置时改的是单独设置
List<Widget> danmakuMoreItems(FocusNodeOf node) {
  var s = DanmakuSettings.instance;
  var app = AppSettingsController.instance;
  return [
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("fontWeight"),
        title: "字体粗细".t,
        items: _fontWeights,
        value: s.danmuFontWeight.value.clamp(1, 8),
        onChanged: (e) => s.setDanmuFontWeight(e as int),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("colorful"),
        title: "彩色弹幕".t,
        subtitle: "关闭时全部为白色".t,
        items: _onOff,
        value: s.danmuColorful.value,
        onChanged: (e) => s.setDanmuColorful(e as bool),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("emote"),
        title: "弹幕显示表情图片".t,
        subtitle: "弹幕和聊天栏的表情显示成图片，关掉就显示文字".t,
        items: _onOff,
        value: s.danmuEmoteImage.value,
        onChanged: (e) => s.setDanmuEmoteImage(e as bool),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("bufferBoost"),
        title: "弹幕缓冲增强".t,
        subtitle: "平台一阵一阵发弹幕时先攒一会儿再匀速放出，会晚一两秒".t,
        items: _onOff,
        value: s.danmuBufferBoost.value,
        onChanged: (e) => s.setDanmuBufferBoost(e as bool),
      ),
    ),
    Obx(
      () => !s.danmuBufferBoost.value
          ? const SizedBox.shrink()
          : Padding(
              padding: AppStyle.edgeInsetsT24,
              child: SettingsItemWidget(
                foucsNode: node("bufferMinRate"),
                title: "缓冲增强的起始弹幕量".t,
                subtitle: "平均每秒弹幕少于这个数时不缓冲，收到就放".t,
                items: {
                  for (var n in _minRates) n: "{count} 条/秒".tf({"count": n}),
                },
                value: snapOption(_minRates, s.danmuBufferMinRate.value),
                onChanged: (e) => s.setDanmuBufferMinRate(e as int),
              ),
            ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("dedupe"),
        title: "过滤重复弹幕".t,
        subtitle: "时间范围内同样的弹幕超过设定次数后不再显示".t,
        items: _onOff,
        value: s.danmuDedupe.value,
        onChanged: (e) => s.setDanmuDedupe(e as bool),
      ),
    ),
    Obx(() {
      if (!s.danmuDedupe.value) {
        return const SizedBox.shrink();
      }
      var byUser = s.danmuDedupeMode.value == DanmakuFilterSettings.modeUser;
      return Column(
        children: [
          _gap(),
          SettingsItemWidget(
            foucsNode: node("dedupeWindow"),
            title: "时间范围".t,
            items: {
              for (var n in _dedupeWindows)
                n: "{seconds} 秒".tf({"seconds": n}),
            },
            value: snapOption(_dedupeWindows, s.danmuDedupeWindow.value),
            onChanged: (e) => s.setDanmuDedupeWindow(e as int),
          ),
          _gap(),
          SettingsItemWidget(
            foucsNode: node("dedupeMode"),
            title: "比较方式".t,
            subtitle: byUser
                ? "同一个人发的相同内容算重复".t
                : "内容相同就算重复，不区分发送的人".t,
            items: {
              DanmakuFilterSettings.modeUser: "同一个人".t,
              DanmakuFilterSettings.modeContent: "只看内容".t,
            },
            value: byUser
                ? DanmakuFilterSettings.modeUser
                : DanmakuFilterSettings.modeContent,
            onChanged: (e) => s.setDanmuDedupeMode(e as int),
          ),
          _gap(),
          SettingsItemWidget(
            foucsNode: node("dedupeMax"),
            title: "允许出现几次".t,
            items: {
              for (var n = DanmakuFilterSettings.minMax;
                  n <= DanmakuFilterSettings.maxMax;
                  n++)
                n: "{count} 次".tf({"count": n}),
            },
            value: s.danmuDedupeMax.value.clamp(
                DanmakuFilterSettings.minMax, DanmakuFilterSettings.maxMax),
            onChanged: (e) => s.setDanmuDedupeMax(e as int),
          ),
          _gap(),
          SettingsItemWidget(
            foucsNode: node("dedupeChat"),
            title: "聊天栏也去掉重复".t,
            subtitle: "关闭时只过滤视频上的弹幕".t,
            items: _onOff,
            value: s.danmuDedupeChat.value,
            onChanged: (e) => s.setDanmuDedupeChat(e as bool),
          ),
        ],
      );
    }),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("topMargin"),
        title: "顶部边距".t,
        subtitle: "电视边缘显示不全时调大".t,
        items: {for (var n in _margins) n: n.toInt().toString()},
        value: snapOption(_margins, app.danmuTopMargin.value),
        onChanged: (e) => s.setDanmuTopMargin(e as double),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("bottomMargin"),
        title: "底部边距".t,
        subtitle: "电视边缘显示不全时调大".t,
        items: {for (var n in _margins) n: n.toInt().toString()},
        value: snapOption(_margins, app.danmuBottomMargin.value),
        onChanged: (e) => s.setDanmuBottomMargin(e as double),
      ),
    ),
  ];
}

/// 某个平台的弹幕延迟（每个平台分别保存）
Widget danmakuDelayItem(FocusNodeOf node, String siteId, String siteName) {
  var s = DanmakuSettings.instance;
  return Obx(
    () => SettingsItemWidget(
      foucsNode: node("delay:$siteId"),
      title: "弹幕延迟（{name}）".tf({"name": siteName}),
      subtitle: "画面比弹幕慢时调大".t,
      items: {for (var n in _delayTenths) n: delayText(n)},
      value: snapOption(_delayTenths, s.danmuDelayTenths(siteId)),
      onChanged: (e) => s.setDanmuDelay(siteId, e as int),
    ),
  );
}

/// SC 和礼物卡片
List<Widget> noticeItems(FocusNodeOf node) {
  var s = DanmakuSettings.instance;
  return [
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("showSuperChat"),
        title: "播放器中显示SC".t,
        subtitle: "显示在视频左下角，包括斗鱼高能弹幕、虎牙上头条".t,
        items: _onOff,
        value: s.playerShowSuperChat.value,
        onChanged: (e) => s.setPlayerShowSuperChat(e as bool),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("giftFly"),
        title: "视频左下角显示付费礼物".t,
        subtitle: "与 SC 共用位置，每条显示 5 秒，连击每次延长 1 秒".t,
        items: _onOff,
        value: s.danmuGiftFly.value,
        onChanged: (e) => s.setDanmuGiftFly(e as bool),
      ),
    ),
  ];
}

/// 直播间右侧的聊天栏。[withSwitch]：带上显示聊天栏的开关
List<Widget> chatPanelItems(FocusNodeOf node, {bool withSwitch = true}) {
  var s = DanmakuSettings.instance;
  var app = AppSettingsController.instance;
  return [
    if (withSwitch) ...[
      chatPanelSwitch(node),
      _gap(),
    ],
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("chatTextSize"),
        title: "文字大小".t,
        items: {for (var n in _chatSizes) n: n.toInt().toString()},
        value: snapOption(_chatSizes, app.chatTextSize.value),
        onChanged: (e) => s.setChatTextSize(e as double),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("chatTextGap"),
        title: "上下间隔".t,
        items: {for (var n in _chatGaps) n: n.toInt().toString()},
        value: snapOption(_chatGaps, app.chatTextGap.value),
        onChanged: (e) => s.setChatTextGap(e as double),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("chatBubble"),
        title: "气泡样式".t,
        items: _onOff,
        value: app.chatBubbleStyle.value,
        onChanged: (e) => s.setChatBubbleStyle(e as bool),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("chatBadges"),
        title: "名字前显示牌子".t,
        subtitle: "粉丝牌、舰长等".t,
        items: _onOff,
        value: s.chatShowBadges.value,
        onChanged: (e) => s.setChatShowBadges(e as bool),
      ),
    ),
    _gap(),
    Obx(
      () => SettingsItemWidget(
        foucsNode: node("chatNameColor"),
        title: "彩色用户名".t,
        subtitle: "用发言人自己的名字颜色（Twitch、Kick）".t,
        items: _onOff,
        value: s.chatNameColor.value,
        onChanged: (e) => s.setChatNameColor(e as bool),
      ),
    ),
  ];
}

/// 显示聊天栏的开关（全局，不跟单独设置走）
Widget chatPanelSwitch(FocusNodeOf node, {String? subtitle}) {
  var s = DanmakuSettings.instance;
  return Obx(
    () => SettingsItemWidget(
      foucsNode: node("chatPanel"),
      title: "直播间显示聊天栏".t,
      subtitle: subtitle ?? "显示在画面右侧，半透明".t,
      items: _onOff,
      value: s.chatPanelShow.value,
      onChanged: (e) => s.setChatPanelShow(e as bool),
    ),
  );
}
