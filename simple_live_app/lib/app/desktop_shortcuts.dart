import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/log.dart';
import 'package:simple_live_app/i18n/i18n.dart';
import 'package:simple_live_app/services/local_storage_service.dart';

/// 直播间的快捷键
enum ShortcutAction {
  fullscreen,
  danmaku,
  mute,
  refresh,
  collapseChat,
  pause,
  volumeUp,
  volumeDown,

  /// 放在原来几个动作的后面：以前把 S 设给别的动作的，按键表里 S 还归那个动作（见 _dropDuplicates）
  screenshot,

  /// 一键静音（所有窗口）。在整个 App 里都有效，不经直播间、回放页的快捷键处理，
  /// 见 QuickMuteKeys。默认 Esc，别的动作不能用 Esc
  quickMute;

  String get label => switch (this) {
        ShortcutAction.fullscreen => "全屏".t,
        ShortcutAction.danmaku => "弹幕开关".t,
        ShortcutAction.mute => "静音".t,
        ShortcutAction.refresh => "刷新".t,
        ShortcutAction.collapseChat => "收起聊天".t,
        ShortcutAction.pause => "暂停和继续".t,
        ShortcutAction.volumeUp => "音量加".t,
        ShortcutAction.volumeDown => "音量减".t,
        ShortcutAction.screenshot => "截图".t,
        ShortcutAction.quickMute => "一键静音".t,
      };

  /// 按住不放时连续触发（只有音量）；别的按住只算一次
  bool get repeats =>
      this == ShortcutAction.volumeUp || this == ShortcutAction.volumeDown;
}

/// 按下一键静音的键时做什么
enum QuickMuteMode {
  /// 所有窗口静音，再按一次取消
  mute,

  /// 静音，并把所有窗口藏起来（任务栏上也没有）。只有 Windows
  hide,

  /// 不用一键静音
  off;

  /// 存着的名字；没存过、认不出时是静音
  static QuickMuteMode parse(String? name) =>
      values.firstWhere((e) => e.name == name, orElse: () => mute);
}

/// 按键表的规则：默认值、存取、冲突、不能用的键、显示的名字，以及 Windows 虚拟键码
class ShortcutKeys {
  static final Map<ShortcutAction, LogicalKeyboardKey> defaults = {
    ShortcutAction.fullscreen: LogicalKeyboardKey.keyF,
    ShortcutAction.danmaku: LogicalKeyboardKey.keyD,
    ShortcutAction.mute: LogicalKeyboardKey.keyM,
    ShortcutAction.refresh: LogicalKeyboardKey.keyR,
    ShortcutAction.collapseChat: LogicalKeyboardKey.keyC,
    ShortcutAction.pause: LogicalKeyboardKey.space,
    ShortcutAction.volumeUp: LogicalKeyboardKey.arrowUp,
    ShortcutAction.volumeDown: LogicalKeyboardKey.arrowDown,
    ShortcutAction.screenshot: LogicalKeyboardKey.keyS,
    ShortcutAction.quickMute: LogicalKeyboardKey.escape,
  };

  static Map<ShortcutAction, LogicalKeyboardKey?> get defaultMap =>
      Map<ShortcutAction, LogicalKeyboardKey?>.of(defaults);

  static final Set<LogicalKeyboardKey> _modifiers = {
    LogicalKeyboardKey.shift,
    LogicalKeyboardKey.shiftLeft,
    LogicalKeyboardKey.shiftRight,
    LogicalKeyboardKey.control,
    LogicalKeyboardKey.controlLeft,
    LogicalKeyboardKey.controlRight,
    LogicalKeyboardKey.alt,
    LogicalKeyboardKey.altLeft,
    LogicalKeyboardKey.altRight,
    LogicalKeyboardKey.meta,
    LogicalKeyboardKey.metaLeft,
    LogicalKeyboardKey.metaRight,
    LogicalKeyboardKey.capsLock,
    LogicalKeyboardKey.numLock,
    LogicalKeyboardKey.scrollLock,
    LogicalKeyboardKey.fn,
    LogicalKeyboardKey.fnLock,
  };

