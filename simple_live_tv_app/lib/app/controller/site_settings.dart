import 'package:flutter/foundation.dart';
import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/services/local_storage_service.dart';

/// 平台的显示和排序（照手机的“平台排序和显示”）和首页按钮的顺序。
///
/// - 平台排序（[LocalStorageService.kSiteSort]）、关掉的平台（[LocalStorageService.kHiddenSites]）
///   键名和写法同手机：逗号分隔的平台 id。关掉的平台不在热门、分类和搜索里出现，
///   关注、历史里的直播间照常能打开；
/// - 后来加上的平台（直播源等）不在排序里时排在最后；排序里已经没有的平台跳过；
/// - 首页按钮顺序（[LocalStorageService.kHomeSort]）是电视自己的按钮，和手机的首页标签不同，
///   只在本机，不进同步（不要加到 SyncCompat.tvSettingRules）。
///
/// 没注册存储时（测试里）用默认值，改动也不保存
class SiteSettings {
  SiteSettings._() {
    // 装上、删掉直播源（平台列表变了）时设置页的平台列表跟着刷新
    Sites.version.listen((_) => version.value++);
  }

  static SiteSettings? _instance;
  static SiteSettings get instance => _instance ??= SiteSettings._()..load();

  @visibleForTesting
  static set instance(SiteSettings? value) => _instance = value;

  @visibleForTesting
  factory SiteSettings.forTest() => SiteSettings._();

  /// 本版本自带的外网平台（手机的 Constant.kForkExtraSites）：默认不显示
  static const List<String> forkExtraSites = ["twitch", "kick", "youtube"];

  /// 首页按钮：热门直播、直播类目、搜索直播、观看记录、数据同步
  static const String homeRecommend = "recommend";
  static const String homeCategory = "category";
  static const String homeSearch = "search";
  static const String homeHistory = "history";
  static const String homeSync = "sync";
  static const List<String> homeItems = [
    homeRecommend,
    homeCategory,
    homeSearch,
    homeHistory,
    homeSync,
  ];

  /// 用户排好的平台顺序（可能有已经没有的平台，也可能缺后来加的）
  final siteSort = <String>[].obs;

  /// 不显示的平台
  final hiddenSites = <String>[].obs;

  /// 首页按钮的顺序（总是 [homeItems] 的全部）
  final homeSort = List<String>.of(homeItems).obs;

  /// 排序、显示、平台列表有变化时加一，页面据此刷新平台按钮
  final version = 0.obs;

  LocalStorageService? get _storage => Get.isRegistered<LocalStorageService>()
      ? LocalStorageService.instance
      : null;

  void load() {
    var s = _storage;
    if (s == null) {
      return;
    }
    siteSort.value = splitIds(s.getValue<String>(LocalStorageService.kSiteSort, ""));
    homeSort.value =
        parseHomeSort(s.getValue<String>(LocalStorageService.kHomeSort, ""));
    const unset = "__unset__";
    var saved = s.getValue<String>(LocalStorageService.kHiddenSites, unset);
    if (saved == unset) {
      // 没保存过：外网平台默认不显示。手机上只对新装这样（已经在用的原来就看得到它们，保持原样）；
      // 电视以前没有这几个平台，已经在用的也保持原来看到的四个
      hiddenSites.value = List.of(forkExtraSites);
      s.setValue(LocalStorageService.kHiddenSites, forkExtraSites.join(","));
      return;
    }
    hiddenSites.value = splitIds(saved);
  }

  /// 逗号分隔的 id，去掉空的和重复的
  static List<String> splitIds(String text) {
    var seen = <String>{};
    return [
      for (var e in text.split(","))
        if (e.trim().isNotEmpty && seen.add(e.trim())) e.trim(),
    ];
  }

  /// 首页按钮顺序：认识的按存的顺序，不认识的去掉，缺的补在后面
  static List<String> parseHomeSort(String text) {
    var result = [
      for (var e in splitIds(text))
        if (homeItems.contains(e)) e,
    ];
    for (var e in homeItems) {
      if (!result.contains(e)) {
        result.add(e);
      }
    }
    return result;
  }

