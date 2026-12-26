import 'dart:async';

import 'package:get/get.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 聊天栏里最近的消息（只读，最新的在最后）。
///
/// 只留最近 [maxCount] 条。消息来得快时界面不是每条都刷新：
/// 最多每 [flushDelay] 刷新一次（[version] 加一），电视盒子排版跟得上
class ChatPanelState {
  ChatPanelState({
    this.maxCount = 200,
    this.flushDelay = const Duration(milliseconds: 250),
  });

  final int maxCount;
  final Duration flushDelay;

  /// 系统提示的“用户名”
  static const String kSysUser = "LiveSysMessage";

  final List<LiveMessage> _items = [];

  /// 有变化时加一，界面据此刷新
  final version = 0.obs;

  Timer? _timer;

  /// 现在的消息，旧的在前
  List<LiveMessage> get items => _items;

  void add(LiveMessage msg) {
    _items.add(msg);
    // 多留一点再一起删，不是每条都挪一次
    if (_items.length > maxCount + 50) {
      _items.removeRange(0, _items.length - maxCount);
    }
    _schedule();
  }

  /// 一条系统提示（灰色）
  void addSys(String text) => add(
        LiveMessage(
          type: LiveMessageType.chat,
          userName: kSysUser,
          message: text,
          color: LiveMessageColor.white,
        ),
      );

  static bool isSys(LiveMessage msg) => msg.userName == kSysUser;

  void _schedule() {
    _timer ??= Timer(flushDelay, () {
      _timer = null;
      version.value++;
    });
  }

  void clear() {
    _items.clear();
    _timer?.cancel();
    _timer = null;
    version.value++;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
