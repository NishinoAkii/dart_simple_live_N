import 'package:get/get.dart';
import 'package:simple_live_tv_app/modules/live_room/live_room_playback.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_data.dart';
import 'package:simple_live_tv_app/services/watch_time/watch_time_service.dart';

/// 直播间的观看时长（同手机）：读到了这个直播间的信息、主播在播（或轮播）、
/// 没有暂停时算在看。进入后台自动暂停（设置里的选项）后不算；换直播间时先清掉信息，
/// 上一个直播间这一段记完
class RoomWatchTime {
  RoomWatchTime(this.room);

  final LiveRoomPlayback room;
  final WatchTimeRecorder _recorder = WatchTimeRecorder();
  Worker? _worker;

  void start() {
    _worker?.dispose();
    _worker = everAll(
      [room.detail, room.liveStatus, room.livePause.paused],
      (_) => _update(),
    );
    _update();
  }

  void _update() {
    var detail = room.detail.value;
    if (detail == null ||
        !room.liveStatus.value ||
        room.livePause.paused.value) {
      _recorder.update(null);
      return;
    }
    var site = room.site;
    var roomId = room.roomId;
    _recorder.update(
      WatchTimeRoomInfo(
        id: "${site.id}_$roomId",
        siteId: site.id,
        roomId: roomId,
        userName: detail.userName,
        face: detail.userAvatar,
      ),
    );
  }

  void dispose() {
    _worker?.dispose();
    _worker = null;
    _recorder.dispose();
  }
}
