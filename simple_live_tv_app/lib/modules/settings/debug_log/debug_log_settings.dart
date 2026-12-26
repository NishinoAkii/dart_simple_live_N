import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// “调试日志”开关（同手机版“调试模式”，键 LogEnable，默认关）：
/// 打开后记录日志（内存和文件），核心库的取流、请求日志也跟着开关
class DebugLogSettings {
  DebugLogSettings._();

  static final DebugLogSettings instance = DebugLogSettings._();

  final enabled = false.obs;

  /// 启动时（本地存储读好以后）调用
  void load() {
    enabled.value = LocalStorageService.instance
        .getValue(LocalStorageService.kLogEnable, false);
    if (enabled.value) {
      Log.initWriter();
    }
    CoreLog.enableLog = coreLogOn(enabled.value);
  }

  void setEnabled(bool value) {
    enabled.value = value;
    LocalStorageService.instance.setValue(LocalStorageService.kLogEnable, value);
    if (value) {
      Log.initWriter();
      Log.i("已打开调试日志");
    } else {
      Log.i("已关闭调试日志");
      Log.disposeWriter();
    }
    // 核心库的日志马上跟着开关，不用等下次启动
    CoreLog.enableLog = coreLogOn(value);
  }

  /// 核心库的日志开不开：调试版一直开着，正式版跟着“调试日志”
  static bool coreLogOn(bool logEnable, {bool release = kReleaseMode}) =>
      !release || logEnable;
}
