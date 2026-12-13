import 'package:simple_live_core/src/model/live_replay.dart';

/// 支持直播回放的平台
///
/// 只包含主播账号自己发布的直播回放，不包含其他人上传的录播。
abstract interface class LiveReplaySite {
  /// 读取直播间主播的直播回放，[keyword] 为空时按时间倒序。
  ///
  /// [uploaderId] 不为空时改从该账号的全部投稿里读取，
  /// 此时忽略 [source]。
  Future<LiveReplayResult> getReplays({
    required String roomId,
    int page = 1,
    String keyword = "",
    LiveReplaySource source = LiveReplaySource.replay,
    String? uploaderId,
  });

  /// 可选的视频线路，第一项为平台分配
  List<LiveReplayLine> get replayLines;

  /// 列表上方两个来源的名称（如“直播回放”“直播录像”）
  Map<LiveReplaySource, String> get replaySourceNames;

  /// 读取回放详情（分段等）
  Future<LiveReplayDetail> getReplayDetail({required String replayId});

  /// 读取播放地址，[qualityId] 为空时使用最高可用清晰度，[line] 为 [replayLines] 的 id
  Future<LiveReplayPlayInfo> getReplayPlayInfo({
    required LiveReplayDetail detail,
    required LiveReplayPart part,
    int? qualityId,
    String line = "",
  });

  /// 弹幕按时间分段读取，每段时长（毫秒）
  int get replayDanmakuSegmentMs;

  /// 搜索弹幕时是否读取整场的弹幕；为 false 时只在已读取的部分里搜索
  /// （有的平台每次只能读半分钟左右，读完一整场请求太多）
  bool get replayDanmakuSearchAll;

  /// 弹幕 [danmaku] 是否由用户 [userId] 发送
  bool isDanmakuSentBy(LiveReplayDanmaku danmaku, String userId);

  /// 查找用户：可以是用户 id、个人空间链接或用户名。
  /// 返回（用户 id, 用户名），找不到时为 null
  Future<(String, String)?> findReplayUser(String query);

  /// 读取第 [segmentIndex] 段（从 1 开始）弹幕
  Future<List<LiveReplayDanmaku>> getReplayDanmaku({
    required LiveReplayDetail detail,
    required LiveReplayPart part,
    required int segmentIndex,
  });
}
