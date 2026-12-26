import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/live_room/danmaku/danmaku_menu_items.dart';
import 'package:simple_live_tv_app/modules/settings/language/language_page.dart';
import 'package:simple_live_tv_app/services/app_update/app_update_service.dart';
import 'package:simple_live_tv_app/services/app_update/translation_sources.dart';
import 'package:simple_live_tv_app/widgets/app_scaffold.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_button.dart';
import 'package:simple_live_tv_app/widgets/button/highlight_list_tile.dart';
import 'package:simple_live_tv_app/widgets/tv_dialogs.dart';

/// 翻译源里的语言（同手机版的“下载翻译”）：没装的可以安装，装了的可以更新、删除
class TranslationListPage extends StatefulWidget {
  const TranslationListPage({super.key});

  static void open() {
    if (AppUpdateService.maybeInstance == null) {
      return;
    }
    Get.to(() => const TranslationListPage());
  }

  @override
  State<TranslationListPage> createState() => _TranslationListPageState();
}

class _TranslationListPageState extends State<TranslationListPage> {
  final FocusNodeTable node = FocusNodeTable();

  late Future<List<TranslationEntry>> _entries = _load();

  /// 正在下载的语言
  final Set<String> _busy = {};

  TranslationSources get sources => AppUpdateService.instance.translations;

  Future<List<TranslationEntry>> _load() => sources.fetchIndex();

  void _reload() => setState(() => _entries = _load());

  @override
  void dispose() {
    node.dispose();
    super.dispose();
  }

  Future<void> _install(TranslationEntry entry) async {
    setState(() => _busy.add(entry.code));
    try {
      var language = await sources.install(entry);
      SmartDialog.showToast("已安装：{name}".tf({"name": language.name}));
    } catch (e) {
      SmartDialog.showToast(
          "下载失败：{e}".tf({"e": LanguagePage.errorText(e)}));
    } finally {
      if (mounted) {
        setState(() => _busy.remove(entry.code));
      }
    }
  }

  static String _stateText(TranslationState state) {
    switch (state) {
      case TranslationState.notInstalled:
        return "未安装".t;
      case TranslationState.otherSource:
        return "已安装（不是从这个翻译源装的）".t;
      case TranslationState.upToDate:
        return "已是最新".t;
      case TranslationState.changed:
        return "有更新".t;
      case TranslationState.unknown:
        return "已安装".t;
    }
  }

  void _actions(TranslationEntry entry, InstalledTranslation? installed,
      TranslationState state) {
    var install = state == TranslationState.notInstalled ||
        state == TranslationState.otherSource;
    var language = installed?.language;
    TvDialogs.showActions(entry.name, [
      (
        title: install ? "安装".t : "更新".t,
        onTap: () => _install(entry),
      ),
      if (language != null && I18n.setting.value != language.code)
        (
          title: "使用这种语言".t,
          onTap: () => LanguagePage.choose(language.code),
        ),
      if (language != null)
        (title: "删除".t, onTap: () => LanguagePage.remove(language)),
    ]);
  }

  Widget _row(
    TranslationEntry entry,
    Map<String, InstalledTranslation> mine, {
    bool autofocus = false,
  }) {
    var installed = mine[entry.code];
    var state = TranslationSources.stateOf(entry, installed);
    var busy = _busy.contains(entry.code);
    return HighlightListTile(
      focusNode: node("entry:${entry.code}"),
      autofocus: autofocus,
      // 语言的名字用它自己的写法，不翻译
      title: entry.name,
      subtitle: [
        entry.code,
        if (entry.version.isNotEmpty) entry.version,
        busy ? "正在下载".t : _stateText(state),
      ].join(" · ".t),
      trailing: busy
          ? SizedBox(
              width: 36.w,
              height: 36.w,
              child: const CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: busy ? null : () => _actions(entry, installed, state),
    );
  }

  Widget _message(String title, {String? subtitle, bool retry = false}) =>
      ListView(
        padding: AppStyle.edgeInsetsA48,
        children: [
          HighlightListTile(
            focusNode: node("message"),
            autofocus: true,
            title: title,
            subtitle: subtitle,
            onTap: retry ? _reload : null,
          ),
        ],
      );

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
                focusNode: node("back"),
                iconData: Icons.arrow_back,
                text: "返回".t,
                onTap: () {
                  Get.back();
                },
              ),
              AppStyle.hGap32,
              Text(
                "下载翻译".t,
                style: AppStyle.titleStyleWhite.copyWith(
                  fontSize: 36.w,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const Spacer(),
              HighlightButton(
                focusNode: node("refresh"),
                iconData: Icons.refresh,
                text: "刷新".t,
                onTap: _reload,
              ),
              AppStyle.hGap48,
            ],
          ),
          Expanded(
            child: SizedBox(
              width: 1000.w,
              child: FutureBuilder<List<TranslationEntry>>(
                future: _entries,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return _message(
                      "读不到翻译源".t,
                      subtitle: "{reason}（按确定重试）".tf({
                        "reason": LanguagePage.errorText(snapshot.error!),
                      }),
                      retry: true,
                    );
                  }
                  var entries = snapshot.data ?? const [];
                  if (entries.isEmpty) {
                    return _message("翻译源里没有翻译".t);
                  }
                  return Obx(() {
                    // 装、删以后 I18n.imported 会变，跟着重画
                    var mine =
                        TranslationSources.installed(I18n.imported.toList());
                    return ListView(
                      padding: AppStyle.edgeInsetsA48,
                      children: [
                        for (var i = 0; i < entries.length; i++) ...[
                          if (i > 0) AppStyle.vGap12,
                          _row(entries[i], mine, autofocus: i == 0),
                        ],
                      ],
                    );
                  });
                },
              ),
            ),
          ),
        ],
      ),
    );
  }
}
