import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_focus_node.dart';
import 'package:simple_live_tv_app/app/app_style.dart';

/// 遥控器能滚动的一块内容（更新说明、日志）：拿到焦点时上下键滚动，
/// 左右键（[pageKeys] 为 true 时）翻一页；滚到头再按上下键，焦点照常移到旁边的按钮。
/// [child] 里的滚动组件要用同一个 [controller]
class RemoteScrollArea extends StatelessWidget {
  final ScrollController controller;
  final AppFocusNode focusNode;
  final Widget child;

  /// 上下键一次滚多远；为空时 160.w
  final double? step;

  /// 左右键翻页
  final bool pageKeys;
  final bool autofocus;

  const RemoteScrollArea({
    required this.controller,
    required this.focusNode,
    required this.child,
    this.step,
    this.pageKeys = false,
    this.autofocus = false,
    super.key,
  });

  /// 滚动 [delta]；已经在头上滚不动时返回 false
  bool _scroll(double delta) {
    if (!controller.hasClients) {
      return false;
    }
    var position = controller.position;
    var target = (position.pixels + delta)
        .clamp(position.minScrollExtent, position.maxScrollExtent);
    if ((target - position.pixels).abs() < 1) {
      return false;
    }
    controller.animateTo(
      target,
      duration: const Duration(milliseconds: 150),
      curve: Curves.easeOut,
    );
    return true;
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (e is! KeyDownEvent && e is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    var line = step ?? 160.w;
    var page = controller.hasClients
        ? max(line, controller.position.viewportDimension * 0.85)
        : line;
    var key = e.logicalKey;
    if (key == LogicalKeyboardKey.arrowDown) {
      return _scroll(line) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      return _scroll(-line) ? KeyEventResult.handled : KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.pageDown ||
        key == LogicalKeyboardKey.channelDown ||
        (pageKeys && key == LogicalKeyboardKey.arrowRight)) {
      _scroll(page);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.pageUp ||
        key == LogicalKeyboardKey.channelUp ||
        (pageKeys && key == LogicalKeyboardKey.arrowLeft)) {
      _scroll(-page);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: focusNode,
      autofocus: autofocus,
      onKeyEvent: _onKey,
      child: Obx(
        () => Container(
          decoration: BoxDecoration(
            borderRadius: AppStyle.radius16,
            border: Border.all(
              color: focusNode.isFoucsed.value
                  ? Colors.white
                  : Colors.white.withAlpha(40),
              width: 3.w,
            ),
          ),
          padding: AppStyle.edgeInsetsA12,
          child: child,
        ),
      ),
    );
  }
}
