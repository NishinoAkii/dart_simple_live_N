import 'dart:async';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:path/path.dart' as p;
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/multi_window/multi_window.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/i18n/i18n.dart';
import 'package:simple_live_app/modules/settings/update/update_dialogs.dart';
import 'package:simple_live_app/services/app_update/installers/install_common.dart';
import 'package:simple_live_app/services/app_update/release_models.dart';

/// 跑命令（测试里换成假的）
typedef LinuxRun = Future<ProcessResult> Function(
    String executable, List<String> arguments);

/// Linux：压缩包（-linux-x64.tar.gz）解压出来的。下载、校验以后问是否现在安装；
/// 在安装文件夹旁边解压，旧文件夹改名留作上一个版本（[backupSuffix]），新的换上，
/// App 退出后重新打开。Linux 上正在运行的程序文件可以改名，换文件不用等 App 退出，
/// 出错时在 App 里就能提示。安装文件夹所在的位置写不进去（比如装在 /opt）时不动，
/// 提示里可以打开下载好的安装包所在的文件夹，自己替换
class LinuxInstaller implements UpdateInstaller, UpdateInstallConfirm {
  static const String exeName = "simple_live_app";

  /// 上一个版本：安装文件夹名加这个
  static const String backupSuffix = ".previous";

  /// 上一个版本的文件夹里记着它的版本号
  static const String versionFile = ".sl-version";

  /// App 退出后重新打开：等进程 $1 退出（最多约 2 分钟），再打开 $2
  static const String relaunchScript =
      r'pid=$1; exe=$2; i=0; '
      r'while kill -0 "$pid" 2>/dev/null && [ "$i" -lt 600 ]; '
      r'do sleep 0.2; i=$((i+1)); done; '
      r'cd "${exe%/*}" && exec "$exe"';

  @override
  bool get canInstallInApp => true;

  @override
  String get installNote => "下载完成后询问是否安装，安装时 App 会退出".t;

  @override
  ReleaseAsset? pickAsset(List<ReleaseAsset> assets) =>
      pickForAbi(assets, Abi.current());

  /// 只编译了 x64
  static ReleaseAsset? pickForAbi(List<ReleaseAsset> assets, Abi abi) =>
      abi == Abi.linuxX64
          ? pickAssetBySuffix(assets, const ["-linux-x64.tar.gz"])
          : null;

  /// 当前 App 所在的文件夹
  static String get installDir => p.dirname(Platform.resolvedExecutable);

  static String backupDirFor(String installDir) =>
      "${p.normalize(installDir)}$backupSuffix";

  @override
  Future<bool> confirmInstall(String version, ReleaseAsset asset) async {
    checkDesktopUpdateAllowed();
    var dir = installDir;
    try {
      await checkInstallDir(dir);
    } on UpdateInstallError {
      // 装不了：不问，交给 install 报错（那里带着安装包，可以打开它所在的文件夹）
      return true;
    }
    return UpdateInstallDialog.show(
      version: version,
      lines: confirmLines(
        installDir: dir,
        windows: MultiWindow.openCount.value,
      ),
    );
  }

  @visibleForTesting
  static List<String> confirmLines({
    required String installDir,
    required int windows,
  }) =>
      [
        "安装位置：{path}".tf({"path": installDir}),
        windows > 0
            ? "安装时 Simple Live N 和多开窗口会退出，完成后自动重新打开".t
            : "安装时 Simple Live N 会退出，完成后自动重新打开".t,
      ];

  @override
  Future<void> install(
    String filePath,
    ReleaseAsset asset, {
    required String version,
    Future<String?> Function()? tempUrl,
  }) async {
    checkDesktopUpdateAllowed();
    var dir = installDir;
    await checkInstallDir(dir, package: filePath);
    unawaited(SmartDialog.showLoading(
        msg: "正在解压 {version}".tf({"version": version})));
    try {
      await replaceWith(
        filePath,
        installDir: dir,
        oldVersion: Utils.packageInfo.version,
      );
    } finally {
      await SmartDialog.dismiss(status: SmartStatus.loading);
    }
    await relaunchAfterExit(p.join(dir, exeName));
    await quitForUpdate(notice: "即将退出并安装更新…".t);
  }

  /// 能不能在这里换：不是根目录，上级目录能建文件夹（改名要用），安装文件夹能写
  @visibleForTesting
  static Future<void> checkInstallDir(String installDir,
      {String? package}) async {
    var dir = p.normalize(installDir);
    if (p.dirname(dir) == dir) {
      throw UpdateInstallError("这个安装位置不能自动更新".t);
    }
    if (!await canCreateDirIn(p.dirname(dir)) || !await canWriteDir(dir)) {
      throw UpdateInstallError("没有写入权限".t, package: package);
    }
  }

