import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/modules/settings/update/update_dialogs.dart';
import 'package:simple_live_tv_app/services/app_update/android_installer.dart';
import 'package:simple_live_tv_app/services/app_update/release_api.dart';
import 'package:simple_live_tv_app/services/app_update/release_models.dart';
import 'package:simple_live_tv_app/services/app_update/translation_sources.dart';
import 'package:simple_live_tv_app/services/app_update/update_config.dart';
import 'package:simple_live_tv_app/services/app_update/update_downloader.dart';
import 'package:simple_live_tv_app/services/app_update/update_settings.dart';

/// 应用内更新（电视版）：启动时检查、手动检查、更新对话框、下载校验后调起系统安装。
///
/// 读 dart_simple_live_N 的公开 Release（不用登录），按设备 ABI 选电视的 APK，
/// 下载后和 GitHub 给的 SHA-256（或 SHA256SUMS.txt）比对，对不上不装
class AppUpdateService extends GetxService {
  static AppUpdateService get instance => Get.find<AppUpdateService>();

  static AppUpdateService? get maybeInstance =>
      Get.isRegistered<AppUpdateService>() ? instance : null;

  /// 构建编号（CI 通过 --dart-define=FORK_BUILD 传入，如 b48-6b41418）
  static const String forkBuild = String.fromEnvironment("FORK_BUILD");

  final UpdateConfig config;
  final Dio dio;

  /// 本机版本；测试里直接给
  final LocalBuild Function() localBuild;

  /// 安装方式；不是安卓时为 null（只能扫码打开 Release 网页）
  final TvApkInstaller? Function() installer;

  final DateTime Function() now;

  /// 下载翻译、清单时临时放文件的文件夹；测试里直接给
  final Future<String> Function() sourcesDirectory;

  AppUpdateService({
    UpdateConfig? config,
    Dio? dio,
    LocalBuild Function()? localBuild,
    TvApkInstaller? Function()? installer,
    DateTime Function()? now,
    Future<String> Function()? sourcesDirectory,
  })  : config = config ?? UpdateConfig.current,
        dio = dio ?? Dio(),
        localBuild = localBuild ?? _currentBuild,
        installer = installer ?? _currentInstaller,
        now = now ?? DateTime.now,
        sourcesDirectory = sourcesDirectory ?? _sourcesDirectory;

  static Future<String> _sourcesDirectory() async =>
      p.join((await getApplicationCacheDirectory()).path, "app_sources");

  static LocalBuild _currentBuild() => LocalBuild.from(
        Utils.packageInfo.version,
        Utils.packageInfo.buildNumber,
        forkBuild,
      );

  static TvApkInstaller? _currentInstaller() {
    if (!Platform.isAndroid) {
      return null;
    }
    // 先读设备的 ABI，挑 APK 时用（读到之前按当前进程的 ABI）
    unawaited(TvApkInstaller.loadAbis());
    return TvApkInstaller();
  }

  final settings = UpdateSettings();

  /// 正在手动检查
  final checking = false.obs;

  /// 上次检查的结果，设置页“检查更新”下面显示
  final lastResult = "".obs;

  /// 翻译源：列出、安装、更新翻译
  late final translations = TranslationSources(
    dio,
    config: config,
    settings: settings,
    workDirectory: sourcesDirectory,
  );

  /// 正在手动检查翻译更新
  final checkingTranslations = false.obs;

  /// 上次检查翻译更新的结果，语言页显示
  final translationResult = "".obs;

  Timer? _startupTimer;

  @override
  void onInit() {
    settings.load();
    super.onInit();
  }

  @override
  void onClose() {
    _startupTimer?.cancel();
    super.onClose();
  }

  ReleaseApi get _api => ReleaseApi(dio, config);

  AutoCheckBlock? startupBlocker() => UpdateCheckPolicy.blocker(
        autoCheck: settings.autoCheck.value,
        lastCheck: settings.lastCheck,
        now: now(),
      );

  /// 翻译更新和 App 更新一起查，规则一样（一天一次、开关）
  AutoCheckBlock? translationBlocker() => UpdateCheckPolicy.blocker(
        autoCheck: settings.autoCheck.value,
        lastCheck: settings.translationLastCheck,
        now: now(),
      );

