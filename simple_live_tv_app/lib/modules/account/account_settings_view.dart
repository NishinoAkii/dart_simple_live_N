import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/routes/route_path.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/douyin_account_service.dart';
import 'package:simple_live_tv_app/services/douyu_account_service.dart';
import 'package:simple_live_tv_app/services/huya_account_service.dart';
import 'package:simple_live_tv_app/services/kick_account_service.dart';
import 'package:simple_live_tv_app/services/twitch_account_service.dart';
import 'package:simple_live_tv_app/services/youtube_account_service.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';

/// 设置页“账号”：各平台的登录状态。已登录的按确定退出登录；
/// 哔哩哔哩、斗鱼扫码登录，YouTube 用设备码授权（要有同步来的 Client ID 和 Secret），
/// 虎牙、抖音、Twitch、Kick 只接收手机同步来的账号。
/// Twitch、Kick、YouTube 在平台注册以后显示
class AccountSettingsView extends StatefulWidget {
  /// 第一行（哔哩哔哩）的焦点，切到“账号”时设置页把焦点给它
  final AppFocusNode firstFocusNode;

  /// 哔哩哔哩一行按确定（设置页原有的：登录或退出）
  final void Function() onBilibiliTap;

  const AccountSettingsView({
    required this.firstFocusNode,
    required this.onBilibiliTap,
    super.key,
  });

  @override
  State<AccountSettingsView> createState() => _AccountSettingsViewState();
}

class _AccountSettingsViewState extends State<AccountSettingsView> {
  /// 各行的焦点：登录状态变了重建时不换，焦点留在原来那一行
  final Map<String, AppFocusNode> _nodes = {};

  AppFocusNode _node(String id) => _nodes.putIfAbsent(id, AppFocusNode.new);

  @override
  void dispose() {
    for (var node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: AppStyle.edgeInsetsA48,
      children: [
        Obx(
          () => HighlightListTile(
            focusNode: widget.firstFocusNode,
            autofocus: widget.firstFocusNode.isFoucsed.value,
            title: "哔哩哔哩账号".t,
            subtitle: BiliBiliAccountService.instance.logined.value
                ? "已登录：{name}"
                    .tf({"name": BiliBiliAccountService.instance.name.value.t})
                : "未登录，点击登录".t,
            leading: _logo("assets/images/bilibili.png"),
            onTap: widget.onBilibiliTap,
          ),
        ),
        ..._douyu(),
        ..._huya(),
        ..._douyin(),
        ..._twitch(),
        ..._kick(),
        ..._youtube(),
      ],
    );
  }

  Widget _logo(String asset) => Image.asset(
        asset,
        width: 64.w,
        height: 64.w,
      );

  /// 平台注册了才有图标
  Widget? _siteLogo(String siteId) {
    var site = Sites.allSites[siteId];
    return site == null ? null : _logo(site.logo);
  }

  List<Widget> _row(Widget child) => [AppStyle.vGap24, child];

  static Future<bool> _confirmLogout(String text) =>
      Utils.showAlertDialog(text, title: "退出登录".t);

  List<Widget> _douyu() {
    var service = DouyuAccountService.maybeInstance;
    if (service == null) {
      return [];
    }
    return _row(Obx(
      () => HighlightListTile(
        focusNode: _node("douyu"),
        title: "斗鱼账号".t,
        subtitle: service.logined.value
            ? "已登录：{name}".tf({"name": service.name.value.t})
            : "未登录，点击扫码登录，可看需登录的清晰度".t,
        leading: _logo("assets/images/douyu.png"),
        onTap: () async {
          if (service.logined.value) {
            if (await _confirmLogout("确定要退出斗鱼账号吗？".t)) {
              service.logout();
            }
          } else {
            Get.toNamed(RoutePath.kDouyuQRLogin);
          }
        },
      ),
    ));
  }

  List<Widget> _huya() {
    var service = HuyaAccountService.maybeInstance;
    if (service == null) {
      return [];
    }
    return _row(Obx(
      () => HighlightListTile(
        focusNode: _node("huya"),
        title: "虎牙账号".t,
        subtitle: service.logined.value
            ? "已登录：{name}".tf({"name": service.name.value.t})
            : "未登录。看直播不用登录，在手机上登录后可同步到电视".t,
        leading: _logo("assets/images/huya.png"),
        onTap: () async {
          if (service.logined.value) {
            if (await _confirmLogout("确定要退出虎牙账号吗？".t)) {
              service.logout();
            }
          } else {
            SmartDialog.showToast("在手机上登录后，可同步到电视".t);
          }
        },
      ),
    ));
  }

