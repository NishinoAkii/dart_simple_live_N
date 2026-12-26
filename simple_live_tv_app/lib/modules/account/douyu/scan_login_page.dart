import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/account/douyu/scan_login_controller.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';

/// 斗鱼扫码登录（电视样式，和哔哩哔哩扫码页一样）
class DouyuScanLoginPage extends GetView<DouyuScanLoginController> {
  const DouyuScanLoginPage({super.key});

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: AppFocusNode(),
                iconData: Icons.arrow_back,
                text: "返回".t,
                autofocus: true,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "登录斗鱼".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              AppStyle.hGap24,
              const Spacer(),
            ],
          ),
          AppStyle.vGap48,
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Center(
                  child: Obx(() => _buildCode()),
                ),
                Padding(
                  padding: AppStyle.edgeInsetsA24,
                  child: Text(
                    "用斗鱼 App 扫码并确认登录\n登录状态自动续期".t,
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 32.w),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildCode() {
    switch (controller.view.value) {
      case DouyuScanView.loading:
        return SizedBox(
          width: 64.w,
          height: 64.w,
          child: CircularProgressIndicator(
            strokeWidth: 8.w,
            color: Colors.white,
          ),
        );
      case DouyuScanView.failed:
        return _again("二维码加载失败".t, "重试".t);
      case DouyuScanView.expired:
        return _again("二维码已失效".t, "刷新二维码".t);
      case DouyuScanView.showing:
      case DouyuScanView.scanned:
        return Column(
          children: [
            ClipRRect(
              borderRadius: AppStyle.radius12,
              child: QrImageView(
                data: controller.qrContent.value,
                version: QrVersions.auto,
                backgroundColor: Colors.white,
                size: 360.w,
                padding: AppStyle.edgeInsetsA12,
              ),
            ),
            AppStyle.vGap8,
            Visibility(
              visible: controller.view.value == DouyuScanView.scanned,
              child: Text(
                "已扫码，请在斗鱼 App 里确认登录".t,
                style: AppStyle.textStyleWhite,
              ),
            ),
          ],
        );
    }
  }

  Widget _again(String text, String button) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          text,
          style: AppStyle.textStyleWhite,
        ),
        AppStyle.vGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.refresh,
          text: button,
          autofocus: true,
          onTap: controller.newCode,
        ),
      ],
    );
  }
}