  /// 不能设成 [action] 的快捷键的键，返回原因；能用时为 null。
  /// Esc 只能给一键静音（全屏时 Esc 照旧退出全屏）
  static String? reservedReason(LogicalKeyboardKey key,
      [ShortcutAction? action]) {
    if (_modifiers.contains(key)) {
      return "Shift、Ctrl、Alt 这类键不能单独使用".t;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return "← 和 → 用于回放页快进、快退和直播间切换标签".t;
    }
    if (key == LogicalKeyboardKey.escape &&
        action != ShortcutAction.quickMute) {
      return "Esc 用于退出全屏".t;
    }
    if (key == LogicalKeyboardKey.tab) {
      return "Tab 用于切换焦点".t;
    }
    return null;
  }

  /// 读存着的按键表。没存过的动作用默认键；存成 0 的是关掉了
  static Map<ShortcutAction, LogicalKeyboardKey?> decode(String? text) {
    var map = defaultMap;
    if (text == null || text.isEmpty) {
      return map;
    }
    try {
      var json = jsonDecode(text);
      if (json is! Map) {
        return map;
      }
      for (var action in ShortcutAction.values) {
        var value = json[action.name];
        if (value is! int) {
          continue;
        }
        if (value == 0) {
          map[action] = null;
          continue;
        }
        var key = LogicalKeyboardKey(value);
        // 存着的键后来变成不能用了（或者数据坏了）：退回默认
        if (reservedReason(key, action) == null) {
          map[action] = key;
        }
      }
    } catch (e) {
      Log.logPrint(e);
    }
    return _dropDuplicates(map);
  }

  static String encode(Map<ShortcutAction, LogicalKeyboardKey?> map) {
    return jsonEncode({
      for (var action in ShortcutAction.values)
        action.name: map[action]?.keyId ?? 0,
    });
  }

  /// 同一个键给了两个动作（比如手改了备份）：后面的关掉
  static Map<ShortcutAction, LogicalKeyboardKey?> _dropDuplicates(
      Map<ShortcutAction, LogicalKeyboardKey?> map) {
    var used = <LogicalKeyboardKey>{};
    for (var action in ShortcutAction.values) {
      var key = map[action];
      if (key != null && !used.add(key)) {
        map[action] = null;
      }
    }
    return map;
  }

  /// [key] 已经给了哪个别的动作
  static ShortcutAction? conflict(Map<ShortcutAction, LogicalKeyboardKey?> map,
      ShortcutAction action, LogicalKeyboardKey key) {
    for (var other in ShortcutAction.values) {
      if (other != action && map[other] == key) {
        return other;
      }
    }
    return null;
  }

  /// 把 [action] 设成 [key]（null 为关掉）。和别的动作冲突时，别的动作的键关掉
  static Map<ShortcutAction, LogicalKeyboardKey?> assign(
      Map<ShortcutAction, LogicalKeyboardKey?> map,
      ShortcutAction action,
      LogicalKeyboardKey? key) {
    var result = Map<ShortcutAction, LogicalKeyboardKey?>.of(map);
    if (key != null) {
      var other = conflict(result, action, key);
      if (other != null) {
        result[other] = null;
      }
    }
    result[action] = key;
    return result;
  }

  /// [key] 是直播间、回放页的哪个动作。一键静音不算：它在整个 App 里处理（QuickMuteKeys），
  /// Esc 还要留给对话框和全屏
  static ShortcutAction? actionOf(
      Map<ShortcutAction, LogicalKeyboardKey?> map, LogicalKeyboardKey key) {
    for (var action in ShortcutAction.values) {
      if (action != ShortcutAction.quickMute && map[action] == key) {
        return action;
      }
    }
    return null;
  }

  /// 按键显示的名字，如 F、空格、↑
  static String label(LogicalKeyboardKey key) {
    if (key == LogicalKeyboardKey.space) return "空格".t;
    if (key == LogicalKeyboardKey.arrowUp) return "↑";
    if (key == LogicalKeyboardKey.arrowDown) return "↓";
    if (key == LogicalKeyboardKey.arrowLeft) return "←";
    if (key == LogicalKeyboardKey.arrowRight) return "→";
    // 一键静音的默认键：和键帽上印的一样
    if (key == LogicalKeyboardKey.escape) return "Esc";
    var text = key.keyLabel;
    if (text.trim().isEmpty) {
      return "0x${key.keyId.toRadixString(16)}";
    }
    return text;
  }

  static final Map<int, int> _virtualKeys = () {
    var map = <int, int>{};
    for (var e in kWindowsToLogicalKey.entries) {
      map.putIfAbsent(e.value.keyId, () => e.key);
    }
    return map;
  }();

