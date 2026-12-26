import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/sync/lan_setup_dialog.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/webdav_addresses.dart';
import 'package:simple_live_tv_app/services/webdav_archive.dart';
import 'package:simple_live_tv_app/services/webdav_sync_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/settings_item_widget.dart';
import 'package:simple_live_tv_app/widgets/tv_dialogs.dart';

/// WebDAV 同步：显示服务器、用手机扫码填写地址和账号、上传到云端、从云端恢复、
/// 切换用过的地址、自动同步、选择同步的内容。存档格式和手机一样，两边能互相恢复
class WebDavPage extends StatefulWidget {
  const WebDavPage({super.key});

  static void open() {
    if (!WebDavSyncService.registered) {
      return;
    }
    Get.to(() => const WebDavPage());
  }

  @override
  State<WebDavPage> createState() => _WebDavPageState();
}

class _WebDavPageState extends State<WebDavPage> {
  final _nodes = <String, AppFocusNode>{};

  AppFocusNode _node(String key) => _nodes.putIfAbsent(key, AppFocusNode.new);

  WebDavSyncService get service => WebDavSyncService.instance;
  LocalStorageService get storage => LocalStorageService.instance;

  /// 同步选项变了时刷新（存在设置里，不是响应式的）
  final _options = 0.obs;

  @override
  void dispose() {
    for (var node in _nodes.values) {
      node.dispose();
    }
    super.dispose();
  }

  Map<bool, String> get _onOff => {false: "关".t, true: "开".t};

  Widget _title(String text) => Padding(
        padding: AppStyle.edgeInsetsH20.copyWith(top: 24.w, bottom: 12.w),
        child: Text(
          text,
          style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
        ),
      );

  String _timeText(String key) {
    int time = storage.getValue(key, 0);
    return time == 0
        ? "--"
        : Utils.parseTime(DateTime.fromMillisecondsSinceEpoch(time));
  }

  /// 正在用的地址，有备注时备注在前
  String get _activeLabel {
    var uri = service.uri;
    var key = WebDavAddressBook.keyOf(uri);
    for (var address in WebDavAddressBook.visible(active: uri)) {
      if (address.key == key && address.note.isNotEmpty) {
        return "${address.note} · $uri";
      }
    }
    return uri;
  }

  Future<void> _fillFromPhone() async {
    await LanSetupDialog.show(
      {LanSetupScope.webdav, LanSetupScope.accounts},
      title: "用手机填写 WebDAV".t,
    );
  }

  Future<void> _upload() async {
    var confirm = await Utils.showAlertDialog(
      "用电视上的关注、观看记录和屏蔽词替换云端的存档。\n手机的设置、电视没有的账号和直播源会留着。".t,
      title: "上传到云端".t,
      confirm: "上传".t,
    );
    if (!confirm) {
      return;
    }
    SmartDialog.showLoading(msg: "正在上传到云端".t);
    try {
      await service.uploadNow();
      SmartDialog.showToast("上传成功".t);
    } catch (e, stackTrace) {
      Log.e("WebDAV 上传失败：$e", stackTrace);
      SmartDialog.showToast(
          "上传失败：{e}".tf({"e": WebDavSyncService.errorText(e)}));
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
      _options.value++;
    }
  }

  Future<void> _recover() async {
    var confirm = await Utils.showAlertDialog(
      "用云端的存档替换电视上选中的内容（关注、观看记录等）。\n设置只收电视也有的几项。".t,
      title: "从云端恢复".t,
      confirm: "恢复".t,
    );
    if (!confirm) {
      return;
    }
    SmartDialog.showLoading(msg: "正在恢复到本地".t);
    try {
      var warning = await service.recoverNow();
      SmartDialog.showToast(warning == null
          ? "恢复完成".t
          : "恢复完成。{warning}".tf({"warning": warning}));
    } catch (e, stackTrace) {
      Log.e("WebDAV 恢复失败：$e", stackTrace);
      SmartDialog.showToast(
          "恢复失败：{e}".tf({"e": WebDavSyncService.errorText(e)}));
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
      _options.value++;
    }
  }

