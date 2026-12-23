import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/key_navigation.dart';
import 'package:simple_live_app/app/player_lock.dart';
import 'package:simple_live_app/app/player_mute.dart';
import 'package:simple_live_app/app/quick_mute.dart';
import 'package:simple_live_app/i18n/i18n.dart';
import 'package:simple_live_app/models/db/follow_user.dart';
import 'package:simple_live_app/modules/live_room/live_room_controller.dart';
import 'package:simple_live_app/modules/live_room/live_room_playback.dart';
import 'package:simple_live_app/modules/live_room/live_room_tabs.dart';
import 'package:simple_live_app/services/follow_service.dart';
import 'package:simple_live_app/widgets/follow_actions_sheet.dart';

/// 直播间里快捷键用到的状态：聊天栏收起了没有、提示的计时器、侧栏的标签页
class LiveRoomKeyState {
  /// 宽屏时右侧聊天栏收起（只在这次打开的直播间里有效）
  final chatCollapsed = false.obs;
  Timer? tipTimer;

  /// 侧栏（手机竖屏是播放器下面）显示着的标签页，←→ 切换
  late final tabs = LiveRoomTabKeys(onChanged: _onTabsChanged);

  /// “关注”页里用 ↑↓ 选中的直播间（[FollowUser.id]）。没选、换了标签页、
  /// 鼠标点了列表时为 null
  final followPick = RxnString();

  void _onTabsChanged() {
    if (tabs.current != LiveRoomTab.follow) {
      followPick.value = null;
    }
  }

  static final Expando<LiveRoomKeyState> _states = Expando("LiveRoomKeyState");

  static LiveRoomKeyState of(LiveRoomController controller) =>
      _states[controller] ??= LiveRoomKeyState();
}

/// 侧栏“关注”页里一个直播间的长按菜单（长按或按空格）
Future<void> showLiveFollowActions(LiveRoomController c, FollowUser item) =>
    showFollowActions(item, onUnfollow: () => c.unfollowFromList(item));

