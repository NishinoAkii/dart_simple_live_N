import 'dart:async';

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:simple_live_app/app/desktop_shortcuts.dart';

/// 键盘操作：方向键移动焦点、Enter 打开是 Flutter 自带的，这里加两样：
/// 空格弹出有焦点那一项的长按菜单；用键盘移动焦点时在那一项外面画一圈框。
/// 包在导航器外面，所有页面都有
class KeyNavigation extends StatelessWidget {
  final Widget child;
  const KeyNavigation({required this.child, super.key});

  static final KeyMenuAction _menu = KeyMenuAction();

  @override
  Widget build(BuildContext context) {
    return Shortcuts(
      shortcuts: const {
        SingleActivator(LogicalKeyboardKey.space): KeyMenuIntent(),
      },
      child: Actions(
        actions: {KeyMenuIntent: _menu},
        child: KeyFocusRing(child: child),
      ),
    );
  }

  /// [node] 是不是能按下的一项（按钮、列表行、标签、勾选框等，Enter 能按下）。
  /// 整页、输入框、播放器这类自己处理按键的不算
  static bool isControl(FocusNode? node) {
    var context = node?.context;
    if (node == null || context == null || node is FocusScopeNode) {
      return false;
    }
    var found = false;
    var depth = 0;
    // InkWell、勾选框等的焦点外面隔两三层就是登记了“按下”的 Actions
    context.visitAncestorElements((element) {
      var widget = element.widget;
      if (widget is Actions) {
        var action = widget.actions[ActivateIntent];
        if (action != null) {
          found = action.isEnabled(const ActivateIntent());
          return false;
        }
      }
      depth++;
      return depth < 4 && widget is! Focus;
    });
    return found;
  }
}

class KeyMenuIntent extends Intent {
  const KeyMenuIntent();
}

/// 空格：有焦点的那一项有长按菜单（关注、直播间卡片、观看记录等）时弹出菜单。
/// 没有长按菜单、在输入框里打字时不管，空格照旧（按下按钮、输入空格）
class KeyMenuAction extends Action<KeyMenuIntent> {
  @override
  bool isEnabled(KeyMenuIntent intent) => menuOf(primaryFocus) != null;

  @override
  Object? invoke(KeyMenuIntent intent) {
    menuOf(primaryFocus)?.call();
    return null;
  }

  /// [node] 那一项的长按菜单，没有长按时用右键菜单；都没有时为 null
  static VoidCallback? menuOf(FocusNode? node) {
    var context = node?.context;
    if (node == null ||
        context == null ||
        node is FocusScopeNode ||
        DesktopShortcuts.typingText()) {
      return null;
    }
    VoidCallback? found;
    var depth = 0;
    context.visitAncestorElements((element) {
      var widget = element.widget;
      if (widget is InkResponse) {
        found = widget.onLongPress ?? widget.onSecondaryTap;
        return false;
      }
      // 只看这一项自己（InkWell 和它的焦点之间隔着两三层），
      // 不往外找到包着它的卡片、列表行
      depth++;
      return depth < 6 &&
          widget is! Focus &&
          widget is! FocusableActionDetector &&
          widget is! Shortcuts;
    });
    return found;
  }
}

/// 用键盘（方向键、Tab）移动焦点时，在有焦点的那一项外面画一圈主题色的框。
/// 鼠标点了、手指碰了以后不画（焦点还在那里，再按方向键接着走）
class KeyFocusRing extends StatefulWidget {
  final Widget child;
  const KeyFocusRing({required this.child, super.key});

  /// 那圈框（测试里找它）
  @visibleForTesting
  static const Key ringKey = ValueKey("KeyFocusRing.ring");

  @override
  State<KeyFocusRing> createState() => _KeyFocusRingState();
}

