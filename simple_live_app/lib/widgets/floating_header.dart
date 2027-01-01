import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:simple_live_app/widgets/glass_surface.dart';

/// 侧栏顶上的按钮浮在列表上面：列表占满整页，一开始从按钮下面排起，
/// 往上滚时从按钮下面穿过。按钮之间的空隙是透明的，看得到下面的内容。
///
/// [header] 是原来顶栏里的那几行按钮（顺序、排法不变）；[body] 拿到按钮占的高度，
/// 用它给列表加上面的留白
class FloatingHeader extends StatefulWidget {
  final Widget header;
  final Widget Function(BuildContext context, double top) body;
  const FloatingHeader({required this.header, required this.body, super.key});

  @override
  State<FloatingHeader> createState() => _FloatingHeaderState();
}

class _FloatingHeaderState extends State<FloatingHeader> {
  double _top = 0;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        widget.body(context, _top),
        Positioned(
          top: 0,
          left: 0,
          right: 0,
          // 按钮互不重叠，开着玻璃时一起读背后的画面
          child: GlassGroup(
            child: FloatingStyle(
              child: MeasureSize(
                onChange: (size) {
                  if (mounted && size.height != _top) {
                    setState(() => _top = size.height);
                  }
                },
                child: widget.header,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 浮在内容上的按钮用的颜色：半透明的卡片色，选中的用主题色。
/// 标签（Chip）只能从主题换颜色，要玻璃底的用 [FloatingChip] 包一层
class FloatingStyle extends StatelessWidget {
  final Widget child;
  const FloatingStyle({required this.child, super.key});

  static Color background(BuildContext context) =>
      Theme.of(context).cardColor.withAlpha(205);

  static Color selected(BuildContext context) =>
      Theme.of(context).colorScheme.secondaryContainer.withAlpha(235);

  @override
  Widget build(BuildContext context) {
    var scheme = Theme.of(context).colorScheme;
    var chips = ChipTheme.of(context);
    return ChipTheme(
      data: chips.copyWith(
        color: WidgetStateProperty.resolveWith(
          (states) => states.contains(WidgetState.selected)
              ? selected(context)
              : background(context),
        ),
        elevation: 1,
        pressElevation: 2,
        shadowColor: Colors.black38,
        side: BorderSide(color: scheme.outlineVariant.withAlpha(150)),
        // 主题里给了 labelStyle，标签就不用自带的默认样式了，颜色要在这里给：
        // 不给的话文字没有颜色，画出来是白的，浅色主题下看不清
        labelStyle: (chips.labelStyle ?? const TextStyle()).copyWith(
          fontSize: 13,
          color: chips.labelStyle?.color ??
              WidgetStateColor.resolveWith(
                (states) => states.contains(WidgetState.selected)
                    ? scheme.onSecondaryContainer
                    : scheme.onSurface,
              ),
        ),
      ),
      child: child,
    );
  }
}

/// 浮在内容上的标签（FilterChip、ChoiceChip）。没开液态玻璃时原样返回 [child]；
/// 开着时垫一块玻璃，标签自己的底色、边线和阴影去掉，选中的带主题色。
/// 占的位置和点得到的范围不变
class FloatingChip extends StatelessWidget {
  final bool selected;
  final Widget child;
  const FloatingChip({required this.selected, required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    if (!GlassStyle.enabled) {
      return child;
    }
    var theme = Theme.of(context);
    var glass = GlassSurface(
      radius: 8,
      tint:
          selected ? theme.colorScheme.secondaryContainer.withAlpha(200) : null,
      child: Theme(
        // 标签最底下那层 Material 用的是 canvasColor，也要透明。
        // 上下的留白改由外面的 _ChipTapArea 给，玻璃只垫在看得见的那块下面
        data: theme.copyWith(
          canvasColor: Colors.transparent,
          materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
        ),
        child: ChipTheme(
          data: ChipTheme.of(context).copyWith(
            color: const WidgetStatePropertyAll(Colors.transparent),
            elevation: 0,
            pressElevation: 0,
            shadowColor: Colors.transparent,
            surfaceTintColor: Colors.transparent,
            side: BorderSide.none,
          ),
          child: child,
        ),
      ),
    );
    // 和标签自己的算法一样：手机上至少 48 高，电脑上不加
    var adjust = theme.visualDensity.baseSizeAdjustment;
    var padded = theme.materialTapTargetSize == MaterialTapTargetSize.padded;
    return _ChipTapArea(
      constraints: padded
          ? BoxConstraints(
              minWidth: kMinInteractiveDimension + adjust.dx,
              minHeight: kMinInteractiveDimension + adjust.dy,
            )
          : const BoxConstraints(),
      child: Center(widthFactor: 1, heightFactor: 1, child: glass),
    );
  }
}

/// 点在标签上下留白里的，算点在标签上（Flutter 的标签自己也是这样做的）
class _ChipTapArea extends SingleChildRenderObjectWidget {
  final BoxConstraints constraints;
  const _ChipTapArea({required this.constraints, required super.child});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderChipTapArea(constraints);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderChipTapArea).additionalConstraints = constraints;
  }
}

class _RenderChipTapArea extends RenderConstrainedBox {
  _RenderChipTapArea(BoxConstraints constraints)
      : super(additionalConstraints: constraints);

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!size.contains(position)) {
      return false;
    }
    var middle = Offset(position.dx, size.height / 2);
    return result.addWithRawTransform(
      transform: MatrixUtils.forceToPoint(middle),
      position: position,
      hitTest: (result, _) => child!.hitTest(result, position: middle),
    );
  }
}

/// 浮在内容上的一段文字（标题、数量）：和按钮一样的半透明底
class FloatingLabel extends StatelessWidget {
  final Widget child;
  const FloatingLabel({required this.child, super.key});

  @override
  Widget build(BuildContext context) {
    if (GlassStyle.enabled) {
      return GlassSurface(
        radius: 16,
        // 文字样式从 Material 来，和没有玻璃时一样
        child: Material(
          type: MaterialType.transparency,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 32),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              child: child,
            ),
          ),
        ),
      );
    }
    return Material(
      color: FloatingStyle.background(context),
      elevation: 1,
      borderRadius: BorderRadius.circular(16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 32),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: child,
        ),
      ),
    );
  }
}

/// 布局后报告自己的大小（大小变了才报），给 [FloatingHeader] 量按钮占多高
class MeasureSize extends SingleChildRenderObjectWidget {
  final ValueChanged<Size> onChange;
  const MeasureSize({required this.onChange, required super.child, super.key});

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderMeasureSize(onChange);

  @override
  void updateRenderObject(BuildContext context, RenderObject renderObject) {
    (renderObject as _RenderMeasureSize).onChange = onChange;
  }
}

class _RenderMeasureSize extends RenderProxyBox {
  ValueChanged<Size> onChange;
  Size? _last;
  _RenderMeasureSize(this.onChange);

  @override
  void performLayout() {
    super.performLayout();
    var now = size;
    if (now == _last) return;
    _last = now;
    WidgetsBinding.instance.addPostFrameCallback((_) => onChange(now));
  }
}
