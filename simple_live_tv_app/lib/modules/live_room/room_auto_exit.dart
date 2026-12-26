import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/player/player_controller.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

/// 定时关闭（照手机版 live_room_controller.dart 的 autoExit）。
///
/// - 设置里开了“定时关闭”：从进入直播间开始倒计时；
/// - 没开时可以在直播间菜单里给这次观看设一个（时间记在 kRoomAutoExitDuration）；
/// - 时间到了弹出提示，倒数 [kAutoExitPrompt]，可以延迟；没人按（睡着了）就停止播放、
///   离开直播间并关闭应用（手机版直接退出应用；电视上用 SystemNavigator.pop 正常关闭，
///   不再占着屏幕常亮，电视自己的屏保、待机可以接上）
mixin RoomAutoExit on PlayerController {
  /// 这次观看开着定时关闭
  final autoExitEnable = false.obs;

  /// 设的时间（分钟）
  final autoExitMinutes = 60.obs;

  /// 还剩多少秒
  final autoExitCountdown = 0.obs;

  Timer? _autoExitTimer;
  Timer? _autoExitPromptTimer;

  /// 时间到了以后等多久没人按就关闭
  static const Duration kAutoExitPrompt = Duration(seconds: 30);

  /// 直播间菜单里可选的时间（分钟），0 是关
  static const List<int> kRoomAutoExitOptions = [
    0,
    15,
    30,
    45,
    60,
    90,
    120,
    180,
  ];

  /// 菜单里的选项：现在用的时间不在里面时（设置里设的）也列出来
  static Map<int, String> autoExitItems(int current) {
    var values = {...kRoomAutoExitOptions, if (current > 0) current}.toList()
      ..sort();
    return {for (var e in values) e: e == 0 ? "关".t : durationText(e)};
  }

  /// 90 → 1 小时 30 分钟
  static String durationText(int minutes) {
    if (minutes < 60) {
      return "{m} 分钟".tf({"m": minutes});
    }
    if (minutes % 60 == 0) {
      return "{h} 小时".tf({"h": minutes ~/ 60});
    }
    return "{h} 小时 {m} 分钟".tf({"h": minutes ~/ 60, "m": minutes % 60});
  }

  /// 直播间打开时调用
  void initAutoExit() {
    var settings = AppSettingsController.instance;
    if (settings.autoExitEnable.value) {
      autoExitEnable.value = true;
      autoExitMinutes.value = settings.autoExitDuration.value;
      startAutoExit();
    } else {
      autoExitMinutes.value = settings.roomAutoExitDuration.value;
    }
  }

  void disposeAutoExit() {
    _autoExitTimer?.cancel();
    _autoExitPromptTimer?.cancel();
  }

  /// 直播间菜单里设定时关闭，[minutes] 为 0 时关掉
  void setRoomAutoExit(int minutes) {
    if (minutes <= 0) {
      autoExitEnable.value = false;
      _autoExitTimer?.cancel();
      return;
    }
    autoExitEnable.value = true;
    autoExitMinutes.value = minutes;
    AppSettingsController.instance.setRoomAutoExitDuration(minutes);
    startAutoExit();
  }

  /// 从现在开始倒计时
  void startAutoExit() {
    _autoExitTimer?.cancel();
    if (!autoExitEnable.value) {
      return;
    }
    autoExitCountdown.value = autoExitMinutes.value * 60;
    _autoExitTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      autoExitCountdown.value -= 1;
      if (autoExitCountdown.value <= 0) {
        timer.cancel();
        onAutoExitDue();
      }
    });
  }

  /// 还剩多久（菜单里显示）：1:05:09、12:30
  String get autoExitLeftText {
    var s = autoExitCountdown.value < 0 ? 0 : autoExitCountdown.value;
    String two(int v) => v.toString().padLeft(2, '0');
    var h = s ~/ 3600;
    var m = s % 3600 ~/ 60;
    return h > 0 ? "$h:${two(m)}:${two(s % 60)}" : "${two(m)}:${two(s % 60)}";
  }

  /// 时间到了：倒数 [kAutoExitPrompt]，按“延迟”重新计时，没人按就关闭
  Future<void> onAutoExitDue() async {
    if (isClosed) {
      return;
    }
    var close = await _askAutoExit();
    if (isClosed) {
      return;
    }
    if (close) {
      await autoExitNow();
    } else {
      startAutoExit();
      SmartDialog.showToast(
        "定时关闭已延迟{time}".tf({"time": durationText(autoExitMinutes.value)}),
      );
    }
  }

  /// 返回 true 时关闭；按“延迟”或返回键时为 false
  Future<bool> _askAutoExit() async {
    var done = Completer<bool>();
    var left = kAutoExitPrompt.inSeconds.obs;
    _autoExitPromptTimer?.cancel();
    // 倒数放在这里，不靠界面刷新（在后台时也照样到点关闭）
    _autoExitPromptTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      left.value -= 1;
      if (left.value > 0) {
        return;
      }
      timer.cancel();
      if (!done.isCompleted) {
        done.complete(true);
        // 关掉提示
        Get.back();
      }
    });
    Get.dialog(
      _AutoExitPrompt(left: left),
      barrierDismissible: false,
    ).then((value) {
      if (!done.isCompleted) {
        done.complete(value == true);
      }
    });
    var result = await done.future;
    _autoExitPromptTimer?.cancel();
    return result;
  }

  /// 停止播放、离开直播间并关闭应用
  Future<void> autoExitNow() async {
    autoExitEnable.value = false;
    _autoExitTimer?.cancel();
    try {
      await player.stop();
    } catch (e) {
      Log.logPrint(e);
    }
    try {
      await WakelockPlus.disable();
    } catch (e) {
      Log.logPrint(e);
    }
    Get.back();
    await SystemNavigator.pop();
  }
}

/// 定时关闭到点的提示：倒数，按 OK 延迟
class _AutoExitPrompt extends StatelessWidget {
  final RxInt left;
  const _AutoExitPrompt({required this.left});

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
      surfaceTintColor: Colors.transparent,
      backgroundColor: Get.theme.cardColor,
      title: Text("定时关闭".t, style: AppStyle.titleStyleWhite),
      content: Padding(
        padding: AppStyle.edgeInsetsV12,
        child: Obx(
          () => Text(
            "时间到了，{n} 秒后停止播放并关闭应用".tf({"n": left.value}),
            style: AppStyle.textStyleWhite,
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Get.back(result: true),
          child: Text("立即关闭".t, style: AppStyle.textStyleWhite),
        ),
        TextButton(
          autofocus: true,
          onPressed: () => Get.back(result: false),
          child: Text("延迟".t, style: AppStyle.textStyleWhite),
        ),
      ],
    );
  }
}