  /// 按 [sort] 排 [all]：排序里没有的（后来加的平台）放在最后，保持原来的先后；
  /// 排序里已经没有的平台跳过
  static List<T> sortByIds<T>(
    Iterable<String> sort,
    Iterable<T> all,
    String Function(T item) idOf,
  ) {
    var byId = <String, T>{for (var e in all) idOf(e): e};
    var result = <T>[];
    var added = <String>{};
    for (var id in sort) {
      var item = byId[id];
      if (item != null && added.add(id)) {
        result.add(item);
      }
    }
    for (var e in all) {
      if (added.add(idOf(e))) {
        result.add(e);
      }
    }
    return result;
  }

  /// 全部平台，按用户的排序
  List<Site> get sortedSites =>
      sortByIds(siteSort, Sites.allSites.values, (e) => e.id);

  /// 显示的平台：去掉关掉的
  List<Site> get visibleSites =>
      sortedSites.where((e) => !hiddenSites.contains(e.id)).toList();

  /// 热门页显示的平台（直播源要有推荐）
  List<Site> get recommendSites =>
      visibleSites.where((e) => siteHas(e, (s) => s.hasRecommend)).toList();

  /// 分类页显示的平台（直播源要有分类）
  List<Site> get categorySites =>
      visibleSites.where((e) => siteHas(e, (s) => s.hasCategories)).toList();

  /// 搜索显示的平台（直播源要有搜索）
  List<Site> get searchSites =>
      visibleSites.where((e) => siteHas(e, (s) => s.hasSearch)).toList();

  /// 自带平台都有推荐、分类、搜索；直播源按脚本实现了哪些
  static bool siteHas(Site site, bool Function(ScriptLiveSite script) test) {
    var liveSite = site.liveSite;
    return liveSite is ScriptLiveSite ? test(liveSite) : true;
  }

  /// 打开页面时先选哪个平台：上次选的还在 [sites] 里就用它，否则第一个
  static Site? pick(List<Site> sites, String? current) {
    if (sites.isEmpty) {
      return null;
    }
    return sites.firstWhereOrNull((e) => e.id == current) ?? sites.first;
  }

  bool isHidden(String id) => hiddenSites.contains(id);

  void setSiteHidden(String id, bool hidden) {
    var next = hiddenSites.where((e) => e != id).toList();
    if (hidden) {
      next.add(id);
    }
    hiddenSites.value = next;
    _storage?.setValue(LocalStorageService.kHiddenSites, next.join(","));
    version.value++;
  }

  /// 把 [id] 在全部平台里往前（[delta] 为负）或往后挪，存下完整的顺序
  void moveSite(String id, int delta) {
    var ids = sortedSites.map((e) => e.id).toList();
    var next = moveItem(ids, id, delta);
    if (next == null) {
      return;
    }
    // 排序里有、现在没有的平台（删掉的直播源）留在后面，装回来时还在原来的位置附近
    var gone = siteSort.where((e) => !next.contains(e));
    siteSort.value = [...next, ...gone];
    _storage?.setValue(LocalStorageService.kSiteSort, siteSort.join(","));
    version.value++;
  }

  void moveHomeItem(String key, int delta) {
    var next = moveItem(homeSort, key, delta);
    if (next == null) {
      return;
    }
    homeSort.value = next;
    _storage?.setValue(LocalStorageService.kHomeSort, next.join(","));
  }

  /// [list] 里的 [id] 挪 [delta] 位（挪不出两头）；没有变化时返回 null
  static List<String>? moveItem(List<String> list, String id, int delta) {
    var from = list.indexOf(id);
    if (from < 0) {
      return null;
    }
    var to = (from + delta).clamp(0, list.length - 1);
    if (to == from) {
      return null;
    }
    var next = List<String>.of(list)..removeAt(from);
    next.insert(to, id);
    return next;
  }
}