/// 直播间的快捷键。整个直播间页面包在这里面
class LiveRoomShortcuts extends StatelessWidget {
  final LiveRoomController controller;
  final Widget child;
  const LiveRoomShortcuts({
    required this.controller,
    required this.child,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    return ShortcutArea(
      onAction: (action, repeat) => perform(controller, action, repeat),
      onNavigate: (key, repeat) => navigate(controller, key, repeat),
      child: child,
    );
  }

  /// 侧栏“关注”页的列表（测试时换成别的）
  @visibleForTesting
  static List<FollowUser> Function() followList =
      () => FollowService.instance.liveList;

  /// 方向键操作侧栏：←→ 切换标签页；“关注”页里 ↑↓ 选直播间，Enter 切过去，
  /// 空格弹出长按菜单。处理了返回 true；别的时候 ↑↓、空格还是音量和暂停。
  /// 全屏、小窗、宽屏收起了侧栏时不处理
  static bool navigate(
      LiveRoomController c, LogicalKeyboardKey key, bool repeat) {
    if (c.isClosed ||
        c.fullScreenState.value ||
        c.windowFullState.value ||
        c.smallWindowState.value) {
      return false;
    }
    var state = LiveRoomKeyState.of(c);
    var tabs = state.tabs;
    if (!tabs.attached || (tabs.collapsible && state.chatCollapsed.value)) {
      return false;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      if (!repeat) {
        tabs.step(key == LogicalKeyboardKey.arrowLeft ? -1 : 1);
      }
      return true;
    }
    if (tabs.current != LiveRoomTab.follow) {
      return false;
    }
    var up = key == LogicalKeyboardKey.arrowUp;
    var down = key == LogicalKeyboardKey.arrowDown;
    var enter = key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter;
    var space = key == LogicalKeyboardKey.space;
    var list = followList();
    // 没有开播的关注时没什么可选：音量、暂停照旧
    if ((!up && !down && !enter && !space) || list.isEmpty) {
      return false;
    }
    // 用 Tab 移到了按钮、列表行上：Enter、空格按的是那一项
    if ((enter || space) &&
        KeyNavigation.isControl(FocusManager.instance.primaryFocus)) {
      return false;
    }
    if (repeat && !up && !down) {
      return true;
    }
    var picked = state.followPick.value;
    var item = list.firstWhereOrNull((e) => e.id == picked);
    bool playing(FollowUser e) =>
        c.rxSite.value.id == e.siteId && c.rxRoomId.value == e.roomId;
    if (item == null || up || down) {
      state.followPick.value = stepPick(
        list,
        picked,
        playing,
        item == null ? 0 : (up ? -1 : 1),
      );
      return true;
    }
    if (enter) {
      if (playing(item)) {
        return true;
      }
      // 换过去以后还停在“关注”页
      tabs.keepFor(LiveRoomTabKeys.roomKey(item.siteId, item.roomId),
          LiveRoomTab.follow);
      c.resetRoomOf(item.siteId, item.roomId);
      if (!playing(item)) {
        // 没换成（这个平台没有了）
        tabs.clearKeep();
      }
    } else {
      unawaited(showLiveFollowActions(c, item));
    }
    return true;
  }

  /// 按 ↑↓（[delta] 为 -1、1）以后选中的直播间，到头时不动。还没选（或选的那个
  /// 已经不在列表里）时先选正在看的，不在列表里时选第一个
  static String? stepPick(List<FollowUser> list, String? picked,
      bool Function(FollowUser item) playing, int delta) {
    if (list.isEmpty) {
      return null;
    }
    var index = picked == null ? -1 : list.indexWhere((e) => e.id == picked);
    if (index < 0) {
      var now = list.indexWhere(playing);
      return list[now < 0 ? 0 : now].id;
    }
    return list[(index + delta).clamp(0, list.length - 1)].id;
  }

  static bool perform(
      LiveRoomController c, ShortcutAction action, bool repeat) {
    if (c.isClosed) {
      return false;
    }
    if (c.lockControlsState.value && c.fullScreenState.value) {
      if (!repeat) PlayerLock.showTip();
      return true;
    }
    switch (action) {
      case ShortcutAction.fullscreen:
        if (c.smallWindowState.value) {
          c.exitSmallWindow();
        } else if (c.fullScreenState.value) {
          c.exitFull();
        } else {
          c.enterFullScreen();
        }
      case ShortcutAction.danmaku:
        var show = !c.showDanmakuState.value;
        c.showDanmakuState.value = show;
        _tip(c, show ? "弹幕已开启".t : "弹幕已关闭".t);
      case ShortcutAction.mute:
        // 和音量条旁的静音按钮是同一个状态：多开窗口默认静音、一键静音开着时，按一下就是取消静音
        c.toggleMuted();
        _tip(c, c.muted.value ? "已静音".t : "已取消静音".t);
      case ShortcutAction.refresh:
        c.refreshRoom();
      case ShortcutAction.collapseChat:
        var state = LiveRoomKeyState.of(c);
        state.chatCollapsed.value = !state.chatCollapsed.value;
      case ShortcutAction.pause:
        if (!c.liveStatus.value) {
          return false;
        }
        c.toggleLivePause();
      case ShortcutAction.volumeUp:
      case ShortcutAction.volumeDown:
        var settings = AppSettingsController.instance;
        var volume = PlayerMute.step(settings.playerVolume.value,
            action == ShortcutAction.volumeUp ? 5 : -5);
        c.muted.value = false;
        QuickMute.instance.leave(c.player);
        settings.setPlayerVolume(volume);
        c.player.setVolume(volume);
        _tip(c, "音量 {volume}%".tf({"volume": volume.round()}));
      case ShortcutAction.screenshot:
        // 和顶栏的截图键一样
        unawaited(c.capture.screenshot());
      case ShortcutAction.quickMute:
        // 一键静音在整个 App 里处理（QuickMuteKeys），不会交到这里
        return false;
    }
    return true;
  }

  /// 画面中间的提示，一会儿就消失（和拖动调音量时同一个位置）
  static void _tip(LiveRoomController c, String text) {
    var state = LiveRoomKeyState.of(c);
    state.tipTimer?.cancel();
    c.gestureTipText.value = text;
    c.showGestureTip.value = true;
    state.tipTimer = Timer(const Duration(milliseconds: 900), () {
      if (!c.isClosed && !c.verticalDragging) {
        c.showGestureTip.value = false;
      }
    });
  }
}

/// 宽屏时标题栏上收起、展开聊天栏的按钮
class LiveChatToggleButton extends StatelessWidget {
  final LiveRoomController controller;
  const LiveChatToggleButton({required this.controller, super.key});

  @override
  Widget build(BuildContext context) {
    var collapsed = LiveRoomKeyState.of(controller).chatCollapsed;
    return Obx(
      () => IconButton(
        tooltip: collapsed.value ? "展开聊天".t : "收起聊天".t,
        icon: Icon(
          collapsed.value
              ? Icons.keyboard_double_arrow_left
              : Icons.keyboard_double_arrow_right,
        ),
        onPressed: () => collapsed.value = !collapsed.value,
      ),
    );
  }
}
