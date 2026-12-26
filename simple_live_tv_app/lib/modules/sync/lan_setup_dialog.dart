import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_controller.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_service.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/sync_service.dart';

/// 电视上显示填写页的二维码：手机扫码打开，填好提交后这里提示结果并关闭。
/// 关掉对话框（或过期）后令牌作废
class LanSetupDialog extends StatefulWidget {
  final LanSetupSession session;
  final String url;
  final String title;
  const LanSetupDialog({
    required this.session,
    required this.url,
    required this.title,
    super.key,
  });

  /// 打开二维码；提交成功时返回结果（关掉或过期时为 null），
  /// 送来的直播源链接在这之后逐个确认安装
  static Future<LanSetupResult?> show(
    Set<LanSetupScope> scopes, {
    String? title,
  }) async {
    var sync = SyncService.instance;
    var ip = sync.ipAddress.value
        .split(';')
        .map((e) => e.trim())
        .firstWhere((e) => e.isNotEmpty, orElse: () => "");
    if (!sync.httpRunning.value || ip.isEmpty) {
      SmartDialog.showToast("局域网服务没有启动，请连接网络后重启应用".t);
      return null;
    }
    var service = LanSetupService.instance;
    var session = service.open(scopes);
    LanSetupResult? result;
    try {
      result = await Get.dialog<LanSetupResult>(
        LanSetupDialog(
          session: session,
          url: LanSetupService.urlFor(ip, SyncService.httpPort, session),
          title: title ?? "用手机填写".t,
        ),
      );
    } finally {
      service.close(session);
    }
    if (result != null) {
      SmartDialog.showToast(
        result.lines.join("\n"),
        displayTime: const Duration(seconds: 4),
      );
      if (result.pendingSources.isNotEmpty) {
        await LiveSourceController.installUrls(result.pendingSources);
      }
    }
    return result;
  }

  @override
  State<LanSetupDialog> createState() => _LanSetupDialogState();
}

class _LanSetupDialogState extends State<LanSetupDialog> {
  StreamSubscription<LanSetupResult>? _subscription;
  Timer? _timer;
  var _left = Duration.zero;

  @override
  void initState() {
    super.initState();
    _subscription = LanSetupService.instance.results
        .where((e) => e.token == widget.session.token)
        .listen((result) {
      if (mounted) {
        Navigator.of(context).pop(result);
      }
    });
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) => _tick());
  }

  void _tick() {
    var left = widget.session.expires.difference(DateTime.now());
    if (left <= Duration.zero) {
      _timer?.cancel();
      SmartDialog.showToast("二维码已过期".t);
      if (mounted) {
        Navigator.of(context).pop();
      }
      return;
    }
    if (mounted) {
      setState(() => _left = left);
    }
  }

  @override
  void dispose() {
    _subscription?.cancel();
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var minutes = (_left.inSeconds / 60).ceil();
    return AlertDialog(
      backgroundColor: Get.theme.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
      title: Text(widget.title, style: AppStyle.titleStyleWhite),
      content: SizedBox(
        width: 960.w,
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            QrImageView(
              data: widget.url,
              version: QrVersions.auto,
              backgroundColor: Colors.white,
              padding: AppStyle.edgeInsetsA16,
              size: 360.w,
            ),
            AppStyle.hGap24,
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    "用手机扫码，在打开的网页里填写后提交，电视上会显示结果".t,
                    style: AppStyle.textStyleWhite,
                  ),
                  AppStyle.vGap16,
                  Text(
                    widget.url,
                    style: AppStyle.textStyleWhite.copyWith(
                      fontSize: 22.w,
                      color: Colors.white70,
                    ),
                  ),
                  AppStyle.vGap16,
                  Text(
                    "手机和电视要连同一个网络。内容不加密，请在家庭网络中使用".t,
                    style: AppStyle.textStyleWhite.copyWith(
                      fontSize: 24.w,
                      color: Colors.orangeAccent,
                    ),
                  ),
                  AppStyle.vGap16,
                  Text(
                    "{minutes} 分钟内有效，只能提交一次".tf({"minutes": minutes}),
                    style: AppStyle.textStyleWhite.copyWith(
                      fontSize: 24.w,
                      color: Colors.white70,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          autofocus: true,
          onPressed: () => Navigator.of(context).pop(),
          child: Text("关闭".t, style: AppStyle.textStyleWhite),
        ),
      ],
    );
  }
}
