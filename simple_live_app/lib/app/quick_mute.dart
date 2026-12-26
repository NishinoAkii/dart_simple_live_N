import 'dart:async';
import 'dart:ffi' show DynamicLibrary, DynamicLibraryExtension, Int32, IntPtr;
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:media_kit/media_kit.dart';
import 'package:simple_live_app/app/active_players.dart';
import 'package:simple_live_app/app/desktop_shortcuts.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/app/multi_window/multi_window.dart';
import 'package:simple_live_app/app/multi_window/window_frame.dart';
import 'package:window_manager/window_manager.dart';

/// 一键静音要动的窗口和热键：藏起、显示这个窗口，副窗口和主窗口之间传话，
/// Windows 的全局热键。测试里换成假的
abstract class QuickMuteWindows {
  /// 这是连着主窗口的多开副窗口：按键交给主窗口
  bool get linked;

  /// 副窗口：告诉主窗口这里按了一键静音，主窗口收下时返回 true
  Future<bool> sendPress();

  /// 主窗口：告诉开着的副窗口一键静音开没开（[muted]）、窗口藏没藏（[hidden]）
  void broadcast({bool? muted, bool? hidden});

  /// 藏起这个窗口：任务栏、Alt+Tab 里都没有
  Future<void> hide();

  /// 显示这个窗口。[front] 为 true 时放到最前面，否则不拿焦点
  Future<void> show({required bool front});

  /// 注册全局热键（Windows 虚拟键码），注册上了返回 true
  Future<bool> registerHotKey(int vk);

  Future<void> unregisterHotKey();
}

typedef _ShowWindowNative = Int32 Function(IntPtr, Int32);
typedef _ShowWindowDart = int Function(int, int);

/// 真正的窗口：藏起、显示用 window_manager（SW_HIDE、SW_SHOW），
/// 副窗口显示时用 SW_SHOWNA（照原来的样子显示，不拿焦点）
class AppQuickMuteWindows implements QuickMuteWindows {
  const AppQuickMuteWindows();

  @override
  bool get linked =>
      MultiWindow.isSecondary && (MultiWindow.link?.online ?? false);

  @override
  Future<bool> sendPress() async =>
      await MultiWindow.link?.quickMute() ?? false;

  @override
  void broadcast({bool? muted, bool? hidden}) =>
      MultiWindow.quickMuteChanged(muted: muted, hidden: hidden);

  @override
  Future<void> hide() async {
    try {
      await windowManager.hide();
      // macOS：程序坞里也不显示（MainFlutterWindow.swift 的 setDockHidden）
      await _setDockHidden(true);
    } catch (e) {
      Log.logPrint(e);
    }
  }

  static Future<void> _setDockHidden(bool hidden) async {
    if (!Platform.isMacOS) {
      return;
    }
    try {
      await DesktopShortcuts.channel
          .invokeMethod("setDockHidden", {"hidden": hidden});
    } catch (e) {
      Log.logPrint(e);
    }
  }

  @override
  Future<void> show({required bool front}) async {
    try {
      await _setDockHidden(false);
      if (front) {
        await windowManager.show();
        // 最小化着的也还原，放到最前面
        await windowManager.focus();
      } else if (!_showNoActivate()) {
        await windowManager.show();
      }
    } catch (e) {
      Log.logPrint(e);
    }
  }

  /// Windows：照藏起来之前的样子显示（最大化的还是最大化），不拿焦点。做不到时返回 false
  static bool _showNoActivate() {
    if (!Platform.isWindows) {
      return false;
    }
    try {
      var hwnd = WindowFrame.instance.handle;
      if (hwnd == 0) {
        return false;
      }
      var showWindow = DynamicLibrary.open("user32.dll")
          .lookupFunction<_ShowWindowNative, _ShowWindowDart>("ShowWindow");
      // SW_SHOWNA
      showWindow(hwnd, 8);
      return true;
    } catch (e) {
      Log.logPrint(e);
      return false;
    }
  }

  @override
  Future<bool> registerHotKey(int vk) =>
      DesktopShortcuts.instance.registerHotKey(vk);

  @override
  Future<void> unregisterHotKey() =>
      DesktopShortcuts.instance.unregisterHotKey();
}

/// 一键静音（1.28.6）：一个键关掉所有窗口（主窗口和多开窗口）的声音，再按一次打开。
/// 可以选同时把所有窗口藏起来（任务栏上也没有），10 秒内再按一次显示出来，
/// 之后重新打开程序也能显示出来。
///
/// 静音是单独的一层（mpv 的 mute），不改各窗口、各直播间记着的静音和音量，也不改回放的静音；
/// 开着时新开的播放器也没有声音。开着时手动调了某个播放器的音量、点了静音，
/// 那个播放器就不再跟着这一层，按用户的操作来。
///
/// 状态由主窗口管：副窗口里按的交给主窗口，主窗口改自己的，再告诉所有副窗口。
/// 主窗口不在了（副窗口还开着）时，副窗口只管自己
class QuickMute {
  QuickMute({
    QuickMuteWindows windows = const AppQuickMuteWindows(),
    this.hotKeyTime = const Duration(seconds: 10),
    Future<void> Function(Player player, bool mute)? setMute,
  })  : _windows = windows,
        _setMute = setMute ?? _mpvMute {
    ActivePlayers.addOpenListener(_onPlayerOpened);
  }

