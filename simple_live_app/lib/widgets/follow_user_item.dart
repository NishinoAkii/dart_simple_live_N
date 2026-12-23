import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_app/widgets/net_image.dart';
import 'package:simple_live_app/widgets/site_logo.dart';
import 'dart:ui' as ui;
import 'package:simple_live_app/i18n/i18n.dart';

/// 关注显示的名字：有备注时是备注
String followShownName(FollowUser item) =>
    FollowMetaService.maybe?.remarkOf(item.id) ?? item.userName;

/// 特别关注的星标，放在名字前面
class FollowSpecialMark extends StatelessWidget {
  final double size;
  const FollowSpecialMark({this.size = 16, super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(right: 4),
      child: Icon(
        Icons.star_rounded,
        size: size,
        color: Colors.amber.shade700,
        semanticLabel: "特别关注".t,
      ),
    );
  }
}

class FollowUserItem extends StatelessWidget {
  final FollowUser item;
  final Function()? onRemove;
  final Function()? onTap;
  final Function()? onLongPress;

  /// 点铃铛：订阅或取消开播提醒。为 null 时不显示铃铛
  final Function()? onToggleNotify;
  final bool playing;

  /// 直播间侧栏“关注”页里用方向键选中的：整行加一圈主题色的框
  final bool picked;
  const FollowUserItem({
    required this.item,
    this.onRemove,
    this.onTap,
    this.onLongPress,
    this.onToggleNotify,
    this.playing = false,
    this.picked = false,
    Key? key,
  }) : super(key: key);

  /// 选中时的底色和框，和用键盘移动焦点时的框一个颜色
  static (Color?, ShapeBorder?) pickedLook(BuildContext context, bool picked) {
    if (!picked) {
      return (null, null);
    }
    var primary = Theme.of(context).colorScheme.primary;
    return (
      primary.withAlpha(28),
      RoundedRectangleBorder(
        side: BorderSide(color: primary, width: 2),
        borderRadius: AppStyle.radius8,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    var site = Sites.allSites[item.siteId];
    if (site == null) {
      return _buildMissingSite(context);
    }
    var (tileColor, shape) = pickedLook(context, picked);
    return ListTile(
      tileColor: tileColor,
      shape: shape,
      contentPadding: AppStyle.edgeInsetsL16.copyWith(right: 4),
      leading: NetImage(
        item.face,
        width: 48,
        height: 48,
        borderRadius: 24,
      ),
      title: _buildTitle(),
      subtitle: Wrap(
        runSpacing: 1.0,
        children: [
          SiteLogo(
            site,
            width: 20,
          ),
          AppStyle.hGap4,
          Text(
            site.name,
            style: const TextStyle(
              fontSize: 12,
              color: Colors.grey,
            ),
            overflow: TextOverflow.ellipsis,
          ),
          if (playing)
            Padding(
              padding: AppStyle.edgeInsetsL8,
              child: Text(
                "正在观看".t,
                style: TextStyle(
                  fontSize: 12,
                  color: Theme.of(context).colorScheme.primary,
                  fontWeight: FontWeight.bold,
                ),
              ),
            )
          else if (item.liveStatus.value == 2 && item.liveStartTime != null)
            Padding(
              padding: AppStyle.edgeInsetsL8,
              child: Text(
                '开播了{formatLiveDuration}'.tf({
                  "formatLiveDuration": formatLiveDuration(item.liveStartTime)
                }),
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.grey,
                ),
              ),
            ),
        ],
      ),
      trailing: _buildTrailing(context),
      onTap: onTap,
      onLongPress: onLongPress,
    );
  }

  static bool get _showAllBells =>
      Get.isRegistered<AppSettingsController>() &&
      AppSettingsController.instance.liveNotifyShowBell.value;

  /// 状态（● 直播中）的样式
  TextStyle _statusStyle(int status) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.normal,
        color: status == 2 ? null : Colors.grey,
      );

