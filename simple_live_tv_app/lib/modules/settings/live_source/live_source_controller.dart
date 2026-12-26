import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_permission_dialog.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';

/// 订阅里一项的状态（按本机已安装的版本算，安装、更新后立即变化）
enum LiveSourceEntryState { notInstalled, hasUpdate, latest }

/// 电视的直播源页（照手机的 live_source_settings_controller.dart，去掉输入框和文件安装：
/// 订阅和链接由手机填写页、局域网或 WebDAV 同步送来）
class LiveSourceController extends GetxController {
  LiveSourceService get service => LiveSourceService.instance;

  /// 各订阅里的源
  final entries = <String, List<LiveSourceIndexEntry>>{}.obs;

  /// 读取失败的订阅：地址 → 原因
  final entryErrors = <String, String>{}.obs;

  /// 正在读取的订阅
  final loading = <String>{}.obs;

  /// 正在检查更新
  final checking = false.obs;

  static bool _busy = false;

  @override
  void onInit() {
    refreshAllSubscriptions();
    service.refreshAccounts();
    super.onInit();
  }

  void refreshAllSubscriptions() {
    for (var url in service.subscriptions) {
      refreshSubscription(url);
    }
  }

  Future<void> refreshSubscription(String url) async {
    if (loading.contains(url)) {
      return;
    }
    loading.add(url);
    entryErrors.remove(url);
    try {
      entries[url] = await service.fetchSubscription(url);
    } catch (e) {
      Log.logPrint(e);
      entryErrors[url] = LiveSourceService.errorText(e);
    } finally {
      loading.remove(url);
    }
  }

  LiveSourceEntryState entryState(LiveSourceIndexEntry entry) {
    var site = service.siteOf(entry.key);
    if (site == null) {
      return LiveSourceEntryState.notInstalled;
    }
    return compareLiveSourceVersion(entry.version, site.info.version) > 0
        ? LiveSourceEntryState.hasUpdate
        : LiveSourceEntryState.latest;
  }

  /// 检查更新后得到的新版本，没有时为 null
  LiveSourceIndexEntry? updateOf(String key) =>
      service.updates.firstWhereOrNull((e) => e.key == key);

  /// 显示加载中、执行、提示结果；同一时间只做一件事
  static Future<T?> run<T>(
    String loadingText,
    Future<T> Function() action, {
    String Function(T result)? success,
    String? failure,
  }) async {
    failure ??= "失败".t;
    if (_busy) {
      SmartDialog.showToast("上一个操作还没完成，请稍等".t);
      return null;
    }
    _busy = true;
    SmartDialog.showLoading(msg: loadingText);
    try {
      var result = await action();
      SmartDialog.dismiss(status: SmartStatus.loading);
      if (success != null) {
        SmartDialog.showToast(success(result));
      }
      return result;
    } catch (e, stackTrace) {
      Log.e("$failure：$e", stackTrace);
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast(
        "$failure${"：".t}${LiveSourceService.errorText(e)}",
      );
      return null;
    } finally {
      _busy = false;
    }
  }

  // ---- 安装 ----

  /// 下载、解析（订阅有签名时校验签名）后给用户看权限，同意了才安装。
  /// 手机填写页送来的直播源链接也走这里
  static Future<void> installWithConfirm(
    String loadingText,
    Future<LiveSourcePlan> Function() prepare,
  ) async {
    var plan = await run(loadingText, prepare, failure: "安装失败".t);
    if (plan == null || !await LiveSourcePermissionDialog.show(plan)) {
      return;
    }
    await run(
      "正在安装".t,
      () => LiveSourceService.instance.applyPlan(plan, confirmed: true),
      success: (info) => "已安装 {name} {version}"
          .tf({"name": info.name, "version": info.version}),
      failure: "安装失败".t,
    );
  }

  /// 从链接安装（逐个确认权限）
  static Future<void> installUrls(List<String> urls) async {
    for (var url in urls) {
      await installWithConfirm(
        "正在下载".t,
        () => LiveSourceService.instance.prepareInstallFromUrl(url),
      );
    }
  }

  Future<void> installEntry(LiveSourceIndexEntry entry) async {
    await installWithConfirm(
      "正在下载 {name}".tf({"name": entry.name}),
      () => service.prepareInstallFromUrl(entry.url),
    );
  }

  // ---- 已安装 ----

  /// 更新：权限没有扩大时直接装；新增了域名、敏感功能或签名有变化时先给用户确认
  Future<void> updateSource(LiveSourceInfo info) async {
    var plan = await run(
      "正在下载 {name}".tf({"name": info.name}),
      () => service.prepareUpdate(info.key),
      failure: "更新失败".t,
    );
    if (plan == null) {
      return;
    }
    await _applyUpdate(plan, info.version);
  }

  Future<void> _applyUpdate(LiveSourcePlan plan, String oldVersion) async {
    if (plan.needsConfirmation &&
        !await LiveSourcePermissionDialog.show(plan)) {
      return;
    }
    await run(
      "正在更新 {name}".tf({"name": plan.next.name}),
      () => service.applyPlan(plan, confirmed: true),
      success: (next) => next.version == oldVersion
          ? "{name} 已是最新（{version}）"
              .tf({"name": next.name, "version": next.version})
          : "{name} 已更新到 {version}"
              .tf({"name": next.name, "version": next.version}),
      failure: "更新失败".t,
    );
  }

  Future<void> removeSource(LiveSourceInfo info) async {
    var confirm = await Utils.showAlertDialog(
      "确定要删除直播源“{name}”吗？\n关注和观看记录会保留，重装后可继续用。"
          .tf({"name": info.name}),
      title: "删除直播源".t,
      confirm: "删除".t,
    );
    if (!confirm) {
      return;
    }
    await run(
      "正在删除".t,
      () => service.remove(info.key),
      success: (_) => "已删除 {name}".tf({"name": info.name}),
      failure: "删除失败".t,
    );
  }

