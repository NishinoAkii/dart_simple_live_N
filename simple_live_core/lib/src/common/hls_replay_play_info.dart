import 'package:simple_live_core/src/common/core_text.dart';
import 'package:simple_live_core/src/common/hls_master.dart';
import 'package:simple_live_core/src/model/live_play_quality.dart';
import 'package:simple_live_core/src/model/live_replay.dart';

/// HLS 回放里“仅音频”一档的清晰度 id
const int kHlsReplayAudioOnlyId = 1;

/// HLS 回放一路码流的清晰度 id：短边 × 1000 + 帧率
/// （1080p60 为 1080060），仅音频为 [kHlsReplayAudioOnlyId]。
/// 同一画面在不同频道、不同回放里 id 相同，与在列表里的位置无关
int hlsReplayQualityId(HlsVariant variant) {
  if (variant.audioOnly) {
    return kHlsReplayAudioOnlyId;
  }
  var level = hlsLevel(variant);
  return level.height * 1000 + level.fps;
}

/// 由主播放列表的码流做出回放的播放信息。
///
/// 清晰度按 [sortHlsVariants] 排序，只有真正的源画（[HlsVariant.source]）
/// 加“(源画)”。[qualityId] 为空时播放第一档；列表里没有这一档时取高度、
/// 帧率最接近的画面（[pickHlsVariant]，请求的不是仅音频时不选仅音频），
/// 并在 notice 里说明。列表里没有、也不是这种 id 的请求（别的格式的清晰度）
/// 当作没有请求
LiveReplayPlayInfo hlsReplayPlayInfo(
  List<HlsVariant> parsed,
  int? qualityId, {
  Map<String, String> headers = const {},
}) {
  var variants = sortHlsVariants(parsed);
  var qualities = <LiveReplayQuality>[];
  var levels = <LivePlayQuality>[];
  for (var v in variants) {
    var id = hlsReplayQualityId(v);
    // 同一画面有两路（如 H.265 和 H.264）时后面的一路加一，id 不重复
    while (qualities.any((e) => e.id == id)) {
      id++;
    }
    var name = v.audioOnly ? "仅音频" : v.name;
    if (v.source) {
      name = "{name}(源画)".tf({"name": name});
    }
    qualities.add(LiveReplayQuality(id: id, name: name));
    levels.add(
      LivePlayQuality(quality: name, data: v.id, audioOnly: v.audioOnly),
    );
  }
  var index = 0;
  var notice = "";
  var want = qualityId;
  if (want != null) {
    index = qualities.indexWhere((e) => e.id == want);
    if (index < 0 && want < 1000 && want != kHlsReplayAudioOnlyId) {
      // 不是“短边 × 1000 + 帧率”：播放第一档，不提示
      index = 0;
    } else if (index < 0) {
      var audio = want == kHlsReplayAudioOnlyId;
      var pick = pickHlsVariant(
        variants,
        levels,
        LivePlayQuality(
          quality: audio ? "仅音频" : "${want ~/ 1000}p${want % 1000}",
          data: null,
          audioOnly: audio,
        ),
      );
      index = pick == null ? 0 : variants.indexOf(pick.variant);
      notice = pick?.servedNote ?? "";
    }
  }
  return LiveReplayPlayInfo(
    url: variants[index].url,
    headers: headers,
    qualities: qualities,
    quality: qualities[index].id,
    notice: notice,
  );
}
