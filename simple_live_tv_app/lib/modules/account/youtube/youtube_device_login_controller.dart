import 'dart:async';

import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/services/youtube_account_service.dart';

/// 授权页现在显示什么
enum YouTubeDeviceView { loading, showing, expired, failed }

/// YouTube 谷歌官方授权（设备码）：电视显示网址的二维码和授权码，
/// 用手机打开网址、输入授权码确认后保存令牌并返回上一页。
/// Client ID 和 Secret 用手机同步来的（电视上不输入）。轮询和手机的账号页一样
class YouTubeDeviceLoginController extends GetxController {
  YouTubeAccountService get service => YouTubeAccountService.instance;

  /// 正在进行的设备码授权
  final deviceCode = Rxn<YouTubeDeviceCode>();

  /// 授权码剩余秒数
  final remaining = 0.obs;

  final view = YouTubeDeviceView.loading.obs;

  /// 出错时的说明
  final error = "".obs;

  Timer? _countdown;

  /// 每次开始授权或离开页面时加一，旧的轮询据此停止
  int _flowSeq = 0;

  static String errorText(Object e) => e is CoreError ? e.message : "$e";

  @override
  void onInit() {
    super.onInit();
    start();
  }

  /// 申请授权码：打开页面时、过期或出错后重试
  Future<void> start() async {
    _flowSeq++;
    _endFlow();
    var seq = _flowSeq;
    if (!service.oauthConfig.isValid) {
      error.value = "请先在手机上填写 Client ID 和 Client Secret，再同步到电视".t;
      view.value = YouTubeDeviceView.failed;
      return;
    }
    view.value = YouTubeDeviceView.loading;
    var oauth = YouTubeOAuth(service.oauthConfig);
    YouTubeDeviceCode code;
    try {
      code = await oauth.startDeviceFlow();
    } catch (e) {
      Log.logPrint(e);
      if (seq == _flowSeq) {
        error.value = "获取授权码失败：{errorText}".tf({"errorText": errorText(e)});
        view.value = YouTubeDeviceView.failed;
      }
      return;
    }
    if (seq != _flowSeq) {
      return;
    }
    deviceCode.value = code;
    view.value = YouTubeDeviceView.showing;
    _startCountdown(code);
    _poll(oauth, code, seq);
  }

  void _startCountdown(YouTubeDeviceCode code) {
    void tick() {
      var left = code.expiresAt.difference(DateTime.now()).inSeconds;
      remaining.value = left < 0 ? 0 : left;
      if (left <= 0) {
        _countdown?.cancel();
      }
    }

    tick();
    _countdown = Timer.periodic(const Duration(seconds: 1), (_) => tick());
  }

  /// 按谷歌给的间隔查询授权结果，直到拿到令牌、被拒绝、过期或离开页面
  Future<void> _poll(
    YouTubeOAuth oauth,
    YouTubeDeviceCode code,
    int seq,
  ) async {
    var interval = code.interval < const Duration(seconds: 1)
        ? const Duration(seconds: 5)
        : code.interval;
    var failures = 0;
    while (true) {
      await Future<void>.delayed(interval);
      if (seq != _flowSeq) {
        return;
      }
      if (DateTime.now().isAfter(code.expiresAt)) {
        _endFlow();
        view.value = YouTubeDeviceView.expired;
        return;
      }
      YouTubeOAuthToken? token;
      try {
        token = await oauth.pollDeviceFlow(code);
        failures = 0;
      } on CoreError catch (e) {
        // 用户拒绝或授权码过期
        if (seq == _flowSeq) {
          _endFlow();
          error.value = "授权失败：{message}".tf({"message": e.message});
          view.value = YouTubeDeviceView.failed;
        }
        return;
      } catch (e) {
        Log.logPrint(e);
        // 网络波动时继续等，连续失败几次再放弃
        failures++;
        if (failures >= 3) {
          if (seq == _flowSeq) {
            _endFlow();
            error.value =
                "授权失败：{errorText}".tf({"errorText": errorText(e)});
            view.value = YouTubeDeviceView.failed;
          }
          return;
        }
        continue;
      }
      if (seq != _flowSeq) {
        return;
      }
      if (token != null) {
        await _finishAuth(oauth, token, seq);
        return;
      }
    }
  }

  Future<void> _finishAuth(
    YouTubeOAuth oauth,
    YouTubeOAuthToken token,
    int seq,
  ) async {
    _endFlow();
    view.value = YouTubeDeviceView.loading;
    YouTubeChannelInfo? channel;
    try {
      channel = await oauth.fetchMyChannel(token.accessToken);
    } catch (e) {
      // 令牌已经拿到，先保存下来；没有频道的账号发不了消息，提示出来
      Log.logPrint(e);
      SmartDialog.showToast(
          "已授权，但没读到频道：{errorText}".tf({"errorText": errorText(e)}));
    }
    service.loginWithOAuth(token, channel);
    if (channel != null) {
      SmartDialog.showToast(
          "YouTube 授权成功：{title}".tf({"title": channel.title}));
    }
    // 读频道时已经离开了页面就不再返回
    if (seq == _flowSeq) {
      Get.back();
    }
  }

  void _endFlow() {
    _countdown?.cancel();
    _countdown = null;
    deviceCode.value = null;
    remaining.value = 0;
  }

  @override
  void onClose() {
    _flowSeq++;
    _countdown?.cancel();
    super.onClose();
  }
}
