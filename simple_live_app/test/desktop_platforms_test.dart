import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/linux_desktop_entry.dart';
import 'package:simple_live_app/app/multi_window/window_frame.dart';
import 'package:simple_live_app/app/open_link.dart';
import 'package:simple_live_app/app/player_drag_adjust.dart';
import 'package:simple_live_app/modules/mine/account/web_cookie_login_page.dart';
import 'package:simple_live_app/modules/other/missing_libmpv_page.dart';
import 'package:simple_live_app/services/app_update/installers/install_common.dart';
import 'package:simple_live_app/services/app_update/installers/linux_installer.dart';
import 'package:simple_live_app/services/app_update/release_models.dart';
import 'package:simple_live_app/services/device_secrets.dart';

// macOS、Linux 补齐（1.29.0）：一键静音的热键码、Linux 桌面入口、多开的边框、
// Linux 应用内更新、设备密钥存进系统的密钥服务、背光、Linux 网页登录读 Cookie、缺 libmpv 的提示

ReleaseAsset _asset(String name) => ReleaseAsset(
      name: name,
      size: 1,
      digest: "",
      apiUrl: "",
      browserUrl: "",
    );

/// 假的程序文件夹：程序、lib、data，[mark] 写在 mark.txt 里分辨是哪一份
Future<Directory> _app(String path, String mark) async {
  var dir = Directory(path);
  await Directory(p.join(path, "lib")).create(recursive: true);
  await Directory(p.join(path, "data")).create(recursive: true);
  await File(p.join(path, LinuxInstaller.exeName)).writeAsString("exe");
  await File(p.join(path, "mark.txt")).writeAsString(mark);
  return dir;
}

String _mark(String dir) => File(p.join(dir, "mark.txt")).readAsStringSync();

/// 假的系统密钥服务
class _FakeStore implements DeviceKeyStore {
  final Map<String, Uint8List> items = {};
  bool failWrite = false;
  bool corrupt = false;
  bool unreadable = false;
  final deleted = <String>[];

  @override
  Future<Uint8List?> read(String id) async {
    if (unreadable) return null;
    var key = items[id];
    if (key == null) return null;
    if (corrupt) return Uint8List.fromList(List.filled(key.length, 1));
    return key;
  }

  @override
  Future<bool> write(String id, Uint8List key) async {
    if (failWrite) return false;
    items[id] = key;
    return true;
  }

