// 直播源页的“待确认”：同步收到的订阅和源列在一起；订阅按确定后可添加、忽略，
// 添加走和用手机添加一样的 addSubscription。
//   flutter test --no-pub test/live_source_page_test.dart
import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_controller.dart';
import 'package:simple_live_tv_app/modules/settings/live_source/live_source_page.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';

void main() {
  setUp(() => Get.testMode = true);
  tearDown(Get.reset);

  testWidgets("订阅和源一起列出；订阅可添加、忽略", (tester) async {
    // 没有 manager：点添加时走和用手机添加一样的流程，失败提示，不移出
    var service = Get.put(LiveSourceService());
    service.available.value = true;
    service.pendingSubscriptions.assignAll(const [
      LiveSourcePendingSubscription(
        url: "https://example.com/index.json",
        name: "手机上的订阅",
      ),
      LiveSourcePendingSubscription(url: "https://example.com/other.json"),
    ]);
    service.pendingSources.assignAll(const [
      LiveSourceSyncEntry(
        key: "acfun",
        name: "AcFun 直播",
        version: "1.0.0",
        url: "https://example.com/acfun.live.js",
      ),
    ]);
    Get.put(LiveSourceController());
    await tester.pumpWidget(
      ScreenUtilInit(
        designSize: const Size(1920, 1080),
        builder: (_, __) => GetMaterialApp(
          home: const LiveSourcePage(),
          builder: FlutterSmartDialog.init(),
        ),
      ),
    );
    await tester.pump();

    expect(find.text("待确认"), findsOneWidget);
    // 有名称时名称作标题、地址在下面；没有时标题就是地址
    expect(find.text("手机上的订阅"), findsOneWidget);
    expect(find.text("https://example.com/index.json\n同步收到，按确定添加"),
        findsOneWidget);
    expect(find.text("https://example.com/other.json"), findsOneWidget);
    expect(find.text("同步收到，按确定添加"), findsOneWidget);
    expect(find.byIcon(Icons.rss_feed), findsNWidgets(2));
    // 源照旧
    expect(find.text("AcFun 直播 1.0.0"), findsOneWidget);
    expect(find.text("同步收到，按确定查看权限后安装"), findsOneWidget);
    expect(find.byIcon(Icons.extension_outlined), findsOneWidget);

    Future<void> settle() async {
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 250));
      }
    }

    // 添加
    await tester.tap(find.text("手机上的订阅"));
    await settle();
    expect(find.text("添加"), findsOneWidget);
    expect(find.text("忽略"), findsOneWidget);
    await tester.tap(find.text("添加"));
    await settle();
    expect(find.text("添加失败：直播源功能不可用"), findsOneWidget);
    expect(service.pendingSubscriptions, hasLength(2));
    // 等提示走完（消失时还有一个短的计时器）
    for (var i = 0; i < 20; i++) {
      await tester.pump(const Duration(milliseconds: 500));
    }

    // 忽略
    await tester.tap(find.text("https://example.com/other.json"));
    await settle();
    await tester.tap(find.text("忽略"));
    await settle();
    expect(service.pendingSubscriptions.map((e) => e.url),
        ["https://example.com/index.json"]);
    expect(find.text("https://example.com/other.json"), findsNothing);
    expect(find.byIcon(Icons.rss_feed), findsOneWidget);
    expect(service.pendingSources, hasLength(1));

    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 1));
  });
}
