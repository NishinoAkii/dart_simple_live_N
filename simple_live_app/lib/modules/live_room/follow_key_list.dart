import 'package:flutter/material.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/models/db/follow_user.dart';

/// 直播间侧栏“关注”页的列表：键盘选中的那一行（[pick]）滚进视野，
/// 鼠标、手指点了列表就不再选中
class FollowKeyList extends StatefulWidget {
  final List<FollowUser> items;
  final RxnString pick;
  final Widget Function(FollowUser item) itemBuilder;
  const FollowKeyList({
    required this.items,
    required this.pick,
    required this.itemBuilder,
    super.key,
  });

  @override
  State<FollowKeyList> createState() => _FollowKeyListState();
}

class _FollowKeyListState extends State<FollowKeyList> {
  /// 已经建出来的行（列表只建看得到的和附近的几行）
  final Map<String, BuildContext> _rows = {};
  Worker? _worker;

  @override
  void initState() {
    super.initState();
    _worker = ever<String?>(widget.pick, (_) => _reveal());
  }

  @override
  void didUpdateWidget(FollowKeyList oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pick != widget.pick) {
      _worker?.dispose();
      _worker = ever<String?>(widget.pick, (_) => _reveal());
    }
  }

  @override
  void dispose() {
    _worker?.dispose();
    super.dispose();
  }

  /// 等这一帧排好再滚：选中的那行建出来了就让它整行露出来；离得远还没建出来时
  /// 先按平均行高跳到附近，下一帧再对齐。
  /// 列表不另给 ScrollController（手机上照旧跟着页面，iOS 点状态栏回到顶部），
  /// 从建出来的行找到列表
  void _reveal({bool retry = true}) {
    WidgetsBinding.instance.ensureVisualUpdate();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      var id = widget.pick.value;
      if (!mounted || id == null || _rows.isEmpty) {
        return;
      }
      var rowContext = _rows[id];
      var position = (rowContext ?? _rows.values.first)
          .findAncestorStateOfType<ScrollableState>()
          ?.position;
      if (position == null || !position.hasContentDimensions) {
        return;
      }
      var row = rowContext?.findRenderObject();
      if (row != null && row.attached) {
        position.ensureVisible(row,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd);
        position.ensureVisible(row,
            alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart);
        return;
      }
      var index = widget.items.indexWhere((e) => e.id == id);
      if (index < 0 || !retry) {
        return;
      }
      var extent = (position.maxScrollExtent + position.viewportDimension) /
          widget.items.length;
      position.jumpTo(
          (index * extent - (position.viewportDimension - extent) / 2)
              .clamp(position.minScrollExtent, position.maxScrollExtent));
      _reveal(retry: false);
    });
  }

  @override
  Widget build(BuildContext context) {
    return Listener(
      onPointerDown: (_) => widget.pick.value = null,
      child: ListView.builder(
        itemCount: widget.items.length,
        itemBuilder: (_, i) {
          var item = widget.items[i];
          return _Row(
            id: item.id,
            rows: _rows,
            child: widget.itemBuilder(item),
          );
        },
      ),
    );
  }
}

/// 建出来时把自己登记到 [rows] 里，去掉时注销
class _Row extends StatefulWidget {
  final String id;
  final Map<String, BuildContext> rows;
  final Widget child;
  const _Row({required this.id, required this.rows, required this.child});

  @override
  State<_Row> createState() => _RowState();
}

class _RowState extends State<_Row> {
  @override
  void initState() {
    super.initState();
    widget.rows[widget.id] = context;
  }

  @override
  void didUpdateWidget(_Row oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.id != widget.id) {
      _forget(oldWidget.id);
      widget.rows[widget.id] = context;
    }
  }

  void _forget(String id) {
    if (identical(widget.rows[id], context)) {
      widget.rows.remove(id);
    }
  }

  @override
  void dispose() {
    _forget(widget.id);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
