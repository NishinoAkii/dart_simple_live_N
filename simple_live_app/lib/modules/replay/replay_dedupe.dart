import 'package:simple_live_app/app/danmaku_dedupe.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 回放弹幕的重复过滤：设置和直播间的一样（见 [DanmakuDedupeFilter]），
/// 在关键词屏蔽之后（读分段时已经去掉）、上屏之前（ReplayController._emit）调用。
///
/// 时间用弹幕在视频里的时间（[LiveReplayDanmaku.progress]）：倍速播放时
/// “10 秒内”也是视频里的 10 秒。拖动进度时清屏，这里也跟着清空。
class ReplayDanmakuDedupe {
  ReplayDanmakuDedupe({
    required this.options,
    required this.siteId,
    int maxEntries = 20000,
  }) : _window = DanmakuRepeatWindow(maxEntries: maxEntries);

  final DanmakuDedupeOptions Function() options;
  final String Function() siteId;
  final DanmakuRepeatWindow _window;

  /// [isSelf] 返回 true 的（自己发的）不过滤，也不计数；只在开着过滤时才问
  DanmakuRepeat check(LiveReplayDanmaku item, {bool Function()? isSelf}) {
    var o = options();
    if (!o.enabled || (isSelf?.call() ?? false)) {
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

/// 回放里认人：和回放的“同一用户发送的弹幕”一样按 [LiveReplayDanmaku.sender] 比
/// 比，没有时按名字，都没有时返回 null（不过滤）
String? replayPersonKey(String siteId, LiveReplayDanmaku item) {
  if (item.sender.isNotEmpty) {
    return "$siteId\u0001#${item.sender}";
  }
  if (item.senderName.isNotEmpty) {
    return "$siteId\u0001${item.senderName}";
  }
  return null;
}
