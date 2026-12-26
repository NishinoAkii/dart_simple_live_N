// 电视版应用内更新：读 Release、比新旧、什么时候查、挑电视的 APK（按设备 ABI，
// 不选手机的 APK）、下载后校验 SHA-256（校验不对换源、SHA256SUMS.txt、没有校验值不下载、
// 上次下好的直接用、取消）、更新说明。全部用假的 HTTP，不联网。
//   flutter test --no-pub test/app_update_test.dart
import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';

import 'package:crypto/crypto.dart' as crypto;
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/modules/settings/update/update_dialogs.dart';
import 'package:simple_live_tv_app/services/app_update/android_installer.dart';
import 'package:simple_live_tv_app/services/app_update/release_api.dart';
import 'package:simple_live_tv_app/services/app_update/release_models.dart';
import 'package:simple_live_tv_app/services/app_update/update_config.dart';
import 'package:simple_live_tv_app/services/app_update/update_downloader.dart';
import 'package:simple_live_tv_app/services/app_update/update_settings.dart';

import 'fakes/fake_http_adapter.dart';

void main() {
  const config = UpdateConfig(
    owner: "NishinoAkii",
    repo: "dart_simple_live_N",
    tagPrefix: "v",
    needsLogin: false,
    mirrors: [
      UpdateMirror("m1", "m1.example", "https://m1.example/"),
      UpdateMirror("m2", "m2.example", "https://m2.example/"),
    ],
  );

  Map<String, dynamic> fixture() => jsonDecode(
        File("test/fixtures/github_release_latest.json").readAsStringSync(),
      ) as Map<String, dynamic>;

  AppRelease release({String? title, String? body, String? tag}) {
    var json = fixture();
    if (title != null) json["name"] = title;
    if (body != null) json["body"] = body;
    if (tag != null) json["tag_name"] = tag;
    return ReleaseParser.parse(json, tagPrefix: "v");
  }

  test("默认读 dart_simple_live_N 的公开 Release，不用登录", () {
    expect(UpdateConfig.current.repo, "dart_simple_live_N");
    expect(UpdateConfig.current.needsLogin, isFalse);
    expect(UpdateConfig.current.latestReleaseUrl,
        "https://api.github.com/repos/NishinoAkii/dart_simple_live_N/releases/latest");
    // 键名和手机版相同，只在本机
    expect(UpdateSettings.storageKeys, contains("AppUpdateAutoCheck"));
  });

  group("读 Release", () {
    test("版本、构建号、日期、正文、安装包和校验值", () {
      var r = release();
      expect(r.tag, "v1.25.0");
      expect(r.version, "1.25.0");
      // 正文第一个标题“## 1.25.0（12500）”
      expect(r.build, 12500);
      expect(r.publishedAt, DateTime.utc(2026, 11, 20, 8, 5));
      expect(r.htmlUrl, endsWith("/releases/tag/v1.25.0"));
      expect(r.assets, hasLength(6));
      // 大写的十六进制换成小写；digest 为 null 的没有校验值
      expect(r.assets[1].sha256, startsWith("60303ae2"));
      expect(r.assets.last.sha256, "");
      expect(ReleaseParser.runNumber(r.assets), 52);
    });

    test("构建号：标题（12500）优先，其次正文的第一个标题", () {
      expect(release(title: "1.25.0（12501）").build, 12501);
      expect(release(title: "1.25.0 (12501)").build, 12501);
      expect(release(body: "### 新功能\n\n## 1.25.0（12501）").build, 0);
    });

    test("标签里的版本号；标签读不出来时用标题", () {
      expect(ReleaseParser.versionFromTag("v1.24.2", "v"), "1.24.2");
      expect(ReleaseParser.versionFromTag("nightly", "v"), "");
      expect(release(tag: "latest", title: "1.25.1").version, "1.25.1");
    });

    test("GitHub 接口：限流、找不到、连不上", () async {
      Future<UpdateException> failWith(ResponseBody Function() answer) async {
        var api = ReleaseApi(
          FakeHttpAdapter.dio(FakeHttpAdapter((_) => answer())),
          config,
        );
        try {
          await api.latest();
        } on UpdateException catch (e) {
          return e;
        }
        fail("应该出错");
      }

      expect(
        (await failWith(() => FakeHttpAdapter.json({}, status: 403, headers: {
                  "x-ratelimit-remaining": ["0"],
                  "x-ratelimit-reset": ["1800000000"],
                })))
            .kind,
        UpdateErrorKind.rateLimited,
      );
      expect((await failWith(() => FakeHttpAdapter.json({}, status: 404))).kind,
          UpdateErrorKind.notFound);
      expect(
        (await failWith(() => throw DioException.connectionError(
                  requestOptions: RequestOptions(),
                  reason: "offline",
                )))
            .kind,
        UpdateErrorKind.network,
      );
      // 正常的返回
      var api = ReleaseApi(
        FakeHttpAdapter.dio(FakeHttpAdapter((options) {
          expect(options.headers["Authorization"], isNull);
          return FakeHttpAdapter.json(fixture());
        })),
        config,
      );
      expect((await api.latest()).version, "1.25.0");
    });
  });

  group("和本机比新旧、什么时候查", () {
    AppRelease remote(String version, int build, int run) => AppRelease(
          tag: "v$version",
          version: version,
          build: build,
          body: "",
          publishedAt: null,
          htmlUrl: "",
          assets: [
            ReleaseAsset(
              name: "SimpleLive-v$version-b$run-abcdef1-android-tv-arm64-v8a.apk",
              size: 1,
              digest: "",
              apiUrl: "",
              browserUrl: "",
            ),
          ],
        );

    test("版本号、构建号、CI 运行编号", () {
      expect(ReleaseParser.compareVersions("1.24.10", "1.24.9"), 1);
      var local = LocalBuild.from("1.24.2", "12402", "b48-6b41418");
      expect(ReleaseParser.isNewer(remote("1.25.0", 0, 1), local), isTrue);
      expect(
          ReleaseParser.isNewer(remote("1.24.1", 99999, 99), local), isFalse);
      expect(ReleaseParser.isNewer(remote("1.24.2", 12403, 1), local), isTrue);
      expect(ReleaseParser.isNewer(remote("1.24.2", 12402, 50), local), isTrue);
      expect(
          ReleaseParser.isNewer(remote("1.24.2", 12402, 48), local), isFalse);
      // 本机是自己编译的（没有运行编号）：版本和构建号一样就不算新
      var dev = LocalBuild.from("1.24.2", "12402", "");
      expect(ReleaseParser.isNewer(remote("1.24.2", 0, 50), dev), isFalse);
    });

    test("开关关着不查；24 小时内查过不查；时间往回调过照常查", () {
      var now = DateTime(2026, 11, 20, 12);
      AutoCheckBlock? block({bool on = true, DateTime? last}) =>
          UpdateCheckPolicy.blocker(
            autoCheck: on,
            lastCheck: last?.millisecondsSinceEpoch ?? 0,
            now: now,
          );
      expect(block(), isNull);
      expect(block(on: false), AutoCheckBlock.turnedOff);
      expect(block(last: now.subtract(const Duration(hours: 23))),
          AutoCheckBlock.checkedRecently);
      expect(block(last: now.subtract(const Duration(hours: 24))), isNull);
      expect(block(last: now.add(const Duration(hours: 2))), isNull);
    });

    test("跳过的版本自动检查时不提示，手动检查照样提示", () {
      var r = release();
      var local = LocalBuild.from("1.24.2", "12402", "b48-6b41418");
      var skipped = ReleaseParser.skipId(r);
      expect(
          UpdateCheckPolicy.shouldPrompt(r, local, skipped: "", manual: false),
          isTrue);
      expect(
          UpdateCheckPolicy.shouldPrompt(r, local,
              skipped: skipped, manual: false),
          isFalse);
      expect(
          UpdateCheckPolicy.shouldPrompt(r, local,
              skipped: skipped, manual: true),
          isTrue);
      var same = LocalBuild.from("1.25.0", "12500", "b52-1a2b3c4");
      expect(UpdateCheckPolicy.shouldPrompt(r, same, skipped: "", manual: true),
          isFalse);
    });
  });

  group("挑电视的 APK", () {
    ReleaseAsset apk(String name) => ReleaseAsset(
          name: name,
          size: 1,
          digest: "",
          apiUrl: "",
          browserUrl: "",
        );

    test("64 位盒子：选电视的 arm64-v8a，不选手机的", () {
      var picked = TvApkInstaller.pickForAbis(
        release().assets,
        ["arm64-v8a", "armeabi-v7a", "armeabi"],
      );
      expect(picked?.name,
          "SimpleLive-v1.25.0-b52-1a2b3c4-android-tv-arm64-v8a.apk");
    });

    test("只有 32 位的盒子：选电视的 armeabi-v7a，不选手机的 armeabi-v7a", () {
      var picked = TvApkInstaller.pickForAbis(
        release().assets,
        ["armeabi-v7a", "armeabi"],
      );
      expect(picked?.name,
          "SimpleLive-v1.25.0-b52-1a2b3c4-android-tv-armeabi-v7a.apk");
    });

    test("按设备的顺序：没有 x86_64 的电视包时用下一个", () {
      var picked = TvApkInstaller.pickForAbis(
        release().assets,
        ["x86_64", "x86", "arm64-v8a", "armeabi-v7a"],
      );
      expect(picked?.name, endsWith("-android-tv-arm64-v8a.apk"));
      var withX64 = TvApkInstaller.pickForAbis(
        [...release().assets, apk("SimpleLive-v1.25.0-b52-1a2b3c4-android-tv-x86_64.apk")],
        ["x86_64", "arm64-v8a"],
      );
      expect(withX64?.name, endsWith("-android-tv-x86_64.apk"));
    });

    test("只有手机的 APK 时不选（不会装错成手机版）", () {
      var phoneOnly = [
        apk("SimpleLive-v1.25.0-b52-1a2b3c4-android-arm64-v8a.apk"),
        apk("SimpleLive-v1.25.0-b52-1a2b3c4-android-armeabi-v7a.apk"),
        apk("SimpleLive-v1.25.0-b52-1a2b3c4-android-x86_64.apk"),
      ];
      expect(
        TvApkInstaller.pickForAbis(
            phoneOnly, ["arm64-v8a", "armeabi-v7a", "x86_64"]),
        isNull,
      );
      // 不认识的 ABI 跳过
      expect(TvApkInstaller.pickForAbis(release().assets, ["mips", "riscv64"]),
          isNull);
      expect(TvApkInstaller.pickForAbis(release().assets, const []), isNull);
    });

    test("同一个版本重新编译过：取运行编号最大的；文件名不分大小写", () {
      var picked = TvApkInstaller.pickForAbis([
        apk("SimpleLive-v1.25.0-b52-1a2b3c4-android-tv-armeabi-v7a.apk"),
        apk("SimpleLive-v1.25.0-b54-9f8e7d6-ANDROID-TV-ARMEABI-V7A.APK"),
        apk("SimpleLive-v1.25.0-b53-0a1b2c3-android-tv-armeabi-v7a.apk"),
      ], ["armeabi-v7a"]);
      expect(picked?.name, contains("-b54-"));
    });

    test("当前进程的 ABI（没读到设备 ABI 时用）", () {
      expect(TvApkInstaller.processAbi(Abi.androidArm), "armeabi-v7a");
      expect(TvApkInstaller.processAbi(Abi.androidArm64), "arm64-v8a");
      expect(TvApkInstaller.processAbi(Abi.androidX64), "x86_64");
      expect(TvApkInstaller.processAbi(Abi.windowsX64), isNull);
    });
  });

  group("下载和校验", () {
    late Directory dir;
    final good = utf8.encode("the real tv installer " * 100);
    final bad = utf8.encode("tampered tv installer " * 100);
    final goodSha = crypto.sha256.convert(good).toString();
    const name = "SimpleLive-v1.25.0-b52-1a2b3c4-android-tv-armeabi-v7a.apk";
    const url =
        "https://github.com/NishinoAkii/dart_simple_live_N/releases/download/v1.25.0/$name";
    const sumsUrl =
        "https://github.com/NishinoAkii/dart_simple_live_N/releases/download/v1.25.0/SHA256SUMS.txt";

    ReleaseAsset asset({String digest = ""}) => ReleaseAsset(
          name: name,
          size: good.length,
          digest: digest,
          apiUrl: "https://api.github.com/repos/x/y/releases/assets/1",
          browserUrl: url,
        );

    const sums = ReleaseAsset(
      name: "SHA256SUMS.txt",
      size: 200,
      digest: "",
      apiUrl: "https://api.github.com/repos/x/y/releases/assets/9",
      browserUrl: sumsUrl,
    );

    setUp(() => dir = Directory.systemTemp.createTempSync("tv_app_update"));
    tearDown(() => dir.deleteSync(recursive: true));

    test("下载源：自动测速、直连、选了镜像时先用它", () {
      var auto = DownloadSource.forSetting("auto", config, "");
      expect(auto.probe, isTrue);
      expect(auto.sources.map((e) => e.id), ["direct", "m1", "m2"]);
      expect(DownloadSource.forSetting("direct", config, "").sources.map((e) => e.id),
          ["direct"]);
      var mirror = DownloadSource.forSetting("m2", config, "");
      expect(mirror.probe, isFalse);
      expect(mirror.sources.map((e) => e.id), ["m2", "direct"]);
      // 同步来的自定义镜像
      expect(
          DownloadSource.forSetting("custom", config, "https://my.proxy/")
              .sources
              .map((e) => e.id),
          ["custom", "direct"]);
    });

    test("测速后先用最快的镜像；它给的文件校验不对，删掉换下一个", () async {
      var adapter = FakeHttpAdapter((options) {
        var address = options.uri.toString();
        var range = options.headers["Range"] ?? options.headers["range"];
        if (address == "https://m1.example/$url") {
          // 最快，但给的文件被改过
          return FakeHttpAdapter.bytes(bad);
        }
        if (address == "https://m2.example/$url") {
          return FakeHttpAdapter.bytes([], status: 502);
        }
        if (address == url) {
          return FakeHttpAdapter.bytes(
            good,
            delay: Duration(milliseconds: range != null ? 400 : 0),
          );
        }
        return FakeHttpAdapter.bytes([], status: 404);
      });
      var downloader =
          UpdateDownloader(FakeHttpAdapter.dio(adapter), config: config);
      var plan = DownloadSource.forSetting("auto", config, "");
      var stages = <DownloadStage>{};
      var result = await downloader.download(
        asset: asset(digest: "sha256:$goodSha"),
        assets: [asset(digest: "sha256:$goodSha")],
        sources: plan.sources,
        probe: plan.probe,
        directory: dir.path,
        onProgress: (p) => stages.add(p.stage),
      );
      expect(result.source.isDirect, isTrue);
      expect(result.skipped.single, contains("m1.example"));
      expect(File(result.path).readAsBytesSync(), good);
      expect(File("${result.path}.part").existsSync(), isFalse);
      expect(stages, containsAll(DownloadStage.values));
    });

    test("每个源都不对：报错，列出原因，不留文件", () async {
      var adapter = FakeHttpAdapter((options) {
        if (options.uri.toString().startsWith("https://m1.example/")) {
          return FakeHttpAdapter.bytes(bad);
        }
        return FakeHttpAdapter.bytes([], status: 503);
      });
      var downloader =
          UpdateDownloader(FakeHttpAdapter.dio(adapter), config: config);
      var plan = DownloadSource.forSetting("m1", config, "");
      await expectLater(
        downloader.download(
          asset: asset(digest: "sha256:$goodSha"),
          assets: const [],
          sources: plan.sources,
          probe: plan.probe,
          directory: dir.path,
        ),
        throwsA(isA<DownloadFailed>()
            .having((e) => e.reasons, "reasons", hasLength(2))),
      );
      expect(dir.listSync(), isEmpty);
    });

    test("没有 digest 时用 SHA256SUMS.txt（只从 GitHub 直接读，不走镜像）", () async {
      var adapter = FakeHttpAdapter((options) {
        var address = options.uri.toString();
        if (address == sumsUrl) {
          return FakeHttpAdapter.text(
            "${"0" * 64}  SimpleLive-v1.25.0-b52-1a2b3c4-android-armeabi-v7a.apk\n"
            "$goodSha *$name\n",
          );
        }
        if (address == "https://m1.example/$url") {
          return FakeHttpAdapter.bytes(good);
        }
        return FakeHttpAdapter.bytes([], status: 404);
      });
      var downloader =
          UpdateDownloader(FakeHttpAdapter.dio(adapter), config: config);
      expect(await downloader.expectedSha256(asset(), [asset(), sums]),
          goodSha);
      var plan = DownloadSource.forSetting("m1", config, "");
      var result = await downloader.download(
        asset: asset(),
        assets: [asset(), sums],
        sources: plan.sources,
        probe: plan.probe,
        directory: dir.path,
      );
      expect(File(result.path).readAsBytesSync(), good);
      expect(
        adapter.requests.map((e) => e.uri.toString()),
        isNot(contains("https://m1.example/$sumsUrl")),
      );
      expect(UpdateDownloader.parseSums("$goodSha  other.apk", name), isNull);
    });

    test("没有任何校验值：不下载", () async {
      var adapter = FakeHttpAdapter((_) => FakeHttpAdapter.bytes(good));
      var downloader =
          UpdateDownloader(FakeHttpAdapter.dio(adapter), config: config);
      await expectLater(
        downloader.download(
          asset: asset(),
          assets: [asset()],
          sources: [DownloadSource.direct],
          probe: false,
          directory: dir.path,
        ),
        throwsA(isA<NoChecksumException>()),
      );
      expect(adapter.requests, isEmpty);
      // SHA256SUMS.txt 里没有这个文件：也不下载
      var noLine = FakeHttpAdapter((options) => options.uri.toString() ==
              sumsUrl
          ? FakeHttpAdapter.text("${"1" * 64}  other.apk\n")
          : FakeHttpAdapter.bytes(good));
      await expectLater(
        UpdateDownloader(FakeHttpAdapter.dio(noLine), config: config).download(
          asset: asset(),
          assets: [asset(), sums],
          sources: [DownloadSource.direct],
          probe: false,
          directory: dir.path,
        ),
        throwsA(isA<NoChecksumException>()),
      );
      expect(noLine.to(url), isEmpty);
    });

    test("上次下好、校验对的直接用，不再联网；不对的删掉重下", () async {
      var offline = FakeHttpAdapter((_) => fail("不该联网"));
      File("${dir.path}/$name").writeAsBytesSync(good);
      var reused = await UpdateDownloader(FakeHttpAdapter.dio(offline),
              config: config)
          .download(
        asset: asset(digest: "sha256:$goodSha"),
        assets: const [],
        sources: [DownloadSource.direct],
        probe: false,
        directory: dir.path,
      );
      expect(reused.reused, isTrue);
      expect(offline.requests, isEmpty);

      File("${dir.path}/$name").writeAsBytesSync(bad.sublist(0, good.length));
      var online = FakeHttpAdapter((_) => FakeHttpAdapter.bytes(good));
      var fresh = await UpdateDownloader(FakeHttpAdapter.dio(online),
              config: config)
          .download(
        asset: asset(digest: "sha256:$goodSha"),
        assets: const [],
        sources: [DownloadSource.direct],
        probe: false,
        directory: dir.path,
      );
      expect(fresh.reused, isFalse);
      expect(File(fresh.path).readAsBytesSync(), good);
    });

    test("取消：停下，不留文件", () async {
      var cancel = CancelToken();
      var adapter = FakeHttpAdapter((options) {
        cancel.cancel();
        throw DioException.requestCancelled(
          requestOptions: options,
          reason: "cancel",
        );
      });
      var downloader =
          UpdateDownloader(FakeHttpAdapter.dio(adapter), config: config);
      await expectLater(
        downloader.download(
          asset: asset(digest: "sha256:$goodSha"),
          assets: const [],
          sources: [DownloadSource.direct],
          probe: false,
          directory: dir.path,
          cancelToken: cancel,
        ),
        throwsA(isA<DownloadCancelled>()),
      );
      expect(dir.listSync(), isEmpty);
    });
  });

  test("更新说明：标题、列表（带缩进）、链接和加粗只留文字", () {
    var lines = UpdateNotes.parse(release().body);
    expect(lines.first.kind, 1);
    expect(lines.first.text, "1.25.0（12500）");
    var bullets = lines.where((e) => e.kind == 2).toList();
    expect(bullets.map((e) => e.text),
        ["应用内更新：启动时检查新版本", "可以选下载源", "电视版 也能更新", "某个问题"]);
    expect(bullets[1].level, 1);
    expect(UpdateNotes.parse("\r\n  \r\n"), isEmpty);
    expect(formatFileSize(28311552), "27.0 MB");
    expect(formatFileSize(512), "512 B");
  });
}
