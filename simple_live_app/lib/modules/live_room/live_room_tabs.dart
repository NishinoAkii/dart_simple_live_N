import 'dart:async';

import 'package:flutter/material.dart';
import 'package:simple_live_app/i18n/i18n.dart';

/// 直播间侧栏（手机上是播放器下面）的标签页。榜单在“礼物”页里（礼物 | 榜单）
enum LiveRoomTab { chat, superChat, gifts, replay, follow, settings }

/// 这个直播间有哪些标签页，按显示的顺序
List<LiveRoomTab> liveRoomTabs({
  required bool superChat,
  required bool gifts,
  required bool replay,
}) =>
    [
      LiveRoomTab.chat,
      if (superChat) LiveRoomTab.superChat,
      if (gifts) LiveRoomTab.gifts,
      if (replay) LiveRoomTab.replay,
      LiveRoomTab.follow,
      LiveRoomTab.settings,
    ];

/// 标签上的字；SC 页的标题带数量，由调用方给 [superChat]
Widget liveRoomTabLabel(LiveRoomTab tab, {Widget? superChat}) => switch (tab) {
      LiveRoomTab.chat => Tab(text: "聊天".t),
      LiveRoomTab.superChat => Tab(child: superChat ?? const Text("SC")),
      LiveRoomTab.gifts => Tab(text: "礼物".t),
      LiveRoomTab.replay => Tab(text: "回放".t),
      LiveRoomTab.follow => Tab(text: "关注##tab".t),
      LiveRoomTab.settings => Tab(text: "设置".t),
    };

/// 显示着的那组标签页，键盘切换标签页用（由 [LiveRoomTabJumper] 登记）
class LiveRoomTabKeys {
  /// 换了标签页、这组标签页没了时调用
  final VoidCallback? onChanged;
  LiveRoomTabKeys({this.onChanged});

  TabController? _controller;
  List<LiveRoomTab> _tabs = const [];
  bool _collapsible = false;

  /// 用 Enter 换过去的直播间（[roomKey]）和那时的标签页：那边的标签页从这一页开始，
  /// 接着用 ↑↓ 选下一个。鼠标点的照旧从“聊天”开始
  String? _keepRoom;
  LiveRoomTab? _keepTab;

  static String roomKey(String siteId, String roomId) => "$siteId/$roomId";

  void keepFor(String room, LiveRoomTab tab) {
    _keepRoom = room;
    _keepTab = tab;
  }

  void clearKeep() => _keepRoom = _keepTab = null;

  /// [room] 的标签页（[tabs]）从第几页开始
  int initialIndex(String room, List<LiveRoomTab> tabs) {
    var tab = _keepTab;
    if (_keepRoom != room || tab == null) {
      return 0;
    }
    var index = tabs.indexOf(tab);
    return index < 0 ? 0 : index;
  }

  bool get attached => _controller != null;

  /// 宽屏的右侧栏（可以收起）为 true；手机竖屏播放器下面的为 false
  bool get collapsible => _collapsible;

  LiveRoomTab? get current {
    var controller = _controller;
    if (controller == null || controller.index >= _tabs.length) {
      return null;
    }
    return _tabs[controller.index];
  }

  void attach(TabController controller, List<LiveRoomTab> tabs,
      {required bool collapsible}) {
    var changed = !identical(_controller, controller);
    if (changed) {
      _controller?.removeListener(_changed);
      controller.addListener(_changed);
      _controller = controller;
      // 新的一组已经按记下的那页建好了
      clearKeep();
    }
    _tabs = tabs;
    _collapsible = collapsible;
    if (changed) {
      // 登记、去掉都在构建的时候：等这一帧完了再通知
      scheduleMicrotask(_changed);
    }
  }

  /// 换直播间时新的一组先登记、旧的后去掉：只去掉还是自己登记的那组
  void detach(TabController controller) {
    if (!identical(_controller, controller)) {
      return;
    }
    controller.removeListener(_changed);
    _controller = null;
    scheduleMicrotask(_changed);
  }

  void _changed() => onChanged?.call();

  /// 往左（-1）或往右（1）切一页，到头时不动
  void step(int delta) {
    var controller = _controller;
    if (controller == null) {
      return;
    }
    var index = (controller.index + delta).clamp(0, controller.length - 1);
    if (index != controller.index) {
      controller.animateTo(index);
    }
  }
}

/// 放在 DefaultTabController 下面：[jumps] 里来一个标签页就切过去
/// （点在线人数时切到“礼物”页）。这个直播间没有那一页时不动。
/// 给了 [keys] 时把这组标签页登记给它（键盘切换标签页）
class LiveRoomTabJumper extends StatefulWidget {
  final List<LiveRoomTab> tabs;
  final Stream<LiveRoomTab> jumps;
  final LiveRoomTabKeys? keys;

  /// 见 [LiveRoomTabKeys.collapsible]
  final bool collapsible;
  final Widget child;
  const LiveRoomTabJumper({
    required this.tabs,
    required this.jumps,
    required this.child,
    this.keys,
    this.collapsible = false,
    super.key,
  });

  @override
  State<LiveRoomTabJumper> createState() => _LiveRoomTabJumperState();
}

class _LiveRoomTabJumperState extends State<LiveRoomTabJumper> {
  StreamSubscription<LiveRoomTab>? _sub;

  /// 登记给 [LiveRoomTabJumper.keys] 的那个
  TabController? _attached;
  LiveRoomTabKeys? _keys;

  @override
  void initState() {
    super.initState();
    _sub = widget.jumps.listen(_jump);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _attach();
  }

  @override
  void didUpdateWidget(LiveRoomTabJumper oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.jumps != widget.jumps) {
      _sub?.cancel();
      _sub = widget.jumps.listen(_jump);
    }
    _attach();
  }

  void _attach() {
    var controller = DefaultTabController.maybeOf(context);
    var keys = widget.keys;
    if (_attached != null && (_attached != controller || _keys != keys)) {
      _keys?.detach(_attached!);
      _attached = null;
    }
    if (controller != null && keys != null) {
      keys.attach(controller, widget.tabs, collapsible: widget.collapsible);
      _attached = controller;
    }
    _keys = keys;
  }

  void _jump(LiveRoomTab tab) {
    var index = widget.tabs.indexOf(tab);
    var controller = mounted ? DefaultTabController.maybeOf(context) : null;
    if (index >= 0 && controller != null && controller.index != index) {
      controller.animateTo(index);
    }
  }

  @override
  void dispose() {
    _sub?.cancel();
    if (_attached != null) {
      _keys?.detach(_attached!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
