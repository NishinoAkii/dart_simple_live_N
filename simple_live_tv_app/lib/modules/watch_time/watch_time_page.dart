import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/focus_color.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_data.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/highlight_widget.dart';
import 'package:simple_live_tv_app/widgets/menu_key_listener.dart';
import 'package:simple_live_tv_app/widgets/net_image.dart';
import 'package:simple_live_tv_app/widgets/site_icon.dart';
import 'package:simple_live_tv_app/widgets/status/app_empty_widget.dart';

/// 时长的写法（同手机）
class WatchTimeFormat {
  WatchTimeFormat._();

  /// 不到 1 分钟、45 分钟、3 小时、3 小时 5 分钟
  static String duration(int seconds) {
    var minutes = seconds ~/ 60;
    if (minutes < 1) {
      return "不到 1 分钟".t;
    }
    var hours = minutes ~/ 60;
    minutes %= 60;
    if (hours == 0) {
      return "{m} 分钟".tf({"m": minutes});
    }
    if (minutes == 0) {
      return "{h} 小时".tf({"h": hours});
    }
    return "{h} 小时 {m} 分钟".tf({"h": hours, "m": minutes});
  }
}

/// 一行要显示的内容：名字和头像优先用观看记录里的（较新），有备注时显示备注
class WatchTimeEntry {
  final WatchTimeRoom room;
  final String name;
  final String face;
  final Site? site;

  const WatchTimeEntry(this.room, this.name, this.face, this.site);

  static WatchTimeEntry of(WatchTimeRoom room) {
    var history = Get.isRegistered<DBService>()
        ? DBService.instance.getHistory(room.id)
        : null;
    var name = (history?.userName ?? "").isNotEmpty
        ? history!.userName
        : room.userName.isNotEmpty
            ? room.userName
            : room.roomId;
    var remark = FollowMetaService.maybe?.remarkOf(room.id);
    var face = (history?.face ?? "").isNotEmpty ? history!.face : room.face;
    return WatchTimeEntry(
        room, remark ?? name, face, Sites.allSites[room.siteId]);
  }
}

/// 观看时长（同手机）：各直播间在本机看直播的时间，按时长排。
/// 可以按本周、本月、今年或累计统计，默认只看前十名。OK 打开直播间，菜单键删除
class WatchTimeController extends GetxController {
  static const int topCount = 10;

  final showAll = false.obs;
  final period = WatchPeriod.all.obs;

  WatchTimeService? get service => WatchTimeService.maybeInstance;

  LocalStorageService? get _storage => Get.isRegistered<LocalStorageService>()
      ? LocalStorageService.instance
      : null;

  final _nodes = <String, AppFocusNode>{};
  AppFocusNode node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  @override
  void onInit() {
    var s = _storage;
    if (s != null) {
      showAll.value = s.getValue(LocalStorageService.kWatchTimeShowAll, false);
      period.value = WatchPeriod.parse(s.getValue(
          LocalStorageService.kWatchTimePeriod, WatchPeriod.all.name));
    }
    super.onInit();
  }

  void setShowAll(bool value) {
    showAll.value = value;
    _storage?.setValue(LocalStorageService.kWatchTimeShowAll, value);
  }

  void setPeriod(WatchPeriod value) {
    period.value = value;
    _storage?.setValue(LocalStorageService.kWatchTimePeriod, value.name);
  }

  Future<void> clearAll() async {
    var s = service;
    if (s == null) {
      return;
    }
    var ok = await Utils.showAlertDialog(
      "确定清空所有直播间的观看时长吗？同步后，其他设备上的也会清空。".t,
      title: "清空观看时长".t,
    );
    if (ok) {
      await s.remove("");
    }
  }

  /// 删除后焦点移到 [next]（相邻的一行），没有时回到返回按钮
  Future<void> remove(WatchTimeEntry entry, String? next) async {
    var ok = await Utils.showAlertDialog(
      "确定删除{name}的观看时长吗？同步后，其他设备上的也会删除。".tf({"name": entry.name}),
      title: "删除观看时长".t,
    );
    if (!ok) {
      return;
    }
    await service?.remove(entry.room.id);
    var old = _nodes.remove("room:${entry.room.id}");
    WidgetsBinding.instance.addPostFrameCallback((_) {
      node(next == null ? "back" : "room:$next").requestFocus();
      old?.dispose();
    });
  }

  void open(WatchTimeEntry entry) {
    var site = entry.site;
    if (site == null) {
      SmartDialog.showToast("平台未安装（{id}）".tf({"id": entry.room.siteId}));
      return;
    }
    AppNavigator.toLiveRoomDetail(site: site, roomId: entry.room.roomId);
  }

  @override
  void onClose() {
    for (var e in _nodes.values) {
      e.dispose();
    }
    super.onClose();
  }
}

class WatchTimePage extends StatelessWidget {
  const WatchTimePage({super.key});

  static void open() {
    Get.to(
      () => const WatchTimePage(),
      binding: BindingsBuilder.put(WatchTimeController.new),
    );
  }

  static Map<WatchPeriod, String> get periodLabels => {
        WatchPeriod.week: "本周".t,
        WatchPeriod.month: "本月".t,
        WatchPeriod.year: "今年".t,
        WatchPeriod.all: "累计".t,
      };