  @override
  Future<void> delete(String id) async {
    deleted.add(id);
    items.remove(id);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group("一键静音的全局热键：键码按系统", () {
    tearDown(() => ShortcutKeys.debugHotKeyOs = null);

    test("Windows 虚拟键码、macOS 的 kVK、Linux 的 keysym", () {
      ShortcutKeys.debugHotKeyOs = "windows";
      expect(ShortcutKeys.hotKeyCode(LogicalKeyboardKey.escape), 27);
      ShortcutKeys.debugHotKeyOs = "macos";
      expect(ShortcutKeys.hotKeyCode(LogicalKeyboardKey.escape), 0x35);
      expect(ShortcutKeys.hotKeyCode(LogicalKeyboardKey.f8), 0x64);
      ShortcutKeys.debugHotKeyOs = "linux";
      expect(ShortcutKeys.hotKeyCode(LogicalKeyboardKey.escape), 0xff1b);
      expect(ShortcutKeys.hotKeyCode(LogicalKeyboardKey.f8), 0xffc5);
    });
  });

  group("Linux 桌面入口", () {
    test("Exec 里的路径：普通的原样，有空格、引号、反斜杠时加引号并转义", () {
      expect(LinuxDesktopEntry.quoteExec("/opt/sl/simple_live_app"),
          "/opt/sl/simple_live_app");
      expect(LinuxDesktopEntry.quoteExec("/opt/simple live/app"),
          '"/opt/simple live/app"');
      expect(LinuxDesktopEntry.quoteExec(r"/a$b"), r'"/a\\$b"');
      expect(LinuxDesktopEntry.quoteExec(r"/a\b"), r'"/a\\\\b"');
    });

    test("内容带链接关联、窗口分组；写过一次、内容没变时不再写", () async {
      var text = LinuxDesktopEntry.content(
          exe: "/opt/sl/simple_live_app", icon: "/opt/sl/logo.png");
      expect(text, contains("Exec=/opt/sl/simple_live_app %u\n"));
      expect(text, contains("MimeType=x-scheme-handler/${OpenLink.scheme};"));
      expect(text, contains("StartupWMClass=${LinuxDesktopEntry.appId}"));

      expect(LinuxDesktopEntry.applicationsDir({"HOME": "/home/u"}),
          p.join("/home/u", ".local", "share", "applications"));
      expect(
          LinuxDesktopEntry.applicationsDir(
              {"HOME": "/home/u", "XDG_DATA_HOME": "/data"}),
          p.join("/data", "applications"));
      expect(LinuxDesktopEntry.applicationsDir({}), isNull);

      var dir = await Directory.systemTemp.createTemp("sl_desktop_entry_");
      addTearDown(() => dir.delete(recursive: true));
      var env = {"XDG_DATA_HOME": dir.path};
      var exe = p.join(dir.path, "app", "simple_live_app");
      expect(await LinuxDesktopEntry.write(exe: exe, env: env), isTrue);
      expect(await LinuxDesktopEntry.write(exe: exe, env: env), isFalse);
      var file = File(p.join(
          dir.path, "applications", "${LinuxDesktopEntry.appId}.desktop"));
      expect(file.readAsStringSync(), startsWith("[Desktop Entry]"));
    });
  });

  test("多开记的位置：只有 Windows 有看不见的边框，macOS、Linux 为 0", () {
    expect(FrameInsets.platform(1.5),
        Platform.isWindows ? FrameInsets.estimate(1.5) : FrameInsets.zero);
  });

  group("Linux 应用内更新", () {
    late Directory root;
    late String install;

    setUp(() async {
      root = await Directory.systemTemp.createTemp("sl_linux_update_");
      install = p.join(root.path, "simple_live");
      await _app(install, "old");
    });
    tearDown(() => root.delete(recursive: true));

    test("只挑 x64 的压缩包，别的 CPU 没有", () {
      var assets = [
        _asset("simple_live_N-1.29.0-windows-x64.zip"),
        _asset("simple_live_N-1.29.0-linux-x64.tar.gz"),
      ];
      expect(LinuxInstaller.pickForAbi(assets, Abi.linuxX64)?.name,
          endsWith("-linux-x64.tar.gz"));
      expect(LinuxInstaller.pickForAbi(assets, Abi.linuxArm64), isNull);
    });

    test("确认时说明装在哪、会退出并自动重新打开", () {
      var lines =
          LinuxInstaller.confirmLines(installDir: "/opt/sl", windows: 0);
      expect(lines.first, contains("/opt/sl"));
      expect(lines.last, contains("自动重新打开"));
      expect(
          LinuxInstaller.confirmLines(installDir: "/opt/sl", windows: 2).last,
          contains("多开窗口"));
    });

    test("解压出来套了一层文件夹也找得到；没有程序的不算", () async {
      var staging = Directory(p.join(root.path, "staging"));
      await staging.create();
      expect(await LinuxInstaller.findAppRoot(staging), isNull);
      await _app(p.join(staging.path, "simple_live_N"), "new");
      expect(p.basename((await LinuxInstaller.findAppRoot(staging))!.path),
          "simple_live_N");
    });

    test("换上新版本，旧的留作上一个版本；回到上一个版本时两个换过来", () async {
      var fresh = await _app(p.join(root.path, "fresh"), "new");
      await LinuxInstaller.swapIn(fresh.path,
          installDir: install, oldVersion: "1.28.7");
      var backup = LinuxInstaller.backupDirFor(install);
      expect(_mark(install), "new");
      expect(_mark(backup), "old");
      expect((await LinuxInstaller.findBackupFor(install))?.version, "1.28.7");

      await LinuxInstaller.swapBack(install, currentVersion: "1.29.0");
      expect(_mark(install), "old");
      expect(_mark(backup), "new");
      expect((await LinuxInstaller.findBackupFor(install))?.version, "1.29.0");
      expect(File(p.join(install, LinuxInstaller.versionFile)).existsSync(),
          isFalse);
    });

    test("解压：成功时换上；解压失败时不动，临时文件夹删掉", () async {
      Future<ProcessResult> unpack(String exe, List<String> args) async {
        expect(exe, "tar");
        expect(args.take(2), ["-xzf", "/tmp/sl.tar.gz"]);
        await _app(p.join(args[3], "simple_live_N"), "new");
        return ProcessResult(0, 0, "", "");
      }

      await LinuxInstaller.replaceWith("/tmp/sl.tar.gz",
          installDir: install, oldVersion: "1.28.7", run: unpack);
      expect(_mark(install), "new");
      expect(_mark(LinuxInstaller.backupDirFor(install)), "old");

      Future<ProcessResult> full(String exe, List<String> args) async =>
          ProcessResult(0, 2, "", "tar: write error: No space left on device");
      await expectLater(
        LinuxInstaller.replaceWith("/tmp/sl.tar.gz",
            installDir: install, oldVersion: "1.29.0", run: full),
        throwsA(isA<UpdateInstallError>()
            .having((e) => e.package, "package", "/tmp/sl.tar.gz")),
      );
      expect(_mark(install), "new");
      var left = root
          .listSync()
          .map((e) => p.basename(e.path))
          .where((e) => e.contains(".update-"));
      expect(left, isEmpty);
    });

    test("重新打开：sh 等这个进程退出再打开新的", () {
      var args = LinuxInstaller.relaunchArgs(1234, "/opt/sl/simple_live_app");
      expect(args.first, "-c");
      expect(args.sublist(2),
          ["simple-live-update", "1234", "/opt/sl/simple_live_app"]);
      expect(args[1], contains(r'kill -0 "$pid"'));
    });
  });

  group("设备密钥改存到系统的密钥服务", () {
    late Directory dir;
    late _FakeStore store;
    var secrets = DeviceSecrets.instance;
    final key = Uint8List.fromList(List.generate(32, (i) => i + 1));

    File keyFile() => File(p.join(dir.path, "device.key"));

    setUp(() async {
      dir = await Directory.systemTemp.createTemp("sl_key_store_");
      store = DeviceSecrets.debugStore = _FakeStore();
      // 以前的版本：密钥放在数据目录里
      await keyFile().writeAsString("raw1:${base64Encode(key)}");
    });

    tearDown(() async {
      DeviceSecrets.debugStore = null;
      secrets.useKeyForTest(null);
      await dir.delete(recursive: true);
    });

    test("存进去、读回来一样：device.key 只留编号，下次从密钥服务读出同一把", () async {
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path, moveToStore: true);
      var sealed = secrets.protect("token");
      expect(keyFile().readAsStringSync(), startsWith("store1:"));
      expect(keyFile().readAsStringSync(), isNot(contains(base64Encode(key))));
      expect(store.items.values.single, key);

      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path);
      expect(secrets.reveal(sealed), "token");
    });

    test("存不进去、读回来不对：照旧放在数据目录，密钥不变", () async {
      store.failWrite = true;
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path, moveToStore: true);
      expect(keyFile().readAsStringSync(), startsWith("raw1:"));
      expect(secrets.ready, isTrue);

      store
        ..failWrite = false
        ..corrupt = true;
      await secrets.initAt(dir.path, moveToStore: true);
      expect(keyFile().readAsStringSync(), startsWith("raw1:"));
      expect(store.deleted, hasLength(1));
      expect(store.items, isEmpty);
    });

