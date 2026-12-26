import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_menu_items.dart';
import 'package:simple_live_tv_app/modules/settings/debug_log/debug_log_page.dart';
import 'package:simple_live_tv_app/modules/settings/debug_log/debug_log_settings.dart';
import 'package:simple_live_tv_app/services/app_update/app_update_service.dart';
import 'package:simple_live_tv_app/services/app_update/update_settings.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';

/// 设置页“关于”里加的几项：检查更新、启动时检查更新、下载源，
/// 调试日志的开关、查看日志、导出到手机
class AboutMoreSettings extends StatefulWidget {
  const AboutMoreSettings({super.key});

  @override
  State<AboutMoreSettings> createState() => _AboutMoreSettingsState();
}

class _AboutMoreSettingsState extends State<AboutMoreSettings> {
  final FocusNodeTable node = FocusNodeTable();

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  Map<bool, String> get _onOff => {false: "关".t, true: "开".t};

  /// 下载源：自动（测速）、直连、内置镜像；同步来的自定义镜像也列出
  Map<String, String> _sources(AppUpdateService service) => {
        UpdateSettings.sourceAuto: "自动".t,
        UpdateSettings.sourceDirect: "直连 GitHub".t,
        for (var m in service.config.mirrors) m.id: m.name,
        if (service.settings.customMirror.value.isNotEmpty)
          UpdateSettings.sourceCustom: "自定义镜像".t,
      };

  @override
  Widget build(BuildContext context) {
    var update = AppUpdateService.maybeInstance;
    var log = DebugLogSettings.instance;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (update != null) ...[
          AppStyle.vGap24,
          Obx(
            () => HighlightListTile(
              focusNode: node("checkUpdate"),
              title: update.checking.value ? "正在检查更新…".t : "检查更新".t,
              subtitle: update.lastResult.value.isEmpty
                  ? "从 GitHub 发布页检查新版本".t
                  : update.lastResult.value,
              onTap: update.checkNow,
            ),
          ),
          AppStyle.vGap24,
          Obx(
            () => SettingsItemWidget(
              foucsNode: node("autoCheck"),
              title: "启动时检查更新".t,
              subtitle: "每天最多检查一次".t,
              items: _onOff,
              value: update.settings.autoCheck.value,
              onChanged: (e) => update.settings.setAutoCheck(e as bool),
            ),
          ),
          AppStyle.vGap24,
          Obx(() {
            var items = _sources(update);
            var value = update.settings.source.value;
            return SettingsItemWidget(
              foucsNode: node("source"),
              title: "下载源".t,
              subtitle: "自动：测速后选最快的".t,
              items: items,
              value: items.containsKey(value) ? value : UpdateSettings.sourceAuto,
              onChanged: (e) => update.settings.setSource(e as String),
            );
          }),
        ],
        settingsDivider(),
        settingsHeader("调试".t),
        AppStyle.vGap24,
        Obx(
          () => SettingsItemWidget(
            foucsNode: node("logEnable"),
            title: "调试日志".t,
            subtitle: "开启后记录日志，关闭后不记录".t,
            items: _onOff,
            value: log.enabled.value,
            onChanged: (e) => log.setEnabled(e as bool),
          ),
        ),
        AppStyle.vGap24,
        HighlightListTile(
          focusNode: node("logView"),
          title: "查看日志".t,
          subtitle: "最近的日志，遥控器上下键滚动".t,
          onTap: () => Get.to(() => const DebugLogPage()),
        ),
        AppStyle.vGap24,
        HighlightListTile(
          focusNode: node("logExport"),
          title: "导出日志".t,
          subtitle: "用手机扫码，在浏览器里下载日志文件".t,
          onTap: showLogExportDialog,
        ),
      ],
    );
  }
}