  /// Windows 的虚拟键码（VK_*）；没有对应的为 null
  static int? windowsVirtualKey(LogicalKeyboardKey key) =>
      _virtualKeys[key.keyId];

  static Map<int, int> _reverse(Map<int, LogicalKeyboardKey> map) {
    var result = <int, int>{};
    for (var e in map.entries) {
      result.putIfAbsent(e.value.keyId, () => e.key);
    }
    return result;
  }

  static final Map<int, int> _macKeys = _reverse(kMacOsToLogicalKey);
  static final Map<int, int> _gtkKeys = _reverse(kGtkToLogicalKey);

  /// 全局热键按哪个系统的键码算（测试里固定成某个系统）
  @visibleForTesting
  static String? debugHotKeyOs;

  /// 交给原生注册全局热键的键码：Windows 是虚拟键码（VK_*），macOS 是键盘码（kVK_*，
  /// 给 Carbon 的 RegisterEventHotKey），Linux 是 X11 的键符号（keysym，给 XGrabKey）。
  /// 没有对应的为 null
  static int? hotKeyCode(LogicalKeyboardKey key) =>
      switch (debugHotKeyOs ?? Platform.operatingSystem) {
        "macos" => _macKeys[key.keyId],
        "linux" => _gtkKeys[key.keyId],
        _ => windowsVirtualKey(key),
      };

  static LogicalKeyboardKey? fromWindowsVirtualKey(int vk) =>
      kWindowsToLogicalKey[vk];
}

/// 一个能响应快捷键的页面（直播间的播放器）
class ShortcutTarget {
  /// 页面现在是不是显示在最上面
  final bool Function() isActive;

  /// 执行，返回是否处理了这个键；[repeat] 为按住不放时的连续触发
  final bool Function(ShortcutAction action, bool repeat) perform;

  /// 在设好的快捷键之前先看一下的键（直播间侧栏的方向键操作），处理了返回 true。
  /// 这时这个键不再当作快捷键
  final bool Function(LogicalKeyboardKey key, bool repeat)? navigate;

  ShortcutTarget({
    required this.isActive,
    required this.perform,
    this.navigate,
  });
}

/// 快捷键：设置、匹配按键，以及 Windows 上在直播间里临时断开输入法
///
/// 页面把按键事件交给 [handle]。Windows 上中文输入法会吞掉字母键，所以在直播间里、
/// 又没在输入框里打字时，原生端断开输入法，并在输入法处理之前截下设好的键，
/// 经 [channel] 的 keyDown 发回来（参考 A 的做法）
class DesktopShortcuts {
  static DesktopShortcuts instance = DesktopShortcuts();

  /// 开关（默认开）
  static const String kEnabled = "ShortcutsEnabled";

  /// 按键表，见 [ShortcutKeys.encode]
  static const String kBindings = "ShortcutBindings";

  /// 一键静音的方式（[QuickMuteMode] 的名字，1.28.5）
  static const String kQuickMuteMode = "QuickMuteMode";

  static const List<String> storageKeys = [kEnabled, kBindings, kQuickMuteMode];

  static const MethodChannel channel =
      MethodChannel("simple_live/desktop_shortcuts");

  final enabled = true.obs;
  final bindings =
      Rx<Map<ShortcutAction, LogicalKeyboardKey?>>(ShortcutKeys.defaultMap);
  final quickMuteMode = QuickMuteMode.mute.obs;

  /// 测试里当作 Windows（或别的系统）
  @visibleForTesting
  static bool? debugCanHide;

  /// 一键静音能不能把窗口藏起来：电脑上都能（1.29.0 起包括 macOS、Linux）。
  /// 全局热键：Windows、macOS 都有；Linux 只在 X11 下有，Wayland 下重新打开程序显示窗口
  static bool get canHide =>
      debugCanHide ??
      (Platform.isWindows || Platform.isMacOS || Platform.isLinux);

  /// 实际用的一键静音方式：不能藏窗口的系统上，“静音并最小化”当作静音
  QuickMuteMode get quickMuteNow {
    var mode = quickMuteMode.value;
    return mode == QuickMuteMode.hide && !canHide ? QuickMuteMode.mute : mode;
  }

  /// Windows：一键静音藏起窗口以后，按了全局热键（见 [registerHotKey]）
  void Function()? onHotKey;