  static QuickMute instance = QuickMute();

  final QuickMuteWindows _windows;

  /// 藏起窗口以后全局热键留多久（这段时间里别的程序收不到这个键）
  final Duration hotKeyTime;

  final Future<void> Function(Player player, bool mute) _setMute;

  /// 这个窗口里一键静音开着
  final active = false.obs;

  /// 开着时手动调过音量、点过静音的播放器：不再跟着这一层
  final Expando<bool> _left = Expando("QuickMute");

  bool _hidden = false;

  /// 所有窗口都被一键静音藏起来了（主窗口里；主窗口不在时自己藏起来的副窗口里）
  bool get hidden => _hidden;

  bool _hotKeyOn = false;

  /// 全局热键注册着
  bool get hotKeyOn => _hotKeyOn;

  Timer? _hotKeyTimer;

  /// 每藏起、显示一次加一：热键注册回来时已经显示了，就不要了
  int _round = 0;

  /// 不再管新开的播放器（测试用）
  void dispose() {
    ActivePlayers.removeOpenListener(_onPlayerOpened);
    _hotKeyTimer?.cancel();
  }

  // ---------------- 静音这一层 ----------------

  /// 这个播放器现在被一键静音关着声音（显示成静音）
  bool silences(Player player) => active.value && _left[player] != true;

  /// 手动调了音量、点了静音：这个播放器不再跟着一键静音，按用户的操作来。
  /// 返回此前是否处于一键静音（点静音时要按“已静音”来切换）
  bool leave(Player player) {
    if (!silences(player)) {
      return false;
    }
    _left[player] = true;
    _apply(player, false);
    // 显示静音的地方跟着变
    active.refresh();
    return true;
  }

  /// 开、关这个窗口里的一键静音（副窗口收到主窗口的通知时也调这个）
  void setLayer(bool on) {
    if (active.value == on) {
      return;
    }
    active.value = on;
    for (var player in ActivePlayers.all) {
      // 每次打开都从头算：上次离开这一层的也静音
      _left[player] = null;
      _apply(player, on);
    }
  }

  void _onPlayerOpened(Player player) {
    if (active.value) {
      _apply(player, true);
    }
  }

  void _apply(Player player, bool mute) {
    unawaited(_setMute(player, mute).catchError((Object e) {
      Log.logPrint(e);
    }));
  }

  /// mpv 的 mute：和音量分开，只管有没有声音
  static Future<void> _mpvMute(Player player, bool mute) async {
    var platform = player.platform;
    if (platform is NativePlayer) {
      await platform.setProperty("mute", mute ? "yes" : "no");
    }
  }

  // ---------------- 按键、藏起和显示 ----------------

  /// 按了一键静音的键
  Future<void> press() async {
    var mode = DesktopShortcuts.instance.quickMuteNow;
    if (mode == QuickMuteMode.off) {
      return;
    }
    // 副窗口：交给主窗口，由它告诉所有窗口；主窗口不在了时只管自己
    if (_windows.linked && await _windows.sendPress()) {
      return;
    }
    await toggle(mode);
  }

  /// 副窗口交过来的：按主窗口的设置
  void pressedInSub() =>
      unawaited(toggle(DesktopShortcuts.instance.quickMuteNow));

  /// 主窗口里按的、副窗口交过来的，或者主窗口不在时副窗口自己的：
  /// 藏着时显示出来；开着时关掉；关着时打开，[mode] 是“静音并最小化”时再把窗口都藏起来
  Future<void> toggle(QuickMuteMode mode) async {
    if (mode == QuickMuteMode.off) {
      return;
    }
    if (_hidden) {
      await showAll();
    } else if (active.value) {
      _setAll(false);
    } else {
      _setAll(true);
      if (mode == QuickMuteMode.hide) {
        await _hideAll();
      }
    }
  }

  void _setAll(bool on) {
    setLayer(on);
    _windows.broadcast(muted: on);
  }

  Future<void> _hideAll() async {
    _hidden = true;
    var round = ++_round;
    _windows.broadcast(hidden: true);
    await _windows.hide();
    await _armHotKey(round);
  }

  /// 热键、重新打开程序、藏着时又按了：所有窗口显示出来，还静音着（再按一次取消静音）
  Future<void> showAll() async {
    if (!_hidden) {
      return;
    }
    _hidden = false;
    _round++;
    await _disarmHotKey();
    _windows.broadcast(hidden: false);
    await _windows.show(front: true);
  }

  /// 副窗口：主窗口说所有窗口藏起来、显示出来（显示时不拿焦点，主窗口在最前面）
  void followHidden(bool hidden) {
    _hiddenByMain = hidden;
    unawaited(hidden ? _windows.hide() : _windows.show(front: false));
  }