  /// 把 [archive] 解压到安装文件夹旁边，再换上（[swapIn]）。解压用系统的 tar（保留可执行权限）
  @visibleForTesting
  static Future<void> replaceWith(
    String archive, {
    required String installDir,
    required String oldVersion,
    LinuxRun? run,
  }) async {
    var dir = p.normalize(installDir);
    var stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    var staging = Directory(
        p.join(p.dirname(dir), ".${p.basename(dir)}.update-$stamp"));
    await staging.create();
    try {
      var result =
          await (run ?? Process.run)("tar", ["-xzf", archive, "-C", staging.path]);
      if (result.exitCode != 0) {
        var error = "${result.stderr}";
        Log.w("解压更新失败（${result.exitCode}）：$error");
        if (error.contains("No space left")) {
          throw UpdateInstallError("磁盘空间不足".t, package: archive);
        }
        throw UpdateInstallError("安装包不完整".t, package: archive);
      }
      var root = await findAppRoot(staging);
      if (root == null) {
        throw UpdateInstallError("安装包不完整".t);
      }
      await swapIn(root.path, installDir: dir, oldVersion: oldVersion);
    } finally {
      try {
        if (await staging.exists()) {
          await staging.delete(recursive: true);
        }
      } catch (e) {
        Log.w("更新：临时文件夹没删掉：$e");
      }
    }
  }

  /// 解压出的程序文件夹：[dir] 本身或它下面一层（压缩包里套了一层文件夹）
  @visibleForTesting
  static Future<Directory?> findAppRoot(Directory dir) async {
    Future<bool> isApp(String path) async =>
        await File(p.join(path, exeName)).exists() &&
        await Directory(p.join(path, "lib")).exists() &&
        await Directory(p.join(path, "data")).exists();
    if (await isApp(dir.path)) {
      return dir;
    }
    await for (var entry in dir.list(followLinks: false)) {
      if (entry is Directory && await isApp(entry.path)) {
        return entry;
      }
    }
    return null;
  }

  /// 旧文件夹改名成上一个版本（原来的上一个版本删掉），新的改名成安装文件夹；
  /// 第二步失败时把旧的改回去
  @visibleForTesting
  static Future<void> swapIn(
    String newRoot, {
    required String installDir,
    required String oldVersion,
  }) async {
    var dir = p.normalize(installDir);
    var backup = backupDirFor(dir);
    if (await Directory(backup).exists()) {
      await Directory(backup).delete(recursive: true);
    }
    await Directory(dir).rename(backup);
    try {
      await Directory(newRoot).rename(dir);
    } catch (e) {
      await Directory(backup).rename(dir);
      Log.w("更新：换上新版本失败：$e");
      throw UpdateInstallError("没有写入权限".t);
    }
    await _writeVersion(backup, oldVersion);
    await _deleteVersion(dir);
  }

  /// 上一次更新留下的上一个版本；没有时为 null
  static Future<UpdateBackup?> findBackup() async {
    if (!Platform.isLinux || !kReleaseMode) {
      return null;
    }
    return findBackupFor(installDir);
  }

  @visibleForTesting
  static Future<UpdateBackup?> findBackupFor(String installDir) async {
    var dir = backupDirFor(installDir);
    if (!await File(p.join(dir, exeName)).exists()) {
      return null;
    }
    var version = "";
    try {
      version = (await File(p.join(dir, versionFile)).readAsString()).trim();
    } catch (_) {}
    if (!RegExp(r"^[0-9A-Za-z._+-]{1,40}$").hasMatch(version)) {
      version = "";
    }
    return UpdateBackup(dir, version);
  }

  /// 回到上一个版本：和现在的换过来（现在的留作上一个版本），App 退出后重新打开
  Future<void> rollbackToPrevious() async {
    checkDesktopUpdateAllowed();
    var dir = installDir;
    await checkInstallDir(dir);
    if (await findBackup() == null) {
      throw UpdateInstallError("没有找到上一个版本".t);
    }
    await swapBack(dir, currentVersion: Utils.packageInfo.version);
    await relaunchAfterExit(p.join(dir, exeName));
    await quitForUpdate(notice: "即将退出并换回上一个版本…".t);
  }

  @visibleForTesting
  static Future<void> swapBack(
    String installDir, {
    required String currentVersion,
  }) async {
    var dir = p.normalize(installDir);
    var backup = backupDirFor(dir);
    var stamp = DateTime.now().microsecondsSinceEpoch.toRadixString(36);
    var temp = "$dir.swap-$stamp";
    await Directory(dir).rename(temp);
    try {
      await Directory(backup).rename(dir);
    } catch (e) {
      await Directory(temp).rename(dir);
      Log.w("回到上一个版本失败：$e");
      throw UpdateInstallError("没有写入权限".t);
    }
    await Directory(temp).rename(backup);
    await _writeVersion(backup, currentVersion);
    await _deleteVersion(dir);
  }

  static Future<void> _writeVersion(String dir, String version) async {
    try {
      await File(p.join(dir, versionFile))
          .writeAsString(safeVersionName(version), flush: true);
    } catch (e) {
      Log.w("更新：版本号没写上：$e");
    }
  }

  static Future<void> _deleteVersion(String dir) async {
    try {
      var file = File(p.join(dir, versionFile));
      if (await file.exists()) {
        await file.delete();
      }
    } catch (_) {}
  }

  /// 起一个 sh 等这个进程退出，再打开 [exe]（新进程启动时旧的已经退出，不会把自己交给旧的）
  static Future<void> relaunchAfterExit(String exe) async {
    try {
      await Process.start(
        "/bin/sh",
        relaunchArgs(pid, exe),
        mode: ProcessStartMode.detached,
      );
    } catch (e) {
      Log.w("更新：没能安排重新打开：$e");
    }
  }

  @visibleForTesting
  static List<String> relaunchArgs(int pid, String exe) =>
      ["-c", relaunchScript, "simple-live-update", "$pid", exe];
}
