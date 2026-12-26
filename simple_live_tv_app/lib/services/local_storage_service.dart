import 'package:get/get.dart';
import 'package:hive/hive.dart';
import 'package:simple_live_tv_app/app/log.dart';
import 'package:simple_live_tv_app/services/device_secrets.dart';

class LocalStorageService extends GetxService {
  static LocalStorageService get instance => Get.find<LocalStorageService>();

  /// 界面语言（空 = 跟随系统）
  static const String kAppLanguage = "AppLanguage";

  /// 首次运行
  static const String kFirstRun = "FirstRun";

  /// 缩放模式
  static const String kPlayerScaleMode = "ScaleMode";

  /// 网站排序
  static const String kSiteSort = "SiteSort";

  /// 首页排序
  static const String kHomeSort = "HomeSort";

  /// 不在热门、分类、搜索里显示的平台（键名同手机），见 SiteSettings
  static const String kHiddenSites = "HiddenSites";

  /// 显示模式
  /// * [0] 跟随系统
  /// * [1] 浅色模式
  /// * [2] 深色模式
  static const String kThemeMode = "ThemeMode";

  /// DEBUG模式
  static const String kDebugModeKey = "DebugMode";

  /// 调试日志（同手机版的“调试模式”）：正式版打开后记录日志
  static const String kLogEnable = "LogEnable";

  /// 弹幕大小
  static const String kDanmuSize = "DanmuSize";

  /// 弹幕速度
  static const String kDanmuSpeed = "DanmuSpeed";

  /// 弹幕区域
  static const String kDanmuArea = "DanmuArea";

  /// 弹幕透明度
  static const String kDanmuOpacity = "DanmuOpacity";

  /// 弹幕描边大小
  static const String kDanmuStrokeWidth = "DanmuStrokeWidth";

  /// 弹幕-屏蔽滚动
  static const String kDanmuHideScroll = "DanmuHideScroll";

  /// 弹幕-屏蔽底部
  static const String kDanmuHideBottom = "DanmuHideBottom";

  /// 弹幕-屏蔽顶部
  static const String kDanmuHideTop = "DanmuHideTop";

  /// 弹幕-顶部边距
  static const String kDanmuTopMargin = "DanmuTopMargin";

  /// 弹幕-底部边距
  static const String kDanmuBottomMargin = "DanmuBottomMargin";

  /// 弹幕开启
  static const String kDanmuEnable = "DanmuEnable";

  // 弹幕与聊天（键名和手机版相同，见 DanmakuSettings）
  static const String kDanmuFontWeight = "DanmuFontWeight";
  static const String kDanmuEmoteImage = "DanmuEmoteImage";
  static const String kDanmuColorful = "DanmuColorful";
  static const String kDanmuBufferBoost = "DanmuBufferBoost";
  static const String kDanmuBufferMinRate = "DanmuBufferMinRate";
  static const String kDanmuGiftFly = "DanmuGiftFly";
  static const String kPlayerShowSuperChat = "PlayerShowSuperChat";
  static const String kChatShowBadges = "ChatShowBadges";
  static const String kChatNameColor = "ChatNameColor";

  /// 直播间、平台单独的设置：前缀加“room:平台_房间号”或“site:平台”，值是 JSON
  static const String kRoomSettingsPrefix = "RoomSettings_";

  /// 直播间右侧的聊天栏（电视独有）
  static const String kChatPanelShow = "ChatPanelShow";

  /// 硬件解码
  static const String kHardwareDecode = "HardwareDecode";

  /// 聊天区文字大小
  static const String kChatTextSize = "ChatTextSize";

  /// 聊天区间隔
  static const String kChatTextGap = "ChatTextGap";

  /// 聊天区-气泡样式
  static const String kChatBubbleStyle = "ChatBubbleStyle";

  /// 播放清晰度，0=低，1=中，2=高
  static const String kQualityLevel = "QualityLevel";

  /// 蜂窝网络下播放清晰度，0=低，1=中，2=高
  static const String kQualityLevelCellular = "QualityLevelCellular";

  /// 开启定时关闭
  static const String kAutoExitEnable = "AutoExitEnable";

  /// 定时关闭时间（分钟）
  static const String kAutoExitDuration = "AutoExitDuration";

  /// 房间内定时关闭时间（分钟）
  /// 需要一个不同的 key，因为用户在房间内设置的倒计时和全局的可能不同。
  static const String kRoomAutoExitDuration = "RoomAutoExitDuration";

  /// 播放器兼容模式
  static const String kPlayerCompatMode = "PlayerCompatMode";

  /// 播放器后台自动暂停
  static const String kPlayerAutoPause = "PlayerAutoPause";

  /// 播放器缓冲区大小
  static const String kPlayerBufferSize = "PlayerBufferSize";

