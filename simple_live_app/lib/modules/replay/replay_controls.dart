import 'dart:async';
import 'dart:io';

import 'package:canvas_danmaku/canvas_danmaku.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';
import 'package:remixicon/remixicon.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/app/capture/capture_scope.dart';
import 'package:simple_live_app/app/capture/capture_settings.dart';
import 'package:simple_live_app/app/capture/capture_widgets.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/custom_throttle.dart';
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/player_drag_adjust.dart';
import 'package:simple_live_app/app/player_lock.dart';
import 'package:simple_live_app/app/player_mute.dart';
import 'package:simple_live_app/app/quick_mute.dart';
import 'package:simple_live_app/app/volume_boost.dart';
import 'package:simple_live_app/app/utils.dart';
import 'package:simple_live_app/modules/live_room/player/player_controls.dart'
    show PlayerGlass, PlayerGlassBar, playerGlassInset;
import 'package:simple_live_app/modules/replay/replay_controller.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/modules/settings/danmu_settings_page.dart';
import 'package:simple_live_app/routes/route_path.dart';
import 'package:simple_live_app/widgets/external_display_button.dart';
import 'package:simple_live_app/widgets/glass_surface.dart';
import 'package:simple_live_app/widgets/settings/settings_number.dart';
import 'package:simple_live_app/widgets/video_stats_overlay.dart';
import 'package:simple_live_core/simple_live_core.dart';
import 'package:volume_controller/volume_controller.dart';

/// 回放播放器控制层，样式与直播间播放器一致：
/// 左侧播放/弹幕开关/弹幕设置，中间进度条，右侧音量/分P/倍速/清晰度/线路/更多/全屏。
/// 普通视图和 media_kit 全屏页面各创建一份，弹幕层和视频信息也在其中
class ReplayPlayerControls extends StatefulWidget {
  final ReplayController controller;
  const ReplayPlayerControls({required this.controller, super.key});

  @override
  State<ReplayPlayerControls> createState() => _ReplayPlayerControlsState();
}

