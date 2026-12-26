import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:logger/logger.dart';
import 'package:media_kit/media_kit.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/app/utils.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/models/db/history.dart';
import 'package:simple_live_tv_app/routes/app_pages.dart';
import 'package:simple_live_tv_app/routes/route_path.dart';
import 'package:simple_live_tv_app/modules/settings/debug_log/debug_log_settings.dart';
import 'package:simple_live_tv_app/services/app_update/app_update_service.dart';
import 'package:simple_live_tv_app/services/bilibili_account_service.dart';
import 'package:simple_live_tv_app/services/chat_users/chat_users_service.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';
import 'package:simple_live_tv_app/services/douyin_account_service.dart';
import 'package:simple_live_tv_app/services/douyu_account_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/follow_user_service.dart';
import 'package:simple_live_tv_app/services/huya_account_service.dart';
import 'package:simple_live_tv_app/services/kick_account_service.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';
import 'package:simple_live_tv_app/services/live_source_service.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';
import 'package:simple_live_tv_app/services/native_http.dart';
import 'package:simple_live_tv_app/services/sync_service.dart';
import 'package:simple_live_tv_app/services/twitch_account_service.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';
import 'package:simple_live_tv_app/services/webdav_sync_service.dart';
import 'package:simple_live_tv_app/services/youtube_account_service.dart';
import 'package:simple_live_tv_app/widgets/live_notice_layer.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  MediaKit.ensureInitialized();
  await Hive.initFlutter();
  //初始化服务
  await initServices();
  // 强制横屏
  SystemChrome.setPreferredOrientations([
    DeviceOrientation.landscapeRight,
    DeviceOrientation.landscapeLeft,
  ]);
  // 全屏
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.manual, overlays: []);
  runApp(const MyApp());
}

Future initServices() async {
  //日志信息
  CoreLog.enableLog = !kReleaseMode;
  CoreLog.requestLogType = RequestLogType.short;
  CoreLog.onPrintLog = (level, msg) {
    switch (level) {
      case Level.debug:
        Log.d(msg);
        break;
      case Level.error:
        Log.e(msg, StackTrace.current);
        break;
      case Level.info:
        Log.i(msg);
        break;
      case Level.warning:
        Log.w(msg);
        break;
      default:
        Log.logPrint(msg);
    }
  };

  Hive.registerAdapter(FollowUserAdapter());
  Hive.registerAdapter(HistoryAdapter());
  Hive.registerAdapter(FollowUserTagAdapter());

  //包信息
  Utils.packageInfo = await PackageInfo.fromPlatform();
  //本地存储
  Log.d("Init LocalStorage Service");
  await Get.put(LocalStorageService()).init();
  // 调试日志：打开着时开始写日志文件，核心库的日志跟着开关
  DebugLogSettings.instance.load();
  // 账号、Cookie 加密保存：旧版本留下的明文这时改成密文，登录不丢
  await DeviceSecrets.instance.init();
  // 界面语言：要在别的服务生成文字之前定好
  await I18n.init(
    LocalStorageService.instance.getValue(
      LocalStorageService.kAppLanguage,
      I18n.followSystem,
    ),
    Directory(
      "${(await getApplicationSupportDirectory()).path}"
      "${Platform.pathSeparator}lang",
    ),
  );
  await Get.put(DBService()).init();
  //初始化设置控制器
  Get.put(AppSettingsController());

  Get.put(BiliBiliAccountService());
  // 其他平台的账号（斗鱼扫码登录，别的经同步收到）
  Get.put(DouyuAccountService());
  Get.put(HuyaAccountService());
  Get.put(DouyinAccountService());
  Get.put(TwitchAccountService());
  Get.put(KickAccountService());
  Get.put(YouTubeAccountService());
  // 关注的备注置顶、观看时长、屏蔽的人（手机上编辑，经同步收到）
  await Get.put(FollowMetaService()).init();
  await Get.put(WatchTimeService()).init();
  await Get.put(ChatUsersService()).init();

  // Kick 的接口请求走系统网络栈
  NativeHttp.install();
  // 直播源（.live.js）：加载失败时当作没有直播源，不影响启动
  try {
    await Get.put(LiveSourceService()).init();
  } catch (e, stackTrace) {
    Log.e("直播源初始化失败：$e", stackTrace);
  }

  Get.put(SyncService());
  // 应用内更新：启动约 10 秒后检查（一天一次）
  Get.put(AppUpdateService()).scheduleStartupCheck();

  Get.put(FollowUserService());

  // WebDAV 自动同步，默认关闭
  Get.put(WebDavSyncService());
  // 开播提醒
  Get.put(LiveNoticeService());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ScreenUtilInit(
      designSize: const Size(1920, 1080),
      minTextAdapt: true,
      splitScreenMode: true,
      builder: (context, child) {
        return GetMaterialApp(
          title: 'Simple Live N TV',
          theme: AppStyle.lightTheme,
          initialRoute: AppSettingsController.instance.firstRun
              ? RoutePath.kAgreement
              : RoutePath.kHome,
          getPages: AppPages.routes,
          debugShowCheckedModeBanner: false,
          //国际化
          locale: I18n.flutterLocale(I18n.current.value),
          fallbackLocale: const Locale("en"),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: I18n.flutterLocales,
          builder: FlutterSmartDialog.init(
            loadingBuilder: (msg) => Center(
              child: SizedBox(
                width: 64.w,
                height: 64.w,
                child: CircularProgressIndicator(
                  strokeWidth: 8.w,
                  color: Colors.white,
                ),
              ),
            ),
            //字体大小不跟随系统变化
            builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(
                textScaler: const TextScaler.linear(1.0),
              ),
              child: LiveNoticeLayer(child: child!),
            ),
          ),
        );
      },
    );
  }
}