  List<Widget> _douyin() {
    var service = DouyinAccountService.maybeInstance;
    if (service == null) {
      return [];
    }
    return _row(Obx(
      () => HighlightListTile(
        focusNode: _node("douyin"),
        title: "抖音账号".t,
        subtitle: service.hasCookie.value
            ? "已自定义（{cookieCount} 字符）"
                .tf({"cookieCount": service.cookie.length})
            : "使用默认 ttwid".t,
        leading: _logo("assets/images/douyin.png"),
        onTap: () async {
          if (service.hasCookie.value) {
            var ok = await Utils.showAlertDialog(
              "确定要清除自定义 ttwid 吗？".t,
              title: "恢复默认".t,
            );
            if (ok) {
              service.clearCookie();
            }
          } else {
            SmartDialog.showToast("看抖音直播不用登录".t);
          }
        },
      ),
    ));
  }

  List<Widget> _twitch() {
    var service = TwitchAccountService.maybeInstance;
    var logo = _siteLogo(TwitchAccountService.siteId);
    if (service == null || logo == null) {
      return [];
    }
    return _row(Obx(
      () => HighlightListTile(
        focusNode: _node("twitch"),
        title: "Twitch 账号".t,
        subtitle: service.logined.value
            ? "已登录：{name}".tf({"name": service.name.value.t})
            : "未登录，在手机上登录后可同步到电视".t,
        leading: logo,
        onTap: () async {
          if (service.logined.value) {
            if (await _confirmLogout("确定要退出 Twitch 账号吗？".t)) {
              service.logout();
            }
          } else {
            SmartDialog.showToast("在手机上登录后，可同步到电视".t);
          }
        },
      ),
    ));
  }

  List<Widget> _kick() {
    var service = KickAccountService.maybeInstance;
    var logo = _siteLogo(KickAccountService.siteId);
    if (service == null || logo == null) {
      return [];
    }
    return _row(Obx(
      () => HighlightListTile(
        focusNode: _node("kick"),
        title: "Kick 账号".t,
        subtitle: service.logined.value
            ? "已登录：{name}".tf({"name": service.name.value.t})
            : "未登录，在手机上登录后可同步到电视".t,
        leading: logo,
        onTap: () async {
          if (service.logined.value) {
            if (await _confirmLogout("确定要退出 Kick 账号吗？".t)) {
              service.logout();
            }
          } else {
            SmartDialog.showToast("在手机上登录后，可同步到电视".t);
          }
        },
      ),
    ));
  }

  List<Widget> _youtube() {
    var service = YouTubeAccountService.maybeInstance;
    var logo = _siteLogo(YouTubeAccountService.siteId);
    if (service == null || logo == null) {
      return [];
    }
    return _row(Obx(() {
      // 令牌等不是响应式的，跟着 version 刷新
      service.version.value;
      String subtitle;
      if (service.logined.value) {
        subtitle = "已登录：{name}".tf({"name": service.name.value.t});
      } else if (service.oauthConfig.isValid) {
        subtitle = "未登录，点击用谷歌账号授权".t;
      } else {
        subtitle = "未登录，在手机上登录后可同步到电视".t;
      }
      return HighlightListTile(
        focusNode: _node("youtube"),
        title: "YouTube 账号".t,
        subtitle: subtitle,
        leading: logo,
        onTap: () async {
          if (service.logined.value) {
            if (await _confirmLogout(
                "确定要退出 YouTube 账号吗？\nClient ID 和 Client Secret 会保留。".t)) {
              service.logoutOAuth();
              service.logoutCookie();
            }
          } else if (service.oauthConfig.isValid) {
            Get.toNamed(RoutePath.kYouTubeDeviceLogin);
          } else {
            SmartDialog.showToast(
                "请先在手机上填写 Client ID 和 Client Secret，再同步到电视".t);
          }
        },
      );
    }));
  }
}
