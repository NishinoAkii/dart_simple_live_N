import 'package:dart_quickjs/dart_quickjs.dart';
import 'package:simple_live_core/src/scripts/crypto_js.dart' as crypto_js;

class DouyuSign {
  static const String kCryptoJs = crypto_js.kCryptoJs;

  /// [now] 是斗鱼那边的时间（签名里的 tt）：差得多了取流接口回“时间戳错误”
  static String getSign(String html, String rid, {required DateTime now}) {
    JsRuntime flutterJs = JsRuntime(
      memoryLimit: 4 * 1024 * 1024,
      maxStackSize: 64 * 1024,
    );

    flutterJs.eval(kCryptoJs);

    var did = "10000000000000000000000000001501";
    var time = (now.millisecondsSinceEpoch / 1000).round();
    flutterJs.eval(html);
    var data = flutterJs.eval("ub98484234('$rid','$did','$time')");
    flutterJs.dispose();
    return data;
  }
}
