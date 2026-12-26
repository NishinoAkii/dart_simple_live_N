import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 斗鱼账号。
///
/// 存三样东西：登录 Cookie、续期用的 LTP0 和设备号 dy_did。登录 Cookie 大约一周过期，
/// 斗鱼站点发现过期时调用 [renewCookie] 换一份新的，用户不用重新扫码。
class DouyuAccountService extends GetxService {
  static DouyuAccountService get instance => Get.find<DouyuAccountService>();

  /// 没注册时（测试里）为 null
  static DouyuAccountService? get maybeInstance =>
      Get.isRegistered<DouyuAccountService>()
          ? Get.find<DouyuAccountService>()
          : null;

  final logined = false.obs;
  final name = "未登录".obs;

  String cookie = "";
  String ltp0 = "";
  String dyDid = "";

  /// 正在进行的续期，同时来的请求共用这一次
  Future<String?>? _renewal;

  /// 续期失败后，这个时间之前不再试
  DateTime? _retryAfter;

  /// 换登录 Cookie 的请求（测试时换成假的，不联网）
  @visibleForTesting
  static Future<String> Function({
    required String deviceId,
    required String ltp0,
  }) renewRequest = renewDouyuCookie;

  DouyuSite get site => Sites.allSites[Constant.kDouyu]!.liveSite as DouyuSite;

  LocalStorageService get _store => LocalStorageService.instance;

  @override
  void onInit() {
    reload();
    super.onInit();
  }

  /// 从本地存储重新读一遍（同步恢复设置以后也调用）。
  /// 读到的是同一次登录（设备号相同）、但比手上的旧（登录 Cookie 过期得更早）时，
  /// 留着手上的并写回去：别的设备传上来的旧凭据不会盖掉这台续期时换来的 LTP0
  void reload() {
    var (cookie, ltp0) = splitLtp0(
      _store.getValue(LocalStorageService.kDouyuCookie, ""),
      _store.getValue(LocalStorageService.kDouyuLtp0, ""),
    );
    String dyDid = _store.getValue(LocalStorageService.kDouyuPassportDid, "");
    if (isNewerLogin(this.cookie, this.dyDid, cookie, dyDid)) {
      Log.i("同步来的斗鱼登录比本机的旧，保留本机的");
      _keep(cookie: this.cookie, ltp0: this.ltp0, dyDid: this.dyDid);
      return;
    }
    if (ltp0 != this.ltp0) {
      // 换了续期凭据（如别的设备续期后同步过来）：之前失败的等待不再算
      _retryAfter = null;
    }
    this.cookie = cookie;
    this.ltp0 = ltp0;
    this.dyDid = dyDid;
    _publish();
  }

  /// 登录 Cookie 里夹着的 LTP0 取出来：斗鱼续期时重新下发 LTP0 的话，以前的版本把它
  /// 合进了登录 Cookie，单独存的还是旧的。夹着的是后来下发的，用它。返回（登录 Cookie, LTP0）
  static (String, String) splitLtp0(String cookie, String ltp0) {
    var inside = DouyuCookie.read(cookie, "LTP0");
    if (inside.isEmpty) {
      return (cookie, ltp0);
    }
    return (DouyuCookie.remove(cookie, "LTP0"), inside);
  }

  /// 续期换回来的 Cookie 合进原来的；斗鱼重新下发了 LTP0 时换用新的（旧的可能随即失效）。
  /// 返回（登录 Cookie, LTP0）
  static (String, String) applyRenewal(
          String cookie, String ltp0, String fresh) =>
      splitLtp0(DouyuCookie.merge(cookie, fresh), ltp0);

  /// [mine] 和 [theirs] 是同一次登录（设备号相同）、[mine] 过期得更晚（后续期的）
  static bool isNewerLogin(
      String mine, String myDid, String theirs, String theirDid) {
    if (myDid.isEmpty || myDid != theirDid) {
      return false;
    }
    var my = DouyuCookie.expiry(mine);
    var their = DouyuCookie.expiry(theirs);
    return my != null && their != null && my > their;
  }

  /// 扫码确认以后：记下凭据，再换一份登录 Cookie
  Future<void> signIn(DouyuCredentials credentials) async {
    _keep(
      cookie: credentials.cookie,
      ltp0: credentials.ltp0,
      dyDid: credentials.deviceId,
    );
    var fresh = await renewRequest(deviceId: dyDid, ltp0: ltp0);
    // 确认登录时拿到的字段，续期结果里不一定都有，两份合在一起
    var (merged, renewedLtp0) = applyRenewal(cookie, ltp0, fresh);
    _keep(cookie: merged, ltp0: renewedLtp0);
  }

  /// 登录 Cookie 过期时换一份新的；没有凭据、或者 5 分钟内刚失败过时返回 null
  Future<String?> renewCookie() {
    if (ltp0.isEmpty || dyDid.isEmpty) {
      return Future.value(null);
    }
    var wait = _retryAfter;
    if (wait != null && DateTime.now().isBefore(wait)) {
      return Future.value(null);
    }
    return _renewal ??= _renew().whenComplete(() => _renewal = null);
  }

  Future<String?> _renew() async {
    try {
      var fresh = await renewRequest(deviceId: dyDid, ltp0: ltp0);
      var (merged, renewedLtp0) = applyRenewal(cookie, ltp0, fresh);
      if (renewedLtp0 != ltp0) {
        Log.i("斗鱼续期时换了新的 LTP0，已保存");
      }
      // LTP0 和登录 Cookie 一起存：Cookie 里夹着的那份取出来以后只存在这里
      _keep(cookie: merged, ltp0: renewedLtp0);
      Log.i("斗鱼登录 Cookie 已自动续期");
      return cookie;
    } catch (e) {
      _retryAfter = DateTime.now().add(const Duration(minutes: 5));
      Log.w("斗鱼 Cookie 续期没成功：$e");
      return null;
    }
  }

  void logout() => _keep(cookie: "", ltp0: "", dyDid: "");

  /// 改了哪项存哪项，再更新界面和斗鱼站点
  void _keep({String? cookie, String? ltp0, String? dyDid}) {
    if (cookie != null) {
      this.cookie = cookie;
      _store.setValue(LocalStorageService.kDouyuCookie, cookie);
    }
    if (ltp0 != null) {
      this.ltp0 = ltp0;
      _store.setValue(LocalStorageService.kDouyuLtp0, ltp0);
    }
    if (dyDid != null) {
      this.dyDid = dyDid;
      _store.setValue(LocalStorageService.kDouyuPassportDid, dyDid);
    }
    _publish();
  }

  void _publish() {
    logined.value = cookie.isNotEmpty || ltp0.isNotEmpty;
    name.value = logined.value ? (_nickname() ?? "已登录") : "未登录";
    site
      ..cookie = cookie
      ..deviceId = dyDid
      ..onCookieExpired = renewCookie;
  }

  /// Cookie 里的昵称（acf_nickname，没有时用 acf_username），是 URL 编码的
  String? _nickname() {
    for (var key in const ["acf_nickname", "acf_username"]) {
      var raw = DouyuCookie.read(cookie, key);
      if (raw.isEmpty) {
        continue;
      }
      try {
        return Uri.decodeComponent(raw);
      } catch (_) {
        return raw;
      }
    }
    return null;
  }
}
