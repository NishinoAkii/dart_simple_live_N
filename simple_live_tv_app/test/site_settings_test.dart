// 平台的排序和显示、首页按钮顺序（不读写存储）
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/app/controller/site_settings.dart';
import 'package:simple_live_tv_app/app/sites.dart';

void main() {
  test("逗号分隔的 id：去掉空的、重复的和空格", () {
    expect(SiteSettings.splitIds(""), isEmpty);
    expect(SiteSettings.splitIds(" huya, ,bilibili,huya "), ["huya", "bilibili"]);
  });

  test("首页按钮顺序：不认识的去掉，缺的补在后面", () {
    expect(SiteSettings.parseHomeSort(""), SiteSettings.homeItems);
    expect(SiteSettings.parseHomeSort("sync,follow,search"), [
      "sync",
      "search",
      "recommend",
      "category",
      "history",
    ]);
  });

  test("按排序排：排序里没有的放最后（原来的先后），已经没有的跳过", () {
    var all = ["bilibili", "douyu", "huya", "douyin", "js:acfun"];
    var sorted = SiteSettings.sortByIds(
        ["huya", "gone", "bilibili", "huya"], all, (String e) => e);
    expect(sorted, ["huya", "bilibili", "douyu", "douyin", "js:acfun"]);
  });

  test("挪位置：挪不出两头，没变化时为 null", () {
    var list = ["a", "b", "c"];
    expect(SiteSettings.moveItem(list, "c", -1), ["a", "c", "b"]);
    expect(SiteSettings.moveItem(list, "a", 1), ["b", "a", "c"]);
    expect(SiteSettings.moveItem(list, "a", -1), isNull);
    expect(SiteSettings.moveItem(list, "x", 1), isNull);
    expect(list, ["a", "b", "c"], reason: "原列表不动");
  });

  test("关掉的平台不在热门、分类、搜索里；挪动时排序里已经没有的平台留在后面", () {
    var settings = SiteSettings.forTest();
    var ids = Sites.allSites.keys.toList();
    expect(ids.length, greaterThan(2));
    settings.setSiteHidden(ids.first, true);
    expect(settings.visibleSites.map((e) => e.id), isNot(contains(ids.first)));
    expect(settings.recommendSites.map((e) => e.id),
        isNot(contains(ids.first)));
    expect(settings.searchSites.map((e) => e.id), isNot(contains(ids.first)));
    expect(settings.sortedSites.map((e) => e.id), contains(ids.first),
        reason: "设置页里还列着");
    settings.setSiteHidden(ids.first, false);
    expect(settings.visibleSites.map((e) => e.id), contains(ids.first));

    settings.siteSort.value = ["js:gone", ids[1]];
    settings.moveSite(ids.last, -100);
    expect(settings.sortedSites.first.id, ids.last);
    expect(settings.siteSort.last, "js:gone");
    expect(settings.version.value, 3);
  });

  test("首页按钮挪位置", () {
    var settings = SiteSettings.forTest();
    settings.moveHomeItem(SiteSettings.homeSync, -10);
    expect(settings.homeSort.first, SiteSettings.homeSync);
    expect(settings.homeSort.length, SiteSettings.homeItems.length);
  });

  test("先选哪个平台：上次的还在就用它，否则第一个", () {
    var sites = Sites.allSites.values.toList();
    expect(SiteSettings.pick(sites, sites[1].id), sites[1]);
    expect(SiteSettings.pick(sites, "gone"), sites.first);
    expect(SiteSettings.pick([], "x"), isNull);
  });
}