  bool _hiddenByMain = false;

  /// 副窗口：现在跟着主窗口藏着（macOS 上又打开了程序时，转给主窗口显示所有窗口）
  bool get hiddenByMain => _hiddenByMain;

  /// 藏起来以后的 [hotKeyTime] 里，在别的程序里按这个键也能显示出来
  Future<void> _armHotKey(int round) async {
    var key =
        DesktopShortcuts.instance.bindings.value[ShortcutAction.quickMute];
    var vk = key == null ? null : ShortcutKeys.hotKeyCode(key);
    if (vk == null) {
      Log.w("一键静音：这个键不能用作全局热键，重新打开程序即可显示窗口");
      return;
    }
    if (!await _windows.registerHotKey(vk)) {
      Log.w("一键静音：全局热键注册失败（可能已被别的程序占用），重新打开程序即可显示窗口");
      return;
    }
    if (round != _round || !_hidden) {
      // 注册的时候已经显示出来了
      await _windows.unregisterHotKey();
      return;
    }
    _hotKeyOn = true;
    _hotKeyTimer?.cancel();
    _hotKeyTimer = Timer(hotKeyTime, () => unawaited(_disarmHotKey()));
  }

  /// 不再占着这个键（时间到了、显示出来了）
  Future<void> _disarmHotKey() async {
    _hotKeyTimer?.cancel();
    _hotKeyTimer = null;
    if (!_hotKeyOn) {
      return;
    }
    _hotKeyOn = false;
    await _windows.unregisterHotKey();
  }

  /// 藏起窗口以后按了全局热键
  void onHotKey() => unawaited(showAll());

  /// 主窗口：又打开了一次程序。窗口藏着时都显示出来，返回 true
  bool relaunched() {
    if (!_hidden) {
      return false;
    }
    unawaited(showAll());
    return true;
  }

  /// [QuickMuteKeys] 收到的键。[fullScreen] 是窗口现在是不是全屏
  KeyEventResult onKey(KeyEvent event, {bool fullScreen = false}) {
    var key =
        DesktopShortcuts.instance.bindings.value[ShortcutAction.quickMute];
    if (key == null ||
        event.logicalKey != key ||
        event is KeyUpEvent ||
        !_accepts(key, fullScreen)) {
      return KeyEventResult.ignored;
    }
    // 按住不放只算一次
    if (event is KeyDownEvent) {
      unawaited(press());
    }
    return KeyEventResult.handled;
  }

  bool _accepts(LogicalKeyboardKey key, bool fullScreen) {
    var shortcuts = DesktopShortcuts.instance;
    var keyboard = HardwareKeyboard.instance;
    // 只在电脑上：手机、平板接键盘时 Esc 照旧
    if (!(Platform.isWindows || Platform.isMacOS || Platform.isLinux) ||
        !shortcuts.enabled.value ||
        shortcuts.quickMuteNow == QuickMuteMode.off ||
        keyboard.isControlPressed ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        DesktopShortcuts.typingText()) {
      return false;
    }
    // 全屏时 Esc 照旧退出全屏
    if (fullScreen && key == LogicalKeyboardKey.escape) {
      return false;
    }
    // 最上面是对话框、底部弹窗、菜单：键交给它们（Esc 关掉它们）
    var context = FocusManager.instance.primaryFocus?.context;
    return context != null && ModalRoute.of(context) is PageRoute;
  }
}

/// 一键静音的键：包在导航器外面（KeyNavigation 里面），所有页面、多开窗口里都有。
/// 有焦点的那一项没用掉的键传到这里。这些时候不管，键照旧往外传：没开快捷键、
/// 选了关闭、在输入框里打字、最上面是对话框、底部弹窗或菜单、窗口全屏时的 Esc
class QuickMuteKeys extends StatefulWidget {
  final Widget child;
  const QuickMuteKeys({required this.child, super.key});

  /// 读窗口是不是全屏（测试里换成假的）
  @visibleForTesting
  static Future<bool> Function() readFullScreen = windowManager.isFullScreen;

  @override
  State<QuickMuteKeys> createState() => _QuickMuteKeysState();
}

class _QuickMuteKeysState extends State<QuickMuteKeys>
    with WidgetsBindingObserver {
  /// 窗口是不是全屏。按键时要马上知道，所以窗口大小变了就读一次记着：进出全屏时窗口大小都会变，
  /// window_manager 的进出全屏事件仅在原本最大化时触发
  bool _fullScreen = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(_readFullScreen());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeMetrics() => unawaited(_readFullScreen());

  Future<void> _readFullScreen() async {
    if (Platform.isAndroid || Platform.isIOS) {
      return;
    }
    try {
      _fullScreen = await QuickMuteKeys.readFullScreen();
    } catch (_) {
      // 测试里没有窗口插件
    }
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      skipTraversal: true,
      onKeyEvent: (_, event) =>
          QuickMute.instance.onKey(event, fullScreen: _fullScreen),
      child: widget.child,
    );
  }
}
