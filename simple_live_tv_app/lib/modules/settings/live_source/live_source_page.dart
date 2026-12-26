import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_controller.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_permission_dialog.dart';
import 'package:simple_live_tv_app/modules/sync/lan_setup_dialog.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';
import 'package:simple_live_tv_app/widgets/tv_dialogs.dart';

/// 直播源：已安装的源（更新、删除、修正开关、退出登录）、订阅里的源（安装、更新）、
/// 全部更新、每天检查更新。订阅和链接用手机扫码填写；经局域网、WebDAV 同步过来的
/// 先列为待确认，用户确认后再添加、安装
class LiveSourcePage extends StatefulWidget {
  const LiveSourcePage({super.key});

  static void open() {
    if (!LiveSourceService.registered) {
      return;
    }
    Get.to(
      () => const LiveSourcePage(),
      binding: BindingsBuilder.put(() => LiveSourceController()),
    );
  }

  @override
  State<LiveSourcePage> createState() => _LiveSourcePageState();
}

class _LiveSourcePageState extends State<LiveSourcePage> {
  final _nodes = <String, AppFocusNode>{};

  AppFocusNode _node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  LiveSourceController get controller => Get.find<LiveSourceController>();
  LiveSourceService get service => LiveSourceService.instance;

  @override
  void dispose() {
    for (var node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Widget _title(String text) => Padding(
        padding: AppStyle.edgeInsetsH20.copyWith(top: 24.w, bottom: 12.w),
        child: Text(
          text,
          style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
        ),
      );

  Future<void> _addFromPhone() async {
    await LanSetupDialog.show(
      {LanSetupScope.liveSources},
      title: "用手机添加直播源".t,
    );
    controller.refreshAllSubscriptions();
  }

  @override
  Widget build(BuildContext context) {
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: _node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "直播源".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              HighlightButton(
                focusNode: _node("phone"),
                iconData: Icons.qr_code_2,
                text: "用手机添加".t,
                autofocus: true,
                onTap: () {
                  _addFromPhone();
                },
              ),
              AppStyle.hGap24,
              Obx(
                () => HighlightButton(
                  focusNode: _node("updateAll"),
                  iconData: Icons.system_update_alt,
                  text: controller.checking.value ? "正在检查".t : "全部更新".t,
                  onTap: () {
                    controller.updateAll();
                  },
                ),
              ),
              AppStyle.hGap48,
            ],
          ),
          Expanded(
            child: SizedBox(
              width: 1200.w,
              child: Obx(() => ListView(
                    padding: AppStyle.edgeInsetsA48,
                    children: _buildList(),
                  )),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _buildList() {
    var children = <Widget>[];
    if (!service.available.value) {
      children.add(HighlightListTile(
        focusNode: _node("unavailable"),
        title: "直播源功能不可用".t,
        subtitle: service.initError.value.isEmpty
            ? "正在加载".t
            : service.initError.value,
      ));
      return children;
    }
    var sites = service.sites;
    var subs = service.subscriptions;
    var pendingSubs = service.pendingSubscriptions;
    var pending = service.pendingSources;
    if (sites.isEmpty &&
        subs.isEmpty &&
        pendingSubs.isEmpty &&
        pending.isEmpty &&
        service.loadErrors.isEmpty) {
      children.add(Padding(
        padding: AppStyle.edgeInsetsA24,
        child: Text(
          "还没有直播源。可按“用手机添加”扫码填写订阅地址，或从手机经局域网、WebDAV 同步过来".t,
          style: AppStyle.textStyleWhite,
        ),
      ));
    }
    // 局域网、WebDAV 同步收到的订阅和源：先列订阅，再列源，用户确认后再添加、安装
    if (pendingSubs.isNotEmpty || pending.isNotEmpty) {
      children.add(_title("待确认".t));
      for (var entry in pendingSubs.toList()) {
        children.add(_pendingSubscriptionTile(entry));
        children.add(AppStyle.vGap12);
      }
      for (var entry in pending.toList()) {
        var name = entry.name.isEmpty ? entry.key : entry.name;
        children.add(HighlightListTile(
          focusNode: _node("pending:${entry.key}"),
          leading: const Icon(Icons.extension_outlined),
          title: "$name ${entry.version}",
          subtitle: "同步收到，按确定查看权限后安装".t,
          onTap: () {
            TvDialogs.showActions(name, [
              (
                title: "查看权限并安装".t,
                onTap: () => LiveSourceController.installUrls([entry.url]),
              ),
              (
                title: "忽略".t,
                onTap: () => service.pendingSources
                    .removeWhere((e) => e.key == entry.key),
              ),
            ], subtitle: entry.url);
          },
        ));
        children.add(AppStyle.vGap12);
      }
    }
    if (sites.isNotEmpty) {
      children.add(_title("已安装".t));
      for (var site in sites) {
        children.add(_installedTile(site));
        children.add(AppStyle.vGap12);
      }
    }
    for (var url in subs) {
      children.add(_title(
        "订阅：{name}".tf({"name": service.subscriptionName(url) ?? url}),
      ));
      children.addAll(_subscription(url));
    }
    if (service.loadErrors.isNotEmpty) {
      children.add(_title("加载失败".t));
      for (var entry in service.loadErrors.entries) {
        children.add(HighlightListTile(
          focusNode: _node("error:${entry.key}"),
          title: entry.key,
          subtitle: entry.value,
          onTap: () {
            TvDialogs.showActions(entry.key, [
              (
                title: "删除这个文件".t,
                onTap: () => controller.removeFile(entry.key),
              ),
            ], subtitle: entry.value);
          },
        ));
        children.add(AppStyle.vGap12);
      }
    }
    children.add(_title("设置".t));
    children.add(SettingsItemWidget(
      foucsNode: _node("autoCheck"),
      title: "每天检查更新".t,
      subtitle: "启动时检查订阅里有没有新版本，有更新时提示".t,
      items: {false: "关".t, true: "开".t},
      value: service.autoCheck.value,
      onChanged: (e) => controller.setAutoCheck(e),
    ));
    return children;
  }

  /// 同步收到的订阅：有名称时名称作标题，地址总是显示在下面
  Widget _pendingSubscriptionTile(LiveSourcePendingSubscription entry) {
    var title = entry.name.isEmpty ? entry.url : entry.name;
    return HighlightListTile(
      focusNode: _node("pendingSub:${entry.url}"),
      leading: const Icon(Icons.rss_feed),
      title: title,
      subtitle: [
        if (entry.name.isNotEmpty) entry.url,
        "同步收到，按确定添加".t,
      ].join("\n"),
      onTap: () {
        TvDialogs.showActions(title, [
          (
            title: "添加".t,
            onTap: () => controller.addPendingSubscription(entry),
          ),
          (
            title: "忽略".t,
            onTap: () => controller.ignorePendingSubscription(entry),
          ),
        ], subtitle: entry.name.isEmpty ? null : entry.url);
      },
    );
  }

  String _installedSubtitle(ScriptLiveSite site) {
    var info = site.info;
    var parts = <String>[
      "${info.version} · ${info.key}",
      if (controller.updateOf(info.key) case var update?)
        "可更新到 {version}".tf({"version": update.version}),
      if (info.isOverride)
        switch (service.overrideStatus(info.key)) {
          var status? => status.text,
          null => "内置平台修正".t,
        },
      if (site.hasLogin)
        (service.accounts[info.key]?.loggedIn ?? false)
            ? "已登录".t
            : "未登录".t,
      LiveSourcePermissionDialog.signatureText(service.publicKeyOf(info.key)),
    ];
    return parts.join(" · ".t);
  }

  Widget _installedTile(ScriptLiveSite site) {
    var info = site.info;
    return HighlightListTile(
      focusNode: _node("site:${info.key}"),
      title: info.name,
      subtitle: _installedSubtitle(site),
      onTap: () {
        _installedActions(site);
      },
    );
  }

  void _installedActions(ScriptLiveSite site) {
    var info = site.info;
    var update = controller.updateOf(info.key);
    var actions = <TvMenuAction>[
      (
        title: update == null
            ? "检查并更新".t
            : "更新到 {version}".tf({"version": update.version}),
        onTap: () => controller.updateSource(info),
      ),
      if (info.isOverride) ...[
        (
          title: service.overrideEnabled(info.key) ? "关闭这个修正".t : "开启这个修正".t,
          onTap: () => controller.setOverrideEnabled(
              info, !service.overrideEnabled(info.key)),
        ),
        (
          title: service.overrideFallback(info.key)
              ? "出错时不改用内置代码".t
              : "出错时改用内置代码".t,
          onTap: () => controller.setOverrideFallback(
              info, !service.overrideFallback(info.key)),
        ),
      ],
      if (site.hasLogin && (service.accounts[info.key]?.loggedIn ?? false))
        (title: "退出登录".t, onTap: () => controller.logoutSource(info)),
      (title: "删除".t, onTap: () => controller.removeSource(info)),
    ];
    var domains = info.domains.isEmpty
        ? "不能访问任何网站".t
        : "可以访问的域名：{domains}".tf({"domains": info.domains.join("、".t)});
    TvDialogs.showActions(
      "${info.name} ${info.version}",
      actions,
      subtitle: [
        domains,
        if (site.hasLogin) "Cookie 用手机扫码填写（用手机添加）".t,
      ].join("\n"),
    );
  }

  List<Widget> _subscription(String url) {
    var children = <Widget>[];
    var keyError = service.subscriptionKeyError(url);
    children.add(HighlightListTile(
      focusNode: _node("sub:$url"),
      title: url,
      subtitle: keyError ??
          (controller.loading.contains(url)
              ? "正在读取…".t
              : controller.entryErrors[url] ??
                  "{count} 个直播源".tf({
                    "count": controller.entries[url]?.length ?? 0,
                  })),
      onTap: () {
        TvDialogs.showActions(url, [
          (title: "刷新".t, onTap: () => controller.refreshSubscription(url)),
          (title: "删除订阅".t, onTap: () => controller.removeSubscription(url)),
        ]);
      },
    ));
    children.add(AppStyle.vGap12);
    for (var entry in controller.entries[url] ?? const <LiveSourceIndexEntry>[]) {
      var state = controller.entryState(entry);
      var installed = service.siteOf(entry.key);
      var stateText = switch (state) {
        LiveSourceEntryState.notInstalled => "未安装，按确定安装".t,
        LiveSourceEntryState.hasUpdate => "已安装 {old}，可更新到 {version}".tf({
            "old": installed?.info.version ?? "",
            "version": entry.version,
          }),
        LiveSourceEntryState.latest => "已是最新".t,
      };
      children.add(Padding(
        padding: EdgeInsets.only(left: 32.w),
        child: HighlightListTile(
          focusNode: _node("entry:$url:${entry.key}"),
          title: "${entry.name} ${entry.version}",
          subtitle: [
            stateText,
            if (entry.blockedReason case var reason?) reason,
            if (entry.description case var text? when text.isNotEmpty) text,
          ].join(" · ".t),
          onTap: state == LiveSourceEntryState.latest
              ? null
              : () {
                  if (state == LiveSourceEntryState.notInstalled) {
                    controller.installEntry(entry);
                  } else if (installed != null) {
                    controller.updateSource(installed.info);
                  }
                },
        ),
      ));
      children.add(AppStyle.vGap12);
    }
    return children;
  }
}