  Future<void> removeFile(String file) async {
    await run(
      "正在删除".t,
      () => service.removeFile(file),
      success: (_) => "已删除 {file}".tf({"file": file}),
      failure: "删除失败".t,
    );
  }

  /// 修正的开关（内置平台修正才有）
  Future<void> setOverrideEnabled(LiveSourceInfo info, bool value) async {
    await run(
      "正在保存".t,
      () => service.setOverrideEnabled(info.key, value),
      failure: "设置失败".t,
    );
  }

  Future<void> setOverrideFallback(LiveSourceInfo info, bool value) async {
    await run(
      "正在保存".t,
      () => service.setOverrideFallback(info.key, value),
      failure: "设置失败".t,
    );
  }

  Future<void> logoutSource(LiveSourceInfo info) async {
    var confirm = await Utils.showAlertDialog(
      "确定要退出“{name}”的登录吗？".tf({"name": info.name}),
      title: "退出登录".t,
    );
    if (confirm) {
      await service.logoutSource(info.key);
      SmartDialog.showToast("已退出登录".t);
    }
  }

  // ---- 订阅 ----

  /// 同步收到的订阅：和用手机添加一样（读取 index.json，有签名时记下公钥），
  /// 添加后移出待确认
  Future<void> addPendingSubscription(
      LiveSourcePendingSubscription entry) async {
    var url = entry.url;
    if (service.subscriptions.contains(url)) {
      service.removePendingSubscription(url);
      SmartDialog.showToast("已经添加过这个订阅".t);
      return;
    }
    var added = await run(
      "正在添加订阅".t,
      () async {
        await service.addSubscription(url);
        return true;
      },
      success: (_) => "已添加订阅".t,
      failure: "添加失败".t,
    );
    if (added == true) {
      refreshSubscription(url);
    }
  }

  /// 忽略：从待确认里去掉，不添加
  void ignorePendingSubscription(LiveSourcePendingSubscription entry) =>
      service.removePendingSubscription(entry.url);

  Future<void> removeSubscription(String url) async {
    var confirm = await Utils.showAlertDialog(
      "确定要删除这个订阅吗？\n{url}\n已安装的直播源不会删除。".tf({"url": url}),
      title: "删除订阅".t,
      confirm: "删除".t,
    );
    if (!confirm) {
      return;
    }
    var removed = await run(
      "正在删除".t,
      () async {
        await service.removeSubscription(url);
        return true;
      },
      success: (_) => "已删除订阅".t,
      failure: "删除失败".t,
    );
    if (removed == true) {
      entries.remove(url);
      entryErrors.remove(url);
    }
  }

  // ---- 更新 ----

  Future<void> checkUpdates() async {
    if (checking.value) {
      return;
    }
    if (service.subscriptions.isEmpty) {
      SmartDialog.showToast("还没有添加订阅，没法检查更新".t);
      return;
    }
    checking.value = true;
    try {
      var list = await service.checkUpdates();
      SmartDialog.showToast(
        list.isEmpty
            ? "所有直播源都是最新的".t
            : "有 {listCount} 个直播源可以更新".tf({"listCount": list.length}),
      );
      refreshAllSubscriptions();
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("检查更新失败：{errorText}"
          .tf({"errorText": LiveSourceService.errorText(e)}));
    } finally {
      checking.value = false;
    }
  }

  /// 一键全部更新：先检查所有订阅，再更新有新版本的直播源
  Future<void> updateAll() async {
    if (checking.value || _busy) {
      return;
    }
    if (service.subscriptions.isEmpty) {
      SmartDialog.showToast("还没有添加订阅，没法检查更新".t);
      return;
    }
    checking.value = true;
    var list = <LiveSourceIndexEntry>[];
    try {
      list = await service.checkUpdates();
    } catch (e) {
      Log.logPrint(e);
      SmartDialog.showToast("检查更新失败：{errorText}"
          .tf({"errorText": LiveSourceService.errorText(e)}));
      return;
    } finally {
      checking.value = false;
    }
    refreshAllSubscriptions();
    if (list.isEmpty) {
      SmartDialog.showToast("所有直播源都是最新的".t);
      return;
    }
    // 权限没有扩大的直接更新；扩大了的（新域名、新的敏感功能、签名变化）逐个问用户
    var pending = <(LiveSourcePlan, String)>[];
    await run(
      "正在更新".t,
      () async {
        var failed = <String>[];
        var done = 0;
        for (var entry in list) {
          try {
            var old = service.siteOf(entry.key)?.info.version ?? "";
            var plan = await service.prepareUpdate(entry.key);
            if (plan.needsConfirmation) {
              pending.add((plan, old));
              continue;
            }
            await service.applyPlan(plan);
            done++;
          } catch (e) {
            Log.logPrint(e);
            failed.add(entry.name);
          }
        }
        return (done, failed);
      },
      success: (r) => [
        if (r.$1 > 0) "已更新 {p} 个直播源".tf({"p": r.$1}),
        if (pending.isNotEmpty)
          "{pendingCount} 个需要确认权限".tf({"pendingCount": pending.length}),
        if (r.$2.isNotEmpty) "{p} 更新失败".tf({"p": r.$2.join("、".t)}),
      ].join("，".t),
      failure: "更新失败".t,
    );
    for (var (plan, old) in pending) {
      await _applyUpdate(plan, old);
    }
  }

  void setAutoCheck(bool value) => service.setAutoCheck(value);
}
