import 'package:simple_live_core/src/model/live_message.dart';

/// 回放来源
enum LiveReplaySource {
  /// 平台自动生成的直播回放
  replay,

  /// 主播自己上传的直播录像
  upload,
}

/// 播放回放时可选的视频线路（CDN）
class LiveReplayLine {
  /// 空字符串表示使用平台分配的线路
  final String id;
  final String name;
  const LiveReplayLine(this.id, this.name);
}

/// 直播回放（主播账号自己发布的直播录像）
class LiveReplayItem {
  /// 回放 id
  final String id;
  final String title;
  final String cover;

  /// 时长（秒）
  final int duration;

  /// 发布时间
  final DateTime publishTime;

  /// 从标题中解析出的开播时间，没有时为空
  final DateTime? liveTime;
  final int danmakuCount;
  final int viewCount;
  final String userName;

  /// 平台自动生成的直播回放；否则是主播自己上传的直播录像
  final bool official;

  LiveReplayItem({
    required this.id,
    required this.title,
    required this.cover,
    required this.duration,
    required this.publishTime,
    this.liveTime,
    this.danmakuCount = 0,
    this.viewCount = 0,
    this.userName = "",
    this.official = false,
  });

  /// 用于显示的日期：优先开播时间，其次发布时间
  DateTime get displayTime => liveTime ?? publishTime;
}

class LiveReplayResult {
  final List<LiveReplayItem> items;
  final bool hasMore;
  LiveReplayResult({required this.items, required this.hasMore});
}

/// 回放的分段（分 P）
class LiveReplayPart {
  /// 分段 id
  final String id;
  final String title;

  /// 时长（秒）
  final int duration;
  final int index;
  LiveReplayPart({
    required this.id,
    required this.title,
    required this.duration,
    required this.index,
  });
}

class LiveReplayDetail {
  final String id;
  final String title;
  final String cover;
  final String description;
  final String userId;
  final String userName;
  final String userAvatar;
  final DateTime publishTime;
  final DateTime? liveTime;
  final int danmakuCount;
  final int viewCount;
  final List<LiveReplayPart> parts;

  /// 平台内部使用的数据
  final dynamic data;

  LiveReplayDetail({
    required this.id,
    required this.title,
    required this.cover,
    required this.description,
    required this.userId,
    required this.userName,
    required this.userAvatar,
    required this.publishTime,
    this.liveTime,
    required this.danmakuCount,
    required this.viewCount,
    required this.parts,
    this.data,
  });

  DateTime get displayTime => liveTime ?? publishTime;
}

class LiveReplayQuality {
  final int id;
  final String name;

  /// 清晰度角标，如“登录”；没有时为 null。
  /// 只用于显示，能不能选看 [available]
  final String? badge;

  /// 当前账号能否选择这个清晰度。
  /// 为 false 时界面置灰，点按时提示 [unavailableHint]
  final bool available;

  /// 不能选择时的说明，如“登录后可选”
  final String? unavailableHint;

  LiveReplayQuality({
    required this.id,
    required this.name,
    this.badge,
    this.available = true,
    this.unavailableHint,
  });
}

class LiveReplayPlayInfo {
  /// 可直接交给播放器的地址（音视频分离时为 mpv 的 edl:// 组合地址）
  final String url;

  /// 同一内容的备用地址，按优先顺序排好；[url] 加载不出来时播放器依次改用。
  /// 平台只给一个地址时为空
  final List<String> backupUrls;
  final Map<String, String> headers;
  final List<LiveReplayQuality> qualities;

  /// 实际播放的清晰度（请求的清晰度不可用时是改用的那个）
  final int quality;

  /// 请求的清晰度不能播放、改播了其他清晰度时的说明
  /// 由界面提示；为空时不提示
  final String notice;

  LiveReplayPlayInfo({
    required this.url,
    this.backupUrls = const [],
    required this.headers,
    required this.qualities,
    required this.quality,
    this.notice = "",
  });

  /// [url] 和 [backupUrls]，按改用的顺序
  List<String> get urls => [url, ...backupUrls];
}

/// 回放弹幕
class LiveReplayDanmaku {
  /// 出现时间（毫秒）
  final int progress;
  final String content;

  /// RGB 颜色
  final int color;

  /// 1~3 滚动，4 底部，5 顶部
  final int mode;

  /// 发送者标识（用户 ID），用于查看同一人发的弹幕
  final String sender;

  /// 发送者显示名称，平台没有给出时为空
  final String senderName;

  /// 弹幕里的表情图片（同 [LiveMessage.emotes]），平台没有给出时为空
  final List<LiveEmote>? emotes;

  /// 平台的弹幕 id，没有时为空
  final String id;
  LiveReplayDanmaku({
    required this.progress,
    required this.content,
    required this.color,
    required this.mode,
    this.sender = "",
    this.senderName = "",
    this.emotes,
    this.id = "",
  });
}


/// 从回放标题中解析开播时间，如“2026年10月20日20点场”“2026-10-20 20:30”
DateTime? parseReplayLiveTime(String title) {
  var full = RegExp(
    r'(20\d{2})\s*[年\-./]\s*(\d{1,2})\s*[月\-./]\s*(\d{1,2})\s*日?\s*(?:(\d{1,2})\s*[:：点时]\s*(\d{1,2})?)?',
  ).firstMatch(title);
  if (full != null) {
    var year = int.parse(full.group(1)!);
    var month = int.parse(full.group(2)!);
    var day = int.parse(full.group(3)!);
    var hour = int.tryParse(full.group(4) ?? "") ?? 0;
    var minute = int.tryParse(full.group(5) ?? "") ?? 0;
    if (month >= 1 && month <= 12 && day >= 1 && day <= 31 && hour < 24) {
      return DateTime(year, month, day, hour, minute);
    }
  }
  return null;
}

/// 标题看起来是主播自己上传的直播录像（不含切片、剪辑）
bool isAnchorRecordingTitle(String title) {
  if (RegExp(r'切片|剪辑|精华|集锦').hasMatch(title)) {
    return false;
  }
  return RegExp(r'直播(回放|录像|录屏|记录|存档)|录播').hasMatch(title);
}

/// 解析“2.5万”“1.1亿”“7334”形式的数量
int parseReplayCount(String text) {
  var t = text.trim();
  var unit = 1.0;
  if (t.endsWith("万")) {
    unit = 1e4;
    t = t.substring(0, t.length - 1);
  } else if (t.endsWith("亿")) {
    unit = 1e8;
    t = t.substring(0, t.length - 1);
  }
  var v = double.tryParse(t);
  return v == null ? 0 : (v * unit).round();
}

/// 解析“1:02:03”“45:12”形式的时长为秒
int parseReplayDuration(String text) {
  var parts = text.split(':').map((e) => int.tryParse(e.trim()) ?? 0).toList();
  var seconds = 0;
  for (var part in parts) {
    seconds = seconds * 60 + part;
  }
  return seconds;
}
