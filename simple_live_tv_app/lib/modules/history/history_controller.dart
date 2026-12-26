import 'package:flutter/widgets.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/controller/base_controller.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/routes/app_navigation.dart';
import 'package:simple_live_tv_app/services/db_service.dart';

class HistoryController extends BasePageController<History> {
  /// 管理：打开后按 OK 删除一条（遥控器没有菜单键时用）
  final manage = false.obs;

  final _nodes = <String, AppFocusNode>{};
  AppFocusNode node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  @override
  void onInit() {
    refreshData();
    super.onInit();
  }

  @override
  Future<List<History>> getData(int page, int pageSize) {
    if (page > 1) {
      return Future.value([]);
    }
    return Future.value(DBService.instance.getHistores());
  }

  void clean() async {
    var result = await Utils.showAlertDialog("确定要清空观看记录吗？".t,
        title: "清空观看记录".t);
    if (!result) {
      return;
    }
    await DBService.instance.historyBox.clear();
    manage.value = false;
    refreshData();
  }

  /// 删除一条，删掉后焦点移到相邻的一条
  Future<bool> removeItem(History item) async {
    var result = await Utils.showAlertDialog("确定删除这条记录吗？".t,
        title: "删除记录".t);
    if (!result) {
      return false;
    }
    var index = list.indexWhere((e) => e.id == item.id);
    await DBService.instance.historyBox.delete(item.id);
    await refreshData();
    var old = _nodes.remove("item:${item.id}");
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (list.isEmpty) {
        manage.value = false;
        node("back").requestFocus();
      } else {
        var next = list[index.clamp(0, list.length - 1)];
        node("item:${next.id}").requestFocus();
      }
      old?.dispose();
    });
    return true;
  }

  void open(History item) {
    if (manage.value) {
      removeItem(item);
      return;
    }
    var site = Sites.allSites[item.siteId];
    if (site == null) {
      SmartDialog.showToast("平台未安装（{id}）".tf({"id": item.siteId}));
      return;
    }
    AppNavigator.toLiveRoomDetail(site: site, roomId: item.roomId);
  }

  @override
  void onClose() {
    for (var e in _nodes.values) {
      e.dispose();
    }
    super.onClose();
  }
}