  /// 播放器高级设置（PlaybackSettings）：自定义输出驱动与硬件加速、
  /// 视频输出驱动、硬件解码器、音频输出驱动
  static const String kCustomPlayerOutput = "CustomPlayerOutput";
  static const String kVideoOutputDriver = "VideoOutputDriver";
  static const String kVideoHardwareDecoder = "VideoHardwareDecoder";
  static const String kAudioOutputDriver = "AudioOutputDriver";

  /// 直播追帧加速、最高倍速、目标缓冲（秒）
  static const String kLiveCatchUp = "LiveCatchUp";
  static const String kLiveCatchUpMaxRate = "LiveCatchUpMaxRate";
  static const String kLiveCatchUpTarget = "LiveCatchUpTarget";

  /// 音量增强（100 关闭、150、200、300）。只在本机
  static const String kPlayerVolumeBoost = "PlayerVolumeBoost";

  /// 播放器左上角显示视频信息
  static const String kPlayerVideoStats = "PlayerVideoStats";

  /// 播放器强制使用HTTPS
  static const String kPlayerForceHttps = "PlayerForceHttps";

  /// 默认清晰度选了“记住上次”；各平台上次手动选的清晰度（JSON）。只在本机（PlayPrefs）
  static const String kQualityRemember = "QualityRemember";
  static const String kQualityMemory = "QualityMemory";

  /// 自动全屏
  static const String kAutoFullScreen = "AutoFullScreen";

  /// 小窗隐藏弹幕
  static const String kPIPHideDanmu = "PIPHideDanmu";

  /// 哔哩哔哩cookie
  static const String kBilibiliCookie = "BilibiliCookie";

  ///主题色
  static const String kStyleColor = "kStyleColor";

  ///动态取色
  static const String kIsDynamic = "kIsDynamic";

  /// 提示哔哩哔哩登录
  static const String kBilibiliLoginTip = "BilibiliLoginTip";

  /// 开启自动更新关注
  static const String kAutoUpdateFollowEnable = "AutoUpdateFollowEnable";

  /// 定时自动更新关注间隔（分钟）
  static const String kUpdateFollowDuration = "AutoUpdateFollowDuration";

  /// 开启多线程更新关注
  static const String kUpdateFollowThreadCount = "UpdateFollowThreadCount";

  /// 开播提醒（键名同手机）：订阅的直播间开播时在画面上提示，默认开；
  /// 多久查一次订阅的直播间（分钟），默认 3
  static const String kLiveNotifyEnable = "LiveNotifyEnable";
  static const String kLiveNotifyInterval = "LiveNotifyInterval";

  /// 搜索历史（JSON 数组，最多 30 条，新的在前，键名同手机）。只在本机
  static const String kSearchHistory = "SearchHistory";

  /// 观看时长页显示全部直播间（默认只显示前十名）、统计的时间范围（week、month、year、all）。
  /// 只在本机
  static const String kWatchTimeShowAll = "WatchTimeShowAll";
  static const String kWatchTimePeriod = "WatchTimePeriod";

  /// 焦点光晕的颜色（ARGB 整数），电视自己的设置，只在本机
  static const String kFocusColor = "FocusColor";

  /// 播放时使用登录账号（取清晰度、播放地址时带登录），默认开
  static const String kPlayWithLogin = "PlayWithLogin";

  /// 抖音cookie
  static const String kDouyinCookie = "DouyinCookie";

  /// 斗鱼登录 Cookie、续期凭据 LTP0、登录设备号 dy_did
  static const String kDouyuCookie = "DouyuCookie";
  static const String kDouyuLtp0 = "DouyuLtp0";
  static const String kDouyuPassportDid = "DouyuPassportDid";

  /// 虎牙登录 Cookie（手机网页登录后的整串，经同步收到）
  static const String kHuyaCookie = "HuyaCookie";

  /// Twitch 令牌、登录名、显示名称（经同步收到）
  static const String kTwitchToken = "TwitchToken";
  static const String kTwitchLogin = "TwitchLogin";
  static const String kTwitchDisplayName = "TwitchDisplayName";

  /// Kick 会话令牌、用户名（经同步收到）
  static const String kKickToken = "KickToken";
  static const String kKickUserName = "KickUserName";

  /// YouTube 官方授权：用户自建的 OAuth 客户端 ID、密钥，令牌和频道（JSON）
  static const String kYouTubeClientId = "YouTubeClientId";
  static const String kYouTubeClientSecret = "YouTubeClientSecret";
  static const String kYouTubeOAuthToken = "YouTubeOAuthToken";
  static const String kYouTubeOAuthChannel = "YouTubeOAuthChannel";

  /// YouTube 网页 Cookie 和它登录的频道（JSON），经同步收到
  static const String kYouTubeCookie = "YouTubeCookie";
  static const String kYouTubeCookieChannel = "YouTubeCookieChannel";

