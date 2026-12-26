import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 抖音 Cookie（ttwid 等）：电视上只接收同步来的，可以清除恢复默认
class DouyinAccountService extends GetxService {
  static DouyinAccountService get instance =>
      Get.find<DouyinAccountService>();

  /// 没注册时（测试里）为 null
  static DouyinAccountService? get maybeInstance =>
      Get.isRegistered<DouyinAccountService>()
          ? Get.find<DouyinAccountService>()
          : null;

  var cookie = "";
  var hasCookie = false.obs;

  @override
  void onInit() {
    reload();
    super.onInit();
  }

  /// 从本地存储重新读一遍（同步恢复设置以后也调用）
  void reload() {
    cookie = LocalStorageService.instance
        .getValue(LocalStorageService.kDouyinCookie, "");
    hasCookie.value = cookie.isNotEmpty;
    setSite();
  }

  void setSite() {
    var site = (Sites.allSites[Constant.kDouyin]!.liveSite as DouyinSite);
    site.cookie = cookie;
  }

  void setCookie(String cookie) {
    this.cookie = cookie;
    LocalStorageService.instance
        .setValue(LocalStorageService.kDouyinCookie, cookie);
    hasCookie.value = cookie.isNotEmpty;
    setSite();
  }

  void clearCookie() {
    cookie = "";
    LocalStorageService.instance
        .setValue(LocalStorageService.kDouyinCookie, "");
    hasCookie.value = false;
    setSite();
  }
}
