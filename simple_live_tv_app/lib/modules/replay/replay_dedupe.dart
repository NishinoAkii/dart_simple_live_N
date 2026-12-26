import 'package:simple_live_tv_app/app/danmaku_dedupe.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 回放弹幕的重复过滤（照手机版 replay_dedupe.dart）：设置和直播间的一样，
/// 时间用弹幕在视频里的时间（[LiveReplayDanmaku.progress]）。拖动进度清屏时也清空
class ReplayDanmakuDedupe {
  ReplayDanmakuDedupe({
    required this.options,
    required this.siteId,
    int maxEntries = 20000,
  }) : _window = DanmakuRepeatWindow(maxEntries: maxEntries);

  final DanmakuDedupeOptions Function() options;
  final String Function() siteId;
  final DanmakuRepeatWindow _window;

  DanmakuRepeat check(LiveReplayDanmaku item) {
    var o = options();
    if (!o.enabled) {
      return DanmakuRepeat.none;
    }
    var text = normalizeDanmakuText(item.content, emotes: item.emotes);
    String key;
    if (o.byUser) {
      var person = replayPersonKey(siteId(), item);
      if (person == null) {
        return DanmakuRepeat.none;
      }
      key = "$person\u0002$text";
    } else {
      key = text;
    }
    return danmakuRepeatVerdict(key, item.progress, o, _window);
  }

  void clear() => _window.clear();
}

/// 回放里认人：按发送者 id，没有时按名字，都没有时返回 null（不过滤）
String? replayPersonKey(String siteId, LiveReplayDanmaku item) {
  if (item.sender.isNotEmpty) {
    return "$siteId\u0001#${item.sender}";
  }
  if (item.senderName.isNotEmpty) {
    return "$siteId\u0001${item.senderName}";
  }
  return null;
}
