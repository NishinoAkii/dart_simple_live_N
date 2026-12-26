import 'package:flutter/painting.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// 焦点颜色：选中的按钮、卡片外圈的光晕。电视界面固定是深色背景、白色焦点，
/// 能换的只有这一处颜色。手机的主题色（kStyleColor）管的是整个配色、默认蓝色，
/// 和这里不同，所以单独存一个键，默认是原来的粉色
class FocusColor {
  FocusColor._();

  static const int defaultColor = 0xffec407a;

  /// 可选的颜色和名字
  static const Map<int, String> choices = {
    0xffec407a: "粉色",
    0xffe53935: "红色",
    0xfffb8c00: "橙色",
    0xffffc107: "金色",
    0xff43a047: "绿色",
    0xff00acc1: "青色",
    0xff1e88e5: "蓝色",
    0xff8e24aa: "紫色",
  };

  static RxInt? _value;

  static LocalStorageService? get _storage =>
      Get.isRegistered<LocalStorageService>()
          ? LocalStorageService.instance
          : null;

  static RxInt get value {
    var v = _value;
    if (v != null) {
      return v;
    }
    int saved =
        _storage?.getValue(LocalStorageService.kFocusColor, defaultColor) ??
            defaultColor;
    return _value = (choices.containsKey(saved) ? saved : defaultColor).obs;
  }

  /// 现在的焦点颜色（在 Obx 里读时跟着设置变化）
  static Color get current => Color(value.value);

  static void set(int color) {
    value.value = color;
    _storage?.setValue(LocalStorageService.kFocusColor, color);
  }
}
