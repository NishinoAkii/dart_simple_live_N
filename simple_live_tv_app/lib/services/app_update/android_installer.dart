import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/services/app_update/release_models.dart';

/// 安装失败时抛出；[message] 已经翻译好，可以直接显示
class UpdateInstallError implements Exception {
  final String message;
  const UpdateInstallError(this.message);

  @override
  String toString() => message;
}

/// 按文件名结尾挑安装包：按 [suffixes] 的顺序找，先找到的优先，不分大小写。
/// 同一个版本重新编译过时 Release 里会有几份（文件名的运行编号 -b48- 不同），取编号最大的
/// （同手机版 install_common.dart）
ReleaseAsset? pickAssetBySuffix(
  List<ReleaseAsset> assets,
  List<String> suffixes,
) {
  for (var suffix in suffixes) {
    var lower = suffix.toLowerCase();
    ReleaseAsset? best;
    for (var asset in assets) {
      if (!asset.name.toLowerCase().endsWith(lower)) {
        continue;
      }
      if (best == null || runNumberOf(asset.name) > runNumberOf(best.name)) {
        best = asset;
      }
    }
    if (best != null) {
      return best;
    }
  }
  return null;
}

/// 安装包文件名里的运行编号：SimpleLive-v1.24.2-b48-6b41418-… 是 48，没有时为 -1
int runNumberOf(String name) {
  var match = RegExp(r"-b(\d+)-").firstMatch(name);
  return match == null ? -1 : int.parse(match.group(1)!);
}

/// 电视版：按设备的 ABI 选电视的 APK（<前缀>-android-tv-<abi>.apk，不会选到手机的
/// -android-<abi>.apk），下载后调起系统的安装界面（AppUpdate.kt 里的通道
/// simple_live/app_update，APK 经 FileProvider 交给系统）。
/// 系统一定会让用户确认一次；第一次还要允许“安装未知应用”。签名和已装的不同就装不上
class TvApkInstaller implements UpdateInstaller {
  static const MethodChannel channel = MethodChannel("simple_live/app_update");

  /// Release 里有的三种电视 APK
  static const List<String> knownAbis = ["arm64-v8a", "armeabi-v7a", "x86_64"];

  /// 电视 APK 文件名的结尾
  static String suffixOf(String abi) => "-android-tv-$abi.apk";

  static List<String>? _deviceAbis;

  /// 读设备支持的 ABI（按设备的优先顺序；32 位系统的盒子只有 armeabi-v7a）。
  /// pickAsset 是同步的，所以先读好；没读到时按当前进程的 ABI 选（就是现在装着的那种）
  static Future<void> loadAbis() async {
    if (_deviceAbis != null || !Platform.isAndroid) {
      return;
    }
    try {
      _deviceAbis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
      Log.d("设备 ABI：$_deviceAbis");
    } catch (e) {
      Log.w("读取设备 ABI 失败：$e");
    }
  }

  static List<String> get abis {
    if (_deviceAbis case var list? when list.isNotEmpty) {
      return list;
    }
    var abi = processAbi(Abi.current());
    return abi == null ? const [] : [abi];
  }

  static String? processAbi(Abi abi) => switch (abi) {
        Abi.androidArm64 => "arm64-v8a",
        Abi.androidArm => "armeabi-v7a",
        Abi.androidX64 => "x86_64",
        _ => null,
      };

  /// 按 [abis] 的顺序找第一个有电视 APK 的
  static ReleaseAsset? pickForAbis(
    List<ReleaseAsset> assets,
    List<String> abis,
  ) {
    for (var abi in abis) {
      if (!knownAbis.contains(abi)) {
        continue;
      }
      var asset = pickAssetBySuffix(assets, [suffixOf(abi)]);
      if (asset != null) {
        return asset;
      }
    }
    return null;
  }

  @override
  bool get canInstallInApp => true;

  @override
  String get installNote => "下载完成后打开系统安装界面".t;

  @override
  ReleaseAsset? pickAsset(List<ReleaseAsset> assets) =>
      pickForAbis(assets, abis);

  /// 允许了“安装未知应用”（安卓 8 以前由安装界面自己提示，算允许）
  Future<bool> canInstall() async {
    try {
      return await channel.invokeMethod<bool>("canInstall") ?? false;
    } catch (e) {
      Log.w("读取“安装未知应用”权限失败：$e");
      return false;
    }
  }

  /// 打开本应用的“安装未知应用”设置；系统没有这个页面时返回 false
  Future<bool> openInstallSettings() async {
    try {
      return await channel.invokeMethod<bool>("openInstallSettings") ?? false;
    } catch (e) {
      Log.w("打开“安装未知应用”设置失败：$e");
      return false;
    }
  }

  @override
  Future<void> install(
    String filePath,
    ReleaseAsset asset, {
    required String version,
    Future<String?> Function()? tempUrl,
  }) async {
    var apk = await stage(filePath);
    try {
      await channel.invokeMethod<bool>("installApk", {"path": apk});
    } on PlatformException catch (e) {
      Log.w("调起安装界面失败：${e.code} ${e.message}");
      throw UpdateInstallError("无法打开系统安装界面".t);
    } on MissingPluginException {
      throw UpdateInstallError("无法打开系统安装界面".t);
    }
  }

  /// FileProvider 只开放缓存目录的 update 文件夹（res/xml/update_paths.xml），
  /// 下载就放在那里；不在那里的拷过去
  Future<String> stage(String filePath) async {
    var dir = await updateDir();
    if (p.isWithin(dir.path, filePath)) {
      return filePath;
    }
    var target = p.join(dir.path, p.basename(filePath));
    await File(filePath).copy(target);
    return target;
  }

  /// 缓存目录下的 update：下载的 APK（FileProvider 开放的文件夹）
  static Future<Directory> updateDir() async {
    var dir = Directory(
      p.join((await getApplicationCacheDirectory()).path, "update"),
    );
    await dir.create(recursive: true);
    return dir;
  }
}
