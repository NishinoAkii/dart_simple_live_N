import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/controller/follow_view_settings.dart';
import 'package:simple_live_tv_app/app/controller/site_settings.dart';
import 'package:simple_live_tv_app/app/sites.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';
import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';
import 'package:simple_live_tv_app/modules/follow_user/follow_view.dart';
import 'package:simple_live_tv_app/services/db_service.dart';
import 'package:simple_live_tv_app/services/follow_meta/follow_meta_service.dart';
import 'package:simple_live_tv_app/services/follow_tags.dart';

/// 关注列表的筛选：全部、直播中、未开播，或者一个标签（tag:<标签 id>）
class FollowFilter {
  static const String all = "all";
  static const String live = "live";
  static const String offline = "offline";
  static const String tagPrefix = "tag:";

  static String tag(String id) => "$tagPrefix$id";
}

/// 按 [filter] 筛：直播中、未开播看开播状态；标签看关注在不在这个标签里
/// （一个关注可以在几个标签里，见 [followTagsOf]）。标签已经没有时不筛
List<FollowUser> filterFollows(
  List<FollowUser> list,
  String filter,
  List<FollowUserTag> tags,
) {
  switch (filter) {
    case FollowFilter.live:
      return list.where((e) => e.liveStatus.value == 2).toList();
    case FollowFilter.offline:
      return list.where((e) => e.liveStatus.value == 1).toList();
  }
  if (!filter.startsWith(FollowFilter.tagPrefix)) {
    return list;
  }
  var id = filter.substring(FollowFilter.tagPrefix.length);
  if (!tags.any((t) => t.id == id)) {
    return list;
  }
  return list
      .where((e) => followTagsOf(e, tags).any((t) => t.id == id))
      .toList();
}

/// 关注列表怎么显示：筛选 → 只看特别关注 → 按名字（含备注、拼音首字母）搜 → 排序 → 置顶的在前。
/// 备注、置顶、特别关注、手动顺序都由 [meta] 给（手机上编辑，经同步收到）
List<FollowUser> presentFollows(
  List<FollowUser> source, {
  required String filter,
  required List<FollowUserTag> tags,
  required String sortMode,
  String keyword = "",
  bool specialOnly = false,
  FollowNameKeys? keys,
  FollowMetaService? meta,
  DateTime? Function(FollowUser item)? watchedAt,
}) {
  var nameKeys = keys ?? FollowNameKeys();
  var result = filterFollows(source, filter, tags);
  if (meta != null && specialOnly) {
    result = result.where((e) => meta.isSpecial(e.id)).toList();
  }
  var word = keyword.trim();
  if (word.isNotEmpty) {
    nameKeys.trim();
    result = searchFollows(
      result,
      word,
      nameKeys,
      remarkOf: meta == null ? null : (e) => meta.remarkOf(e.id),
    );
  }
  result = sortFollows(
    result,
    sortMode,
    watchedAt: watchedAt,
    keys: nameKeys,
    nameOf: meta == null ? null : (e) => meta.remarkOf(e.id) ?? e.userName,
    orderOf: meta == null ? null : (e) => meta.orderOf(e.id),
  );
  return meta == null
      ? result
      : pinnedFirst(result, (e) => meta.isPinned(e.id));
}

/// 关注列表的显示状态（首页的“我的关注”和关注页共用）：筛选、搜索词只在这次运行里，
/// 排序、分组、样式、只看特别关注存在本机（[FollowViewSettings]，键名同手机）
class FollowViewState {
  FollowViewState._();

  static FollowViewState? _instance;
  static FollowViewState get instance =>
      _instance ??= FollowViewState._()..view.load();

  final view = FollowViewSettings();

  /// 见 [FollowFilter]
  final filter = FollowFilter.all.obs;

  /// 按名字搜（含备注、全拼、拼音首字母）
  final keyword = "".obs;

  final nameKeys = FollowNameKeys();

  FollowMetaService? get meta => FollowMetaService.maybe;

  List<FollowUserTag> get tags => Get.isRegistered<DBService>()
      ? DBService.instance.getFollowTagList()
      : const [];

  /// 筛选按钮上的文字
  String get filterLabel {
    var value = filter.value;
    switch (value) {
      case FollowFilter.live:
        return "直播中".t;
      case FollowFilter.offline:
        return "未开播".t;
    }
    if (value.startsWith(FollowFilter.tagPrefix)) {
      var id = value.substring(FollowFilter.tagPrefix.length);
      var tag = tags.firstWhereOrNull((e) => e.id == id);
      if (tag != null) {
        return tag.tag;
      }
    }
    return "全部".t;
  }

  /// 筛选的选项：全部、直播中、未开播和同步来的标签
  Map<String, String> get filterOptions => {
        FollowFilter.all: "全部".t,
        FollowFilter.live: "直播中".t,
        FollowFilter.offline: "未开播".t,
        for (var t in tags) FollowFilter.tag(t.id): t.tag,
      };

  /// 有没有设了特别关注的关注
  bool hasSpecial(List<FollowUser> list) {
    var m = meta;
    if (m == null) {
      return false;
    }
    m.version.value;
    return view.specialOnly.value || list.any((e) => m.isSpecial(e.id));
  }

  static DateTime? _watchedAt(FollowUser item) {
    try {
      return DBService.instance.getHistory(item.id)?.updateTime;
    } catch (_) {
      return null;
    }
  }

  /// 要显示的关注（在 Obx 里调用：筛选、排序、备注置顶有变化时跟着刷新）
  List<FollowUser> present(List<FollowUser> source) {
    meta?.version.value;
    return presentFollows(
      source,
      filter: filter.value,
      tags: tags,
      sortMode: view.sortMode.value,
      keyword: keyword.value,
      specialOnly: view.specialOnly.value,
      keys: nameKeys,
      meta: meta,
      watchedAt: _watchedAt,
    );
  }

  /// 只排序（不筛选、不搜）：播放时上下键换台按这个顺序
  List<FollowUser> order(List<FollowUser> source) => presentFollows(
        source,
        filter: FollowFilter.all,
        tags: const [],
        sortMode: view.sortMode.value,
        keys: nameKeys,
        meta: meta,
        watchedAt: _watchedAt,
      );

  /// 分组；不分组时整个列表是一组（键是空的）
  List<FollowGroup> groupsOf(List<FollowUser> items) {
    if (!view.grouped.value) {
      return [FollowGroup("", "", items)];
    }
    return groupFollows(
      items,
      view.groupMode.value,
      siteOrder: [for (var s in SiteSettings.instance.sortedSites) s.id],
      tags: tags,
      siteName: (id) => Sites.allSites[id]?.name ?? id,
    );
  }

  /// 显示的名字：有备注时是备注
  String nameOf(FollowUser item) => meta?.remarkOf(item.id) ?? item.userName;
}
