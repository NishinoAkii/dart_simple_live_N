import 'dart:math';

import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/app/app_style.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_core/simple_live_core.dart';

/// 回放页侧栏的分P列表：每行一P（“P3 标题”和时长），当前P高亮，看过的显示进度。
/// 最多显示约 6 行，更多的在框内滚动（滚动条常显，鼠标滚轮、拖动滚动条、触摸拖动都可以）；
/// 打开时和切换分P后自动滚到当前P。
/// 只依赖分P序号、进度和选择回调（来自 ReplayController），便于单独测试
class ReplayPartList extends StatefulWidget {
  final LiveReplayDetail detail;

  /// 当前播放的分P（从 0 开始）
  final RxInt partIndex;

  /// 各分P看到的位置（毫秒）
  final RxMap<int, int> positions;

  /// 点了其他分P
  final void Function(int index) onSelect;
  const ReplayPartList({
    required this.detail,
    required this.partIndex,
    required this.positions,
    required this.onSelect,
    super.key,
  });

  static const double rowHeight = 40;
  static const int maxRows = 6;
  static const double headerHeight = 32;

  /// 让第 [index] 行完整显示的滚动位置（尽量居中）；已经完整显示时返回 null
  static double? revealOffset({
    required int index,
    required double extent,
    required double offset,
    required double viewport,
    required double maxOffset,
  }) {
    var top = index * extent;
    var bottom = top + extent;
    if (top >= offset && bottom <= offset + viewport) {
      return null;
    }
    var target = top - (viewport - extent) / 2;
    return target.clamp(0.0, max(0.0, maxOffset)).toDouble();
  }

  @override
  State<ReplayPartList> createState() => _ReplayPartListState();
}

class _ReplayPartListState extends State<ReplayPartList> {
  final _scrollController = ScrollController();
  Worker? _worker;

  @override
  void initState() {
    super.initState();
    _worker = ever<int>(widget.partIndex, (_) => _revealCurrent());
    _revealCurrent(jump: true);
  }

  @override
  void didUpdateWidget(covariant ReplayPartList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.detail != widget.detail) {
      _revealCurrent(jump: true);
    }
  }

  @override
  void dispose() {
    _worker?.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  /// 等列表布局完成后再滚动（分P数量可能刚变化）
  void _revealCurrent({bool jump = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scrollController.hasClients) {
        return;
      }
      var position = _scrollController.position;
      var target = ReplayPartList.revealOffset(
        index: widget.partIndex.value,
        extent: ReplayPartList.rowHeight,
        offset: position.pixels,
        viewport: position.viewportDimension,
        maxOffset: position.maxScrollExtent,
      );
      if (target == null) {
        return;
      }
      if (jump) {
        _scrollController.jumpTo(target);
      } else {
        _scrollController.animateTo(
          target,
          duration: const Duration(milliseconds: 200),
          curve: Curves.easeOut,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    var parts = widget.detail.parts;
    var total = parts.fold<int>(0, (sum, e) => sum + e.duration);
    const grey = TextStyle(fontSize: 12, color: Colors.grey);
    return LayoutBuilder(
      builder: (context, constraints) {
        // 最多显示 6 行；固定在列表上方（高度受限）时只占剩下的高度
        Widget list = ConstrainedBox(
          constraints: const BoxConstraints(
            maxHeight: ReplayPartList.rowHeight * ReplayPartList.maxRows,
          ),
          // 自己显示常驻滚动条，去掉桌面端自动加的那一条
          child: ScrollConfiguration(
            behavior:
                ScrollConfiguration.of(context).copyWith(scrollbars: false),
            child: Scrollbar(
              controller: _scrollController,
              thumbVisibility: true,
              child: ListView.builder(
                controller: _scrollController,
                shrinkWrap: true,
                padding: EdgeInsets.zero,
                itemExtent: ReplayPartList.rowHeight,
                itemCount: parts.length,
                itemBuilder: (context, i) => _buildRow(context, i),
              ),
            ),
          ),
        );
        if (constraints.maxHeight.isFinite) {
          list = Flexible(child: list);
        }
        return Container(
          padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
          decoration: BoxDecoration(
            borderRadius: AppStyle.radius8,
            border: Border.all(color: Colors.grey.withAlpha(60)),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(
                height: ReplayPartList.headerHeight,
                child: Padding(
                  padding: AppStyle.edgeInsetsH8,
                  child: Row(
                    children: [
                      Text(
                        "分P".t,
                        style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                      AppStyle.hGap8,
                      Obx(
                        () => Text(
                          "P${widget.partIndex.value + 1}/${parts.length}",
                          style: grey,
                        ),
                      ),
                      const Spacer(),
                      Text("共 {duration}".tf({"duration": ReplayFormat.duration(total)}), style: grey),
                    ],
                  ),
                ),
              ),
              list,
            ],
          ),
        );
      },
    );
  }

  Widget _buildRow(BuildContext context, int i) {
    var part = widget.detail.parts[i];
    var label = ReplayFormat.partLabel(part.title, i, widget.detail.title);
    var primary = Theme.of(context).colorScheme.primary;
    return Obx(() {
      var current = widget.partIndex.value == i;
      var position = widget.positions[i];
      var total = part.duration * 1000;
      var progress = position != null && total > 0
          ? (position / total).clamp(0.0, 1.0).toDouble()
          : 0.0;
      return Material(
        color: current ? primary.withAlpha(30) : Colors.transparent,
        borderRadius: AppStyle.radius4,
        child: InkWell(
          borderRadius: AppStyle.radius4,
          onTap: current ? null : () => widget.onSelect(i),
          child: Stack(
            children: [
              Positioned.fill(
                child: Padding(
                  // 右侧给滚动条留出位置
                  padding: const EdgeInsets.only(left: 8, right: 12),
                  child: Row(
                    children: [
                      if (current) ...[
                        Icon(Icons.play_arrow_rounded,
                            size: 16, color: primary),
                        AppStyle.hGap4,
                      ],
                      Expanded(
                        child: Text(
                          label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 13,
                            color: current ? primary : null,
                            fontWeight: current ? FontWeight.bold : null,
                          ),
                        ),
                      ),
                      AppStyle.hGap8,
                      Text(
                        ReplayFormat.duration(part.duration),
                        style: const TextStyle(
                          fontSize: 12,
                          color: Colors.grey,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              // 看过的进度（观看记录或这次打开后看到的位置）
              if (progress > 0)
                Positioned(
                  left: 8,
                  right: 12,
                  bottom: 3,
                  child: ClipRRect(
                    borderRadius: AppStyle.radius4,
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 2,
                      backgroundColor: Colors.grey.withAlpha(40),
                    ),
                  ),
                ),
            ],
          ),
        ),
      );
    });
  }
}
