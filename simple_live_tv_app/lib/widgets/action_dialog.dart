import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';

/// 对话框里的一项操作
class DialogAction {
  final String label;
  final IconData? icon;
  final void Function() onTap;
  const DialogAction(this.label, this.onTap, {this.icon});
}

/// 遥控器用的操作列表：上下选，OK 执行（先关掉对话框再执行）
Future<void> showActionDialog({
  required String title,
  required List<DialogAction> actions,
}) async {
  DialogAction? picked;
  await Get.dialog(
    AlertDialog(
      backgroundColor: Get.theme.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
      title: Text(
        title,
        style: AppStyle.titleStyleWhite,
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      scrollable: true,
      content: SizedBox(
        width: 640.w,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            for (var i = 0; i < actions.length; i++)
              ListTile(
                autofocus: i == 0,
                leading: actions[i].icon == null
                    ? null
                    : Icon(actions[i].icon, size: 40.w, color: Colors.white),
                title: Text(actions[i].label, style: AppStyle.textStyleWhite),
                contentPadding: AppStyle.edgeInsetsH20,
                shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
                focusColor: Colors.white24,
                onTap: () {
                  picked = actions[i];
                  Get.back();
                },
              ),
          ],
        ),
      ),
    ),
  );
  picked?.onTap();
}

/// 输入一段文字（电视上用系统的输入法）。点“确定”返回输入的文字，取消返回 null
Future<String?> showTextInputDialog({
  required String title,
  String initial = "",
  String hint = "",
}) async {
  var controller = TextEditingController(text: initial);
  var result = await Get.dialog<String>(
    AlertDialog(
      backgroundColor: Get.theme.cardColor,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
      title: Text(title, style: AppStyle.titleStyleWhite),
      content: SizedBox(
        width: 700.w,
        child: TextField(
          controller: controller,
          autofocus: true,
          style: AppStyle.textStyleWhite,
          textInputAction: TextInputAction.done,
          onSubmitted: (e) => Get.back(result: e),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: AppStyle.textStyleWhite.copyWith(color: Colors.white54),
            border: OutlineInputBorder(
              borderRadius: AppStyle.radius16,
              borderSide: BorderSide(width: 4.w),
            ),
            filled: true,
            isDense: true,
            fillColor: Get.theme.primaryColor,
            contentPadding: AppStyle.edgeInsetsA32,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back(),
          child: Text("取消".t, style: AppStyle.textStyleWhite),
        ),
        TextButton(
          onPressed: () => Get.back(result: controller.text),
          child: Text("确定".t, style: AppStyle.textStyleWhite),
        ),
      ],
    ),
  );
  // 不在这里 dispose：对话框关闭的动画里输入框还在用它
  return result;
}
