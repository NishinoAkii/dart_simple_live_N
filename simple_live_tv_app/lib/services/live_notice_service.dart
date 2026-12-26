import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart' show LiveRoomDetail;
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/routes/route_path.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// 一条开播提醒
class LiveNotice {
  final String followId;
  final String siteId;
  final String roomId;

  /// 主播名（有备注时界面上显示备注）
  final String name;

  /// 直播间标题，读不到时为空
  final String title;
  final String face;
  final DateTime time;

  const LiveNotice({
    required this.followId,
    required this.siteId,
    required this.roomId,
    required this.name,
    required this.title,
    required this.face,
    required this.time,
  });

  /// 房间信息读不到时用关注列表里存的名字和头像
  factory LiveNotice.of(FollowUser item, LiveRoomDetail? detail,
      [DateTime? now]) {
    String pick(String? value, String fallback) =>
        value == null || value.isEmpty || value == "null" ? fallback : value;
    return LiveNotice(
      followId: item.id,
      siteId: item.siteId,
      roomId: item.roomId,
      name: pick(detail?.userName, item.userName),
      title: pick(detail?.title, ""),
      face: pick(detail?.userAvatar, item.face),
      time: now ?? DateTime.now(),
    );
  }
}

/// 开播提醒（电视版）：订阅了提醒的关注（[FollowUser.notify]，在手机的关注列表里点铃铛，
/// 跟着关注同步过来；电视上也可以在关注卡片上按菜单键开关）从没开播变成开播时，
/// 在画面右上角提示几秒（不抢焦点，看直播时也不打断），提示显示时按菜单键切过去。
/// 最近的提醒在首页“我的关注”的“开播提醒”里还能看到。
///
/// 和手机一样：关注列表每查到一个直播间的状态都交给 [observe]，和上一次比较，
/// 第一次查到（刚打开、刚订阅）只记下不提醒；另外每隔几分钟（[LocalStorageService.kLiveNotifyInterval]）
/// 只查订阅了的直播间。开关和间隔的键名同手机
class LiveNoticeService extends GetxService {
  static LiveNoticeService get instance => Get.find<LiveNoticeService>();
  static LiveNoticeService? get maybe =>
      Get.isRegistered<LiveNoticeService>() ? instance : null;

  /// 打开 App 后多久做第一次检查（记下订阅的直播间现在开没开播）
  static const firstCheckDelay = Duration(seconds: 20);

  /// 右上角的提示显示多久
  static const bannerTime = Duration(seconds: 8);

  /// 同时显示几条提示、记住最近几条
  static const int maxBanners = 3;
  static const int maxRecent = 20;

  /// 检查间隔的选项（分钟）
  static const List<int> intervals = [1, 3, 5, 10, 15, 30];

  final enabled = true.obs;
  final interval = 3.obs;

  /// 最近的提醒，新的在前
  final recent = <LiveNotice>[].obs;

  /// 正在右上角显示的提示，新的在前
  final banners = <LiveNotice>[].obs;

  /// 测试用：不开定时器
  @visibleForTesting
  bool timers = true;

  /// 测试用：替换“打开直播间”
  @visibleForTesting
  void Function(LiveNotice notice)? openOverride;

  /// 每个直播间上一次查到的状态：true 在播，false 没播
  final _known = <String, bool>{};
  final _bannerTimers = <String, Timer>{};
  final _workers = <Worker>[];
  Timer? _timer;
  Timer? _firstCheck;
  bool _checking = false;

  LocalStorageService? get _storage => Get.isRegistered<LocalStorageService>()
      ? LocalStorageService.instance
      : null;

  @override
  void onInit() {
    super.onInit();
    var s = _storage;
    if (s != null) {
      enabled.value = s.getValue(LocalStorageService.kLiveNotifyEnable, true);
      interval.value = s.getValue(LocalStorageService.kLiveNotifyInterval, 3);
    }
    _workers.addAll([
      ever<bool>(enabled, (_) => _restartTimer()),
      ever<int>(interval, (_) => _restartTimer()),
    ]);
    _restartTimer();
  }

  @override
  void onClose() {
    for (var w in _workers) {
      w.dispose();
    }
    _timer?.cancel();
    _firstCheck?.cancel();
    for (var t in _bannerTimers.values) {
      t.cancel();
    }
    super.onClose();
  }

  void setEnabled(bool value) {
    enabled.value = value;
    _storage?.setValue(LocalStorageService.kLiveNotifyEnable, value);
    if (!value) {
      _clearBanners();
    }
  }

  void setInterval(int minutes) {
    interval.value = minutes;
    _storage?.setValue(LocalStorageService.kLiveNotifyInterval, minutes);
  }

  void _restartTimer() {
    _timer?.cancel();
    _firstCheck?.cancel();
    _timer = null;
    _firstCheck = null;
    if (!enabled.value || !timers) {
      return;
    }
    var minutes = interval.value.clamp(1, 120);
    _timer = Timer.periodic(
      Duration(minutes: minutes),
      (_) => unawaited(checkSubscribed()),
    );
    _firstCheck = Timer(firstCheckDelay, () => unawaited(checkSubscribed()));
  }

