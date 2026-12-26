import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/i18n/i18n.dart';
import 'package:simple_live_app/services/app_update/installers/install_common.dart';
import 'package:simple_live_app/services/app_update/installers/ios_installer.dart';
import 'package:simple_live_app/services/app_update/installers/linux_installer.dart';
import 'package:simple_live_app/services/app_update/installers/windows_installer.dart';
import 'package:simple_live_app/widgets/settings/settings_action.dart';
import 'package:simple_live_app/widgets/settings/settings_menu.dart';

/// 设置里的“回到上一个版本”（Windows、Linux）。没有更新前的备份时什么都不显示，
/// [dividerAbove] 为 true 时连同上面的分隔线一起显示
class RollbackTile extends StatefulWidget {
  final bool dividerAbove;
  const RollbackTile({this.dividerAbove = false, super.key});

  /// 测试用：代替查找备份
  @visibleForTesting
  static Future<UpdateBackup?> Function()? debugFindBackup;

  static Future<UpdateBackup?> _findBackup() => Platform.isLinux
      ? LinuxInstaller.findBackup()
      : WindowsInstaller.findBackup();

  @override
  State<RollbackTile> createState() => _RollbackTileState();
}

class _RollbackTileState extends State<RollbackTile> {
  late final Future<UpdateBackup?> _backup =
      (RollbackTile.debugFindBackup ?? RollbackTile._findBackup)();

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<UpdateBackup?>(
      future: _backup,
      builder: (context, snapshot) {
        var backup = snapshot.data;
        if (backup == null) {
          return const SizedBox.shrink();
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.dividerAbove) AppStyle.divider,
            SettingsAction(
              title: "回到上一个版本".t,
              value: backup.version,
              onTap: () => _rollback(backup),
            ),
          ],
        );
      },
    );
  }

  Future<void> _rollback(UpdateBackup backup) async {
    var linux = Platform.isLinux;
    var ok = await Utils.showAlertDialog(
      linux
          ? "将关闭 Simple Live N 并换回 {version}，完成后自动重新打开"
              .tf({"version": backup.version})
          : "将关闭 Simple Live N 并换回 {version}，完成后可选择是否重新打开"
              .tf({"version": backup.version}),
      title: "回到上一个版本".t,
    );
    if (!ok) {
      return;
    }
    try {
      if (linux) {
        await LinuxInstaller().rollbackToPrevious();
      } else {
        await WindowsInstaller().rollbackToPrevious();
      }
    } catch (e) {
      SmartDialog.showToast(e.toString());
    }
  }
}

/// 设置里的“安装方式”（iOS）：新版的 IPA 交给谁装。别的平台上什么都不显示
class IosInstallTargetTile extends StatelessWidget {
  final bool dividerAbove;
  const IosInstallTargetTile({this.dividerAbove = false, super.key});

  /// 测试用：在别的平台上也显示
  @visibleForTesting
  static bool debugShow = false;

  static String subtitleFor(IosInstallTarget target) => switch (target) {
        IosInstallTarget.auto => "按本 App 的安装方式交给对应工具，找不到时把安装包存到“文件”".t,
        IosInstallTarget.liveContainer =>
          "存到 LiveContainer 文件夹，回到 LiveContainer 安装".t,
        IosInstallTarget.files => "存到“文件”App，自行选择工具安装".t,
        IosInstallTarget.share => "下载后通过“分享”交给其他应用安装".t,
        _ => "无法打开 {name} 时把安装包存到“文件”"
            .tf({"name": IosInstaller.targetName(target)}),
      };

  @override
  Widget build(BuildContext context) {
    if (!debugShow && (kIsWeb || !Platform.isIOS)) {
      return const SizedBox.shrink();
    }
    return Obx(() {
      var target = IosInstallSetting.value.value;
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dividerAbove) AppStyle.divider,
          SettingsMenu<IosInstallTarget>(
            title: "安装方式".t,
            subtitle: subtitleFor(target),
            value: target,
            valueMap: {
              for (var e in IosInstallTarget.values)
                e: IosInstaller.targetName(e),
            },
            onChanged: IosInstallSetting.set,
          ),
        ],
      );
    });
  }
}
