import 'package:simple_live_core/src/model/live_play_url.dart';
import 'package:simple_live_core/src/model/live_replay.dart';

/// 回放可以交给 iOS 系统画中画（AVPlayer）播放的平台
///
/// 和 [LiveReplaySite] 分开：AVPlayer 只能播 HLS（m3u8）和整段 MP4，
/// 平台平时给 DASH 时要另取地址；没有实现这个接口、或返回 null 时，App 改用 mpv 画中画。
abstract interface class LiveReplayAvPlayerSite {
  /// 回放某个分P给 AVPlayer 用的地址（urls 里是 m3u8 或整段 MP4，按优先顺序）
  ///
  /// [qualityId] 为 App 里当前选的清晰度，平台没有对应的 HLS/MP4 时可以给较低的清晰度
  Future<LivePlayUrl?> getReplayAvPlayerUrl({
    required LiveReplayDetail detail,
    required LiveReplayPart part,
    int? qualityId,
  });
}
