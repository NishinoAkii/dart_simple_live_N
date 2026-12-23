import 'package:flutter/widgets.dart';
import 'package:simple_live_app/widgets/floating_header.dart';

/// 主播信息和标签栏浮在聊天列表上时，它们占的高度：聊天页里贴着顶部的按键、
/// 公告卡片、身份提示按它往下让，列表顶上按它留白（消息多时从浮层下面滚过）。
/// 不浮着时（平板、电脑的侧栏，或者设置里关闭了半透明）为 0
class ChatTopInset extends InheritedWidget {
  final double top;
  const ChatTopInset({required this.top, required super.child, super.key});

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ChatTopInset>()?.top ?? 0;

  @override
  bool updateShouldNotify(ChatTopInset oldWidget) => oldWidget.top != top;
}

/// 手机竖屏播放器下面这一块：[header]（主播信息、标签栏）叠在 [body]（标签页）上面。
///
/// 量出 [header] 的高度交给 [body]。[translucent] 时（设置里默认开启）[header]
/// 半透明，聊天页伸到它下面，聊天从下面滚过；关闭时标签页整个让开，和排在下面一样。
/// [collapsed]（弹出键盘、手机上开着表情面板）时 [header] 收起，照常排。几种情况组件
/// 结构一样，切换时输入框不失去焦点，聊天列表也不重建
class PhoneChatArea extends StatefulWidget {
  final bool translucent;
  final bool collapsed;
  final Widget Function(bool floats) header;
  final Widget Function(double top, bool floats) body;
  const PhoneChatArea({
    required this.translucent,
    required this.collapsed,
    required this.header,
    required this.body,
    super.key,
  });

  @override
  State<PhoneChatArea> createState() => _PhoneChatAreaState();
}

class _PhoneChatAreaState extends State<PhoneChatArea> {
  /// 上次量到的高度：换直播间时先按它排，不用等量完的下一帧（几个直播间的这两行一样高）
  static double _lastHeight = 0;

  /// 展开时 [header] 的高度。收起时（高度为 0）不更新：收起、展开都马上按对的高度排，
  /// 不会有一帧标签页顶到浮层下面
  double _height = _lastHeight;

  @override
  Widget build(BuildContext context) {
    var top = widget.collapsed ? 0.0 : _height;
    var floats = widget.translucent && top > 0;
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.body(top, floats),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          child: MeasureSize(
            onChange: (size) {
              if (!mounted || widget.collapsed || size.height <= 0) {
                return;
              }
              _lastHeight = size.height;
              if (size.height != _height) {
                setState(() => _height = size.height);
              }
            },
            child: widget.header(floats),
          ),
        ),
      ],
    );
  }
}
