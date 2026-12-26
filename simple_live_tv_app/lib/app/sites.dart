import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';

class Sites {
  // 自带平台用 Overridable… 版本：和原来的类一样（is BiliBiliSite 等都不变），
  // 只是装了“内置平台修正”的直播源时，修正实现了的函数改由脚本处理
  static final Map<String, Site> allSites = {
    "bilibili": Site(
      id: "bilibili",
      logo: "assets/images/bilibili_2.png",
      name: "哔哩哔哩",
      liveSite: OverridableBiliBiliSite(),
      index: 0,
    ),
    "douyu": Site(
      id: "douyu",
      logo: "assets/images/douyu.png",
      name: "斗鱼直播",
      liveSite: OverridableDouyuSite(),
      index: 1,
    ),
    "huya": Site(
      id: "huya",
      logo: "assets/images/huya.png",
      name: "虎牙直播",
      liveSite: OverridableHuyaSite(),
      index: 2,
    ),
    "douyin": Site(
      id: "douyin",
      logo: "assets/images/douyin.png",
      name: "抖音直播",
      liveSite: OverridableDouyinSite(),
      index: 3,
    ),
    // 外网平台（同手机版）；Kick 的接口请求走系统网络栈，见 NativeHttp
    "twitch": Site(
      id: "twitch",
      logo: "assets/images/twitch.png",
      name: "Twitch",
      liveSite: OverridableTwitchSite(),
      index: 4,
    ),
    "kick": Site(
      id: "kick",
      logo: "assets/images/kick.png",
      name: "Kick",
      liveSite: OverridableKickSite(),
      index: 5,
    ),
    "youtube": Site(
      id: "youtube",
      logo: "assets/images/youtube.png",
      name: "YouTube",
      liveSite: OverridableYouTubeSite(),
      index: 6,
    ),
  };

  static List<Site> get supportSites {
    return allSites.values.toList();
  }

  // ---- 直播源（脚本平台，id 为 js:<key>），由 LiveSourceService 维护 ----
  // 装好的直播源也放进 allSites（关注、历史里按 id 查得到）；删掉后查不到，调用方不能用 `!`
  // 首页、分类、搜索按 hasRecommend、hasCategories、hasSearch 过滤，见 SiteSettings

  static final Map<String, Site> _scriptSites = {};

  /// 已安装的直播源
  static Iterable<Site> get scriptSites => _scriptSites.values;

  /// 自带平台的 id（不含直播源）
  static Iterable<String> get builtInSiteIds =>
      allSites.keys.where((e) => !isScriptSiteId(e));

  /// 平台列表变化（安装、更新、删除直播源）时加一
  static final RxInt version = 0.obs;

  static bool isScriptSiteId(String id) => id.startsWith("js:");

  /// 没有安装的平台显示的文字
  static String missingSiteText(String id) => "平台未安装（{id}）".tf({"id": id});

  /// 让自带平台查当前生效的修正（LiveSourceService 启动时设置）
  static void bindOverrides(LiveSourceOverrideLookup? lookup) {
    for (var site in allSites.values) {
      var liveSite = site.liveSite;
      if (liveSite is OverridableLiveSite) {
        liveSite.overrideLookup = lookup;
      }
    }
  }

  /// 更新已安装的直播源；同一个 id 的 Site 对象保持不变，只替换里面的内容。
  /// 内置平台的修正（overrides）不是单独的平台，跳过
  static void setScriptSites(List<ScriptLiveSite> sources) {
    var next = <String, ScriptLiveSite>{};
    for (var liveSite in sources) {
      if (!liveSite.info.isOverride && isScriptSiteId(liveSite.id)) {
        next.putIfAbsent(liveSite.id, () => liveSite);
      }
    }
    var changed = false;
    for (var id in _scriptSites.keys.toList()) {
      if (!next.containsKey(id)) {
        _scriptSites.remove(id);
        allSites.remove(id);
        changed = true;
      }
    }
    for (var liveSite in next.values) {
      var id = liveSite.id;
      var icon = liveSite.info.icon;
      var site = _scriptSites[id];
      if (site == null) {
        site = Site(
          id: id,
          name: liveSite.info.name,
          // 直播源的图标是网址，页面上用 assets 图标的地方先用 App 图标
          logo: "assets/images/logo.png",
          logoUrl: icon,
          liveSite: liveSite,
          index: allSites.length,
        );
        _scriptSites[id] = site;
        allSites[id] = site;
        changed = true;
      } else if (!identical(site.liveSite, liveSite) ||
          site.name != liveSite.info.name ||
          site.logoUrl != icon) {
        site.liveSite = liveSite;
        site.name = liveSite.info.name;
        site.logoUrl = icon;
        changed = true;
      }
    }
    if (changed) {
      version.value++;
    }
  }
}

class Site {
  final String id;

  /// 平台的名字。自带平台的名字按界面语言给；直播源的名字不在翻译表里，原样
  String get name => _name.t;
  set name(String value) => _name = value;
  String _name;
  final String logo;

  /// 直播源的图标：http(s) 地址或 data: URI，可为空
  String? logoUrl;
  LiveSite liveSite;
  final int index;
  AppFocusNode appFocusNode = AppFocusNode();
  Site({
    required this.id,
    required this.liveSite,
    required this.logo,
    required String name,
    required this.index,
    this.logoUrl,
  }) : _name = name;

  /// 由 .live.js 脚本实现的平台
  ScriptLiveSite? get script {
    var site = liveSite;
    return site is ScriptLiveSite ? site : null;
  }

  bool get isScript => script != null;

  /// 自带平台当前生效的修正（直播源），没有时为 null
  LiveSourceOverrideBinding? get activeOverride {
    var site = liveSite;
    return site is OverridableLiveSite ? site.activeOverride : null;
  }

  // 自带平台都有这些功能；直播源按脚本实现了哪些
  bool get hasRecommend => script?.hasRecommend ?? true;
  bool get hasCategories => script?.hasCategories ?? true;
  bool get hasSearch => script?.hasSearch ?? true;
  bool get hasSearchAnchors => script?.hasSearchAnchors ?? true;
  bool get hasDanmaku => script?.hasDanmaku ?? true;
}