  final List<ShortcutTarget> _targets = [];

  /// 设置页正在等用户按键：输入法也要断开，不然字母键被输入法拿走
  int _recording = 0;

  bool _native = false;
  String _sent = "";

  static LocalStorageService? get _storage =>
      Get.isRegistered<LocalStorageService>()
          ? LocalStorageService.instance
          : null;

  /// macOS、Linux：原生端只管全局热键（没有 Windows 那样的截键、断开输入法）
  bool _hotKeysOnly = false;

  /// 启动时调用
  void init() {
    load();
    if (Platform.isWindows) {
      _native = true;
      channel.setMethodCallHandler(onNativeCall);
      FocusManager.instance.addListener(sync);
    } else if (Platform.isMacOS || Platform.isLinux) {
      _hotKeysOnly = true;
      channel.setMethodCallHandler(onNativeCall);
    }
  }

  void load() {
    var s = _storage;
    if (s == null) return;
    enabled.value = s.getValue<bool>(kEnabled, true);
    bindings.value = ShortcutKeys.decode(s.getValue<String>(kBindings, ""));
    quickMuteMode.value =
        QuickMuteMode.parse(s.getValue<String>(kQuickMuteMode, ""));
  }

  void setEnabled(bool value) {
    enabled.value = value;
    _storage?.setValue<bool>(kEnabled, value);
    sync();
  }

  void setQuickMuteMode(QuickMuteMode mode) {
    quickMuteMode.value = mode;
    _storage?.setValue<String>(kQuickMuteMode, mode.name);
  }

  /// 注册全局热键（[vk] 是 [ShortcutKeys.hotKeyCode] 给的键码），窗口藏起来、
  /// 别的程序在前面时也能收到。注册上了返回 true；这时别的程序收不到这个键
  Future<bool> registerHotKey(int vk) async {
    if (!_native && !_hotKeysOnly) return false;
    try {
      return await channel.invokeMethod<bool>("registerHotKey", {"vk": vk}) ??
          false;
    } catch (e) {
      Log.logPrint(e);
      return false;
    }
  }

  Future<void> unregisterHotKey() async {
    if (!_native && !_hotKeysOnly) return;
    try {
      await channel.invokeMethod("unregisterHotKey");
    } catch (e) {
      Log.logPrint(e);
    }
  }

  void setKey(ShortcutAction action, LogicalKeyboardKey? key) {
    _save(ShortcutKeys.assign(bindings.value, action, key));
  }

  void resetKeys() => _save(ShortcutKeys.defaultMap);

  void _save(Map<ShortcutAction, LogicalKeyboardKey?> map) {
    bindings.value = map;
    _storage?.setValue<String>(kBindings, ShortcutKeys.encode(map));
    sync();
  }

  /// 焦点在输入框里（搜索等）
  static bool typingText() {
    var context = FocusManager.instance.primaryFocus?.context;
    return context != null &&
        (context.widget is EditableText ||
            context.findAncestorWidgetOfExactType<EditableText>() != null);
  }

  /// 这个按键事件该不该交给页面：没开快捷键、松开按键、在打字、按着 Ctrl/Alt/Win 时不交
  bool _accepts(KeyEvent event) {
    if (!enabled.value || event is KeyUpEvent || typingText()) {
      return false;
    }
    var keyboard = HardwareKeyboard.instance;
    return !keyboard.isControlPressed &&
        !keyboard.isAltPressed &&
        !keyboard.isMetaPressed;
  }

  /// 按键事件对应的动作。没开快捷键、松开按键、在打字、按着 Ctrl/Alt/Win 时为 null
  ShortcutAction? actionFor(KeyEvent event) {
    if (!_accepts(event)) {
      return null;
    }
    return ShortcutKeys.actionOf(bindings.value, event.logicalKey);
  }

