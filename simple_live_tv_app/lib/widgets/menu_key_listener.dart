import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:simple_live_tv_app/services/live_notice_service.dart';

/// 遥控器菜单键（键盘 M）：焦点在 [child] 里时按下调用 [onMenu]。
/// 有开播提示显示时让给提示层（切到开播的直播间）
class MenuKeyListener extends StatelessWidget {
  final Widget child;
  final void Function()? onMenu;
  const MenuKeyListener({required this.child, this.onMenu, super.key});

  @override
  Widget build(BuildContext context) {
    var callback = onMenu;
    if (callback == null) {
      return child;
    }
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, e) {
        if (e is KeyDownEvent &&
            LiveNoticeService.isMenuKey(e.logicalKey) &&
            !LiveNoticeService.blocksMenuKey(e.logicalKey)) {
          callback();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: child,
    );
  }
}
