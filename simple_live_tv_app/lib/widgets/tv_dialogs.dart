import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/app_style.dart';
import 'package:simple_live_tv_app/i18n/i18n.dart';

/// 菜单里的一项
typedef TvMenuAction = ({String title, FutureOr<void> Function() onTap});

/// 遥控器用的对话框：操作菜单、能用上下键滚动的长文字
class TvDialogs {
  /// 操作菜单：上下选，确定执行，返回键关闭
  static Future<void> showActions(
    String title,
    List<TvMenuAction> actions, {
    String? subtitle,
  }) async {
    TvMenuAction? picked;
    await Get.dialog(
      AlertDialog(
        backgroundColor: Get.theme.cardColor,
        surfaceTintColor: Colors.transparent,
        shape: RoundedRectangleBorder(borderRadius: AppStyle.radius16),
        title: Text(title, style: AppStyle.titleStyleWhite),
        scrollable: true,
        content: SizedBox(
          width: 720.w,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (subtitle != null && subtitle.isNotEmpty)
                Padding(
                  padding: AppStyle.edgeInsetsH20.copyWith(bottom: 12.w),
                  child: Text(
                    subtitle,
                    style: AppStyle.textStyleWhite.copyWith(
                      fontSize: 24.w,
                      color: Colors.white70,
                    ),
                  ),
                ),
              for (var i = 0; i < actions.length; i++)
                ListTile(
                  title: Text(actions[i].title, style: AppStyle.textStyleWhite),
                  contentPadding: AppStyle.edgeInsetsH20,
                  autofocus: i == 0,
                  shape: RoundedRectangleBorder(
                    borderRadius: AppStyle.radius16,
                  ),
                  focusColor: Colors.white54,
                  onTap: () {
                    picked = actions[i];
                    Get.back();
                  },
                ),
            ],
          ),
        ),
      ),
    );
    await picked?.onTap();
  }
}

/// 能用遥控器上下键滚动的区域：内容超出 [maxHeight] 时，得到焦点后上下键滚动，
/// 滚到头再按就把焦点交出去
class TvScrollArea extends StatefulWidget {
  final Widget child;
  final double maxHeight;
  const TvScrollArea({required this.child, required this.maxHeight, super.key});

  @override
  State<TvScrollArea> createState() => _TvScrollAreaState();
}

class _TvScrollAreaState extends State<TvScrollArea> {
  final _controller = ScrollController();
  final _focusNode = FocusNode();
  var _focused = false;

  @override
  void dispose() {
    _controller.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if ((e is! KeyDownEvent && e is! KeyRepeatEvent) || !_controller.hasClients) {
      return KeyEventResult.ignored;
    }
    var position = _controller.position;
    var step = 120.w;
    if (e.logicalKey == LogicalKeyboardKey.arrowDown &&
        position.pixels < position.maxScrollExtent) {
      _controller.animateTo(
        math.min(position.pixels + step, position.maxScrollExtent),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
      return KeyEventResult.handled;
    }
    if (e.logicalKey == LogicalKeyboardKey.arrowUp && position.pixels > 0) {
      _controller.animateTo(
        math.max(position.pixels - step, 0),
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: _focusNode,
      onKeyEvent: _onKey,
      onFocusChange: (value) => setState(() => _focused = value),
      child: Container(
        constraints: BoxConstraints(maxHeight: widget.maxHeight),
        decoration: BoxDecoration(
          borderRadius: AppStyle.radius8,
          border: Border.all(
            color: _focused ? Colors.white54 : Colors.transparent,
            width: 2.w,
          ),
        ),
        padding: AppStyle.edgeInsetsA8,
        child: Scrollbar(
          controller: _controller,
          thumbVisibility: true,
          child: SingleChildScrollView(
            controller: _controller,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 确认对话框里的两个按钮（默认焦点在 [autofocusConfirm] 指定的那个上）
List<Widget> tvConfirmActions({
  required String confirm,
  String? cancel,
  bool autofocusConfirm = false,
}) =>
    [
      TextButton(
        autofocus: !autofocusConfirm,
        onPressed: () => Get.back(result: false),
        child: Text(cancel ?? "取消".t, style: AppStyle.textStyleWhite),
      ),
      TextButton(
        autofocus: autofocusConfirm,
        onPressed: () => Get.back(result: true),
        child: Text(confirm, style: AppStyle.textStyleWhite),
      ),
    ];
