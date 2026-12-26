import 'dart:async';
import 'dart:io';
import 'dart:ui' show AppExitType;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/exit_guard.dart';
import 'package:simple_live_app/app/link_forward.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/multi_window/multi_window.dart';
import 'package:simple_live_app/app/open_link.dart';
import 'package:simple_live_app/app/quick_mute.dart';
import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/i18n/i18n.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/mine/parse/parse_controller.dart';
import 'package:simple_live_app/routes/app_navigation.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/services/app_update/installers/windows_native.dart';
import 'package:window_manager/window_manager.dart';

/// 从外部打开直播间：本 App 的链接（[OpenLink.scheme]）、分享来的文字、拖进窗口的链接。
///
/// - 安卓、iOS、macOS：原生收到的经通道 [channel] 交来（open）；Dart 就绪前收到的
///   由原生存着，[markReady] 时一并取走（ready）。
/// - Windows、Linux：启动参数里的链接；拖进主窗口的文字（Windows runner 的 open_link.cpp、
///   Linux 的 my_application.cc、macOS 的 MainFlutterWindow.swift，同一通道的 open）；
///   新启动的进程转交来的链接（[LinkForwardServer]）。
///
/// 主页出来前收到的先排着（[OpenLinkQueue]）。多开的副窗口不处理链接
class OpenLinkService {
  OpenLinkService._();

  static final instance = OpenLinkService._();

  static const channel = MethodChannel("simple_live/open_link");

  late final OpenLinkQueue queue = OpenLinkQueue(open);

  /// 链接解析，测试里换成假的（不联网）
  @visibleForTesting
  ParseController Function() parser = ParseController.new;

  /// 进直播间，测试里换成假的
  @visibleForTesting
  late void Function(Site site, String roomId) enter = _enterRoom;

  /// 正在看直播、设置里关了“外部链接直接切换直播间”时，问要不要换过去（测试里换成假的）
  @visibleForTesting
  Future<bool> Function() askSwitch = _askSwitch;

  /// 提示，测试里换成假的
  @visibleForTesting
  void Function(String message) toast = SmartDialog.showToast;

  LinkForwardServer? _server;
  bool _started = false;

  /// macOS 的副窗口：原生交来的转给主窗口
  bool _relaying = false;

  /// 启动参数里的链接（Windows 上点了链接、把链接交给 exe 时）；没有链接时为 null
  static String? launchText(List<String> args) {
    var text =
        args.where((e) => e.isNotEmpty && !e.startsWith("-")).join(" ").trim();
    if (text.isEmpty || OpenLink.findLink(text) == null) {
      return null;
    }
    return text.length > OpenLink.maxText
        ? text.substring(0, OpenLink.maxText)
        : text;
  }

  /// 启动参数带链接、要有转交服务的系统：Windows、Linux（Linux 每次打开都是一个新进程，
  /// 1.29.0 起和 Windows 一样交给开着的主窗口）。macOS 由系统交给开着的程序
  static bool get forwardsLaunch => Platform.isWindows || Platform.isLinux;

  /// Windows、Linux：主窗口已经开着时，带着链接启动的把链接交给它；没带链接、窗口被一键静音
  /// 藏起来时让它都显示出来。交给了主窗口的这个进程退出。
  /// 要在打开数据前调用；主窗口不在时照常启动，启动后打开链接
  static Future<void> forwardToRunningMain(List<String> args) async {
    if (!forwardsLaunch || MultiWindow.isSecondary) {
      return;
    }
    var text = launchText(args);
    var dir = (await getApplicationSupportDirectory()).path;
    // 这个进程由点链接、双击图标的程序启动，可以让出前台：主窗口收到后能到最前面
    var allow = Platform.isWindows ? WindowsNative.allowForeground : null;
    var sent = text == null
        ? await LinkForwardClient.show(dir, beforeSend: allow)
        : await LinkForwardClient.forward(dir, text, beforeSend: allow);
    if (!sent) {
      return;
    }
    await ServicesBinding.instance.exitApplication(AppExitType.required);
    await Future.delayed(const Duration(seconds: 3));
    exit(0);
  }

  /// runApp 前调用：接原生交来的链接；Windows、Linux 上记下启动参数里的链接，开转交服务
  Future<void> start(List<String> args) async {
    if (_started || _relaying) {
      return;
    }
    if (MultiWindow.isSecondary) {
      // macOS 多开时每个窗口是一个实例，系统可能把链接、“又打开了程序”交给副窗口：转给主窗口
      if (Platform.isMacOS) {
        _relaying = true;
        channel.setMethodCallHandler(_relayCall);
      }
      return;
    }
    _started = true;
    channel.setMethodCallHandler(_onCall);
    MultiWindow.onOpenFromWindow = _fromWindow;
    if (!forwardsLaunch) {
      return;
    }
    var text = launchText(args);
    if (text != null) {
      queue.add(text);
    }
    try {
      // 没带链接又打开了一次程序：藏起来的窗口都显示出来，主窗口放到最前面，新进程直接退出。
      // 以前只在窗口藏起来时接手，没藏时新进程要等约 15 秒（数据被占着）才退出，窗口也不出来
      var server = LinkForwardServer(
        _onForwarded,
        onShow: () {
          _showFromRelaunch();
          return true;
        },
      );
      await server.start((await getApplicationSupportDirectory()).path);
      _server = server;
      // 关窗口后进程还要留一会儿（上传存档、关副窗口）：先停止收链接
      ExitGuard.addTask(_closeServer);
    } catch (e, stackTrace) {
      Log.e("打开链接：转交服务启动失败：$e", stackTrace);
    }
  }

