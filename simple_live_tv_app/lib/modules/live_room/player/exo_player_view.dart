import 'package:flutter/material.dart';
import 'package:flutter_screenutil/flutter_screenutil.dart';
import 'package:get/get.dart';
import 'package:simple_live_tv_app/app/controller/app_settings_controller.dart';
import 'package:simple_live_tv_app/modules/live_room/player/exo_player.dart';

/// 放在 media_kit 的 Video 控制层最下面：用 ExoPlayer 播时它的画面盖住 media_kit 的，
/// 弹幕和控制栏（[child]）照旧在最上层。没在用 ExoPlayer 时只有 [child]
class ExoPlayerLayer extends StatelessWidget {
  const ExoPlayerLayer({
    required this.exo,
    required this.child,
    super.key,
  });

  final ExoLivePlayer exo;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Obx(
          () => exo.active.value
              ? ExoPlayerView(exo: exo)
              : const SizedBox.shrink(),
        ),
        child,
      ],
    );
  }
}

/// ExoPlayer 的画面（原生 TextureView）。按“画面比例”设置缩放，缓冲时转圈；
/// 开了“进入后台自动暂停”时跟着暂停、继续
class ExoPlayerView extends StatefulWidget {
  const ExoPlayerView({required this.exo, super.key});

  final ExoLivePlayer exo;

  /// 按画面比例设置算出画面的大小：0 适应，1 拉伸，2 铺满，3 16:9，4 4:3。
  /// [videoAspect] 为画面的宽高比，还不知道时按 16:9
  static Size fitSize(Size box, double? videoAspect, int scaleMode) {
    if (box.isEmpty) {
      return box;
    }
    var aspect = switch (scaleMode) {
      3 => 16 / 9,
      4 => 4 / 3,
      _ => (videoAspect == null || videoAspect <= 0) ? 16 / 9 : videoAspect,
    };
    if (scaleMode == 1) {
      return box;
    }
    var wider = box.width / box.height > aspect;
    // 铺满：盖住整个区域，多出的裁掉；其余：整个画面放得下
    if (scaleMode == 2 ? !wider : wider) {
      return Size(box.height * aspect, box.height);
    }
    return Size(box.width, box.width / aspect);
  }

  @override
  State<ExoPlayerView> createState() => _ExoPlayerViewState();
}

class _ExoPlayerViewState extends State<ExoPlayerView>
    with WidgetsBindingObserver {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // 同 media_kit 的 Video：开了“进入后台自动暂停”时跟着暂停
    if (!AppSettingsController.instance.playerAutoPause.value) {
      return;
    }
    if (state == AppLifecycleState.paused) {
      widget.exo.pause();
    } else if (state == AppLifecycleState.resumed) {
      widget.exo.play();
    }
  }

  @override
  Widget build(BuildContext context) {
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          Obx(() {
            var w = widget.exo.width.value;
            var h = widget.exo.height.value;
            var mode = AppSettingsController.instance.scaleMode.value;
            var aspect = w > 0 && h > 0 ? w / h : null;
            return LayoutBuilder(
              builder: (context, box) {
                var size = ExoPlayerView.fitSize(box.biggest, aspect, mode);
                return ClipRect(
                  child: OverflowBox(
                    minWidth: size.width,
                    maxWidth: size.width,
                    minHeight: size.height,
                    maxHeight: size.height,
                    // 遥控器的方向键不能把焦点移到画面上，点按也交给上面的控制层
                    child: const ExcludeFocus(
                      child: IgnorePointer(
                        child: AndroidView(viewType: ExoLivePlayer.viewType),
                      ),
                    ),
                  ),
                );
              },
            );
          }),
          Center(
            child: Obx(
              () => Visibility(
                visible: widget.exo.buffering.value,
                child: SizedBox(
                  width: 64.w,
                  height: 64.w,
                  child: CircularProgressIndicator(
                    strokeWidth: 8.w,
                    color: Colors.white,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
