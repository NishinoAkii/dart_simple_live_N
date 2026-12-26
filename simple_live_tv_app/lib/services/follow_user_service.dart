import 'dart:async';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart' show LiveRoomDetail;
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/controller/base_controller.dart';
import 'package:simple_live_tv_app/app/event_bus.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_view_state.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';

class FollowUserService extends BasePageController<FollowUser> {
  static FollowUserService get instance => Get.find<FollowUserService>();
  static FollowUserService? get maybe =>
      Get.isRegistered<FollowUserService>() ? instance : null;
  StreamSubscription<dynamic>? subscription;

  RxList<FollowUser> livingList = RxList<FollowUser>();
  Timer? updateTimer;
  bool needUpdate = true;
  @override
  void onInit() {
    subscription = EventBus.instance.listen(Constant.kUpdateFollow, (p0) {
      needUpdate = false;
      refreshData();
    });

    if (list.isEmpty) {
      refreshData();
    }
    initTimer();
    super.onInit();
  }

  void initTimer() {
    if (AppSettingsController.instance.autoUpdateFollowEnable.value) {
      updateTimer?.cancel();
      updateTimer = Timer.periodic(
        Duration(
          minutes:
              AppSettingsController.instance.autoUpdateFollowDuration.value,
        ),
        (timer) {
          Log.logPrint("Update Follow Timer");
          refreshData();
        },
      );
    } else {
      updateTimer?.cancel();
    }
  }

  var updatedCount = 0;
  var updating = false.obs;
  @override
  Future<List<FollowUser>> getData(int page, int pageSize) async {
    if (page > 1) {
      return [];
    }

    var followList = DBService.instance.getFollowList();
    if (needUpdate) {
      startUpdateStatus(followList);
    }
    needUpdate = true;
    if (followList.isEmpty) {
      updating.value = false;
    }
    return followList;
  }

  void sortList() {
    list.sort((a, b) => b.liveStatus.value.compareTo(a.liveStatus.value));
    updateLivingList();
  }

  void updateLivingList() {
    // 和关注列表一样排（置顶的在前、选的排序），播放时上下键按这个顺序换台
    livingList.assignAll(FollowViewState.instance
        .order(list.where((x) => x.liveStatus.value == 2).toList()));
  }

  void startUpdateStatus(List<FollowUser> followList) async {
    updatedCount = 0;
    updating.value = true;

    var threadCount =
        AppSettingsController.instance.updateFollowThreadCount.value;

    var tasks = <Future>[];
    for (var i = 0; i < threadCount; i++) {
      tasks.add(
        Future(() async {
          var start = i * followList.length ~/ threadCount;
          var end = (i + 1) * followList.length ~/ threadCount;

          // 确保 end 不超出列表长度
          if (end > followList.length) {
            end = followList.length;
          }
          var items = followList.sublist(start, end);
          for (var item in items) {
            await updateLiveStatus(item);
          }
        }),
      );
    }
    await Future.wait(tasks);
  }

  Future updateLiveStatus(FollowUser item) async {
    try {
      await checkLiveStatus(item);
    } finally {
      updatedCount++;
      if (updatedCount >= list.length) {
        sortList();
        updating.value = false;
      }
    }
  }

  /// 查一个直播间的开播状态；在播时再读房间信息拿开播时间、封面和标题
  /// （按开播时间排序、卡片样式用）。读到的结果交给开播提醒，比较前后两次的状态。
  /// 出错时状态不变
  Future<void> checkLiveStatus(FollowUser item) async {
    var site = Sites.allSites[item.siteId];
    if (site == null) {
      // 平台没有了（删掉的直播源），不查
      return;
    }
    bool live;
    try {
      live = await site.liveSite.getLiveStatus(roomId: item.roomId);
    } catch (e) {
      Log.logPrint(e);
      return;
    }
    item.liveStatus.value = live ? 2 : 1;
    LiveRoomDetail? detail;
    if (live) {
      // 读不到也算在播，只是没有开播时间
      try {
        detail = await site.liveSite.getRoomDetail(roomId: item.roomId);
      } catch (e) {
        Log.logPrint(e);
      }
    }
    item.liveStartTime = detail?.showTime;
    item.liveCover = detail?.cover;
    item.liveTitle = detail?.title;
    item.liveOnline = detail?.online ?? 0;
    LiveNoticeService.maybe?.observe(item, live, detail);
  }

  void removeItem(FollowUser item, {bool refresh = true}) async {
    var result =
        await Utils.showAlertDialog("确定要取消关注{who}吗？".tf({"who": item.userName}),
            title: "取消关注".t);
    if (!result) {
      return;
    }
    await DBService.instance.followBox.delete(item.id);
    if (refresh) {
      refreshData();
    } else {
      list.remove(item);
      livingList.remove(item);
    }
  }

  @override
  void onClose() {
    updateTimer?.cancel();
    subscription?.cancel();

    super.onClose();
  }
}