  Future<void> _switchAddress() async {
    var active = WebDavAddressBook.keyOf(service.uri);
    var list = WebDavAddressBook.visible(active: service.uri);
    await TvDialogs.showActions(
      "切换地址".t,
      [
        for (var address in list)
          (
            title: address.key == active
                ? "{label}（正在用）".tf({"label": address.label})
                : address.label,
            onTap: () => _switchTo(address.uri),
          ),
      ],
      subtitle: "账号密码不变，连得上则切换".t,
    );
  }

  Future<void> _switchTo(String uri) async {
    SmartDialog.showLoading(msg: "正在测试连接".t);
    WebDavSwitchResult result;
    try {
      result = await service.switchAddress(uri);
    } catch (e, stackTrace) {
      Log.e("切换 WebDAV 地址失败：$e", stackTrace);
      result = WebDavSwitchResult.offline;
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
    }
    switch (result) {
      case WebDavSwitchResult.invalid:
        SmartDialog.showToast("地址需以 http:// 或 https:// 开头".t);
      case WebDavSwitchResult.offline:
        SmartDialog.showToast("无法连接该地址，未切换".t);
      case WebDavSwitchResult.same:
        SmartDialog.showToast("连接正常，地址未更改".t);
      case WebDavSwitchResult.switched:
        SmartDialog.showToast("已切换到 {name}".tf({"name": uri}));
    }
  }

  Future<void> _setAutoSync(bool value) async {
    if (!value) {
      await service.disable();
      _options.value++;
      return;
    }
    SmartDialog.showLoading(msg: "正在同步".t);
    try {
      var result = await service.enable();
      var text = WebDavSyncService.pullToast(result);
      if (text != null) {
        SmartDialog.showToast(text);
      }
    } catch (e, stackTrace) {
      Log.e("打开 WebDAV 自动同步失败：$e", stackTrace);
      SmartDialog.showToast("{errorText}，没有打开"
          .tf({"errorText": WebDavSyncService.errorText(e)}));
    } finally {
      SmartDialog.dismiss(status: SmartStatus.loading);
      _options.value++;
    }
  }

  Future<void> _logout() async {
    var confirm = await Utils.showAlertDialog(
      "确定要退出 WebDAV 账号吗？".t,
      title: "退出登录".t,
    );
    if (confirm) {
      await service.logout();
    }
  }

