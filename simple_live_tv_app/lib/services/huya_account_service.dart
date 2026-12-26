import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 虎牙账号：登录后可获取登录用户可看的清晰度（看直播、读弹幕不用登录）。
///
/// 存的是网页登录 huya.com 后的整串 Cookie：里面的 yyuid 是账号的 uid，
/// nickname 是昵称。登录时不联网校验，Cookie 有没有过期要到用的时候才知道。
/// 电视上不能网页登录，只接收同步来的 Cookie
class HuyaAccountService extends GetxService {
  static HuyaAccountService get instance => Get.find<HuyaAccountService>();

  /// 没注册时（测试里）为 null
  static HuyaAccountService? get maybeInstance =>
      Get.isRegistered<HuyaAccountService>()
          ? Get.find<HuyaAccountService>()
          : null;

  /// 登录结果的提示（测试里换掉）
  static void Function(String text) toast = SmartDialog.showToast;

  final logined = false.obs;
  final name = "未登录".obs;

  String cookie = "";

  HuyaSite get site => Sites.allSites[Constant.kHuya]!.liveSite as HuyaSite;

  LocalStorageService get _store => LocalStorageService.instance;

  @override
  void onInit() {
    reload();
    super.onInit();
  }

  /// 从本地存储重新读一遍（同步恢复设置以后也调用）
  void reload() {
    cookie = _store.getValue(LocalStorageService.kHuyaCookie, "");
    _publish();
  }

  /// 粘贴的内容整理成一串 Cookie：去掉开头的“Cookie:”和换行
  static String cleanCookie(String value) => value
      .replaceAll(RegExp(r'[\r\n]+'), " ")
      .trim()
      .replaceFirst(RegExp(r'^cookie\s*:\s*', caseSensitive: false), "")
      .trim();

  /// 这串 Cookie 是不是登录后的（有 yyuid）
  static bool isLoginCookie(String cookie) => huyaCookieUid(cookie) > 0;

  /// 用整串 Cookie 登录，返回是否成功。[quiet] 时没登录成不提示
  /// （网页登录时每两秒看一次 Cookie，还没登录完不算出错）
  Future<bool> login(String value, {bool quiet = false}) async {
    var input = cleanCookie(value);
    if (!isLoginCookie(input)) {
      if (!quiet) {
        toast("Cookie 里没有登录信息（yyuid），请登录虎牙后复制整串 Cookie".t);
      }
      return false;
    }
    cookie = input;
    await _store.setValue(LocalStorageService.kHuyaCookie, cookie);
    _publish();
    toast("虎牙登录成功：{name}".tf({"name": name.value}));
    return true;
  }

  void logout() {
    cookie = "";
    _store.setValue(LocalStorageService.kHuyaCookie, "");
    _publish();
  }

  /// 登录状态、名字跟着 Cookie 变，并交给虎牙站点（取清晰度、播放地址时用）
  void _publish() {
    logined.value = isLoginCookie(cookie);
    var nick = huyaCookieName(cookie);
    name.value = logined.value ? (nick.isNotEmpty ? nick : "已登录") : "未登录";
    site.cookie = logined.value ? cookie : "";
  }
}