  /// WebDAV 登录账号、密码（键名和手机一样）
  static const String kWebDAVUser = "WebDAVUser";
  static const String kWebDAVPassword = "kWebDAVPassword";

  /// WebDAV 地址、同步时间、自动同步和直播源检查更新（键名和手机一样，见 webdav_sync_service.dart）
  static const String kWebDAVUri = "WebDAVUri";
  static const String kWebDAVLastUploadTime = "kWebDAVLastUploadTime";
  static const String kWebDAVLastRecoverTime = "kWebDAVLastRecoverTime";
  static const String kWebDAVAutoSync = "WebDAVAutoSync";
  static const String kWebDAVAutoSyncSettings = "WebDAVAutoSyncSettings";
  static const String kWebDAVDataTime = "WebDAVDataTime";
  static const String kWebDAVSyncedTime = "WebDAVSyncedTime";
  static const String kWebDAVRemoteVersion = "WebDAVRemoteVersion";
  static const String kWebDAVSyncOff = "WebDAVSyncOff";
  static const String kWebDAVAutoSyncStatus = "WebDAVAutoSyncStatus";
  static const String kWebDAVPassThrough = "WebDAVPassThrough";
  static const String kLiveSourceAutoCheck = "LiveSourceAutoCheck";
  static const String kLiveSourceLastCheck = "LiveSourceLastCheck";

  /// 账号类设置：各平台的 Cookie、令牌和登录名。
  /// 加密保存（DeviceSecrets），日志里只写长度
  static const Set<String> accountKeys = {
    kBilibiliCookie,
    kDouyinCookie,
    kDouyuCookie,
    kDouyuLtp0,
    kDouyuPassportDid,
    kHuyaCookie,
    kTwitchToken,
    kTwitchLogin,
    kTwitchDisplayName,
    kKickToken,
    kKickUserName,
    kYouTubeClientId,
    kYouTubeClientSecret,
    kYouTubeOAuthToken,
    kYouTubeOAuthChannel,
    kYouTubeCookie,
    kYouTubeCookieChannel,
  };

  /// 名字里带 Cookie、令牌、密码的设置也算账号，以后新加的不会漏
  static final RegExp _accountKeyName = RegExp(
    r"cookie|token|password|secret|passport",
    caseSensitive: false,
  );

  static bool isAccountKey(String key) =>
      accountKeys.contains(key) || _accountKeyName.hasMatch(key);

  /// 日志里只写长度、不写内容的键（登录凭据和 WebDAV 账号密码）
  static bool isSecretLogKey(dynamic key) {
    var name = key.toString();
    return isAccountKey(name) || name == kWebDAVUser;
  }

  /// 写进日志的值：登录凭据只写长度
  static String logValue(dynamic key, Object? value) {
    if (isSecretLogKey(key)) {
      return "（已隐藏，${value?.toString().length ?? 0} 个字符）";
    }
    return "$value";
  }

  late Box settingsBox;
  late Box<String> shieldBox;

  Future init() async {
    settingsBox = await Hive.openBox(
      "TVLocalStorage",
    );
    shieldBox = await Hive.openBox(
      "TVDanmuShield",
    );
  }

  /// 账号、令牌、Cookie 和 WebDAV 密码在设置里是密文（DeviceSecrets），这里解开；
  /// 旧版本留下的明文原样读出。解不开时返回 [defaultValue]
  T getValue<T>(dynamic key, T defaultValue) {
    try {
      var raw = settingsBox.get(key, defaultValue: defaultValue);
      if (DeviceSecrets.isProtected(raw)) {
        raw = DeviceSecrets.instance.reveal(raw) ?? defaultValue;
      }
      var value = raw as T;
      Log.d("Get LocalStorage：$key\r\n${logValue(key, value)}");
      return value;
    } catch (e) {
      Log.logPrint(e);
      return defaultValue;
    }
  }

  /// 账号、令牌、Cookie 和 WebDAV 密码加密后再存（DeviceSecrets），不写明文；
  /// 设备密钥不可用时不保存
  Future setValue<T>(dynamic key, T value) async {
    Log.d("Set LocalStorage：$key\r\n${logValue(key, value)}");
    Object? stored = value;
    if (DeviceSecrets.needsProtect(key.toString(), value)) {
      if (!DeviceSecrets.instance.ready) {
        Log.e("设备密钥不可用，没有保存 $key", StackTrace.current);
        return;
      }
      stored = DeviceSecrets.instance.protect(value as String);
    }
    return await settingsBox.put(key, stored);
  }

  /// 整份设置，密文都解开（同步、合并时用；账号随后由同步自己加密）
  Map<String, dynamic> plainSettings() =>
      DeviceSecrets.instance.revealSettings(settingsBox.toMap());

  Future removeValue<T>(dynamic key) async {
    Log.d("Remove LocalStorage：$key");
    return await settingsBox.delete(key);
  }
}