  @override
  Widget build(BuildContext context) {
    var controller = Get.find<WatchTimeController>();
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: controller.node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                autofocus: true,
                onTap: () => Get.back(),
              ),
              AppStyle.hGap32,
              Text(
                "观看时长".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              for (var e in periodLabels.entries) ...[
                Obx(
                  () => HighlightButton(
                    focusNode: controller.node("period:${e.key.name}"),
                    text: e.value,
                    selected: controller.period.value == e.key,
                    onTap: () => controller.setPeriod(e.key),
                  ),
                ),
                AppStyle.hGap24,
              ],
              AppStyle.hGap24,
              Obx(
                () => HighlightButton(
                  focusNode: controller.node("showAll"),
                  iconData: Icons.format_list_numbered,
                  text: controller.showAll.value ? "全部".t : "前十名".t,
                  onTap: () =>
                      controller.setShowAll(!controller.showAll.value),
                ),
              ),
              AppStyle.hGap24,
              HighlightButton(
                focusNode: controller.node("clear"),
                iconData: Icons.delete_outline_rounded,
                text: "清空".t,
                onTap: () {
                  controller.clearAll();
                },
              ),
              AppStyle.hGap48,
            ],
          ),
          AppStyle.vGap24,
          Expanded(child: Obx(() => _buildList(controller))),
        ],
      ),
    );
  }

  Widget _buildList(WatchTimeController controller) {
    var service = controller.service;
    if (service == null) {
      return AppEmptyWidget(text: "还没有观看时长".t);
    }
    service.version.value;
    var period = controller.period.value;
    var from = period.start(DateTime.now());
    var all = service.ranking(since: from);
    if (all.isEmpty) {
      return AppEmptyWidget(
        text: period == WatchPeriod.all
            ? "还没有观看时长".t
            : "这段时间没有观看时长".t,
      );
    }
    var total = all.fold<int>(0, (s, e) => s + e.total);
    var shown = controller.showAll.value
        ? all
        : all.take(WatchTimeController.topCount).toList();
    var max = all.first.total;
    var summary = "{count} 个直播间，共 {time}".tf({
      "count": all.length,
      "time": WatchTimeFormat.duration(total),
    });
    if (from > 0) {
      var day = DateTime.fromMillisecondsSinceEpoch(from * 1000);
      summary =
          "${"自 {m} 月 {d} 日起".tf({"m": day.month, "d": day.day})} · $summary";
    }
    return Column(
      children: [
        Padding(
          padding: AppStyle.edgeInsetsH48,
          child: Align(
            alignment: Alignment.centerLeft,
            child: Text(
              summary,
              style: TextStyle(fontSize: 26.w, color: Colors.white70),
            ),
          ),
        ),
        AppStyle.vGap16,
        Expanded(
          child: ListView.separated(
            padding: AppStyle.edgeInsetsA48.copyWith(top: 8.w),
            itemCount: shown.length,
            separatorBuilder: (_, __) => AppStyle.vGap16,
            itemBuilder: (_, i) {
              var entry = WatchTimeEntry.of(shown[i]);
              var next = i + 1 < shown.length
                  ? shown[i + 1].id
                  : (i > 0 ? shown[i - 1].id : null);
              return MenuKeyListener(
                onMenu: () => controller.remove(entry, next),
                child: _WatchTimeRow(
                  rank: i + 1,
                  entry: entry,
                  fraction: max == 0 ? 0 : entry.room.total / max,
                  focusNode: controller.node("room:${entry.room.id}"),
                  onTap: () => controller.open(entry),
                ),
              );
            },
          ),
        ),
        Padding(
          padding: AppStyle.edgeInsetsA12,
          child: Text(
            "OK 打开直播间，菜单键删除".t,
            style: TextStyle(fontSize: 22.w, color: Colors.white38),
          ),
        ),
      ],
    );
  }
}

class _WatchTimeRow extends StatelessWidget {
  final int rank;
  final WatchTimeEntry entry;
  final double fraction;
  final AppFocusNode focusNode;
  final void Function() onTap;
  const _WatchTimeRow({
    required this.rank,
    required this.entry,
    required this.fraction,
    required this.focusNode,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return HighlightWidget(
      focusNode: focusNode,
      onTap: onTap,
      borderRadius: AppStyle.radius16,
      color: Colors.white10,
      child: Obx(() {
        var focused = focusNode.isFoucsed.value;
        var color = focused ? Colors.black : Colors.white;
        var sub = focused ? Colors.black54 : Colors.white54;
        var site = entry.site;
        return Padding(
          padding: AppStyle.edgeInsetsA20,
          child: Row(
            children: [
              SizedBox(
                width: 64.w,
                child: Text(
                  "$rank",
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 32.w,
                    fontWeight: FontWeight.bold,
                    color: rank <= 3 ? Colors.orange : sub,
                  ),
                ),
              ),
              AppStyle.hGap16,
              NetImage(
                entry.face,
                width: 72.w,
                height: 72.w,
                borderRadius: 72.w,
                cacheWidth: 72,
              ),
              AppStyle.hGap20,
              SizedBox(
                width: 420.w,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      entry.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(fontSize: 30.w, color: color),
                    ),
                    AppStyle.vGap4,
                    Row(
                      children: [
                        if (site != null) ...[
                          SiteIcon(site, size: 28.w),
                          AppStyle.hGap8,
                        ],
                        Flexible(
                          child: Text(
                            site?.name ?? entry.room.siteId,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 22.w, color: sub),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              AppStyle.hGap24,
              Expanded(
                child: ClipRRect(
                  borderRadius: AppStyle.radius8,
                  child: LinearProgressIndicator(
                    value: fraction.clamp(0.0, 1.0),
                    minHeight: 20.w,
                    backgroundColor: focused ? Colors.black12 : Colors.white12,
                    color: focused ? FocusColor.current : Colors.white70,
                  ),
                ),
              ),
              AppStyle.hGap24,
              SizedBox(
                width: 260.w,
                child: Text(
                  WatchTimeFormat.duration(entry.room.total),
                  textAlign: TextAlign.right,
                  style: TextStyle(fontSize: 28.w, color: color),
                ),
              ),
            ],
          ),
        );
      }),
    );
  }
}
