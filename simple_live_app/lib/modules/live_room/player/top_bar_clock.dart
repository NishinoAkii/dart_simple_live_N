import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

/// 全屏顶部栏右边一组按键前面的时间：全屏时系统的状态栏、任务栏都看不到了。
/// 每到整分钟走一次；手机、平板按系统的 12/24 小时制，电脑上用 24 小时制。
/// 比标题小一号、稍淡，数字等宽（分钟变了不左右跳），看着不像标题的一部分
class TopBarClock extends StatefulWidget {
  /// 测试时换成假的时间
  final DateTime Function() now;
  const TopBarClock({this.now = DateTime.now, super.key});

  static const TextStyle style = TextStyle(
    color: Color(0xD9FFFFFF),
    fontSize: 13,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// 和标题之间的间隔
  static const double gap = 12;

  static String format(BuildContext context, TimeOfDay time) {
    var use24 = MediaQuery.alwaysUse24HourFormatOf(context) ||
        !(Platform.isAndroid || Platform.isIOS);
    return MaterialLocalizations.of(context)
        .formatTimeOfDay(time, alwaysUse24HourFormat: use24);
  }

  /// 最宽时占多宽（含和标题之间的间隔）：顶部栏按它决定放不放得下
  static double widthOf(BuildContext context) {
    var painter = TextPainter(
      text: TextSpan(
        text: format(context, const TimeOfDay(hour: 22, minute: 58)),
        style: style,
      ),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    var width = painter.width;
    painter.dispose();
    return width + gap;
  }

  @override
  State<TopBarClock> createState() => _TopBarClockState();
}

class _TopBarClockState extends State<TopBarClock> with WidgetsBindingObserver {
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _schedule();
  }

  /// 到下一个整分钟。按这一分钟里过了多少算，不按日期推算（夏令时切换那天也对）
  void _schedule() {
    var now = widget.now();
    var passed = Duration(
      seconds: now.second,
      milliseconds: now.millisecond,
      microseconds: now.microsecond,
    );
    _timer?.cancel();
    _timer = Timer(const Duration(minutes: 1) - passed, () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  /// 锁屏、休眠时计时器停着：回到前台马上刷新，改了系统时间也跟着变
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && mounted) {
      setState(() {});
      _schedule();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.only(left: TopBarClock.gap),
      child: Text(
        TopBarClock.format(context, TimeOfDay.fromDateTime(widget.now())),
        maxLines: 1,
        softWrap: false,
        style: TopBarClock.style,
      ),
    );
  }
}