  /// 关注列表每查到一个直播间的状态都会调用这里
  void observe(FollowUser item, bool live, LiveRoomDetail? detail) {
    var was = _known[item.id];
    _known[item.id] = live;
    if (!live || was != false || !item.notify || !enabled.value) {
      return;
    }
    push(LiveNotice.of(item, detail));
  }

  /// 刚订阅或取消：已经知道的状态记下来，从下一次变成开播开始提醒
  void onSubscriptionChanged(FollowUser item) {
    var status = item.liveStatus.value;
    if (item.notify && status != 0) {
      _known[item.id] = status == 2;
    }
  }

  /// 订阅或取消一个关注的开播提醒（存进数据库；手机同步过来时以手机的为准）
  Future<void> setNotify(FollowUser item, bool value) async {
    item.notify = value;
    await DBService.instance.addFollow(item);
    onSubscriptionChanged(item);
    if (!value) {
      SmartDialog.showToast("不再提醒{name}开播".tf({"name": item.userName}));
    } else if (!enabled.value) {
      SmartDialog.showToast("已开启，但“开播提醒”已关闭，请在 设置 → 关注 中开启".t);
    } else {
      SmartDialog.showToast("{name}开播时会提示你".tf({"name": item.userName}));
    }
  }

  /// 显示一条提醒，记进最近的提醒（同一个直播间只留最新的一条）
  void push(LiveNotice notice) {
    recent.removeWhere((e) => e.followId == notice.followId);
    recent.insert(0, notice);
    if (recent.length > maxRecent) {
      recent.removeRange(maxRecent, recent.length);
    }
    var next = [
      notice,
      ...banners.where((e) => e.followId != notice.followId),
    ];
    for (var old in next.skip(maxBanners)) {
      _bannerTimers.remove(old.followId)?.cancel();
    }
    banners.value = next.take(maxBanners).toList();
    _bannerTimers.remove(notice.followId)?.cancel();
    if (timers) {
      _bannerTimers[notice.followId] = Timer(bannerTime, () {
        _bannerTimers.remove(notice.followId);
        banners.removeWhere((e) => e.followId == notice.followId);
      });
    }
  }

  void _clearBanners() {
    for (var t in _bannerTimers.values) {
      t.cancel();
    }
    _bannerTimers.clear();
    banners.clear();
  }

  void clearRecent() => recent.clear();

  static bool isMenuKey(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.contextMenu || key == LogicalKeyboardKey.keyM;

  /// 直播间按菜单键时先问这里：有提示正在显示时菜单键用来切过去（[handleMenuKey]），
  /// 直播间不打开设置
  static bool blocksMenuKey(LogicalKeyboardKey key) =>
      isMenuKey(key) &&
      (maybe?.banners.isNotEmpty ?? false) &&
      !_dialogOpen();

  /// 有对话框（含右侧弹出的设置）开着
  static bool _dialogOpen() =>
      (Get.isDialogOpen ?? false) || SmartDialog.config.isExistDialog;

  /// 菜单键：有提示正在显示时打开最新的一条，返回 true。对话框开着时不处理
  bool handleMenuKey() {
    if (banners.isEmpty || _dialogOpen()) {
      return false;
    }
    var notice = banners.first;
    _clearBanners();
    open(notice);
    return true;
  }

  /// 打开提醒的直播间：已经在直播间里时直接换过去，不再开一个
  void open(LiveNotice notice) {
    var override = openOverride;
    if (override != null) {
      override(notice);
      return;
    }
    var site = Sites.allSites[notice.siteId];
    if (site == null) {
      SmartDialog.showToast("平台未安装（{id}）".tf({"id": notice.siteId}));
      return;
    }
    if (Get.currentRoute == RoutePath.kLiveRoomDetail &&
        Get.isRegistered<LiveRoomController>()) {
      Get.find<LiveRoomController>().resetRoom(site, notice.roomId);
    } else {
      AppNavigator.toLiveRoomDetail(site: site, roomId: notice.roomId);
    }
  }

  /// 只查订阅了的直播间（几个请求，看直播时也查）。整个关注列表正在刷新时不查
  Future<void> checkSubscribed() async {
    if (_checking || !enabled.value) {
      return;
    }
    var follow = FollowUserService.maybe;
    if (follow == null || follow.updating.value) {
      return;
    }
    var items = follow.list.where((e) => e.notify).toList();
    if (items.isEmpty) {
      return;
    }
    _checking = true;
    try {
      var before = {for (var e in items) e.id: e.liveStatus.value};
      for (var item in items) {
        await follow.checkLiveStatus(item);
      }
      if (items.any((e) => e.liveStatus.value != before[e.id])) {
        follow.sortList();
      }
    } finally {
      _checking = false;
    }
  }
}