  /// 页面的 onKeyEvent 调用
  KeyEventResult handle(KeyEvent event, ShortcutTarget target) {
    var navigate = target.navigate;
    if (navigate != null &&
        _accepts(event) &&
        navigate(event.logicalKey, event is KeyRepeatEvent)) {
      return KeyEventResult.handled;
    }
    var action = actionFor(event);
    if (action == null) {
      return KeyEventResult.ignored;
    }
    var repeat = event is KeyRepeatEvent;
    if (repeat && !action.repeats) {
      return KeyEventResult.handled;
    }
    return target.perform(action, repeat)
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  /// 页面在 initState、dispose 里调用；那时还在构建，等这一帧完了再看焦点
  void attach(ShortcutTarget target) {
    _targets.add(target);
    scheduleMicrotask(sync);
  }

  void detach(ShortcutTarget target) {
    _targets.remove(target);
    scheduleMicrotask(sync);
  }

  /// 最上面那个页面
  ShortcutTarget? get activeTarget {
    for (var target in _targets.reversed) {
      if (target.isActive()) {
        return target;
      }
    }
    return null;
  }

  void beginRecording() {
    _recording++;
    sync();
  }

  void endRecording() {
    if (_recording > 0) _recording--;
    sync();
  }

  /// 原生端现在该怎样：断不断开输入法、截哪些键
  @visibleForTesting
  Map<String, Object> captureState() {
    var capture = enabled.value && activeTarget != null && !typingText();
    var keys = <int>[];
    if (capture) {
      for (var e in bindings.value.entries) {
        // 一键静音的键不截：交给 Flutter，Esc 照旧能关对话框、退出全屏
        if (e.key == ShortcutAction.quickMute) continue;
        var key = e.value;
        var vk = key == null ? null : ShortcutKeys.windowsVirtualKey(key);
        if (vk != null) keys.add(vk);
      }
      keys.sort();
    }
    return {"imeOff": capture || _recording > 0, "keys": keys};
  }

  /// 页面、焦点、设置变了以后告诉原生端
  void sync() {
    if (!_native) return;
    var state = captureState();
    var text = jsonEncode(state);
    if (text == _sent) return;
    _sent = text;
    channel.invokeMethod("setCapture", state).catchError((e) {
      Log.logPrint(e);
    });
  }

  /// 原生端截下的键（keyDown）、一键静音的全局热键（hotKey）
  @visibleForTesting
  Future<dynamic> onNativeCall(MethodCall call) async {
    if (call.method == "hotKey") {
      onHotKey?.call();
      return null;
    }
    if (call.method != "keyDown") return null;
    var args = call.arguments;
    if (args is! Map) return null;
    var vk = args["vk"];
    var repeat = args["repeat"] == true;
    var key = vk is int ? ShortcutKeys.fromWindowsVirtualKey(vk) : null;
    var target = activeTarget;
    if (key == null || target == null || !enabled.value || typingText()) {
      // 状态刚变（比如刚点进输入框），按键已经被截下来了：这个键作废，重新告诉原生端
      _sent = "";
      sync();
      return null;
    }
    // ↑↓、空格设成了音量、暂停时由这里截下：在直播间侧栏的“关注”页里先当方向键用
    if (target.navigate?.call(key, repeat) ?? false) return null;
    var action = ShortcutKeys.actionOf(bindings.value, key);
    if (action == null || (repeat && !action.repeats)) return null;
    target.perform(action, repeat);
    return null;
  }
}

/// 把一个页面变成快捷键的目标：在最上面显示时响应快捷键。
///
/// 包一层 FocusScope：输入框失去焦点后，焦点落在这里，按键还能传到这一层
class ShortcutArea extends StatefulWidget {
  final bool Function(ShortcutAction action, bool repeat) onAction;

  /// 见 [ShortcutTarget.navigate]
  final bool Function(LogicalKeyboardKey key, bool repeat)? onNavigate;
  final Widget child;
  const ShortcutArea({
    required this.onAction,
    required this.child,
    this.onNavigate,
    super.key,
  });

  @override
  State<ShortcutArea> createState() => _ShortcutAreaState();
}

class _ShortcutAreaState extends State<ShortcutArea> {
  late final ShortcutTarget _target = ShortcutTarget(
    isActive: () => mounted && (_route?.isCurrent ?? true),
    perform: (action, repeat) => widget.onAction(action, repeat),
    navigate: (key, repeat) => widget.onNavigate?.call(key, repeat) ?? false,
  );
  ModalRoute<Object?>? _route;

  @override
  void initState() {
    super.initState();
    DesktopShortcuts.instance.attach(_target);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _route = ModalRoute.of(context);
  }

  @override
  void dispose() {
    DesktopShortcuts.instance.detach(_target);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      autofocus: true,
      onKeyEvent: (_, event) =>
          DesktopShortcuts.instance.handle(event, _target),
      child: widget.child,
    );
  }
}
