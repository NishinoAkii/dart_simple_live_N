import 'package:simple_live_app/app/sites.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 一个直播间的回放从哪里读取
class ReplaySourceInfo {
  /// 读取回放的平台
  final Site site;

  /// 另外指定的回放来源账号（用户 id, 用户名），没有时为 null
  final (String, String)? uploader;
  const ReplaySourceInfo(this.site, this.uploader);

  LiveReplaySite get replaySite => site.liveSite as LiveReplaySite;
}

/// 平台自己有直播回放
bool siteHasNativeReplay(Site site) => site.liveSite is LiveReplaySite;

/// 解析直播间的回放来源。
/// 平台自己有回放时读平台的回放，没有回放的平台返回 null。
ReplaySourceInfo? resolveReplaySource(Site roomSite, String roomId) {
  // 直播源（.live.js）v1 不支持回放
  if (roomSite.isScript) {
    return null;
  }
  if (siteHasNativeReplay(roomSite)) {
    return ReplaySourceInfo(roomSite, null);
  }
  return null;
}

/// 播放某条回放用的平台：优先用记录下来的来源，其次按直播间当前的设置
Site replayPlaybackSite(Site roomSite, String roomId, String? sourceSiteId) {
  var recorded = sourceSiteId == null || sourceSiteId.isEmpty
      ? null
      : Sites.allSites[sourceSiteId];
  if (recorded != null && siteHasNativeReplay(recorded)) {
    return recorded;
  }
  var resolved = resolveReplaySource(roomSite, roomId)?.site;
  if (resolved != null) {
    return resolved;
  }
  if (siteHasNativeReplay(roomSite)) {
    return roomSite;
  }
  return roomSite;
}

