import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_menu_items.dart';
import 'package:simple_live_tv_app/modules/settings/language/translation_list_page.dart';
import 'package:simple_live_tv_app/modules/sync/lan_setup_dialog.dart';
import 'package:simple_live_tv_app/services/app_update/app_update_service.dart';
import 'package:simple_live_tv_app/services/app_update/translation_sources.dart';
import 'package:simple_live_tv_app/services/lan_setup/lan_setup_tokens.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/tv_dialogs.dart';

/// 设置里“语言”那一行显示的值：跟随系统，或选中的语言自己的名字（同手机版）
String languageSettingText() => I18n.setting.value == I18n.followSystem
    ? "跟随系统".t
    : I18n.current.value.name;

/// 语言：跟随系统或手动选；下载的翻译可以更新、删除，翻译源里的语言可以下载。
/// 电视上不能选文件导入；翻译源用手机扫码填写
class LanguagePage extends StatefulWidget {
  const LanguagePage({super.key});

  static void open() => Get.to(() => const LanguagePage());

  /// 换语言并记住（同手机版）
  static Future<void> choose(String value) async {
    await LocalStorageService.instance.setValue(
      LocalStorageService.kAppLanguage,
      value,
    );
    await I18n.select(value);
  }

  /// 重新下载一份导入的翻译（文件里记着下载的网址）
  static Future<void> redownload(AppLanguage language) async {
    SmartDialog.showLoading(msg: "正在下载".t);
    try {
      var result = await I18n.addFromUrl(language.source);
      SmartDialog.dismiss(status: SmartStatus.loading);
      var added = result.added;
      SmartDialog.showToast(added == null
          ? "这个网址里没有翻译".t
          : "已导入：{name}".tf({"name": added.name}));
    } catch (e) {
      SmartDialog.dismiss(status: SmartStatus.loading);
      SmartDialog.showToast("下载失败：{e}".tf({"e": errorText(e)}));
    }
  }

  /// 删除一份翻译；正在用它时回到跟随系统
  static Future<void> remove(AppLanguage language) async {
    var ok = await Utils.showAlertDialog(
      "删除“{name}”这份翻译？".tf({"name": language.name}),
      title: "删除翻译".t,
    );
    if (ok) {
      await TranslationSources.remove(language);
    }
  }

  static String errorText(Object e) {
    if (e is FormatException) return e.message;
    if (e is HttpException) return e.message;
    return e.toString();
  }

  @override
  State<LanguagePage> createState() => _LanguagePageState();
}

class _LanguagePageState extends State<LanguagePage> {
  final FocusNodeTable node = FocusNodeTable();

  AppUpdateService? get service => AppUpdateService.maybeInstance;

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  Widget _title(String text) => Padding(
        padding: AppStyle.edgeInsetsH20.copyWith(top: 24.w, bottom: 12.w),
        child: Text(
          text,
          style: AppStyle.textStyleWhite.copyWith(fontWeight: FontWeight.bold),
        ),
      );

  Widget _hint(String text) => Padding(
        padding: AppStyle.edgeInsetsH20.copyWith(top: 12.w),
        child: Text(
          text,
          style: AppStyle.textStyleWhite.copyWith(
            fontSize: 24.w,
            color: Colors.white54,
          ),
        ),
      );

  /// 选中的一行右边打勾
  Widget? _check(bool selected) =>
      selected ? Icon(Icons.check, size: 40.w) : null;

  Widget _languageTile(AppLanguage language) {
    var selected = I18n.setting.value == language.code;
    var installed =
        language.builtIn ? null : InstalledTranslation.read(language);
    return HighlightListTile(
      focusNode: node("lang:${language.code}"),
      // 语言的名字用它自己的写法，不翻译
      title: language.name,
      subtitle: language.builtIn
          ? null
          : [
              language.code,
              if (installed != null && installed.version.isNotEmpty)
                installed.version,
              "下载的翻译".t,
            ].join(" · ".t),
      trailing: _check(selected),
      onTap: () {
        if (language.builtIn) {
          LanguagePage.choose(language.code);
          return;
        }
        TvDialogs.showActions(language.name, [
          if (!selected)
            (
              title: "使用这种语言".t,
              onTap: () => LanguagePage.choose(language.code),
            ),
          if (language.source.isNotEmpty)
            (
              title: "重新下载".t,
              onTap: () => LanguagePage.redownload(language),
            ),
          (title: "删除".t, onTap: () => LanguagePage.remove(language)),
        ]);
      },
    );
  }

  Future<void> _sourceActions(AppUpdateService service) async {
    var custom = service.settings.translationSource.value.trim().isNotEmpty;
    await TvDialogs.showActions(
      "翻译源".t,
      [
        (
          title: "用手机填写".t,
          onTap: () => LanSetupDialog.show(
                {LanSetupScope.translations},
                title: "用手机填写翻译源".t,
              ),
        ),
        if (custom)
          (
            title: "恢复默认".t,
            onTap: () => service.settings.setTranslationSource(""),
          ),
      ],
      subtitle: service.translations.sourceUrl,
    );
  }

  List<Widget> _downloadSection(AppUpdateService service) => [
        _title("下载翻译".t),
        HighlightListTile(
          focusNode: node("download"),
          title: "下载翻译".t,
          subtitle: "列出翻译源里的语言，可以安装、更新、删除".t,
          onTap: TranslationListPage.open,
        ),
        AppStyle.vGap12,
        Obx(() {
          var result = service.checkingTranslations.value
              ? "检查中…".t
              : service.translationResult.value;
          return HighlightListTile(
            focusNode: node("check"),
            title: "检查翻译更新".t,
            subtitle: result.isEmpty ? "装过的翻译有变化时直接换成新的".t : result,
            onTap: service.checkTranslationsNow,
          );
        }),
        AppStyle.vGap12,
        Obx(() {
          var url = service.translations.sourceUrl;
          return HighlightListTile(
            focusNode: node("source"),
            title: "翻译源".t,
            subtitle: url.isEmpty
                ? "未填写".t
                : service.translations.usingDefault
                    ? "默认：{url}".tf({"url": url})
                    : url,
            onTap: () => _sourceActions(service),
          );
        }),
      ];

  @override
  Widget build(BuildContext context) {
    var service = this.service;
    return AppScaffold(
      child: Column(
        children: [
          AppStyle.vGap32,
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              AppStyle.hGap48,
              HighlightButton(
                focusNode: node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "语言".t,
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
              width: 1000.w,
              child: Obx(() {
                // 下载、删除、换语言后整页重画
                var languages = I18n.languages;
                var setting = I18n.setting.value;
                I18n.current.value;
                return ListView(
                  padding: AppStyle.edgeInsetsA48,
                  children: [
                    _title("界面语言".t),
                    HighlightListTile(
                      focusNode: node("lang:"),
                      autofocus: true,
                      title: "跟随系统".t,
                      subtitle: I18n.systemLanguage.name,
                      trailing: _check(setting == I18n.followSystem),
                      onTap: () => LanguagePage.choose(I18n.followSystem),
                    ),
                    for (var language in languages) ...[
                      AppStyle.vGap12,
                      _languageTile(language),
                    ],
                    if (service != null) ..._downloadSection(service),
                    _hint("导入的翻译会跟着 WebDAV 同步到其他设备。没翻译的句子显示英文。".t),
                  ],
                );
              }),
            ),
          ),
        ],
      ),
    );
  }
}