  /// 名字后面的 ● 直播中。名字很长时也留在名字这一行
  Widget _buildStatus() {
    return Obx(
      () => Offstage(
        offstage: item.liveStatus.value == 0,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            AppStyle.hGap12,
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(
                color: item.liveStatus.value == 2 ? Colors.green : Colors.grey,
                borderRadius: AppStyle.radius12,
              ),
            ),
            AppStyle.hGap4,
            // 窄到连状态都放不下时（英文、字体放大）省略，不超出
            Flexible(
              child: Text(
                getStatus(item.liveStatus.value),
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: _statusStyle(item.liveStatus.value),
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// 名字和状态放得下一行时和原来一样；放不下时名字省略，状态留在名字后面，
  /// 不再把状态挤到下一行（侧栏、全屏的关注列表这些窄的地方）
  Widget _buildTitle() {
    return LayoutBuilder(
      builder: (context, constraints) => Obx(() {
        var status = item.liveStatus.value;
        // 有备注或者特别关注时另画（见 _buildMarkedTitle）
        var meta = FollowMetaService.maybe;
        meta?.version.value;
        var remark = meta?.remarkOf(item.id);
        var special = meta?.isSpecial(item.id) ?? false;
        if (remark != null || special) {
          return _buildMarkedTitle(
              context, constraints, status, remark, special);
        }
        var scaler = MediaQuery.textScalerOf(context);
        var nameStyle = DefaultTextStyle.of(context).style;
        double measure(String text, TextStyle style) => (TextPainter(
              text: TextSpan(text: text, style: style),
              textDirection: TextDirection.ltr,
              textScaler: scaler,
              maxLines: 1,
            )..layout())
                .width;
        var statusWidth = status == 0
            ? 0.0
            : 12 + 8 + 4 + measure(getStatus(status), _statusStyle(status));
        var fits = measure(item.userName, nameStyle) + statusWidth <=
            constraints.maxWidth + 0.5;
        if (fits || !constraints.hasBoundedWidth) {
          return Text.rich(
            TextSpan(
              text: item.userName,
              children: [
                WidgetSpan(
                  alignment: ui.PlaceholderAlignment.middle,
                  child: _buildStatus(),
                ),
              ],
            ),
          );
        }
        return Row(
          children: [
            Flexible(
              child: Text(
                item.userName,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
              ),
            ),
            // 状态里的文字可以省略，要给它一个有限的最大宽度
            ConstrainedBox(
              constraints: BoxConstraints(maxWidth: constraints.maxWidth),
              child: _buildStatus(),
            ),
          ],
        );
      }),
    );
  }

  /// 原名小字的样式
  static const TextStyle _originalNameStyle =
      TextStyle(fontSize: 12, color: Colors.grey);

  /// 有备注时名字处写备注，原名小字跟在后面；特别关注的名字前面有星标。
  /// 放不下时和 [_buildTitle] 一样名字省略，状态留在后面
  Widget _buildMarkedTitle(
    BuildContext context,
    BoxConstraints constraints,
    int status,
    String? remark,
    bool special,
  ) {
    var scaler = MediaQuery.textScalerOf(context);
    var nameStyle = DefaultTextStyle.of(context).style;
    double measure(String text, TextStyle style) => (TextPainter(
          text: TextSpan(text: text, style: style),
          textDirection: TextDirection.ltr,
          textScaler: scaler,
          maxLines: 1,
        )..layout())
            .width;
    var name = remark ?? item.userName;
    var original = remark == null ? null : "  ${item.userName}";
    var statusWidth = status == 0
        ? 0.0
        : 12 + 8 + 4 + measure(getStatus(status), _statusStyle(status));
    var markWidth = special ? scaler.scale(16) + 4 : 0.0;
    var nameSpans = [
      TextSpan(text: name),
      if (original != null) TextSpan(text: original, style: _originalNameStyle),
    ];
    var fits = markWidth +
            measure(name, nameStyle) +
            (original == null ? 0 : measure(original, _originalNameStyle)) +
            statusWidth <=
        constraints.maxWidth + 0.5;
    if (fits || !constraints.hasBoundedWidth) {
      return Text.rich(
        TextSpan(
          children: [
            if (special)
              const WidgetSpan(
                alignment: ui.PlaceholderAlignment.middle,
                child: FollowSpecialMark(),
              ),
            ...nameSpans,
            WidgetSpan(
              alignment: ui.PlaceholderAlignment.middle,
              child: _buildStatus(),
            ),
          ],
        ),
      );
    }
    return Row(
      children: [
        if (special) const FollowSpecialMark(),
        Flexible(
          child: Text.rich(
            TextSpan(children: nameSpans),
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: constraints.maxWidth),
          child: _buildStatus(),
        ),
      ],
    );
  }

  Widget? _buildTrailing(BuildContext context) {
    Widget? end = playing
        ? SizedBox(
            width: onToggleNotify == null ? 64 : 40,
            child: const Center(
              child: Icon(
                Icons.play_arrow,
              ),
            ),
          )
        : (onRemove == null
            ? null
            : IconButton(
                onPressed: () {
                  onRemove?.call();
                },
                icon: const Icon(Remix.dislike_line),
              ));
    if (onToggleNotify == null) {
      return end;
    }
    var bell = Obx(
      () {
        var on = item.notifyRx.value;
        // 设置里没打开“所有关注都显示铃铛”时，只有开了提醒的直播间显示
        if (!on && !_showAllBells) {
          return const SizedBox.shrink();
        }
        return IconButton(
          tooltip: on ? "开播提醒已开启，点击关闭".t : "开启开播提醒".t,
          onPressed: onToggleNotify,
          icon: Icon(
            on ? Icons.notifications_active : Icons.notifications_none,
            color: on ? Theme.of(context).colorScheme.primary : null,
          ),
        );
      },
    );
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [bell, if (end != null) end],
    );
  }

  /// 平台已删除（如卸载了的直播源）：灰色显示，不能打开，仍可取消关注
  Widget _buildMissingSite(BuildContext context) {
    var text = Sites.missingSiteText(item.siteId);
    var (tileColor, shape) = pickedLook(context, picked);
    return Opacity(
      opacity: 0.5,
      child: ListTile(
        tileColor: tileColor,
        shape: shape,
        contentPadding: AppStyle.edgeInsetsL16.copyWith(right: 4),
        leading: NetImage(
          item.face,
          width: 48,
          height: 48,
          borderRadius: 24,
        ),
        title: Text(followShownName(item)),
        subtitle: Row(
          children: [
            const SiteLogo(null, width: 20),
            AppStyle.hGap4,
            Expanded(
              child: Text(
                text,
                style: const TextStyle(
                  fontSize: 12,
                  color: Colors.grey,
                ),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
        trailing: onRemove == null
            ? null
            : IconButton(
                onPressed: () {
                  onRemove?.call();
                },
                icon: const Icon(Remix.dislike_line),
              ),
        onTap: () =>
            SmartDialog.showToast("{text}，打不开这个直播间".tf({"text": text})),
        onLongPress: onLongPress,
      ),
    );
  }

  String getStatus(int status) {
    if (status == 0) {
      return "读取中".t;
    } else if (status == 1) {
      return "未开播".t;
    } else {
      return "直播中".t;
    }
  }

  String formatLiveDuration(String? startTimeStampString) {
    if (startTimeStampString == null ||
        startTimeStampString.isEmpty ||
        startTimeStampString == "0") {
      return "";
    }
    try {
      int startTimeStamp = int.parse(startTimeStampString);
      int currentTimeStamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      int durationInSeconds = currentTimeStamp - startTimeStamp;

      int hours = durationInSeconds ~/ 3600;
      int minutes = (durationInSeconds % 3600) ~/ 60;

      String hourText = hours > 0 ? '{hours}小时'.tf({"hours": hours}) : '';
      String minuteText =
          minutes > 0 ? '{minutes}分钟'.tf({"minutes": minutes}) : '';

      if (hours == 0 && minutes == 0) {
        return "不足1分钟".t;
      }

      return '$hourText$minuteText';
    } catch (e) {
      Log.logPrint('格式化开播时长出错: $e');
      return "--小时--分钟".t;
    }
  }
}
