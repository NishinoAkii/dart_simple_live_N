import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// Twitch 账号：电视上只接收同步来的令牌（WebDAV 的其他平台账号），可以退出登录
class TwitchAccountService extends GetxService {
  static TwitchAccountService get instance => Get.find<TwitchAccountService>();

  /// 没注册时（测试里）为 null
  static TwitchAccountService? get maybeInstance =>
      Get.isRegistered<TwitchAccountService>()
          ? Get.find<TwitchAccountService>()
          : null;

  static const String siteId = "twitch";

  var logined = false.obs;
  var name = "未登录".obs;

  var token = "";
  var login = "";

  /// 平台还没注册时为 null（只记账号，不交给站点）
  TwitchSite? get site => Sites.allSites[siteId]?.liveSite as TwitchSite?;

  @override
  void onInit() {
    reload();
    super.onInit();
  }

  /// 从本地存储重新读取账号（同步恢复设置后调用）
  void reload() {
    token = LocalStorageService.instance
        .getValue(LocalStorageService.kTwitchToken, "");
    login = LocalStorageService.instance
        .getValue(LocalStorageService.kTwitchLogin, "");
    var displayName = LocalStorageService.instance
        .getValue(LocalStorageService.kTwitchDisplayName, "");
    logined.value = token.isNotEmpty && login.isNotEmpty;
    name.value =
        logined.value ? (displayName.isNotEmpty ? displayName : login) : "未登录";
    setSite(displayName);
  }

  void setSite(String displayName) {
    var site = this.site;
    if (site == null) {
      return;
    }
    site.token = token;
    site.login = login;
    site.displayName = displayName;
  }

  /// 校验令牌并保存登录信息
  Future<bool> loginWithToken(String value) async {
    var input = value.trim();
    // 允许直接粘贴 oauth:xxx 或 auth-token=xxx
    input = input.replaceFirst(RegExp(r'^oauth:', caseSensitive: false), "");
    input = input.replaceFirst(RegExp(r'^auth-token='), "");
    if (input.isEmpty) {
      return false;
    }
    var site = this.site;
    if (site == null) {
      return false;
    }
    try {
      var user = await site.getTokenUser(input);
      token = input;
      login = user.login;
      LocalStorageService.instance
          .setValue(LocalStorageService.kTwitchToken, token);
      LocalStorageService.instance
          .setValue(LocalStorageService.kTwitchLogin, login);
      LocalStorageService.instance
          .setValue(LocalStorageService.kTwitchDisplayName, user.displayName);
      logined.value = true;
      name.value = user.displayName;
      setSite(user.displayName);
      SmartDialog.showToast("Twitch 登录成功：{displayName}".tf({"displayName": user.displayName}));
      return true;
    } catch (e) {
      SmartDialog.showToast(e.toString());
      return false;
    }
  }

  void logout() {
    token = "";
    login = "";
    LocalStorageService.instance.setValue(LocalStorageService.kTwitchToken, "");
    LocalStorageService.instance.setValue(LocalStorageService.kTwitchLogin, "");
    LocalStorageService.instance
        .setValue(LocalStorageService.kTwitchDisplayName, "");
    logined.value = false;
    name.value = "未登录";
    setSite("");
  }
}
