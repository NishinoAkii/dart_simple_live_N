import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_tv_app/modules/live_room/player/stream_tuning.dart';

void main() {
  test("网络直播的协议白名单：只有 http(s)、tcp、tls、crypto", () {
    for (var hls in [true, false]) {
      var lavf = StreamTuning.mpvOptions(hls: hls)['demuxer-lavf-o']!;
      var list = RegExp(r'protocol_whitelist=\[([^\]]*)\]')
          .firstMatch(lavf)![1]!
          .split(',');
      expect(list, unorderedEquals(['tcp', 'tls', 'http', 'https', 'crypto']));
      for (var p in ['file', 'data', 'concat', 'subfile', 'udp', 'rtp']) {
        expect(list, isNot(contains(p)));
      }
      // 分段没有扩展名的平台（Steam、YouTube 中转）要用；file 不在白名单里
      expect(lavf, contains('allowed_extensions=ALL'));
    }
  });

  test("YouTube 1080p 以上几档的合成地址：按整段到达的流对待，线路名留空", () {
    const edl = "edl://!new_stream;!no_clip;!no_chapters;%27%http://127.0.0.1:50/yta/3/v;"
        "!new_stream;!no_clip;!no_chapters;%27%http://127.0.0.1:50/yta/3/a";
    expect(StreamTuning.isSegmented(edl), isTrue);
    expect(StreamTuning.isHls(edl), isFalse);
    expect(StreamTuning.lineNode(edl), "");
    // HLS 照旧算；连续的流（FLV）不算
    expect(StreamTuning.isSegmented("https://a.example/live/x.m3u8?t=1"), isTrue);
    expect(StreamTuning.isSegmented("https://a.example/live/x.flv"), isFalse);
    expect(StreamTuning.isSegmented("http://127.0.0.1:50/yt/3/index.m3u8"), isTrue);
    // 网络参数照分段流的来（全部线路都是分段流时）
    expect(StreamTuning.segmented([edl]), isTrue);
    expect(StreamTuning.segmented([edl, "https://a.example/live/x.flv"]), isFalse);
    expect(StreamTuning.segmented(const []), isFalse);
    // 线路列表里的类型
    expect(StreamTuning.lineKind(edl), "DASH");
    expect(StreamTuning.lineKind("https://a.example/live/x.flv?t=1"), "FLV");
    expect(StreamTuning.lineKind("https://a.example/live/x.m3u8"), "HLS");
  });

  test("强制使用 HTTPS：平台的地址换成 https，本机中转的地址不动", () {
    expect(StreamTuning.forceHttps("http://a.example/live/x.flv"),
        "https://a.example/live/x.flv");
    expect(StreamTuning.forceHttps("https://a.example/live/x.flv"),
        "https://a.example/live/x.flv");
    const relay = "http://127.0.0.1:50/yt/3/index.m3u8";
    expect(StreamTuning.forceHttps(relay), relay);
    const edl = "edl://!new_stream;!no_clip;!no_chapters;%27%http://127.0.0.1:50/yta/3/v;"
        "!new_stream;!no_clip;!no_chapters;%27%http://127.0.0.1:50/yta/3/a";
    expect(StreamTuning.forceHttps(edl), edl);
  });
}
