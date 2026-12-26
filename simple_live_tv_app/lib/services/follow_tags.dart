import 'package:simple_live_tv_app/models/db/follow_user.dart';
import 'package:simple_live_tv_app/models/db/follow_user_tag.dart';

// 一个关注可以在几个标签里：标签的成员（[FollowUserTag.userId]）里都有它，
// [FollowUser.tag] 存其中一个（官方版和旧版只认这一个），没有标签时是“全部”。
// 关注记录和标签的格式都不变

/// 一个关注所在的标签，按 [tags] 的顺序：成员里有它的，加上它自己记着的那个标签
/// （[FollowUser.tag] 只存一个，官方版和旧版只认这一个）。同一个标签只算一次
List<FollowUserTag> followTagsOf(FollowUser item, List<FollowUserTag> tags) {
  var seen = <String>{};
  return [
    for (var t in tags)
      if ((t.userId.contains(item.id) ||
              (item.tag != "全部" && t.tag == item.tag)) &&
          seen.add(t.id))
        t,
  ];
}

/// 改了标签以后单个标签字段存哪个：[current] 还在 [memberOf] 里就不变，
/// 否则存第一个（按标签的顺序），一个都没有时存“全部”
String primaryFollowTag(String current, List<FollowUserTag> memberOf) {
  if (memberOf.any((t) => t.tag == current)) return current;
  return memberOf.isEmpty ? "全部" : memberOf.first.tag;
}
