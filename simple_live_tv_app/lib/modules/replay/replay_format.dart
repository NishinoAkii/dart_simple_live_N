import 'package:simple_live_tv_app/i18n/i18n.dart';

/// 回放相关的显示格式（照手机版 replay_format.dart）
class ReplayFormat {
  static const _weekdays = ["周一", "周二", "周三", "周四", "周五", "周六", "周日"];

  /// 2026-10-20 周一 20:00
  static String dateTime(DateTime time, {bool withTime = true}) {
    String two(int v) => v.toString().padLeft(2, "0");
    var text =
        "${time.year}-${two(time.month)}-${two(time.day)} ${_weekdays[time.weekday - 1].t}";
    if (withTime && (time.hour != 0 || time.minute != 0)) {
      text += " ${two(time.hour)}:${two(time.minute)}";
    }
    return text;
  }

  /// 今天 / 昨天 / N 天前，超过一周不显示
  static String relativeDay(DateTime time, {DateTime? now}) {
    var n = now ?? DateTime.now();
    var today = DateTime(n.year, n.month, n.day);
    var day = DateTime(time.year, time.month, time.day);
    var diff = today.difference(day).inDays;
    if (diff == 0) {
      return "今天".t;
    }
    if (diff == 1) {
      return "昨天".t;
    }
    if (diff > 1 && diff < 7) {
      return "{diff}天前".tf({"diff": diff});
    }
    return "";
  }

  /// 1:02:03 / 45:12；`withHours` 时不足一小时也显示小时（与总时长对齐）
  static String duration(int seconds, {bool withHours = false}) {
    String two(int v) => v.toString().padLeft(2, "0");
    if (seconds < 0) {
      seconds = 0;
    }
    var h = seconds ~/ 3600;
    var m = (seconds % 3600) ~/ 60;
    var s = seconds % 60;
    return h > 0 || withHours
        ? "$h:${two(m)}:${two(s)}"
        : "${two(m)}:${two(s)}";
  }

  /// 2.3万 / 1234（英文界面为 2.3K、1.2M）
  static String count(int value) {
    if (value < 10000) {
      return value.toString();
    }
    var unit = "万".t;
    if (unit.codeUnits.any((c) => c > 0x7f)) {
      return value >= 100000000
          ? "${(value / 100000000.0).toStringAsFixed(1)}${"亿".t}"
          : "${(value / 10000.0).toStringAsFixed(1)}$unit";
    }
    if (value >= 1000000000) {
      return "${(value / 1000000000.0).toStringAsFixed(1)}B";
    }
    return value >= 1000000
        ? "${(value / 1000000.0).toStringAsFixed(1)}M"
        : "${(value / 1000.0).toStringAsFixed(1)}K";
  }

  /// 去掉标题里重复的“【直播回放】”前缀，便于阅读
  static String cleanTitle(String title) {
    return title
        .replaceFirst(RegExp(r'^\s*[【\[]\s*直播回放\s*[】\]]\s*'), "")
        .trim();
  }

  /// P3 / P3 标题；只是序号或与视频标题相同时只显示序号
  static String partLabel(String partTitle, int index, String videoTitle) {
    var name = partTitle.trim();
    if (name.isEmpty ||
        name == "${index + 1}" ||
        name == videoTitle.trim() ||
        name == cleanTitle(videoTitle)) {
      return "P${index + 1}";
    }
    return "P${index + 1} $name";
  }
}
