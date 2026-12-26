import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/focus_color.dart';
import 'package:simple_live_tv_app/app/controller/site_settings.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/settings/language/language_page.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';

/// 设置 → 界面：语言、平台的顺序和显示（键名同手机）、首页按钮的顺序、焦点颜色。
///
/// 遥控器操作：在一行上按 OK 开始移动，上下键挪位置，再按 OK 结束；
/// 平台一行按左右键切换显示 / 不显示
class AppearanceSettingsView extends StatelessWidget {
  const AppearanceSettingsView({super.key});

  /// 每行的焦点（按平台 id、按钮键名），重建、换位置时焦点不丢
  static final _nodes = <String, AppFocusNode>{};
  static AppFocusNode _node(String key) =>
      _nodes.putIfAbsent(key, AppFocusNode.new);

  /// 正在移动的一行（"site:id" 或 "home:key"），空表示没有
  static final _moving = "".obs;

  /// 切到这个标签时焦点放到第一行
  static void focusFirst() {
    _node("language").requestFocus();
  }

  static Map<String, String> get homeLabels => {
        SiteSettings.homeRecommend: "热门直播".t,
        SiteSettings.homeCategory: "直播类目".t,
        SiteSettings.homeSearch: "搜索直播".t,
        SiteSettings.homeHistory: "观看记录".t,
        SiteSettings.homeSync: "数据同步".t,
      };

  @override
  Widget build(BuildContext context) {
    var settings = SiteSettings.instance;
    return ListView(
      padding: AppStyle.edgeInsetsA48,
      children: [
        _title("语言".t),
        Obx(
          () => HighlightListTile(
            focusNode: _node("language"),
            title: "界面语言".t,
            subtitle: languageSettingText(),
            onTap: LanguagePage.open,
          ),
        ),
        AppStyle.vGap24,
        _title("平台".t),
        _hint("OK 开始移动，上下键调整位置，再按 OK 完成；左右键切换显示".t),
        Obx(() {
          settings.version.value;
          settings.hiddenSites.length;
          _moving.value;
          var sites = settings.sortedSites;
          return Column(
            children: [
              for (var site in sites)
                Padding(
                  key: ValueKey("site:${site.id}"),
                  padding: EdgeInsets.only(bottom: 16.w),
                  child: _MoveRow(
                    focusNode: _node("site:${site.id}"),
                    moving: _moving.value == "site:${site.id}",
                    leading: SiteIcon(site, size: 48.w),
                    title: site.name,
                    status: settings.isHidden(site.id) ? "不显示".t : "显示".t,
                    dim: settings.isHidden(site.id),
                    onTap: () => _toggleMoving("site:${site.id}"),
                    onMove: (delta) => settings.moveSite(site.id, delta),
                    onToggle: () => _toggleHidden(site.id),
                  ),
                ),
            ],
          );
        }),
        AppStyle.vGap24,
        _title("首页按钮".t),
        _hint("OK 开始移动，上下键调整位置，再按 OK 完成".t),
        Obx(() {
          _moving.value;
          var items = settings.homeSort.toList();
          return Column(
            children: [
              for (var key in items)
                Padding(
                  key: ValueKey("home:$key"),
                  padding: EdgeInsets.only(bottom: 16.w),
                  child: _MoveRow(
                    focusNode: _node("home:$key"),
                    moving: _moving.value == "home:$key",
                    title: homeLabels[key] ?? key,
                    onTap: () => _toggleMoving("home:$key"),
                    onMove: (delta) => settings.moveHomeItem(key, delta),
                  ),
                ),
            ],
          );
        }),
        AppStyle.vGap24,
        _title("焦点颜色".t),
        AppStyle.vGap12,
        Obx(
          () => SettingsItemWidget(
            foucsNode: _node("focusColor"),
            autofocus: _node("focusColor").isFoucsed.value,
            title: "焦点颜色".t,
            subtitle: "选中的按钮、卡片外圈的颜色".t,
            items: {
              for (var e in FocusColor.choices.entries) e.key: e.value.t,
            },
            value: FocusColor.value.value,
            onChanged: (e) => FocusColor.set(e as int),
          ),
        ),
      ],
    );
  }