  /// 启动约 10 秒后检查一次（一天最多一次，设置里可以关掉）。装过的翻译同时检查
  void scheduleStartupCheck() {
    if (Platform.isAndroid) {
      unawaited(TvApkInstaller.loadAbis());
    }
    var block = startupBlocker();
    var translationBlock = translationBlocker();
    if (block != null && translationBlock != null) {
      Log.d("启动时不检查更新：${block.name}，翻译：${translationBlock.name}");
      return;
    }
    _startupTimer?.cancel();
    _startupTimer = Timer(UpdateCheckPolicy.startDelay, () {
      // 这 10 秒里可能关掉了开关
      if (startupBlocker() == null) {
        unawaited(autoCheck());
      }
      if (translationBlocker() == null) {
        unawaited(autoCheckTranslations());
      }
    });
  }

  /// 自动检查翻译：变了的直接换成新的，提示一句；没装翻译时不联网
  Future<void> autoCheckTranslations() async {
    if (I18n.imported.isEmpty) {
      return;
    }
    TranslationCheckResult result;
    try {
      result = await translations.updateInstalled();
    } catch (e) {
      Log.w("自动检查翻译更新失败：$e");
      return;
    }
    settings.markTranslationsChecked(now());
    if (result.updated.isNotEmpty) {
      SmartDialog.showToast(_updatedText(result.updated));
    }
  }

  static String _updatedText(List<AppLanguage> languages) =>
      "已更新翻译：{names}".tf({
        "names": languages.map((e) => e.name).join("、".t),
      });

  /// 手动检查翻译更新（语言页的“检查翻译更新”）
  Future<void> checkTranslationsNow() async {
    if (checkingTranslations.value) {
      return;
    }
    if (I18n.imported.isEmpty) {
      _reportTranslations("还没有装翻译".t);
      return;
    }
    checkingTranslations.value = true;
    try {
      var result = await translations.updateInstalled();
      settings.markTranslationsChecked(now());
      var parts = [
        if (result.updated.isNotEmpty) _updatedText(result.updated),
        if (result.failed.isNotEmpty)
          "{names} 更新失败".tf({"names": result.failed.keys.join("、".t)}),
      ];
      _reportTranslations(
        parts.isEmpty ? "翻译都是最新的".t : parts.join("\n"),
      );
    } catch (e) {
      Log.w("检查翻译更新失败：$e");
      _reportTranslations("检查翻译更新失败：{e}".tf({"e": e}));
    } finally {
      checkingTranslations.value = false;
    }
  }

  void _reportTranslations(String text) {
    translationResult.value = text;
    SmartDialog.showToast(text);
  }

  /// 自动检查：有新版本（而且没有跳过）时弹出对话框，出错只记日志
  Future<void> autoCheck() async {
    AppRelease release;
    try {
      release = await _api.latest();
    } catch (e) {
      Log.w("自动检查更新失败：$e");
      return;
    }
    settings.markChecked(now());
    var local = localBuild();
    Log.i("最新版本 ${release.tag}（${release.build}），本机 $local");
    if (!UpdateCheckPolicy.shouldPrompt(
      release,
      local,
      skipped: settings.skipped,
      manual: false,
    )) {
      return;
    }
    await _waitForOtherDialogs();
    await promptUpdate(release);
  }

  /// 启动时可能有别的对话框（比如用户协议），等它关掉
  Future<void> _waitForOtherDialogs() async {
    for (var i = 0; i < 60; i++) {
      if (!(Get.isDialogOpen ?? false) && !(Get.isBottomSheetOpen ?? false)) {
        return;
      }
      await Future.delayed(const Duration(seconds: 2));
    }
  }

  /// 手动检查：结果都告诉用户；跳过的版本也提示
  Future<void> checkNow() async {
    if (checking.value) {
      return;
    }
    checking.value = true;
    lastResult.value = "正在检查更新…".t;
    AppRelease release;
    try {
      release = await _api.latest();
    } on UpdateException catch (e) {
      _report(e.message);
      return;
    } catch (e) {
      Log.w("检查更新失败：$e");
      _report("检查更新失败：{e}".tf({"e": e}));
      return;
    } finally {
      checking.value = false;
    }
    settings.markChecked(now());
    var local = localBuild();
    if (!UpdateCheckPolicy.shouldPrompt(
      release,
      local,
      skipped: settings.skipped,
      manual: true,
    )) {
      _report("已经是最新版本".t);
      return;
    }
    lastResult.value =
        "有新版本 {version}".tf({"version": ReleaseParser.displayVersion(release)});
    await promptUpdate(release);
  }

  void _report(String text) {
    lastResult.value = text;
    SmartDialog.showToast(text);
  }

