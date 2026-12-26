import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

/// 左右滑动移走的卡片（视频上的 SC 和礼物）。
///
/// 卡片本身不挡触点：点击、上下滑动照样落到下面的画面（点一下出控制栏，
/// 左右两边上下滑调亮度和音量）。横着滑时这里的横向拖动和画面的手势一起竞争，
/// 先横着滑开的归这里，画面不会再按上下滑处理。子组件要包 [IgnorePointer]，
/// 否则它自己会接住触点，下面的画面就收不到了
class SwipeAway extends StatefulWidget {
  final Widget child;

  /// 滑出去以后调用，由调用方把这张卡片从列表里拿掉
  final VoidCallback onSwiped;

  const SwipeAway({required this.child, required this.onSwiped, super.key});

  /// 滑过卡片宽度的这个比例就移走
  static const double distance = 0.35;

  /// 甩得够快（逻辑像素每秒）时距离不够也移走
  static const double flingSpeed = 700;

  @override
  State<SwipeAway> createState() => _SwipeAwayState();
}

class _SwipeAwayState extends State<SwipeAway>
    with SingleTickerProviderStateMixin {
  /// 横向位移，按卡片宽度算（1 = 一整张卡片宽）
  late final AnimationController _offset = AnimationController(
    vsync: this,
    lowerBound: -1.5,
    upperBound: 1.5,
    value: 0,
    duration: const Duration(milliseconds: 200),
  );

  double _startX = 0;
  bool _dragging = false;
  bool _gone = false;

  double get _width {
    var size = context.size;
    return size == null || size.width <= 0 ? 240 : size.width;
  }

  void _start(DragStartDetails d) {
    if (_gone) {
      return;
    }
    _dragging = true;
    _startX = d.globalPosition.dx;
    _offset.stop();
  }

  void _update(DragUpdateDetails d) {
    if (!_dragging) {
      return;
    }
    _offset.value = (d.globalPosition.dx - _startX) / _width;
  }

  void _end(DragEndDetails d) {
    _finish(d.velocity.pixelsPerSecond.dx);
  }

  void _cancel() {
    _finish(0);
  }

  void _finish(double speed) {
    if (!_dragging) {
      return;
    }
    _dragging = false;
    var value = _offset.value;
    var fling = speed.abs() >= SwipeAway.flingSpeed &&
        (value == 0 || speed.sign == value.sign);
    if (value.abs() < SwipeAway.distance && !fling) {
      _offset.animateTo(0, curve: Curves.easeOut);
      return;
    }
    _gone = true;
    var side = value != 0 ? value.sign : speed.sign;
    _offset.animateTo(side * 1.2, curve: Curves.easeOut).whenCompleteOrCancel(
      () {
        if (mounted) {
          widget.onSwiped();
        }
      },
    );
  }

  @override
  void dispose() {
    _offset.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      // 收到触点，同时不挡住下面的画面
      behavior: HitTestBehavior.translucent,
      // 从按下的位置算起，卡片跟着手指走
      dragStartBehavior: DragStartBehavior.down,
      onHorizontalDragStart: _start,
      onHorizontalDragUpdate: _update,
      onHorizontalDragEnd: _end,
      onHorizontalDragCancel: _cancel,
      child: AnimatedBuilder(
        animation: _offset,
        // 结构一直不变：换结构会重建卡片，滑入动画会重放
        builder: (_, child) {
          var value = _offset.value;
          return FractionalTranslation(
            translation: Offset(value, 0),
            child: Opacity(
              opacity: (1 - value.abs()).clamp(0.0, 1.0),
              child: child,
            ),
          );
        },
        child: widget.child,
      ),
    );
  }
}