  static void _toggleMoving(String key) {
    _moving.value = _moving.value == key ? "" : key;
  }

  static void _toggleHidden(String id) {
    var settings = SiteSettings.instance;
    var hide = !settings.isHidden(id);
    if (hide && settings.visibleSites.length <= 1) {
      SmartDialog.showToast("至少要显示一个平台".t);
      return;
    }
    settings.setSiteHidden(id, hide);
  }

  Widget _title(String text) => Padding(
        padding: EdgeInsets.only(bottom: 8.w),
        child: Text(
          text,
          style: TextStyle(
            fontSize: 30.w,
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      );

  Widget _hint(String text) => Padding(
        padding: EdgeInsets.only(bottom: 16.w),
        child: Text(
          text,
          style: TextStyle(fontSize: 22.w, color: Colors.white54),
        ),
      );
}

/// 能上下移动的一行
class _MoveRow extends StatelessWidget {
  final AppFocusNode focusNode;
  final bool moving;
  final Widget? leading;
  final String title;
  final String? status;
  final bool dim;
  final void Function() onTap;
  final void Function(int delta) onMove;
  final void Function()? onToggle;
  const _MoveRow({
    required this.focusNode,
    required this.moving,
    required this.title,
    required this.onTap,
    required this.onMove,
    this.leading,
    this.status,
    this.dim = false,
    this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    KeyEventResult move(int delta) {
      if (!moving) {
        return KeyEventResult.ignored;
      }
      onMove(delta);
      // 挪完以后让这一行留在屏幕里
      WidgetsBinding.instance.addPostFrameCallback((_) {
        var context = focusNode.context;
        if (context != null && context.mounted) {
          Scrollable.ensureVisible(context,
              alignment: 0.5, duration: const Duration(milliseconds: 150));
        }
      });
      return KeyEventResult.handled;
    }

    KeyEventResult toggle() {
      var callback = onToggle;
      if (callback == null || moving) {
        return KeyEventResult.ignored;
      }
      callback();
      return KeyEventResult.handled;
    }

    return HighlightWidget(
      focusNode: focusNode,
      borderRadius: AppStyle.radius16,
      color: moving ? Colors.white24 : Colors.white10,
      onTap: () {
        onTap();
      },
      onUpKey: () => move(-1),
      onDownKey: () => move(1),
      onLeftKey: toggle,
      onRightKey: toggle,
      onFocusChange: (focused) {
        // 焦点离开时结束移动
        if (!focused && moving) {
          onTap();
        }
      },
      child: Obx(() {
        var focused = focusNode.isFoucsed.value;
        var color = focused ? Colors.black : Colors.white;
        var sub = focused ? Colors.black54 : Colors.white54;
        return Padding(
          padding: AppStyle.edgeInsetsA24,
          child: Row(
            children: [
              if (leading != null) ...[
                Opacity(opacity: dim ? 0.4 : 1, child: leading!),
                AppStyle.hGap16,
              ],
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 28.w,
                    color: dim && !focused ? Colors.white38 : color,
                  ),
                ),
              ),
              if (status != null) ...[
                if (onToggle != null && focused && !moving)
                  Icon(Icons.chevron_left, size: 32.w, color: sub),
                Text(status!, style: TextStyle(fontSize: 24.w, color: sub)),
                if (onToggle != null && focused && !moving)
                  Icon(Icons.chevron_right, size: 32.w, color: sub),
              ],
              if (moving) ...[
                AppStyle.hGap16,
                Icon(Icons.unfold_more, size: 36.w, color: color),
                Text("移动中".t, style: TextStyle(fontSize: 24.w, color: sub)),
              ],
            ],
          ),
        );
      }),
    );
  }
}