  /// 弹出更新对话框，按选的处理：立即更新 / 稍后 / 跳过这个版本。
  /// 这台设备没有能在 App 里装的包时，主按钮是“前往下载”（显示 Release 网页的二维码）
  Future<void> promptUpdate(AppRelease release) async {
    var target = installer();
    var asset = target?.pickAsset(release.assets);
    var choice = await UpdateDialog.show(UpdateDialog(
      release: release,
      local: localBuild(),
      asset: asset,
      installNote: asset == null ? "" : target!.installNote,
    ));
    switch (choice) {
      case UpdateChoice.update:
        await startUpdate(release);
        break;
      case UpdateChoice.skip:
        settings.skip(release);
        break;
      case UpdateChoice.later:
      case null:
        break;
    }
  }

  String _releasePage(AppRelease release) =>
      release.htmlUrl.isNotEmpty ? release.htmlUrl : config.releasesPage;

  /// 立即更新：挑这台设备的 APK，下载、校验，调起系统安装。
  /// 不是安卓、或者 Release 里没有合适的包时，显示 Release 网页的二维码
  Future<void> startUpdate(AppRelease release) async {
    var target = installer();
    var asset = target?.pickAsset(release.assets);
    if (target == null || asset == null) {
      await QrInfoDialog.show(QrInfoDialog(
        title: "前往下载".t,
        message: "这个版本没有适合这台设备的电视安装包（{abis}）。可在手机上打开发布页查看".tf({
          "abis": TvApkInstaller.abis.join(", "),
        }),
        url: _releasePage(release),
      ));
      return;
    }
    var downloader = UpdateDownloader(dio, config: config);
    var plan = DownloadSource.forSetting(
      settings.source.value,
      config,
      settings.customMirror.value,
    );
    String directory;
    try {
      directory = await _downloadDirectory(asset.name);
    } catch (e) {
      Log.w("准备下载目录失败：$e");
      await _showFailure(UpdateErrorText.of(e), release);
      return;
    }
    var result = await UpdateDownloadDialog.show(
      (onProgress, cancelToken) => downloader.download(
        asset: asset,
        assets: release.assets,
        sources: plan.sources,
        probe: plan.probe,
        directory: directory,
        onProgress: onProgress,
        cancelToken: cancelToken,
      ),
    );
    if (result is DownloadCancelled) {
      SmartDialog.showToast("已取消下载".t);
      return;
    }
    if (result is! UpdateDownloadResult) {
      Log.w("下载更新失败：$result");
      await _showFailure(_errorText(result), release);
      return;
    }
    Log.i(result.reused
        ? "沿用上次下载的安装包：${asset.name}"
        : "更新已下载（${result.source.label}）：${asset.name}");
    for (var reason in result.skipped) {
      Log.w("没用上的下载源：$reason");
    }
    try {
      // 第一次更新要先允许“安装未知应用”
      if (!await target.canInstall() &&
          !await InstallPermissionDialog.show(InstallPermissionDialog(
            openSettings: target.openInstallSettings,
            canInstall: target.canInstall,
          ))) {
        SmartDialog.showToast("安装包已保留，下次更新时直接安装".t);
        return;
      }
      await target.install(result.path, asset, version: release.version);
    } catch (e, stackTrace) {
      Log.e("安装更新失败：$e", stackTrace);
      await _showFailure(
        "安装失败：{e}".tf({"e": UpdateErrorText.of(e)}),
        release,
      );
    }
  }

  static String _errorText(Object? error) {
    if (error is UpdateException) return error.message;
    if (error is DownloadFailed) return error.message;
    if (error is NoChecksumException) return error.message;
    return "下载失败：{e}".tf({"e": UpdateErrorText.of(error)});
  }

  /// 更新失败：说明原因，附上 Release 网页的二维码，可以在手机上查看
  Future<void> _showFailure(String text, AppRelease release) =>
      QrInfoDialog.show(QrInfoDialog(
        title: "更新失败".t,
        message: text,
        url: _releasePage(release),
      ));

  /// 缓存目录里的 update（FileProvider 开放给系统安装器的文件夹）。
  /// 要下的同名文件留着（上次下好、校验对的直接用），以前的 APK 清掉
  Future<String> _downloadDirectory(String keep) async {
    var dir = await TvApkInstaller.updateDir();
    await for (var entry in dir.list(followLinks: false)) {
      var name = p.basename(entry.path);
      if (name == keep || name == "$keep.part") {
        continue;
      }
      try {
        await entry.delete(recursive: true);
      } catch (e) {
        Log.w("清理旧的更新文件失败：$e");
      }
    }
    return dir.path;
  }
}