class _KeyFocusRingState extends State<KeyFocusRing>
    with WidgetsBindingObserver {
  static final Set<LogicalKeyboardKey> _moveKeys = {
    LogicalKeyboardKey.arrowUp,
    LogicalKeyboardKey.arrowDown,
    LogicalKeyboardKey.arrowLeft,
    LogicalKeyboardKey.arrowRight,
    LogicalKeyboardKey.tab,
  };

  /// 最近一次是用键盘移动焦点（之后没有点过鼠标、碰过屏幕）
  bool _keyboard = false;

  /// 刚按下方向键、Tab：这个键处理完以前焦点变了，就是用键盘移过去的
  /// （页面自己用掉的方向键，比如回放页快进，焦点不变，不算）
  bool _moving = false;
  bool _framePending = false;
  Rect? _rect;
  final List<Timer> _timers = [];

  @override
  void initState() {
    super.initState();
    FocusManager.instance.addListener(_onFocus);
    HardwareKeyboard.instance.addHandler(_onKey);
    GestureBinding.instance.pointerRouter.addGlobalRoute(_onPointer);
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onFocus);
    HardwareKeyboard.instance.removeHandler(_onKey);
    GestureBinding.instance.pointerRouter.removeGlobalRoute(_onPointer);
    WidgetsBinding.instance.removeObserver(this);
    _cancelTimers();
    super.dispose();
  }

  bool _onKey(KeyEvent event) {
    if (event is! KeyUpEvent && _moveKeys.contains(event.logicalKey)) {
      // 焦点变了在这个键处理完后的微任务里通知，计时器在那之后
      _moving = true;
      Timer.run(() => _moving = false);
    }
    return false;
  }

  void _onFocus() {
    if (_moving) {
      _keyboard = true;
    }
    _changed();
  }

  void _onPointer(PointerEvent event) {
    if (event is PointerDownEvent && _keyboard) {
      _keyboard = false;
      _changed();
    }
  }

  @override
  void didChangeMetrics() => _changed();

  void _cancelTimers() {
    for (var timer in _timers) {
      timer.cancel();
    }
    _timers.clear();
  }

  /// 焦点变了、窗口大小变了：这一帧排好后看一次框该在哪，换页、滚动的动画走完前再看几次
  void _changed() {
    _cancelTimers();
    if (!_keyboard && _rect == null) {
      return;
    }
    _updateNextFrame();
    for (var ms in const [120, 300, 600]) {
      _timers.add(Timer(Duration(milliseconds: ms), _update));
    }
  }

  /// 这一帧排好后看一次（一帧里来几次都只看一次）
  void _updateNextFrame() {
    if (_framePending) {
      return;
    }
    _framePending = true;
    WidgetsBinding.instance
      ..addPostFrameCallback((_) {
        _framePending = false;
        _update();
      })
      ..ensureVisualUpdate();
  }

  void _update() {
    if (!mounted) {
      return;
    }
    var rect = _keyboard ? _rectOf(FocusManager.instance.primaryFocus) : null;
    if (rect != _rect) {
      setState(() => _rect = rect);
    }
  }

  /// 框在这一层里的位置（已经往外扩了一点）。焦点不在能按下的一项上（整页、输入框、
  /// 播放器）、那一项滚出了列表时为 null
  Rect? _rectOf(FocusNode? node) {
    if (!KeyNavigation.isControl(node) || DesktopShortcuts.typingText()) {
      return null;
    }
    var box = node!.context!.findRenderObject();
    var me = context.findRenderObject();
    if (box is! RenderBox ||
        me is! RenderBox ||
        !box.attached ||
        !box.hasSize ||
        !me.hasSize) {
      return null;
    }
    // 按变换算（换页动画时页面有缩放）
    var rect = MatrixUtils.transformRect(
        box.getTransformTo(null), Offset.zero & box.size);
    // 列表里滚到标题栏、标签栏底下的部分不画
    for (var view = RenderAbstractViewport.maybeOf(box.parent);
        view != null;
        view = RenderAbstractViewport.maybeOf(view.parent)) {
      RenderObject viewport = view;
      if (viewport is RenderBox && viewport.hasSize) {
        rect = rect.intersect(MatrixUtils.transformRect(
            viewport.getTransformTo(null), Offset.zero & viewport.size));
      }
    }
    if (rect.width <= 0 || rect.height <= 0) {
      return null;
    }
    // 贴着窗口边的那一项：框收在窗口里面，不被切掉
    return Rect.fromPoints(
      me.globalToLocal(rect.topLeft),
      me.globalToLocal(rect.bottomRight),
    ).inflate(2).intersect(Offset.zero & me.size);
  }

  @override
  Widget build(BuildContext context) {
    var rect = _rect;
    return NotificationListener<ScrollNotification>(
      onNotification: (_) {
        if (_rect != null) {
          _updateNextFrame();
        }
        return false;
      },
      child: Stack(
        fit: StackFit.passthrough,
        clipBehavior: Clip.none,
        children: [
          widget.child,
          if (rect != null)
            Positioned.fromRect(
              key: KeyFocusRing.ringKey,
              rect: rect,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    border: Border.all(
                      color: Theme.of(context).colorScheme.primary,
                      width: 2,
                    ),
                    borderRadius: BorderRadius.circular(8),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}
