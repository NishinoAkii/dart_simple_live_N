import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/modules/replay/replay_capture.dart';
import 'package:simple_live_app/modules/replay/replay_controller.dart';

import 'fakes/memory_storage.dart';

/// 不读本地存储的设置
class _TestSettings extends AppSettingsController {
  @override
  // ignore: must_call_super
  void onInit() {}
}

/// 摆法的测试用不到回放页本身
class _NoReplay extends Fake implements ReplayController {}

/// 回放页的截图、录屏
void main() {
  test("回放页的截图、录屏只接在回放自己的文件里", () {
    var lib = Directory("lib");
    var importers = <String>[];
    var sharedImportsReplay = <String>[];
    for (var file in lib.listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith(".dart")) continue;
      var path = file.path.replaceAll("\\", "/");
      var text = file.readAsStringSync();
      if (text.contains("modules/replay/replay_capture.dart")) {
        importers.add(path);
      }
      if (path.contains("lib/app/capture/") &&
          (text.contains("modules/replay/") ||
              text.contains("modules/live_room/"))) {
        sharedImportsReplay.add(path);
      }
    }
    expect(importers, isNotEmpty);
    expect(
      importers.where((e) => !e.contains("lib/modules/replay/")),
      isEmpty,
    );
    expect(sharedImportsReplay, isEmpty);
    var page = File("lib/modules/replay/replay_page.dart").readAsStringSync();
    expect(page, contains("CaptureScreenshotButton("));
    expect(page, contains("CaptureRecordButton("));
    expect(page, contains("CaptureLeading("));
    var controls =
        File("lib/modules/replay/replay_controls.dart").readAsStringSync();
    expect(controls, contains("FullscreenCaptureButtons("));
  });

  test("回放截图按回放播放器的摆法（适应、视频本身的比例），不跟直播间的画面尺寸", () {
    Get.testMode = true;
    MemoryStorage.install();
    var settings = _TestSettings();
    Get.put<AppSettingsController>(settings);
    addTearDown(Get.reset);
    // 直播间设成铺满、16:9：回放页的 Video 不用这个设置
    for (var mode in [2, 3]) {
      settings.scaleMode.value = mode;
      var host = ReplayCaptureHost(_NoReplay());
      expect(host.videoFit, BoxFit.contain);
      expect(host.videoAspectRatio, isNull);
    }
  });
}