class _ReplayPlayerControlsState extends State<ReplayPlayerControls> {
  static const _speeds = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0];
  static const _hideDelay = Duration(seconds: 3);
  static const _barDuration = Duration(milliseconds: 200);

  /// 底栏宽度不足时进度条单独占一行；多P时多了上一P/下一P，需要更宽
  static const _singleRowWidth = 800.0;
  static const _singleRowWidthParts = 960.0;

  /// 比这更窄（手机竖屏）时弹幕设置、清晰度、线路、画中画收进“更多”，
  /// 保证分P、倍速等常用按钮完整显示
  static const _overflowWidth = 560.0;

  /// 横向滑动整个画面宽度对应的时长
  static const _dragSeekRange = Duration(seconds: 90);

  final bool _mobile = Platform.isAndroid || Platform.isIOS;
  final _focusNode = FocusNode(debugLabel: "ReplayPlayerControls");

  /// 画面中间的提示（进度、音量、倍速）
  final _tip = ValueNotifier<String>("");
  Timer? _tipTimer;

  ReplayController get controller => widget.controller;
  Player get player => controller.player;

  bool _visible = true;
  Timer? _hideTimer;
  bool _hoverBar = false;
  bool _seeking = false;
  StreamSubscription<bool>? _playingSubscription;

  DateTime? _lastClick;
  bool _playingBeforeClick = false;

  /// 连续按方向键、连续双击时以上一次的目标位置为准；提示里显示这一串操作合计的秒数
  Duration? _keySeekTarget;
  DateTime? _keySeekTime;
  Duration _keySeekOrigin = Duration.zero;

  /// 手机双击的位置：左右两侧快退/快进，中间暂停/播放
  Offset? _doubleTapPosition;

  /// 最近一次点下的位置（屏幕坐标）：双击落在视频信息浮层上时隐藏浮层
  Offset? _tapGlobal;

  /// 全屏时锁定：只显示锁形按钮，其它操作和返回都无效
  bool _locked = false;
  bool _lockHint = false;
  Timer? _lockHintTimer;

  Duration? _dragFrom;
  Duration? _dragTarget;
  double _dragDx = 0;

  bool _speedUp = false;

  /// 可以改的快捷键。普通视图和全屏页各有一份控制层，在最上面的那份响应
  late final ShortcutTarget _shortcuts = ShortcutTarget(
    isActive: () => mounted && (_route?.isCurrent ?? true),
    perform: _onShortcut,
  );
  ModalRoute<Object?>? _route;

  /// 出错时控制栏保持显示，方便切换线路或清晰度；锁定时不显示
  /// （先读取 errorMsg，保证 Obx 始终有监听对象）
  bool get _shown {
    var error = controller.errorMsg.value.isNotEmpty;
    return !_locked && (error || _visible);
  }

  /// 快进/快退步长（设置里可改）
  Duration get _seekStep =>
      Duration(seconds: AppSettingsController.instance.replaySeekStep.value);

  @override
  void initState() {
    super.initState();
    if (_mobile) {
      VolumeController.instance.showSystemUI = false;
    }
    _playingSubscription = player.stream.playing.listen((playing) {
      if (!mounted) {
        return;
      }
      // 暂停时显示控制栏，继续播放后重新计时隐藏
      if (playing) {
        _restartHideTimer();
      } else {
        _show();
      }
    });
    _restartHideTimer();
    DesktopShortcuts.instance.attach(_shortcuts);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    DesktopShortcuts.instance.detach(_shortcuts);
    _hideTimer?.cancel();
    _tipTimer?.cancel();
    _lockHintTimer?.cancel();
    if (_locked) {
      PlayerLock.locked.value = false;
    }
    if (controller.pageKeyHandler == _onKey) {
      controller.pageKeyHandler = null;
    }
    _playingSubscription?.cancel();
    if (_speedUp) {
      player.setRate(controller.speed.value);
    }
    _tip.dispose();
    _focusNode.dispose();
    super.dispose();
  }

  // ---------------- 显示/隐藏 ----------------

  void _show() {
    if (_locked) {
      _flashLock();
      return;
    }
    if (!_visible) {
      setState(() => _visible = true);
    }
    _restartHideTimer();
  }

  void _hide() {
    _hideTimer?.cancel();
    if (_visible) {
      setState(() => _visible = false);
    }
  }

  /// 播放中一段时间无操作后隐藏；鼠标停在控制栏上或正在拖动进度时不隐藏
  void _restartHideTimer() {
    _hideTimer?.cancel();
    _hideTimer = Timer(_hideDelay, () {
      if (!mounted || _hoverBar || _seeking || !player.state.playing) {
        return;
      }
      _hide();
    });
  }

  void _showTip(String text, {bool persist = false}) {
    _tipTimer?.cancel();
    _tip.value = text;
    if (!persist) {
      _tipTimer = Timer(const Duration(milliseconds: 800), _hideTip);
    }
  }

  void _hideTip() {
    _tipTimer?.cancel();
    _tip.value = "";
  }

  // ---------------- 操作 ----------------

  void _togglePlay() {
    player.playOrPause();
  }

  void _seekBy(Duration offset) {
    var duration = player.state.duration;
    if (duration <= Duration.zero) {
      return;
    }
    var now = DateTime.now();
    var continuing = _keySeekTarget != null &&
        now.difference(_keySeekTime!) < const Duration(seconds: 1);
    if (!continuing) {
      _keySeekOrigin = player.state.position;
    }
    var base = continuing ? _keySeekTarget! : player.state.position;
    var target = base + offset;
    if (target < Duration.zero) {
      target = Duration.zero;
    }
    if (target > duration) {
      target = duration;
    }
    _keySeekTarget = target;
    _keySeekTime = now;
    player.seek(target);
    _show();
    var diff = ((target - _keySeekOrigin).inMilliseconds / 1000).round();
    _showTip(
      "{p} {diff} 秒\n{positionText}".tf({
        "p": diff >= 0 ? "快进".t : "快退".t,
        "diff": diff.abs(),
        "positionText": _positionText(target, duration)
      }),
    );
  }

  /// 手机双击：左侧 30% 快退、右侧 30% 快进，中间暂停/播放；
  /// 双击在视频信息浮层上时只隐藏浮层
  void _onDoubleTap() {
    var global = _tapGlobal;
    if (global != null && controller.capture.hideVideoStatsAt(global)) {
      return;
    }
    var width = context.size?.width ?? 0;
    var x = _doubleTapPosition?.dx;
    if (width <= 0 || x == null || (x >= width * 0.3 && x <= width * 0.7)) {
      _togglePlay();
      return;
    }
    _seekBy(x < width * 0.3 ? -_seekStep : _seekStep);
  }

  // ---------------- 锁定 ----------------

  void _toggleLock() {
    setState(() => _locked = !_locked);
    PlayerLock.locked.value = _locked;
    if (_locked) {
      _hide();
      _flashLock();
    } else {
      _lockHintTimer?.cancel();
      _lockHint = false;
      _show();
    }
  }

  /// 锁定时点击画面：显示锁形按钮几秒
  void _flashLock() {
    _lockHintTimer?.cancel();
    if (!_lockHint) {
      setState(() => _lockHint = true);
    }
    _lockHintTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _lockHint = false);
      }
    });
  }

  void _changeVolume(double delta) {
    var volume = PlayerMute.step(
        AppSettingsController.instance.playerVolume.value, delta);
    PlayerMute.clear(player);
    controller.setVolume(volume);
    _showTip("音量 {volume}%".tf({"volume": volume.round()}));
  }

  String _positionText(Duration position, Duration duration) {
    var hours = duration.inHours > 0;
    return "${ReplayFormat.duration(position.inSeconds, withHours: hours)} / ${ReplayFormat.duration(duration.inSeconds)}";
  }

  static String _speedText(double v) =>
      v == v.roundToDouble() ? v.toStringAsFixed(1) : v.toString();

  /// 回放页的快捷键。普通视图里由整个回放页转交过来（焦点在侧栏时也有效），
  /// 全屏页面由这里的焦点直接处理；在输入框里打字时不处理。
  /// 可以改的键（全屏、暂停、音量等）见 [DesktopShortcuts]，这里只剩固定的
  /// ←/→ 快进快退、媒体键和 Esc
  KeyEventResult _onKey(KeyEvent event) {
    if (event is KeyUpEvent || _typingText()) {
      return KeyEventResult.ignored;
    }
    if (DesktopShortcuts.instance.handle(event, _shortcuts) ==
        KeyEventResult.handled) {
      return KeyEventResult.handled;
    }
    var keyboard = HardwareKeyboard.instance;
    if (keyboard.isControlPressed ||
        keyboard.isMetaPressed ||
        keyboard.isAltPressed) {
      return KeyEventResult.ignored;
    }
    var key = event.logicalKey;
    var repeat = event is KeyRepeatEvent;
    var fullscreen = isFullscreen(context);
    if (!_playerKeys.contains(key) ||
        (key == LogicalKeyboardKey.escape && !fullscreen)) {
      return KeyEventResult.ignored;
    }
    if (_locked) {
      if (!repeat) {
        _flashLock();
        PlayerLock.showTip();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      // Shift+方向键为 4 倍步长
      var step = _seekStep * (keyboard.isShiftPressed ? 4 : 1);
      _seekBy(key == LogicalKeyboardKey.arrowLeft ? -step : step);
    } else if (repeat) {
      // 其余按键按住不放时只触发一次
    } else if (key == LogicalKeyboardKey.mediaPlayPause) {
      _togglePlay();
    } else if (key == LogicalKeyboardKey.mediaPlay) {
      player.play();
    } else if (key == LogicalKeyboardKey.mediaPause) {
      player.pause();
    } else if (key == LogicalKeyboardKey.escape) {
      exitFullscreen(context);
    }
    return KeyEventResult.handled;
  }

  static final _playerKeys = {
    LogicalKeyboardKey.mediaPlayPause,
    LogicalKeyboardKey.mediaPlay,
    LogicalKeyboardKey.mediaPause,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.escape,
  };

  /// 可以改的快捷键（Windows 上也可能是原生端截下来转过来的）
  bool _onShortcut(ShortcutAction action, bool repeat) {
    if (!mounted) {
      return false;
    }
    if (_locked) {
      if (!repeat) {
        _flashLock();
        PlayerLock.showTip();
      }
      return true;
    }
    switch (action) {
      case ShortcutAction.fullscreen:
        toggleFullscreen(context);
      case ShortcutAction.danmaku:
        controller.toggleDanmaku();
        _showTip(controller.showDanmaku.value ? "弹幕已开启".t : "弹幕已关闭".t);
      case ShortcutAction.mute:
        // 一键静音时显示的是静音：按一下就是取消静音（回放自己的静音也一起取消）
        var quick = QuickMute.instance.leave(player);
        var muted = quick && !PlayerMute.isMuted(player)
            ? false
            : PlayerMute.toggle(player);
        _showTip(muted ? "已静音".t : "已取消静音".t);
      case ShortcutAction.refresh:
        controller.retry();
      case ShortcutAction.collapseChat:
        controller.togglePanel();
      case ShortcutAction.pause:
        _togglePlay();
      case ShortcutAction.volumeUp:
        _changeVolume(5);
      case ShortcutAction.volumeDown:
        _changeVolume(-5);
      case ShortcutAction.screenshot:
        // 和顶栏的截图键一样
        unawaited(controller.capture.screenshot());
      case ShortcutAction.quickMute:
        // 一键静音在整个 App 里处理（QuickMuteKeys），不会交到这里
        return false;
    }
    return true;
  }

  /// 焦点在输入框（评论、弹幕搜索）里
  static bool _typingText() => DesktopShortcuts.typingText();

  /// 桌面端：单击暂停/播放，双击切换全屏
  void _onClick() {
    _focusNode.requestFocus();
    if (_locked) {
      _flashLock();
      return;
    }
    var now = DateTime.now();
    var last = _lastClick;
    _lastClick = now;
    if (last != null && now.difference(last) < kDoubleTapTimeout) {
      // 第二次点击：恢复第一次点击前的播放状态
      _lastClick = null;
      _playingBeforeClick ? player.play() : player.pause();
      // 双击在视频信息浮层上：只隐藏浮层，不切换全屏
      var global = _tapGlobal;
      if (global != null && controller.capture.hideVideoStatsAt(global)) {
        return;
      }
      toggleFullscreen(context);
      return;
    }
    _playingBeforeClick = player.state.playing;
    player.playOrPause();
  }

  void _onPointerSignal(PointerSignalEvent event) {
    if (_locked) {
      return;
    }
    if (event is PointerScrollEvent && event.scrollDelta.dy != 0) {
      _changeVolume(event.scrollDelta.dy < 0 ? 5 : -5);
    }
  }

  /// 移动端：横向滑动调整进度，松手后跳转
  void _onDragStart(DragStartDetails details) {
    if (player.state.duration <= Duration.zero) {
      return;
    }
    _dragFrom = player.state.position;
    _dragTarget = _dragFrom;
    _dragDx = 0;
  }

  void _onDragUpdate(DragUpdateDetails details) {
    var from = _dragFrom;
    var width = context.size?.width ?? 0;
    if (from == null || width <= 0) {
      return;
    }
    _dragDx += details.delta.dx;
    var duration = player.state.duration;
    var ms = from.inMilliseconds +
        (_dragDx / width * _dragSeekRange.inMilliseconds).round();
    var target = Duration(milliseconds: ms.clamp(0, duration.inMilliseconds));
    _dragTarget = target;
    var diff = (target - from).inSeconds;
    _showTip(
      "{positionText}\n{p}{diff} 秒".tf({
        "positionText": _positionText(target, duration),
        "p": diff >= 0 ? "+" : "",
        "diff": diff
      }),
      persist: true,
    );
  }

  void _onDragEnd({bool cancel = false}) {
    var target = _dragTarget;
    if (!cancel && target != null && target != _dragFrom) {
      player.seek(target);
    }
    _dragFrom = null;
    _dragTarget = null;
    _hideTip();
  }

  bool _verticalDragging = false;
  bool _brightnessDrag = false;
  double? _verticalStart;
  double _verticalStartY = 0;
  int _lastDragVolume = -1;
  DelayedThrottle? _dragThrottle;

  /// 竖向滑动，和直播间一样：左半边调亮度，右半边调音量。电脑上只有触摸能触发
  void _onVerticalDragStart(DragStartDetails details) async {
    var size = context.size;
    if (_locked || size == null || !PlayerDragAdjust.accepts(details.kind)) {
      return;
    }
    var position = details.localPosition;
    var target = PlayerDragAdjust.targetAt(position, size);
    if (target == null) {
      return;
    }
    _verticalDragging = true;
    _verticalStart = null;
    _verticalStartY = position.dy;
    _brightnessDrag = target == PlayerDragTarget.brightness;
    _lastDragVolume = -1;
    _dragThrottle = DelayedThrottle(200);
    double? start;
    if (_brightnessDrag) {
      start = await PlayerDragAdjust.readBrightness();
    } else if (PlayerDragAdjust.usesSystemVolume) {
      start =
          VolumeBoost.phoneStart(await VolumeController.instance.getVolume());
    } else {
      start = AppSettingsController.instance.playerVolume.value / 100;
    }
    if (!mounted || !_verticalDragging) {
      return;
    }
    if (start == null) {
      _showTip("这台设备不能调亮度".t, persist: true);
      return;
    }
    _verticalStart = start;
  }

  void _onVerticalDragUpdate(DragUpdateDetails details) {
    var start = _verticalStart;
    var height = context.size?.height ?? 0;
    if (!_verticalDragging || start == null || height <= 0) {
      return;
    }
    var value = PlayerDragAdjust.dragValue(
      start: start,
      startY: _verticalStartY,
      y: details.localPosition.dy,
      range: height * 0.5,
      // 调亮度 0-1；音量开了增强时能滑过 100%
      max: _brightnessDrag ? 1.0 : VolumeBoost.dragMax,
    );
    if (_brightnessDrag) {
      PlayerDragAdjust.applyBrightness(value, _dragThrottle);
      _showTip("亮度 {p}%".tf({"p": (value * 100).toInt()}), persist: true);
      return;
    }
    var volume = PlayerDragAdjust.volumePercent(value);
    if (volume == _lastDragVolume) {
      return;
    }
    _lastDragVolume = volume;
    _showTip("音量 {volume}%".tf({"volume": volume}), persist: true);
    _dragThrottle?.invoke(() async {
      if (PlayerDragAdjust.usesSystemVolume) {
        var split = VolumeBoost.phoneSplit(volume);
        await VolumeController.instance.setVolume(split.system);
        controller.setPhoneGain(split.gain);
      } else {
        controller.setVolume(volume.toDouble());
      }
    });
  }

  void _onVerticalDragEnd() {
    if (!_verticalDragging) {
      return;
    }
    _verticalDragging = false;
    _verticalStart = null;
    _hideTip();
  }

  /// 移动端：长按 2 倍速播放
  void _startSpeedUp() {
    if (!player.state.playing || controller.speed.value >= 2.0) {
      return;
    }
    _speedUp = true;
    player.setRate(2.0);
    _showTip("2.0x 倍速播放中".t, persist: true);
  }

  void _stopSpeedUp() {
    if (!_speedUp) {
      return;
    }
    _speedUp = false;
    player.setRate(controller.speed.value);
    _hideTip();
  }

  void _onSeekStart() {
    _seeking = true;
    _hideTimer?.cancel();
  }

  void _onSeekEnd() {
    _seeking = false;
    _restartHideTimer();
  }

  // ---------------- 界面 ----------------

  @override
  Widget build(BuildContext context) {
    var fullscreen = isFullscreen(context);
    var padding = fullscreen ? MediaQuery.paddingOf(context) : EdgeInsets.zero;
    if (!fullscreen) {
      // 普通视图：焦点在侧栏（弹幕、评论、回放列表）时，回放页把按键转给这里
      controller.pageKeyHandler = _onKey;
    }
    // 锁定时返回键、返回手势不退出全屏
    return PopScope(
      canPop: !_locked,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _locked) {
          _flashLock();
          PlayerLock.showTip();
        }
      },
      child: Focus(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (_, event) => _onKey(event),
        child: MouseRegion(
          // 控制栏隐藏时同时隐藏鼠标
          cursor:
              _visible || _mobile ? MouseCursor.defer : SystemMouseCursors.none,
          onEnter: (_) => _show(),
          onHover: (_) => _show(),
          onExit: (_) => _restartHideTimer(),
          // 截图和录屏量播放器的位置用（控制层铺满整个播放器）
          child: CaptureLayerBox(
            scope: controller.capture.scope,
            layer: CaptureLayer.player,
            child: Material(
              type: MaterialType.transparency,
              // 控制栏用 AnimatedSlide 滑出画面来隐藏，平移不算布局溢出，
              // Stack 不会自动裁剪；手机竖屏时视频下面还有内容，
              // 不裁剪的话“隐藏”的控制栏会露在视频下方、盖住标签栏
              child: ClipRect(
                // 顶部栏、底部栏、锁定键互不重叠，玻璃放一组
                child: GlassGroup(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: CaptureLayerBox(
                          scope: controller.capture.scope,
                          layer: CaptureLayer.danmaku,
                          child: IgnorePointer(
                            child: _ReplayDanmakuLayer(controller: controller),
                          ),
                        ),
                      ),
                      Obx(() => _buildStats(padding, fullscreen, _shown)),
                      Positioned.fill(child: _buildGestureLayer()),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: Center(child: _buildIndicator()),
                        ),
                      ),
                      Obx(
                        () => controller.errorMsg.value.isEmpty
                            ? const SizedBox.shrink()
                            : Positioned.fill(child: _buildError()),
                      ),
                      Positioned.fill(
                        child: IgnorePointer(
                          child: ValueListenableBuilder<String>(
                            valueListenable: _tip,
                            builder: (_, tip, __) => Offstage(
                              offstage: tip.isEmpty,
                              child: Center(child: _buildTip(tip)),
                            ),
                          ),
                        ),
                      ),
                      if (fullscreen) Obx(() => _buildTopBar(padding, _shown)),
                      Obx(() => _buildBottomBar(padding, fullscreen, _shown)),
                      if (fullscreen) ...[
                        Obx(() =>
                            _buildLockButton(padding, _shown, left: true)),
                        Obx(() =>
                            _buildLockButton(padding, _shown, left: false)),
                        // 右边锁形键上下：截图、录屏（设置里可以让它们一直显示）
                        Obx(
                          () => FullscreenCaptureButtons(
                            controller: controller.capture,
                            shown: _shown,
                            right: padding.right + 12,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildGestureLayer() {
    if (_mobile && _locked) {
      // 锁定时只能点出锁形按钮
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _flashLock,
        child: const SizedBox.expand(),
      );
    }
    if (_mobile) {
      // 单击显示/隐藏控制栏；双击左右两侧快退/快进，中间暂停/播放
      return GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _visible ? _hide() : _show(),
        onDoubleTapDown: (details) {
          _doubleTapPosition = details.localPosition;
          _tapGlobal = details.globalPosition;
        },
        onDoubleTap: _onDoubleTap,
        onLongPressStart: (_) => _startSpeedUp(),
        onLongPressEnd: (_) => _stopSpeedUp(),
        onHorizontalDragStart: _onDragStart,
        onHorizontalDragUpdate: _onDragUpdate,
        onHorizontalDragEnd: (_) => _onDragEnd(),
        onHorizontalDragCancel: () => _onDragEnd(cancel: true),
        onVerticalDragStart: _onVerticalDragStart,
        onVerticalDragUpdate: _onVerticalDragUpdate,
        onVerticalDragEnd: (_) => _onVerticalDragEnd(),
        onVerticalDragCancel: _onVerticalDragEnd,
        child: const SizedBox.expand(),
      );
    }
    return Listener(
      onPointerSignal: _onPointerSignal,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (details) => _tapGlobal = details.globalPosition,
        onTap: _onClick,
        onVerticalDragStart: _onVerticalDragStart,
        onVerticalDragUpdate: _onVerticalDragUpdate,
        onVerticalDragEnd: (_) => _onVerticalDragEnd(),
        onVerticalDragCancel: _onVerticalDragEnd,
        child: const SizedBox.expand(),
      ),
    );
  }

  /// 全屏时画面左右两侧的锁形按钮：未锁定时随控制栏显示，锁定后点击画面才显示
  Widget _buildLockButton(EdgeInsets padding, bool shown,
      {required bool left}) {
    var visible = _locked ? _lockHint : shown;
    var offset = (left ? padding.left : padding.right) + 12;
    return Positioned(
      top: 0,
      bottom: 0,
      left: left ? offset : null,
      right: left ? null : offset,
      child: IgnorePointer(
        ignoring: !visible,
        child: GlassStyle.enabled
            ? _buildGlassLock(visible)
            : AnimatedOpacity(
                opacity: visible ? 1 : 0,
                duration: _barDuration,
                child: Center(
                  child: ExcludeFocus(
                    child: Tooltip(
                      message: _locked ? "解锁".t : "锁定（防止误触退出）".t,
                      child: InkWell(
                        onTap: _toggleLock,
                        borderRadius: AppStyle.radius8,
                        child: Container(
                          width: 40,
                          height: 40,
                          decoration: BoxDecoration(
                            color: Colors.black45,
                            borderRadius: AppStyle.radius8,
                          ),
                          child: Icon(
                            _locked
                                ? Icons.lock_outline_rounded
                                : Icons.lock_open_outlined,
                            color: Colors.white,
                            size: 20,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
      ),
    );
  }

  /// 玻璃的锁形按钮：只有图标淡入淡出，玻璃不放在变透明的组件里
  Widget _buildGlassLock(bool visible) {
    return ExcludeSemantics(
      excluding: !visible,
      child: Center(
        child: ExcludeFocus(
          child: Tooltip(
            message: _locked ? "解锁".t : "锁定（防止误触退出）".t,
            child: InkWell(
              onTap: _toggleLock,
              customBorder: const CircleBorder(),
              child: PlayerGlass(
                shown: visible,
                radius: 20,
                child: SizedBox.square(
                  dimension: 40,
                  child: AnimatedOpacity(
                    opacity: visible ? 1 : 0,
                    duration: _barDuration,
                    child: Icon(
                      _locked
                          ? Icons.lock_outline_rounded
                          : Icons.lock_open_outlined,
                      color: Colors.white,
                      size: 20,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildIndicator() {
    return Obx(() {
      if (controller.errorMsg.value.isNotEmpty) {
        return const SizedBox.shrink();
      }
      // 读详情、等地址读出来（包括换备用地址、重新取流）时一直转圈，
      // 换地址时在下面说明进行到哪一步
      if (controller.loading.value || controller.opening.value) {
        var note = controller.openNote.value;
        if (note.isEmpty) {
          return const CircularProgressIndicator();
        }
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const CircularProgressIndicator(),
            AppStyle.vGap12,
            Text(
              note,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 13,
                shadows: [Shadow(color: Colors.black, blurRadius: 4)],
              ),
            ),
          ],
        );
      }
      return StreamBuilder<bool>(
        stream: player.stream.buffering,
        initialData: player.state.buffering,
        builder: (_, s) => s.data == true
            ? const CircularProgressIndicator()
            : const SizedBox.shrink(),
      );
    });
  }

  Widget _buildError() {
    return Container(
      color: Colors.black54,
      padding: AppStyle.edgeInsetsA24,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Text(
            controller.errorMsg.value,
            textAlign: TextAlign.center,
            maxLines: 4,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(color: Colors.white),
          ),
          AppStyle.vGap12,
          OutlinedButton(
            onPressed: controller.retry,
            style: OutlinedButton.styleFrom(foregroundColor: Colors.white),
            child: Text("重试".t),
          ),
        ],
      ),
    );
  }

  Widget _buildTip(String tip) {
    return Container(
      padding: AppStyle.edgeInsetsA12,
      decoration: BoxDecoration(
        color: Colors.grey.shade900,
        borderRadius: BorderRadius.circular(12),
      ),
      child: Text(
        tip,
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 18, color: Colors.white),
      ),
    );
  }

  /// 左上角的视频信息（设置里打开）。全屏时顶部栏显示期间移到栏下面，
  /// 不被标题栏遮住；非全屏没有顶部栏
  Widget _buildStats(EdgeInsets padding, bool fullscreen, bool shown) {
    return AnimatedPositioned(
      duration: _barDuration,
      left: padding.left + 8,
      top: fullscreen && shown
          ? padding.top + 48 + playerGlassInset + 4
          : padding.top + 8,
      child: CaptureLayerBox(
        scope: controller.capture.scope,
        layer: CaptureLayer.videoStats,
        child: VideoStatsOverlay(player: player),
      ),
    );
  }

  /// 控制栏滑入滑出；鼠标停在栏上时不自动隐藏。
  /// 栏内按钮不获取焦点，键盘快捷键始终由播放器处理
  Widget _barWrapper({
    required bool shown,
    required Offset hiddenOffset,
    required Widget child,
  }) {
    return IgnorePointer(
      ignoring: !shown,
      child: AnimatedSlide(
        offset: shown ? Offset.zero : hiddenOffset,
        duration: _barDuration,
        child: MouseRegion(
          onEnter: (_) {
            _hoverBar = true;
            _hideTimer?.cancel();
          },
          onExit: (_) {
            _hoverBar = false;
            _restartHideTimer();
          },
          child: ExcludeFocus(child: child),
        ),
      ),
    );
  }

  /// 全屏时的顶部栏：返回 + 标题
  Widget _buildTopBar(EdgeInsets padding, bool shown) {
    return Positioned(
      left: 0,
      right: 0,
      top: 0,
      child: _barWrapper(
        shown: shown,
        hiddenOffset: const Offset(0, -1),
        child: GlassStyle.enabled
            ? PlayerGlassBar(
                shown: shown,
                safe: padding.copyWith(bottom: 0),
                side: 4,
                child: SizedBox(height: 48, child: _topBarRow()),
              )
            : Container(
                height: 48 + padding.top,
                padding: EdgeInsets.only(
                  left: padding.left + 12,
                  right: padding.right + 12,
                  top: padding.top,
                ),
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.bottomCenter,
                    end: Alignment.topCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black87,
                    ],
                  ),
                ),
                child: _topBarRow(),
              ),
      ),
    );
  }

  Widget _topBarRow() {
    return Row(
      children: [
        IconButton(
          onPressed: () => exitFullscreen(context),
          icon: const Icon(
            Icons.arrow_back,
            color: Colors.white,
            size: 24,
          ),
        ),
        // 返回键右边：显示、隐藏视频信息
        VideoStatsToggleButton(
          controller: controller.capture,
          color: Colors.white,
        ),
        AppStyle.hGap4,
        Expanded(
          child: Obx(() {
            var detail = controller.detail.value;
            return Text(
              detail == null
                  ? ""
                  : "${ReplayFormat.cleanTitle(detail.title)} - ${detail.userName}",
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(color: Colors.white, fontSize: 16),
            );
          }),
        ),
      ],
    );
  }

  Widget _buildBottomBar(EdgeInsets padding, bool fullscreen, bool shown) {
    var side = fullscreen ? 12.0 : 0.0;
    var singleRowWidth =
        (controller.partCount > 1 ? _singleRowWidthParts : _singleRowWidth) +
            // 连续播放时多一个“下一个视频”按钮
            (controller.inQueue ? 48 : 0);
    return Positioned(
      left: 0,
      right: 0,
      bottom: 0,
      child: _barWrapper(
        shown: shown,
        hiddenOffset: const Offset(0, 1),
        child: GlassStyle.enabled
            ? PlayerGlassBar(
                shown: shown,
                safe: padding.copyWith(top: 0),
                side: fullscreen ? 4 : 0,
                // 窄的时候是两行，圆角小一点
                radius: 20,
                child: _bottomBarContent(fullscreen, singleRowWidth),
              )
            : Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black87,
                    ],
                  ),
                ),
                padding: EdgeInsets.only(
                  left: padding.left + side,
                  right: padding.right + side,
                  bottom: padding.bottom,
                ),
                child: _bottomBarContent(fullscreen, singleRowWidth),
              ),
      ),
    );
  }

  Widget _bottomBarContent(bool fullscreen, double singleRowWidth) {
    return LayoutBuilder(
      builder: (context, constraints) {
        var progress = _ReplayProgress(
          player: player,
          onSeekStart: _onSeekStart,
          onSeekEnd: _onSeekEnd,
        );
        if (constraints.maxWidth >= singleRowWidth) {
          return Row(
            children: [
              ..._leftButtons(),
              Expanded(
                child: Padding(
                  padding: AppStyle.edgeInsetsL8,
                  child: progress,
                ),
              ),
              ..._rightButtons(fullscreen, compact: false),
            ],
          );
        }
        var overflow = constraints.maxWidth < _overflowWidth;
        return Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Padding(
              padding: AppStyle.edgeInsetsH12,
              child: progress,
            ),
            Row(
              children: [
                ..._leftButtons(compact: true, overflow: overflow),
                Expanded(
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: _rightButtons(
                      fullscreen,
                      compact: true,
                      overflow: overflow,
                    ),
                  ),
                ),
              ],
            ),
          ],
        );
      },
    );
  }

  /// [overflow] 时弹幕设置收进“更多”
  List<Widget> _leftButtons({bool compact = false, bool overflow = false}) {
    return [
      StreamBuilder<bool>(
        stream: player.stream.playing,
        initialData: player.state.playing,
        builder: (_, s) => _iconButton(
          compact: compact,
          onPressed: _togglePlay,
          icon: Icon(
            s.data == true ? Remix.pause_fill : Remix.play_fill,
            color: Colors.white,
          ),
        ),
      ),
      Obx(
        () => _iconButton(
          compact: compact,
          onPressed: controller.toggleDanmaku,
          icon: ImageIcon(
            AssetImage(
              controller.showDanmaku.value
                  ? 'assets/icons/icon_danmaku_close.png'
                  : 'assets/icons/icon_danmaku_open.png',
            ),
            size: 24,
            color: Colors.white,
          ),
        ),
      ),
      if (!overflow)
        _iconButton(
          compact: compact,
          onPressed: _showDanmakuSettings,
          icon: const ImageIcon(
            AssetImage('assets/icons/icon_danmaku_setting.png'),
            size: 24,
            color: Colors.white,
          ),
        ),
    ];
  }

  /// [overflow] 时清晰度、线路、画中画收进“更多”；分P、倍速始终显示
  List<Widget> _rightButtons(
    bool fullscreen, {
    required bool compact,
    bool overflow = false,
  }) {
    return [
      if (!_mobile)
        Builder(
          builder: (buttonContext) => Obx(() {
            var volume = AppSettingsController.instance.playerVolume.value;
            return _iconButton(
              compact: compact,
              onPressed: () => _showVolumeSlider(buttonContext),
              icon: Icon(
                // 一键静音时也显示成静音
                volume <= 0 || QuickMute.instance.silences(player)
                    ? Icons.volume_off
                    : volume < 50
                        ? Icons.volume_down
                        : Icons.volume_up,
                size: 24,
                color: Colors.white,
              ),
            );
          }),
        ),
      // 多P：上一P、当前第几P（点开选择）、下一P；到头时按钮变灰
      Obx(() {
        if (controller.partCount <= 1) {
          return const SizedBox.shrink();
        }
        var enabled = controller.hasPrevPart;
        return _iconButton(
          compact: compact,
          tooltip: "上一P".t,
          onPressed: enabled ? controller.prevPart : null,
          icon: Icon(
            Icons.skip_previous,
            color: enabled ? Colors.white : Colors.white38,
          ),
        );
      }),
      Obx(() {
        var count = controller.partCount;
        if (count <= 1) {
          return const SizedBox.shrink();
        }
        return _textButton(
          compact: compact,
          onPressed: _showParts,
          label: Text("P${controller.partIndex.value + 1}/$count"),
        );
      }),
      Obx(() {
        if (controller.partCount <= 1) {
          return const SizedBox.shrink();
        }
        var enabled = controller.hasNextPart;
        return _iconButton(
          compact: compact,
          tooltip: "下一P".t,
          onPressed: enabled ? controller.nextPart : null,
          icon: Icon(
            Icons.skip_next,
            color: enabled ? Colors.white : Colors.white38,
          ),
        );
      }),
      // 连续播放：下一个视频（上一P/下一P 仍然只切换分P）；窄屏时在“更多”里
      if (!overflow)
        Obx(() {
          if (!controller.inQueue) {
            return const SizedBox.shrink();
          }
          return _iconButton(
            compact: compact,
            tooltip: "下一个视频".t,
            onPressed: controller.nextInQueue,
            icon: const Icon(Icons.playlist_play, color: Colors.white),
          );
        }),
      _textButton(
        compact: compact,
        onPressed: _showSpeed,
        label: Obx(() {
          var v = controller.speed.value;
          return Text(v == 1.0 ? "倍速".t : "${_speedText(v)}x");
        }),
      ),
      if (!overflow)
        _textButton(
          compact: compact,
          onPressed: _showQuality,
          label: Obx(() => Text(_qualityName())),
        ),
      // 只有一条线路时不显示
      if (!overflow && controller.replaySite.replayLines.length > 1)
        _textButton(
          compact: compact,
          onPressed: _showLines,
          label: Obx(() => Text(_lineName())),
        ),
      // iOS 投屏时切换电视聊天栏
      const ExternalDisplayButton(size: 22),
      // iOS 画中画
      if (Platform.isIOS && !overflow)
        _iconButton(
          compact: compact,
          onPressed: controller.enterPip,
          icon: const Icon(
            Icons.picture_in_picture_alt,
            color: Colors.white,
            size: 22,
          ),
        ),
      _iconButton(
        compact: compact,
        tooltip: "更多".t,
        onPressed: _showMore,
        icon: const Icon(Icons.more_horiz, color: Colors.white),
      ),
      _iconButton(
        compact: compact,
        onPressed: () => toggleFullscreen(context),
        icon: Icon(
          fullscreen ? Remix.fullscreen_exit_fill : Remix.fullscreen_line,
          color: Colors.white,
        ),
      ),
    ];
  }

  LiveReplayQuality? _currentQuality() {
    var id = controller.quality.value;
    return controller.qualities.firstWhereOrNull((e) => e.id == id);
  }

  String _qualityName() => _currentQuality()?.name.t ?? "清晰度".t;

  String _lineName() {
    var id = controller.line.value;
    var current =
        controller.replaySite.replayLines.firstWhereOrNull((e) => e.id == id);
    return current == null || current.id.isEmpty ? "线路".t : current.name;
  }

  /// 控制栏图标按钮；窄屏时收紧尺寸，给分P、倍速等文字按钮留出位置
  Widget _iconButton({
    required bool compact,
    required VoidCallback? onPressed,
    required Widget icon,
    String? tooltip,
  }) {
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      style: compact
          ? IconButton.styleFrom(
              minimumSize: const Size(40, 40),
              padding: AppStyle.edgeInsetsA8,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            )
          : null,
      icon: icon,
    );
  }

  /// 与直播间相同的文字按钮；窄屏时收紧间距并允许省略
  Widget _textButton({
    required bool compact,
    required VoidCallback onPressed,
    required Widget label,
  }) {
    var button = TextButton(
      style: compact
          ? TextButton.styleFrom(
              minimumSize: const Size(40, 36),
              padding: AppStyle.edgeInsetsH8,
            )
          : null,
      onPressed: onPressed,
      child: DefaultTextStyle.merge(
        style: const TextStyle(color: Colors.white, fontSize: 15),
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        child: label,
      ),
    );
    if (compact) {
      return Flexible(child: button);
    }
    return ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 160),
      child: button,
    );
  }

  // ---------------- 弹窗 ----------------

  void _showVolumeSlider(BuildContext targetContext) {
    SmartDialog.showAttach(
      targetContext: targetContext,
      alignment: Alignment.topCenter,
      displayTime: const Duration(seconds: 3),
      maskColor: const Color(0x00000000),
      builder: (context) {
        return Container(
          decoration: BoxDecoration(
            borderRadius: AppStyle.radius12,
            color: Theme.of(context).cardColor,
          ),
          padding: AppStyle.edgeInsetsA4,
          // 不抢占播放器的键盘焦点
          child: ExcludeFocus(
            child: Obx(
              () => SizedBox(
                width: 200,
                child: Slider(
                  min: 0,
                  max: VolumeBoost.max,
                  value: VolumeBoost.clamp(
                    AppSettingsController.instance.playerVolume.value,
                  ),
                  onChanged: controller.setVolume,
                ),
              ),
            ),
          ),
        );
      },
    );
  }

  /// 竖屏非全屏时用底部弹窗，其他情况用右侧面板（全屏下也能显示）
  void _showOptions(String title, Widget child, {double width = 320}) {
    var portrait = MediaQuery.orientationOf(context) == Orientation.portrait;
    if (portrait && !isFullscreen(context)) {
      Utils.showBottomSheet(title: title, child: child);
    } else {
      Utils.showRightDialog(
        title: title,
        width: width,
        useSystem: true,
        child: child,
      );
    }
  }

  void _closeOptions(BuildContext context) {
    Navigator.of(context, rootNavigator: true).maybePop();
  }

  /// 与直播间相同的弹幕设置，修改后由控制器应用到所有弹幕层
  void _showDanmakuSettings() {
    _showOptions(
      "弹幕设置".t,
      Builder(
        builder: (sheetContext) => ListView(
          padding: AppStyle.edgeInsetsA12,
          children: [
            DanmuSettingsView(
              onTapDanmuShield: () {
                _closeOptions(sheetContext);
                Get.toNamed(RoutePath.kSettingsDanmuShield);
              },
            ),
          ],
        ),
      ),
      width: 400,
    );
  }

  void _showSpeed() {
    _showOptions(
      "倍速".t,
      Builder(
        builder: (sheetContext) => ListView(
          padding: EdgeInsets.zero,
          children: _speeds
              .map(
                (v) => ListTile(
                  selected: controller.speed.value == v,
                  title: Text("${_speedText(v)}x"),
                  onTap: () {
                    controller.changeSpeed(v);
                    _closeOptions(sheetContext);
                  },
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  void _showQuality() {
    if (controller.qualities.isEmpty) {
      return;
    }
    _showOptions(
      "清晰度".t,
      Builder(
        builder: (sheetContext) => ListView(
          padding: EdgeInsets.zero,
          children: controller.qualities
              .map(
                (q) => ReplayQualityTile(
                  quality: q,
                  selected: controller.quality.value == q.id,
                  onSelect: () {
                    _closeOptions(sheetContext);
                    // 点正在播放的一档也交给控制器：所选不可用、改播了这一档时
                    // 记为选择，之后不再按原来的请求
                    controller.changeQuality(q.id);
                  },
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  void _showParts() {
    var d = controller.detail.value;
    if (d == null || d.parts.length <= 1) {
      return;
    }
    _showOptions(
      "分P（共 {partsCount}P）".tf({"partsCount": d.parts.length}),
      Builder(
        builder: (sheetContext) => ListView(
          padding: EdgeInsets.zero,
          children: [
            for (var (i, part) in d.parts.indexed)
              ListTile(
                selected: controller.partIndex.value == i,
                title: Text(
                  ReplayFormat.partLabel(part.title, i, d.title),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
                subtitle: Text(ReplayFormat.duration(part.duration)),
                onTap: () {
                  _closeOptions(sheetContext);
                  if (i != controller.partIndex.value) {
                    controller.playPart(i);
                  }
                },
              ),
          ],
        ),
      ),
      width: 360,
    );
  }

  void _showLines() {
    _showOptions(
      "线路".t,
      Builder(
        builder: (sheetContext) => ListView(
          padding: EdgeInsets.zero,
          children: controller.replaySite.replayLines
              .map(
                (l) => ListTile(
                  selected: controller.line.value == l.id,
                  title: Text(l.name.t),
                  subtitle: l.id.isEmpty ? Text("平台分配的线路".t) : Text(l.id),
                  onTap: () {
                    _closeOptions(sheetContext);
                    if (l.id != controller.line.value) {
                      controller.changeLine(l.id);
                    }
                  },
                ),
              )
              .toList(),
        ),
      ),
    );
  }

  /// “更多”：视频信息开关，以及所有播放选项（窄屏时控制栏放不下的也在这里）
  void _showMore() {
    var settings = AppSettingsController.instance;
    _showOptions(
      "设置".t,
      Builder(
        builder: (sheetContext) {
          // 先关闭这个面板再打开下一个（等关闭完成，否则新面板会让关闭被忽略）
          Future<void> open(VoidCallback action) async {
            await Navigator.of(sheetContext, rootNavigator: true).maybePop();
            if (mounted) {
              action();
            }
          }

          return ListView(
            padding: EdgeInsets.zero,
            children: [
              Obx(
                () => SwitchListTile(
                  title: Text("显示视频信息（帧率、码率等）".t),
                  value: settings.playerVideoStats.value,
                  onChanged: settings.setPlayerVideoStats,
                ),
              ),
              // 连续播放时：开关和上一个/下一个视频
              if (controller.inQueue) ...[
                const Divider(height: 1),
                Obx(
                  () => SwitchListTile(
                    title: Text("连续播放".t),
                    subtitle: Text("播完自动播下一个".t),
                    value: controller.autoNext.value,
                    onChanged: controller.setAutoNext,
                  ),
                ),
                _queueTile(
                  "上一个视频".t,
                  controller.peekQueue(forward: false),
                  () => open(controller.prevInQueue),
                ),
                _queueTile(
                  "下一个视频".t,
                  controller.peekQueue(forward: true),
                  () => open(controller.nextInQueue),
                ),
              ],
              const Divider(height: 1),
              Obx(
                () => ListTile(
                  title: Text("倍速".t),
                  trailing: Text("${_speedText(controller.speed.value)}x"),
                  onTap: () => open(_showSpeed),
                ),
              ),
              Obx(
                () => SettingsNumber(
                  title: "快进/快退步长".t,
                  value: settings.replaySeekStep.value,
                  min: 5,
                  max: 120,
                  step: 5,
                  unit: "秒".t,
                  onChanged: settings.setReplaySeekStep,
                ),
              ),
              if (controller.partCount > 1)
                Obx(
                  () => ListTile(
                    title: Text("分P".t),
                    trailing: Text(
                      "P${controller.partIndex.value + 1}/${controller.partCount}",
                    ),
                    onTap: () => open(_showParts),
                  ),
                ),
              Obx(
                () {
                  var badge = _currentQuality()?.badge;
                  return ListTile(
                    title: Text("清晰度".t),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(_qualityName()),
                        if (badge != null) ...[
                          AppStyle.hGap4,
                          ReplayQualityBadge(badge),
                        ],
                      ],
                    ),
                    onTap: () => open(_showQuality),
                  );
                },
              ),
              if (controller.replaySite.replayLines.length > 1)
                Obx(
                  () => ListTile(
                    title: Text("线路".t),
                    trailing: Text(_lineName()),
                    onTap: () => open(_showLines),
                  ),
                ),
              ListTile(
                title: Text("弹幕设置".t),
                trailing: const Icon(Icons.chevron_right),
                onTap: () => open(_showDanmakuSettings),
              ),
              if (Platform.isIOS)
                ListTile(
                  title: Text("画中画".t),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => open(controller.enterPip),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// “更多”里的上一个/下一个视频，副标题是那个视频的标题（还没加载到时不显示）
Widget _queueTile(String title, LiveReplayItem? item, VoidCallback onTap) {
  return ListTile(
    title: Text(title),
    subtitle: item == null
        ? null
        : Text(
            ReplayFormat.cleanTitle(item.title),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
    trailing: const Icon(Icons.chevron_right),
    onTap: onTap,
  );
}

/// 清晰度角标：会员类是粉色实心标签，“登录”等其他角标是蓝色描边标签
class ReplayQualityBadge extends StatelessWidget {
  static const vipPink = Color(0xFFFB7299);
  static const biliBlue = Color(0xFF00AEEC);

  final String text;
  const ReplayQualityBadge(this.text, {super.key});

  @override
  Widget build(BuildContext context) {
    var vip = text == "大会员";
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
      decoration: BoxDecoration(
        color: vip ? vipPink : null,
        border: vip ? null : Border.all(color: biliBlue),
        borderRadius: BorderRadius.circular(3),
      ),
      child: Text(
        text.t,
        style: TextStyle(
          fontSize: 10,
          height: 1.3,
          fontWeight: FontWeight.w500,
          color: vip ? Colors.white : biliBlue,
        ),
      ),
    );
  }
}

/// 清晰度列表的一项：名称后面是角标（如“登录”）。
/// 当前账号不能选的置灰，点按时不切换、不关闭列表，只提示原因
class ReplayQualityTile extends StatelessWidget {
  final LiveReplayQuality quality;
  final bool selected;
  final VoidCallback onSelect;
  const ReplayQualityTile({
    required this.quality,
    required this.selected,
    required this.onSelect,
    super.key,
  });

  @override
  Widget build(BuildContext context) {
    var badge = quality.badge;
    return ListTile(
      selected: selected,
      title: Row(
        children: [
          Flexible(
            child: Text(
              quality.name.t,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: quality.available
                  ? null
                  : TextStyle(color: Theme.of(context).disabledColor),
            ),
          ),
          if (badge != null) ...[
            AppStyle.hGap8,
            Opacity(
              opacity: quality.available ? 1 : 0.6,
              child: ReplayQualityBadge(badge),
            ),
          ],
        ],
      ),
      onTap: quality.available
          ? onSelect
          : () => SmartDialog.showToast(
                quality.unavailableHint ?? "暂时无法选择这个清晰度".t,
              ),
    );
  }
}

/// 进度条：当前时间、可拖动的进度（含缓冲）、总时长
class _ReplayProgress extends StatefulWidget {
  final Player player;
  final VoidCallback onSeekStart;
  final VoidCallback onSeekEnd;
  const _ReplayProgress({
    required this.player,
    required this.onSeekStart,
    required this.onSeekEnd,
  });

  @override
  State<_ReplayProgress> createState() => _ReplayProgressState();
}

class _ReplayProgressState extends State<_ReplayProgress> {
  static const _timeStyle = TextStyle(
    fontSize: 14,
    color: Colors.white,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  late Duration _position = widget.player.state.position;
  late Duration _duration = widget.player.state.duration;
  late Duration _buffer = widget.player.state.buffer;
  final List<StreamSubscription> _subscriptions = [];

  /// 拖动中的位置（毫秒）
  double? _dragMs;

  /// 拖动结束后等待播放器跳转，避免进度条先跳回旧位置
  int? _seekMs;
  DateTime? _seekTime;

  @override
  void initState() {
    super.initState();
    var stream = widget.player.stream;
    _subscriptions.addAll([
      stream.position.listen(_onPosition),
      stream.duration.listen((e) => _update(() => _duration = e)),
      stream.buffer.listen((e) => _update(() => _buffer = e)),
    ]);
  }

  @override
  void dispose() {
    for (var subscription in _subscriptions) {
      subscription.cancel();
    }
    super.dispose();
  }

  void _update(VoidCallback fn) {
    if (mounted) {
      setState(fn);
    }
  }

  void _onPosition(Duration e) {
    var seekMs = _seekMs;
    if (seekMs != null) {
      var waiting =
          DateTime.now().difference(_seekTime!) < const Duration(seconds: 2);
      if (waiting && (e.inMilliseconds - seekMs).abs() > 1500) {
        return;
      }
      _seekMs = null;
    }
    _update(() => _position = e);
  }

  void _onChangeStart(double value) {
    widget.onSeekStart();
    setState(() => _dragMs = value);
  }

  void _onChangeEnd(double value) {
    var ms = value.round();
    widget.player.seek(Duration(milliseconds: ms));
    setState(() {
      _dragMs = null;
      _position = Duration(milliseconds: ms);
      _seekMs = ms;
      _seekTime = DateTime.now();
    });
    widget.onSeekEnd();
  }

  @override
  Widget build(BuildContext context) {
    var total = _duration.inMilliseconds.toDouble();
    var enabled = total > 0;
    var max = enabled ? total : 1.0;
    var value =
        (_dragMs ?? _position.inMilliseconds.toDouble()).clamp(0.0, max);
    var buffered = _buffer.inMilliseconds.toDouble().clamp(0.0, max);
    var hours = _duration.inHours > 0;
    var primary = Theme.of(context).colorScheme.primary;
    return Row(
      children: [
        Text(
          ReplayFormat.duration(value ~/ 1000, withHours: hours),
          style: _timeStyle,
        ),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              trackShape: const RoundedRectSliderTrackShape(),
              thumbShape: const RoundSliderThumbShape(
                enabledThumbRadius: 6,
                disabledThumbRadius: 0,
                elevation: 0,
                pressedElevation: 0,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 14),
              activeTrackColor: primary,
              thumbColor: primary,
              overlayColor: primary.withAlpha(48),
              inactiveTrackColor: Colors.white24,
              secondaryActiveTrackColor: Colors.white54,
              disabledActiveTrackColor: Colors.white24,
              disabledInactiveTrackColor: Colors.white24,
              disabledSecondaryActiveTrackColor: Colors.white24,
              disabledThumbColor: Colors.transparent,
            ),
            child: Slider(
              value: value,
              max: max,
              secondaryTrackValue: buffered,
              onChangeStart: enabled ? _onChangeStart : null,
              onChanged: enabled ? (v) => setState(() => _dragMs = v) : null,
              onChangeEnd: enabled ? _onChangeEnd : null,
            ),
          ),
        ),
        Text(
          ReplayFormat.duration(_duration.inSeconds),
          style: _timeStyle,
        ),
      ],
    );
  }
}

/// 弹幕层：每个播放器视图（普通/全屏）各有一块，由控制器按进度投放
class _ReplayDanmakuLayer extends StatefulWidget {
  final ReplayController controller;
  const _ReplayDanmakuLayer({required this.controller});

  @override
  State<_ReplayDanmakuLayer> createState() => _ReplayDanmakuLayerState();
}

class _ReplayDanmakuLayerState extends State<_ReplayDanmakuLayer> {
  DanmakuController? _danmakuController;

  @override
  void dispose() {
    if (_danmakuController != null) {
      widget.controller.detachDanmaku(_danmakuController!);
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    var settings = AppSettingsController.instance;
    var fullscreen = isFullscreen(context);
    return Obx(
      () => Offstage(
        offstage: !widget.controller.showDanmaku.value,
        child: Padding(
          padding: fullscreen
              ? EdgeInsets.only(
                  top: settings.danmuTopMargin.value,
                  bottom: settings.danmuBottomMargin.value,
                )
              : EdgeInsets.zero,
          child: DanmakuScreen(
            createdController: (c) {
              _danmakuController = c;
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted && _danmakuController == c) {
                  widget.controller.attachDanmaku(c, fullscreen: fullscreen);
                }
              });
            },
            option: widget.controller.danmakuOptionFor(fullscreen: fullscreen),
          ),
        ),
      ),
    );
  }
}
