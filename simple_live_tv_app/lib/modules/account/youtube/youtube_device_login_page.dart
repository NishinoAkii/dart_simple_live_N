import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/account/youtube/youtube_device_login_controller.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';

/// YouTube 谷歌官方授权（设备码）：左边网址的二维码，右边授权码和剩余时间
class YouTubeDeviceLoginPage extends GetView<YouTubeDeviceLoginController> {
  const YouTubeDeviceLoginPage({super.key});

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
                "YouTube 官方授权".t,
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
            child: Center(
              child: Obx(() => _buildBody()),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildBody() {
    switch (controller.view.value) {
      case YouTubeDeviceView.loading:
        return SizedBox(
          width: 64.w,
          height: 64.w,
          child: CircularProgressIndicator(
            strokeWidth: 8.w,
            color: Colors.white,
          ),
        );
      case YouTubeDeviceView.failed:
        return _again(controller.error.value, "重试".t);
      case YouTubeDeviceView.expired:
        return _again("授权码过期了，请重新授权".t, "重新获取".t);
      case YouTubeDeviceView.showing:
        var code = controller.deviceCode.value;
        if (code == null) {
          return const SizedBox();
        }
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            ClipRRect(
              borderRadius: AppStyle.radius12,
              child: QrImageView(
                data: code.verificationUrl,
                version: QrVersions.auto,
                backgroundColor: Colors.white,
                size: 360.w,
                padding: AppStyle.edgeInsetsA12,
              ),
            ),
            AppStyle.hGap48,
            Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  "用手机扫码打开网页，登录谷歌账号后输入授权码".t,
                  style: TextStyle(fontSize: 32.w),
                ),
                AppStyle.vGap12,
                Text(
                  code.verificationUrl,
                  style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
                ),
                AppStyle.vGap32,
                Text(
                  code.userCode,
                  style: AppStyle.titleStyleWhite.copyWith(
                    fontSize: 72.w,
                    fontWeight: FontWeight.bold,
                    letterSpacing: 8.w,
                  ),
                ),
                AppStyle.vGap24,
                Text(
                  "{n} 秒后过期".tf({"n": controller.remaining.value}),
                  style: AppStyle.textStyleWhite.copyWith(fontSize: 28.w),
                ),
              ],
            ),
          ],
        );
    }
  }

  Widget _again(String text, String button) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Padding(
          padding: AppStyle.edgeInsetsH48,
          child: Text(
            text,
            textAlign: TextAlign.center,
            style: AppStyle.textStyleWhite,
          ),
        ),
        AppStyle.vGap24,
        HighlightButton(
          focusNode: AppFocusNode(),
          iconData: Icons.refresh,
          text: button,
          autofocus: true,
          onTap: controller.start,
        ),
      ],
    );
  }
}
