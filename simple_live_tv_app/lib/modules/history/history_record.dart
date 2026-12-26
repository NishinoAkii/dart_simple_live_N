import 'package:simple_live_core/simple_live_core.dart';
import 'package:simple_live_tv_app/app/constant.dart';
import 'package:simple_live_tv_app/models/db/history.dart';

/// 进直播间时要存的观看记录（同手机）：名字、头像、封面、标题、分区跟着这次读到的更新，
/// 这次没读到分区（比如没开播）时留着上次的。[old] 是已有的记录
History historyFromRoom({
  required History? old,
  required String siteId,
  required String roomId,
  required LiveRoomDetail room,
  DateTime? now,
}) {
  var time = now ?? DateTime.now();
  // 哔哩哔哩这里给的是原图，列表用 400 宽的
  var cover = room.cover;
  if (siteId == Constant.kBiliBili &&
      cover.isNotEmpty &&
      !cover.contains("@")) {
    cover = "$cover@400w.jpg";
  }
  if (old != null) {
    return old
      ..userName = room.userName
      ..face = room.userAvatar
      ..updateTime = time
      ..cover = cover
      ..title = room.title
      ..area = room.area ?? old.area;
  }
  return History(
    id: "${siteId}_$roomId",
    roomId: roomId,
    siteId: siteId,
    userName: room.userName,
    face: room.userAvatar,
    updateTime: time,
    cover: cover,
    title: room.title,
    area: room.area,
  );
}
