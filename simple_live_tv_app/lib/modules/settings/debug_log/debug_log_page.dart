import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:intl/intl.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/settings/debug_log/debug_log_settings.dart';
import 'package:simple_live_tv_app/services/log_export.dart';
import 'package:simple_live_tv_app/services/sync_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/remote_scroll_area.dart';

/// 日志页：最近的日志（新的在上面），焦点移到日志上以后上下键滚动、左右键翻页。
/// 上面的按钮：导出到手机、清空
class DebugLogPage extends StatefulWidget {
  const DebugLogPage({super.key});

  @override
  State<DebugLogPage> createState() => _DebugLogPageState();
}

class _DebugLogPageState extends State<DebugLogPage> {
  final backNode = AppFocusNode();
  final exportNode = AppFocusNode();
  final clearNode = AppFocusNode();
  final listNode = AppFocusNode();
  final scroll = ScrollController();
  final DateFormat _time = DateFormat("HH:mm:ss");

  List<DebugLogModel> _items = [];
  int _version = -1;

  /// 有新日志，但正在往下翻着看，先不刷新
  bool _pending = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    _reload();
    // 每秒看一次有没有新日志；翻到下面看着时不动，回到最上面再刷新
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (Log.buffer.version == _version) {
        return;
      }
      var atTop = !scroll.hasClients || scroll.offset < 8;
      if (atTop) {
        setState(_reload);
      } else if (!_pending) {
        setState(() => _pending = true);
      }
    });
  }

  void _reload() {
    _version = Log.buffer.version;
    _items = Log.buffer.items.reversed.toList();
    _pending = false;
  }

  @override
  void dispose() {
    _timer?.cancel();
    for (var node in [backNode, exportNode, clearNode, listNode]) {
      node.dispose();
    }
    scroll.dispose();
    super.dispose();
  }

  Future<void> _clear() async {
    var ok = await Utils.showAlertDialog(
      "清空内存里的日志，并删除以前的日志文件（正在写的保留）".t,
      title: "清空日志".t,
      confirm: "清空".t,
    );
    if (!ok) {
      return;
    }
    Log.buffer.clear();
    await LogExport.cleanFiles();
    if (mounted) {
      setState(_reload);
    }
    SmartDialog.showToast("已清空".t);
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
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
                "调试日志".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              AppStyle.hGap24,
              Obx(
                () => Text(
                  !kReleaseMode || DebugLogSettings.instance.enabled.value
                      ? "共 {n} 条".tf({"n": _items.length})
                      : "调试日志没有打开，打开后开始记录".t,
                  style: AppStyle.subTextStyleWhite,
                ),
              ),
              const Spacer(),
              HighlightButton(
                focusNode: exportNode,
                iconData: Icons.qr_code,
                text: "导出到手机".t,
                onTap: showLogExportDialog,
              ),
              AppStyle.hGap24,
              HighlightButton(
                focusNode: clearNode,
                iconData: Icons.delete_outline,
                text: "清空".t,
                onTap: _clear,
              ),
              AppStyle.hGap48,
            ],
          ),
          if (_pending)
            Padding(
              padding: AppStyle.edgeInsetsT12,
              child: Text(
                "有新日志，回到最上面查看".t,
                style: AppStyle.subTextStyleWhite,
              ),
            ),
          AppStyle.vGap24,
          Expanded(
            child: Padding(
              padding: EdgeInsets.fromLTRB(48.w, 0, 48.w, 48.w),
              child: RemoteScrollArea(
                controller: scroll,
                focusNode: listNode,
                autofocus: true,
                pageKeys: true,
                step: 200.w,
                child: _items.isEmpty
                    ? Center(
                        child: Text(
                          "还没有日志".t,
                          style: AppStyle.textStyleWhite
                              .copyWith(color: Colors.white54),
                        ),
                      )
                    : ListView.separated(
                        controller: scroll,
                        itemCount: _items.length,
                        separatorBuilder: (_, __) =>
                            Divider(color: Colors.white12, height: 24.w),
                        itemBuilder: (_, i) {
                          var item = _items[i];
                          return Text(
                            "${_time.format(item.datetime)} "
                            "[${item.level.name.toUpperCase()}] "
                            "${item.content}",
                            style: TextStyle(
                              color: item.color,
                              fontSize: 22.w,
                              height: 1.3,
                            ),
                          );
                        },
                      ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 导出日志：显示一个带口令的地址和二维码，手机（同一局域网）扫码后在浏览器里下载。
/// 关掉对话框后地址失效
Future<void> showLogExportDialog() async {
  await Get.dialog<void>(const _LogExportDialog());
  LogExport.close();
}

class _LogExportDialog extends StatefulWidget {
  const _LogExportDialog();

  @override
  State<_LogExportDialog> createState() => _LogExportDialogState();
}

class _LogExportDialogState extends State<_LogExportDialog> {
  final closeNode = AppFocusNode();
  late final String token = LogExport.open();

  @override
  void dispose() {
    closeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var sync = SyncService.instance;
    var grey =
        AppStyle.textStyleWhite.copyWith(color: Colors.white60, fontSize: 26.w);
    return Dialog(
      backgroundColor: Get.theme.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
      child: SizedBox(
        width: 1100.w,
        child: Padding(
          padding: EdgeInsets.fromLTRB(48.w, 40.w, 48.w, 40.w),
          child: Obx(() {
            var ips = sync.ipAddress.value
                .split(";")
                .map((e) => e.trim())
                .where((e) => e.isNotEmpty)
                .toList();
            var running = sync.httpRunning.value && ips.isNotEmpty;
            var urls = [
              for (var ip in ips) LogExport.url(ip, SyncService.httpPort, token),
            ];
            return Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text("导出日志".t, style: AppStyle.titleStyleWhite),
                AppStyle.vGap24,
                if (!running)
                  Text(
                    sync.httpErrorMsg.value.isNotEmpty
                        ? "局域网服务没有启动：{e}"
                            .tf({"e": sync.httpErrorMsg.value})
                        : "局域网服务没有启动，请检查网络后重试".t,
                    style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
                  )
                else
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              "手机连上和电视相同的网络，扫码后在浏览器里下载日志（zip）。关闭本窗口后链接失效".t,
                              style: AppStyle.textStyleWhite
                                  .copyWith(fontSize: 28.w),
                            ),
                            AppStyle.vGap24,
                            for (var url in urls) ...[
                              Text(url, style: grey),
                              AppStyle.vGap8,
                            ],
                            AppStyle.vGap16,
                            Text(
                              "日志里的账号、Cookie 和令牌已隐藏".t,
                              style: grey,
                            ),
                          ],
                        ),
                      ),
                      AppStyle.hGap32,
                      QrImageView(
                        data: urls.first,
                        version: QrVersions.auto,
                        backgroundColor: Colors.white,
                        padding: AppStyle.edgeInsetsA12,
                        size: 320.w,
                      ),
                    ],
                  ),
                AppStyle.vGap32,
                Align(
                  alignment: Alignment.centerRight,
                  child: HighlightButton(
                    focusNode: closeNode,
                    autofocus: true,
                    text: "关闭".t,
                    onTap: () => Get.back(),
                  ),
                ),
              ],
            );
          }),
        ),
      ),
    );
  }
}
