import 'package:flutter/widgets.dart';
import 'package:flutter/material.dart' show DefaultTabController, TabController;

/// 放在 TabBarView 的某一页里：这一页（第 [index] 个标签）被切到时调用 [onShown]。
/// 每切到一次调用一次；一直停在这一页时不重复调用
class ShownInTab extends StatefulWidget {
  final int index;
  final VoidCallback onShown;
  final Widget child;
  const ShownInTab({
    required this.index,
    required this.onShown,
    required this.child,
    super.key,
  });

  @override
  State<ShownInTab> createState() => _ShownInTabState();
}

class _ShownInTabState extends State<ShownInTab> {
  TabController? _controller;
  bool _selected = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    var controller = DefaultTabController.maybeOf(context);
    if (controller == _controller) {
      return;
    }
    _controller?.removeListener(_check);
    _controller = controller;
    controller?.addListener(_check);
    _check();
  }

  @override
  void didUpdateWidget(ShownInTab oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.index != widget.index) {
      _check();
    }
  }

  void _check() {
    var controller = _controller;
    if (controller == null || controller.indexIsChanging) {
      return;
    }
    var selected = controller.index == widget.index;
    if (selected && !_selected) {
      // 不在 build 里调用：回调里会改 Rx 变量
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onShown();
      });
    }
    _selected = selected;
  }

  @override
  void dispose() {
    _controller?.removeListener(_check);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}

/// TabBarView 的各页（[pages]）：只有显示着的那一页能拿到焦点。用鼠标切了标签以后，
/// 方向键从这一页开始，不会停在看不见的那一页里。[controller] 为空时用 DefaultTabController
List<Widget> focusShownTab(List<Widget> pages, {TabController? controller}) => [
      for (var i = 0; i < pages.length; i++)
        _ShownTabFocus(
          key: pages[i].key,
          index: i,
          controller: controller,
          child: pages[i],
        ),
    ];

class _ShownTabFocus extends StatefulWidget {
  final int index;
  final TabController? controller;
  final Widget child;
  const _ShownTabFocus({
    required this.index,
    required this.controller,
    required this.child,
    super.key,
  });

  @override
  State<_ShownTabFocus> createState() => _ShownTabFocusState();
}

class _ShownTabFocusState extends State<_ShownTabFocus> {
  TabController? _controller;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _listen();
  }

  @override
  void didUpdateWidget(_ShownTabFocus oldWidget) {
    super.didUpdateWidget(oldWidget);
    _listen();
  }

  void _listen() {
    var controller = widget.controller ?? DefaultTabController.maybeOf(context);
    if (controller == _controller) {
      return;
    }
    _controller?.removeListener(_changed);
    _controller = controller;
    controller?.addListener(_changed);
  }

  bool get _shown {
    var controller = _controller;
    return controller == null || controller.index == widget.index;
  }

  bool _wasShown = true;

  void _changed() {
    if (mounted && _shown != _wasShown) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _controller?.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _wasShown = _shown;
    return ExcludeFocus(excluding: !_wasShown, child: widget.child);
  }
}
