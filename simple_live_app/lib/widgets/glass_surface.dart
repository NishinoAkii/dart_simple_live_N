import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:liquid_glass_widgets/liquid_glass_widgets.dart';
import 'package:simple_live_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_app/app/log.dart';

/// 液态玻璃能不能用、有没有打开。
///
/// 别处只用这个文件里的东西，不直接用 liquid_glass_widgets，
/// 以后换成 Flutter 官方的玻璃组件时只改这里
class GlassStyle {
  static int _iosMajor = 0;

  /// iOS 26 及以上。测试时把这一行改成 => true 就能在别的系统上看
  static bool get supported => _iosMajor >= 26;

  /// 可以用，并且在外观设置里打开了
  static bool get enabled =>
      supported && AppSettingsController.instance.liquidGlass.value;

  /// 启动时查一次系统版本，要在第一个页面出来之前
  static Future<void> init() async {
    if (!Platform.isIOS) {
      return;
    }
    try {
      var info = await DeviceInfoPlugin().iosInfo;
      _iosMajor = int.tryParse(info.systemVersion.split('.').first) ?? 0;
    } catch (e) {
      Log.logPrint(e);
    }
  }
}

/// 玻璃的两种样子
enum GlassKind {
  /// 带主题底色，用在列表和页面上面
  regular,

  /// 更透，用在视频上面：固定压暗一点，上面放白色图标和文字
  clear,
}

/// 一块玻璃：背后的内容模糊后透出来，边缘有高光。
///
/// 只用于浮在内容上的导航和控制层，不要放在列表里，也不要在玻璃上再叠玻璃。
/// 只在 [GlassStyle.enabled] 为真时构建它，否则走原来的样式
class GlassSurface extends StatefulWidget {
  /// 圆角半径；圆形按钮给边长的一半
  final double radius;
  final GlassKind kind;

  /// 代替默认底色的颜色，选中的按钮用（带透明度的主题色）
  final Color? tint;
  final Widget child;
  const GlassSurface({
    required this.radius,
    required this.child,
    this.kind = GlassKind.regular,
    this.tint,
    super.key,
  });

  @override
  State<GlassSurface> createState() => _GlassSurfaceState();
}

class _GlassSurfaceState extends State<GlassSurface> {
  static Future<void>? _shader;

  @override
  void initState() {
    super.initState();
    // 着色器是异步读的，包里读完以后不会自己重画
    (_shader ??= LightweightLiquidGlass.preWarm()).then((_) {
      if (mounted) {
        setState(() {});
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    var theme = Theme.of(context);
    var clear = widget.kind == GlassKind.clear;
    // 视频上面的玻璃不分深浅色，一律按深色画
    var dark = clear || theme.brightness == Brightness.dark;
    return GlassTheme(
      // 跟随 App 的深浅色，不跟随系统的
      data: GlassThemeData(
        brightness: dark ? Brightness.dark : Brightness.light,
      ),
      child: GlassContainer(
        useOwnLayer: true,
        quality: GlassQuality.standard,
        shape: LiquidRoundedRectangle(borderRadius: widget.radius),
        settings: (dark
                ? LiquidGlassSettings.ios27Dark
                : LiquidGlassSettings.ios27Light)
            .copyWith(
          glassColor: widget.tint ??
              (clear
                  // 画面亮的时候白色图标也看得清
                  ? Colors.black.withAlpha(90)
                  // 带上主题色，背后是花的封面时图标也看得清
                  : theme.colorScheme.surfaceContainer.withAlpha(150)),
          blur: clear ? 6 : 10,
        ),
        child: widget.child,
      ),
    );
  }
}

/// 并排的几块玻璃放进一组，一起读背后的画面，不用每块各拷贝一次整屏。
/// 互相重叠的玻璃不要放进同一组；没开玻璃时就是 [child] 本身
class GlassGroup extends StatelessWidget {
  final Widget child;
  const GlassGroup({required this.child, super.key});

  @override
  Widget build(BuildContext context) =>
      GlassStyle.enabled ? GlassBackdropGroup(child: child) : child;
}

/// 浮在页面底部的玻璃栏，放在 Scaffold.bottomNavigationBar，页面要 extendBody。
/// 在安全区（Home 指示条）上面，宽屏时不拉满
class GlassBottomBar extends StatelessWidget {
  /// 栏的高度，两端是半圆
  final double height;
  final Widget child;
  const GlassBottomBar({required this.height, required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      top: false,
      minimum: const EdgeInsets.fromLTRB(16, 8, 16, 12),
      child: Center(
        heightFactor: 1,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: GlassSurface(radius: height / 2, child: child),
        ),
      ),
    );
  }
}

/// 告诉里面的页面底部被玻璃栏挡住多高，列表用 [of] 加底部留白。
/// 没有玻璃栏时 [of] 是 0
class GlassBarInset extends StatelessWidget {
  final Widget child;
  const GlassBarInset({required this.child, super.key});

  static double of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<_GlassBarInset>()?.bottom ?? 0;

  @override
  Widget build(BuildContext context) {
    // extendBody 的 Scaffold 把底栏的高度放在 padding 里
    var data = MediaQuery.of(context);
    var bottom = data.padding.bottom;
    return MediaQuery(
      // 里面的 Scaffold 按 viewPadding 放悬浮按钮
      data: data.copyWith(
        viewPadding: data.viewPadding.copyWith(bottom: bottom),
      ),
      child: _GlassBarInset(bottom: bottom, child: child),
    );
  }
}

class _GlassBarInset extends InheritedWidget {
  final double bottom;
  const _GlassBarInset({required this.bottom, required super.child});

  @override
  bool updateShouldNotify(_GlassBarInset oldWidget) =>
      bottom != oldWidget.bottom;
}
