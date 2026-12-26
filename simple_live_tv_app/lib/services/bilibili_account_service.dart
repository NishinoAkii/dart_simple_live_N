import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/models/account/bilibili_user_info_page.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

class BiliBiliAccountService extends GetxService {
  static BiliBiliAccountService get instance =>
      Get.find<BiliBiliAccountService>();

  var logined = false.obs;

  var cookie = "";
  var uid = 0;
  var name = "未登录".obs;

  @override
  void onInit() {
    cookie = LocalStorageService.instance
        .getValue(LocalStorageService.kBilibiliCookie, "");
    logined.value = cookie.isNotEmpty;
    // 保存的登录先交给站点，第一个直播间就带上；uid 先取 Cookie 里的，
    // 在线校验再补用户名、校正 uid
    uid = cookieUid(cookie);
    setSite();
    loadUserInfo();
    super.onInit();
  }

  /// Cookie 里的 DedeUserID（登录的 uid），没有时为 0
  static int cookieUid(String cookie) {
    var match = RegExp(r"(?:^|;\s*)DedeUserID=(\d+)").firstMatch(cookie);
    return int.tryParse(match?.group(1) ?? "") ?? 0;
  }

  Future loadUserInfo() async {
    if (cookie.isEmpty) {
      return;
    }
    // 校验的是这一份登录；等的时候扫码、同步换了登录或退出了，结果不用
    var checked = cookie;
    try {
      // 不经过 HttpClient：它的日志拦截器会写下请求头里的 Cookie
      var response = await AccountFollowHttp.send(
        "GET",
        Uri.parse("https://api.bilibili.com/x/member/web/account"),
        headers: {
          "Cookie": checked,
        },
      );
      if (cookie != checked) {
        return;
      }
      var result = response.json;
      if (response.statusCode != 200 || result is! Map) {
        throw Exception("HTTP ${response.statusCode}");
      }
      Log.i("哔哩哔哩账号校验：code ${result["code"]}");
      if (result["code"] == 0) {
        var info = BiliBiliUserInfoModel.fromJson(result["data"]);
        name.value = info.uname ?? "未登录";
        uid = info.mid ?? 0;
        setSite();
      } else if (result["code"] == -101) {
        // -101：账号未登录，登录已失效
        logout();
        SmartDialog.showToast("哔哩哔哩登录已失效，请重新登录".t);
      } else {
        // 其他错误（如风控）不能说明登录失效，不退出
        throw Exception("code ${result["code"]}");
      }
    } catch (e) {
      if (cookie != checked) {
        return;
      }
      // 校验失败（如开机时网络未就绪）不退出登录，站点照常带着保存的 Cookie
      Log.w("哔哩哔哩账号校验失败：${e.runtimeType}");
      SmartDialog.showToast("没读到哔哩哔哩账号信息，可到账号管理重试".t);
    }
  }

  void setSite() {
    var site = (Sites.allSites[Constant.kBiliBili]!.liveSite as BiliBiliSite);
    site.userId = uid;
    site.cookie = cookie;
  }

  void setCookie(String cookie) {
    this.cookie = cookie;
    LocalStorageService.instance
        .setValue(LocalStorageService.kBilibiliCookie, cookie);
    logined.value = cookie.isNotEmpty;
    // 扫码、同步拿到的登录立即交给站点，不等账号校验
    uid = cookieUid(cookie);
    setSite();
  }

  void logout() async {
    cookie = "";
    uid = 0;
    name.value = "未登录";
    setSite();
    LocalStorageService.instance
        .setValue(LocalStorageService.kBilibiliCookie, "");
    logined.value = false;
  }
}