  Widget _option(String key, String title, {String? subtitle}) => Obx(() {
        _options.value;
        return SettingsItemWidget(
          foucsNode: _node("opt:$key"),
          title: title,
          subtitle: subtitle,
          items: _onOff,
          value: WebDavSyncOptions.isOn(key),
          onChanged: (e) {
            WebDavSyncOptions.set(key, e);
            _options.value++;
          },
        );
      });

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
                "WebDAV 同步".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
            ],
          ),
          Expanded(
            child: SizedBox(
              width: 1100.w,
              child: Obx(() {
                // 地址、账号变了（手机填写页）时重建
                service.configVersion.value;
                _options.value;
                return ListView(
                  padding: AppStyle.edgeInsetsA48,
                  children: service.configured ? _configured() : _notConfigured(),
                );
              }),
            ),
          ),
        ],
      ),
    );
  }

  List<Widget> _notConfigured() => [
        HighlightListTile(
          focusNode: _node("fill"),
          autofocus: true,
          leading: const Icon(Icons.qr_code_2),
          title: "用手机填写服务器地址和账号".t,
          subtitle: "扫码后在手机网页里填写，不用在电视上打字".t,
          onTap: () {
            _fillFromPhone();
          },
        ),
        AppStyle.vGap24,
        Padding(
          padding: AppStyle.edgeInsetsH20,
          child: Text(
            "和手机用同一个 WebDAV 账号，就能互相同步关注、观看记录、屏蔽词、账号和直播源".t,
            style: AppStyle.textStyleWhite.copyWith(fontSize: 24.w),
          ),
        ),
      ];

  List<Widget> _configured() {
    var addresses = WebDavAddressBook.visible(active: service.uri);
    return [
      HighlightListTile(
        focusNode: _node("server"),
        autofocus: true,
        leading: const Icon(Icons.cloud_outlined),
        title: _activeLabel,
        subtitle: "账号：{user}（按确定用手机修改）".tf({
          "user": service.user.isEmpty ? "--" : service.user,
        }),
        onTap: () {
          _fillFromPhone();
        },
      ),
      if (addresses.length > 1) ...[
        AppStyle.vGap12,
        HighlightListTile(
          focusNode: _node("switch"),
          leading: const Icon(Icons.swap_horiz),
          title: "切换地址".t,
          subtitle: "{count} 个用过的地址".tf({"count": addresses.length}),
          onTap: () {
            _switchAddress();
          },
        ),
      ],
      AppStyle.vGap12,
      HighlightListTile(
        focusNode: _node("upload"),
        leading: const Icon(Icons.cloud_upload_outlined),
        title: "上传到云端".t,
        subtitle: "上次上传：{time}".tf({
          "time": _timeText(LocalStorageService.kWebDAVLastUploadTime),
        }),
        onTap: () {
          _upload();
        },
      ),
      AppStyle.vGap12,
      HighlightListTile(
        focusNode: _node("recover"),
        leading: const Icon(Icons.cloud_download_outlined),
        title: "从云端恢复".t,
        subtitle: "上次恢复：{time}".tf({
          "time": _timeText(LocalStorageService.kWebDAVLastRecoverTime),
        }),
        onTap: () {
          _recover();
        },
      ),
      _title("自动同步".t),
      SettingsItemWidget(
        foucsNode: _node("auto"),
        title: "自动同步".t,
        subtitle: "启动时拉取云端更新的存档，电视上有改动时自动上传".t,
        items: _onOff,
        value: service.enabled,
        onChanged: (e) {
          _setAutoSync(e);
        },
      ),
      AppStyle.vGap12,
      SettingsItemWidget(
        foucsNode: _node("autoSettings"),
        title: "自动同步时也同步设置".t,
        subtitle: "只同步电视也有的几项设置".t,
        items: _onOff,
        value: WebDavSyncOptions.autoSettings,
        onChanged: (e) {
          storage.setValue(LocalStorageService.kWebDAVAutoSyncSettings, e);
          _options.value++;
        },
      ),
      Obx(() => service.status.value.isEmpty
          ? const SizedBox()
          : Padding(
              padding: AppStyle.edgeInsetsA24,
              child: Text(
                service.status.value,
                style: AppStyle.textStyleWhite.copyWith(
                  fontSize: 24.w,
                  color: Colors.orangeAccent,
                ),
              ),
            )),
      _title("同步的内容".t),
      _option(WebDavSyncOptions.follows, "关注和标签".t),
      AppStyle.vGap12,
      _option(WebDavSyncOptions.histories, "观看记录".t),
      AppStyle.vGap12,
      _option(WebDavSyncOptions.blockWord, "屏蔽词和屏蔽的人".t),
      AppStyle.vGap12,
      _option(WebDavSyncOptions.bilibiliAccount, "哔哩哔哩账号".t),
      AppStyle.vGap12,
      _option(
        WebDavSyncOptions.platformAccounts,
        "其他平台账号".t,
        subtitle: "斗鱼、虎牙、抖音、Twitch、Kick、YouTube".t,
      ),
      if (LiveSourceService.registered) ...[
        AppStyle.vGap12,
        _option(
          WebDavSyncOptions.liveSources,
          "直播源".t,
          subtitle: "备份里本机没有的订阅和直播源列为待确认".t,
        ),
      ],
      _title("账号".t),
      HighlightListTile(
        focusNode: _node("logout"),
        leading: const Icon(Icons.logout),
        title: "退出 WebDAV 账号".t,
        subtitle: "用过的地址会留着".t,
        onTap: () {
          _logout();
        },
      ),
    ];
  }
}