    test("密钥服务一时读不到：这次解不开，device.key 不动（下次读得到时照常）", () async {
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path, moveToStore: true);
      var saved = keyFile().readAsStringSync();
      store.unreadable = true;
      secrets.useKeyForTest(null);
      await secrets.initAt(dir.path, moveToStore: true);
      expect(secrets.ready, isFalse);
      expect(keyFile().readAsStringSync(), saved);
      store.unreadable = false;
      await secrets.initAt(dir.path);
      expect(secrets.ready, isTrue);
    });
  });

  test("Linux 背光：按 firmware、platform、raw 的顺序选，同类取最大值大的", () {
    expect(
        PlayerDragAdjust.pickBacklight({
          "intel_backlight": ("raw", 96000),
          "acpi_video0": ("firmware", 100),
        }),
        "acpi_video0");
    expect(
        PlayerDragAdjust.pickBacklight({
          "a": ("raw", 255),
          "b": ("raw", 1000),
          "c": ("platform", 0),
        }),
        "b");
    expect(PlayerDragAdjust.pickBacklight({}), isNull);
  });

  test("网页登录（Linux 的窗口）：按要的 Cookie 取值或整串，没登录完时为空", () {
    WebCookieLoginController controller(
            {bool whole = false, List<String> others = const []}) =>
        WebCookieLoginController(WebCookieLoginArgs(
          title: "t",
          loginUrl: "https://example.com/login",
          cookieUrl: "https://example.com",
          cookieName: "token",
          tip: "",
          onCookie: (_) async => true,
          wholeCookie: whole,
          otherCookieNames: others,
        ));
    var single = controller();
    expect(single.cookieText([("a", "1")]), "");
    expect(single.cookieText([("a", "1"), ("token", "xyz")]), "xyz");
    expect(single.cookieText([("token", "")]), "");

    var whole = controller(whole: true, others: ["SID"]);
    expect(whole.cookieText([("a", "1")]), "");
    expect(whole.cookieText([("a", "1"), ("SID", "s")]), "a=1; SID=s");
  });

  testWidgets("缺 libmpv：说明怎么装，命令可以复制", (tester) async {
    await tester.pumpWidget(const MissingLibmpvApp());
    expect(find.text("缺少 libmpv"), findsOneWidget);
    expect(find.text("sudo apt install libmpv2"), findsOneWidget);
    expect(find.byIcon(Icons.copy),
        findsNWidgets(MissingLibmpvApp.commands.length));
  });
}