  /// 主页第一帧出来以后调用：处理排着的链接，取原生在启动时收到的
  Future<void> markReady() async {
    if (_relaying) {
      try {
        var list = await channel.invokeListMethod<String>("ready");
        for (var text in list ?? const <String>[]) {
          await _relay(text);
        }
      } catch (e) {
        Log.logPrint(e);
      }
      return;
    }
    if (!_started) {
      return;
    }
    queue.markReady();
    if (!(Platform.isAndroid || Platform.isIOS || Platform.isMacOS)) {
      return;
    }
    try {
      var list = await channel.invokeListMethod<String>("ready");
      list?.forEach(queue.add);
    } on MissingPluginException {
      // 原生没有这个通道
    } catch (e) {
      Log.logPrint(e);
    }
  }

  Future<Object?> _onCall(MethodCall call) async {
    // macOS：一键静音藏起窗口后，用户在访达、启动台里又打开了程序（AppDelegate 的 reopen）
    if (call.method == "show") {
      _showFromRelaunch();
      return true;
    }
    var text = call.arguments;
    if (call.method != "open" || text is! String) {
      throw MissingPluginException();
    }
    queue.add(text);
    return true;
  }

  void _showFromRelaunch() {
    QuickMute.instance.relaunched();
    unawaited(windowManager
        .show()
        .then((_) => windowManager.focus())
        .catchError((Object e) => Log.logPrint(e)));
  }

  /// 新启动的进程交来的：主窗口到最前面（最小化的还原）；一键静音藏起来的窗口都显示出来
  void _onForwarded(String text) {
    _showFromRelaunch();
    queue.add(text);
  }

  /// 主窗口：副窗口转来的（[text] 为 null 是“又打开了程序”）
  void _fromWindow(String? text) {
    if (text == null) {
      _showFromRelaunch();
    } else {
      _onForwarded(text);
    }
  }

  /// 副窗口（macOS）：原生交来的转给主窗口。“又打开了程序”只在跟着主窗口藏着时转，
  /// 平常是点了这个窗口的程序坞图标，交给系统照常处理
  Future<Object?> _relayCall(MethodCall call) async {
    if (call.method == "show") {
      if (QuickMute.instance.hiddenByMain) {
        await _relay(null);
      }
      return true;
    }
    var text = call.arguments;
    if (call.method != "open" || text is! String) {
      throw MissingPluginException();
    }
    await _relay(text);
    return true;
  }

  Future<void> _relay(String? text) async {
    var link = MultiWindow.link;
    if (link == null || !await link.openInMain(text)) {
      Log.w("打开链接：没能转给主窗口");
    }
  }

  Future<void> _closeServer() async {
    var server = _server;
    _server = null;
    await server?.close();
  }

  /// 打开一段文字里的直播间，认不出时提示
  Future<void> open(String text) async {
    var target = OpenLink.resolve(text);
    if (target == null) {
      toast("认不出这个链接".t);
      return;
    }
    var siteId = target.siteId;
    if (siteId != null) {
      var site = Sites.allSites[siteId];
      if (site == null) {
        toast("找不到平台：{siteId}".tf({"siteId": siteId}));
        return;
      }
      enter(site, target.roomId!);
      return;
    }
    List result;
    try {
      result = await parser().parse(target.link!);
    } on ParseLinkError catch (e) {
      toast(e.message);
      return;
    } catch (e) {
      Log.logPrint(e);
      result = const [];
    }
    if (result.length < 2 ||
        result[0] is! String ||
        (result[0] as String).isEmpty ||
        result[1] is! Site) {
      toast("认不出这个链接".t);
      return;
    }
    enter(result[1] as Site, result[0] as String);
  }

  /// 已经在直播间里时换过去，不再开一个。设置里关了“外部链接直接切换直播间”时先问
  Future<void> _enterRoom(Site site, String roomId) async {
    Log.i("打开链接：${site.id} $roomId");
    if (Get.currentRoute == RoutePath.kLiveRoomDetail &&
        Get.isRegistered<LiveRoomController>()) {
      var direct = AppSettingsController.instance.openLinkSwitchRoom.value;
      if (!await switchesRoom(direct: direct, ask: askSwitch)) {
        Log.i("打开链接：没有切换");
        return;
      }
      Get.find<LiveRoomController>().resetRoom(site, roomId);
    } else {
      AppNavigator.toLiveRoomDetail(site: site, roomId: roomId);
    }
  }

  /// 正在看直播时换不换：开着“直接切换”时换，关着时按 [ask] 的回答
  static Future<bool> switchesRoom({
    required bool direct,
    required Future<bool> Function() ask,
  }) async =>
      direct || await ask();

  static Future<bool> _askSwitch() => Utils.showAlertDialog(
        "正在看直播，要换到链接里的直播间吗？".t,
        title: "打开链接".t,
        confirm: "切换".t,
        cancel: "取消".t,
      );
}
