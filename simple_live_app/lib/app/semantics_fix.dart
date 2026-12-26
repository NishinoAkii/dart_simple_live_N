import 'dart:collection';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

/// Windows 上语义树的修正。
///
/// 起因（打开带滑块的页面后点一下就闪退）：Flutter 3.50 把 OverlayPortal 浮层里的语义节点在
/// “遍历顺序”里改挂到锚点下面。Slider 的数值气泡就是一个一直显示着的浮层，新页面、新弹窗里
/// 它比锚点早一帧出现：这一帧里它不在任何节点的子节点列表中，下一帧锚点把它列为子节点时
/// 又不再附带它的内容。Windows 的引擎（AXTree）按遍历顺序建树，这两种更新它都不接受：
/// 第一种整批丢掉，之后无障碍树一直和界面对不上；第二种留下一个没有内容的空节点，
/// 别的程序（读屏、输入法、翻译、截图工具……）点击时问“这个位置是什么”就闪退。
///
/// 做法：框架发给引擎的每一批语义更新先过一遍 [SemanticsReconciler]，引擎收到的永远是
/// 一棵完整的树：暂时没有父节点的先留着，等有节点把它列为子节点时再连同内容一起发。
/// Windows、macOS 上启用（两边引擎的 AXTree 是同一份代码）；Windows 的闪退本身另有
/// windows/runner/a11y_guard.cpp 兜底。
class SemanticsFix {
  /// 在 main() 最开头、任何 WidgetsFlutterBinding.ensureInitialized() 之前调用
  static void install() {
    if (!Platform.isWindows && !Platform.isMacOS) {
      return;
    }
    _FixBinding();
  }

  /// 什么都没有的节点：没有子节点、文字、动作、标志。Slider 的数值气泡平时就是这样一个
  /// 铺满窗口的空节点，按遍历顺序排在页面最前面，引擎的命中测试会全落在它上面。
  /// [arguments] 是 SemanticsUpdateBuilder.updateNode 的参数
  @visibleForTesting
  static bool isBlank(Map<Symbol, dynamic> arguments) {
    bool empty(Symbol name) {
      var value = arguments[name];
      return value == null ||
          (value is String && value.isEmpty) ||
          (value is List && value.isEmpty);
    }

    return arguments[#id] != SemanticsReconciler.kRoot &&
        empty(#childrenInTraversalOrder) &&
        empty(#childrenInHitTestOrder) &&
        empty(#additionalActions) &&
        arguments[#actions] == 0 &&
        arguments[#flags] == ui.SemanticsFlags.none &&
        empty(#label) &&
        empty(#value) &&
        empty(#hint) &&
        empty(#tooltip) &&
        empty(#identifier) &&
        empty(#increasedValue) &&
        empty(#decreasedValue) &&
        empty(#linkUrl) &&
        arguments[#platformViewId] == -1 &&
        arguments[#scrollChildren] == 0 &&
        arguments[#textSelectionBase] == -1 &&
        (arguments[#headingLevel] ?? 0) == 0 &&
        (arguments[#role] ?? ui.SemanticsRole.none) == ui.SemanticsRole.none &&
        (arguments[#hitTestBehavior] ?? ui.SemanticsHitTestBehavior.defer) ==
            ui.SemanticsHitTestBehavior.defer;
  }
}

class _FixBinding extends WidgetsFlutterBinding {
  final SemanticsReconciler<Map<Symbol, dynamic>> _reconciler =
      SemanticsReconciler(isBlank: (node) => SemanticsFix.isBlank(node.payload));

  @override
  ui.SemanticsUpdateBuilder createSemanticsUpdateBuilder() =>
      _FixBuilder(_reconciler);
}

/// 收下框架这一批的节点，[build] 时交给 [SemanticsReconciler]，再把该发的发给引擎。
/// updateNode 的参数很多、各版本不一样，用 noSuchMethod 原样收下、原样转交
class _FixBuilder implements ui.SemanticsUpdateBuilder {
  _FixBuilder(this._reconciler);

  final SemanticsReconciler<Map<Symbol, dynamic>> _reconciler;
  final ui.SemanticsUpdateBuilder _real = ui.SemanticsUpdateBuilder();
  final List<SemanticsNodeUpdate<Map<Symbol, dynamic>>> _batch = [];

  @override
  dynamic noSuchMethod(Invocation invocation) {
    if (invocation.memberName == #updateNode) {
      var arguments = invocation.namedArguments;
      _batch.add(SemanticsNodeUpdate(
        arguments[#id] as int,
        arguments[#childrenInTraversalOrder] as Int32List,
        arguments,
      ));
      return null;
    }
    return super.noSuchMethod(invocation);
  }

  @override
  void updateCustomAction({
    required int id,
    String? label,
    String? hint,
    int overrideId = -1,
  }) {
    _real.updateCustomAction(
      id: id,
      label: label,
      hint: hint,
      overrideId: overrideId,
    );
  }

  @override
  ui.SemanticsUpdate build() {
    for (var node in _reconciler.apply(_batch)) {
      var arguments = node.payload;
      if (!listEquals(
        node.children,
        arguments[#childrenInTraversalOrder] as Int32List,
      )) {
        arguments = Map<Symbol, dynamic>.of(arguments);
        arguments[#childrenInTraversalOrder] =
            Int32List.fromList(node.children);
      }
      Function.apply(_real.updateNode, const [], arguments);
    }
    return _real.build();
  }
}

/// 一个语义节点的一次更新：编号、遍历顺序里的子节点、原样转交给引擎的其余内容
class SemanticsNodeUpdate<T> {
  const SemanticsNodeUpdate(this.id, this.children, this.payload);

  final int id;
  final List<int> children;
  final T payload;
}

class _Known<T> {
  _Known(this.update, this.batch, this.blank);

  final SemanticsNodeUpdate<T> update;

  /// 是哪一批发来的，清理时先扔最旧的
  final int batch;

  /// 什么都没有的节点，不发给引擎
  final bool blank;
}

/// 让引擎收到的语义更新总是一棵完整的树。
///
/// 记着两样东西：框架发来过的每个节点的最新内容；引擎里现在的树。每来一批，从根节点起
/// 按子节点列表往下走，走得到而且有内容的节点组成“应有的树”，再把它和引擎里的树比一遍，
/// 发出差别。所以：
/// - 没有节点把它列为子节点的，先不发，留着；之后被列为子节点时连同内容一起发；
/// - 被列为子节点却从没发来过内容的，从列表里去掉，内容来了再补上；
/// - 引擎里已经删掉、框架又当它还在的（没再附带内容），用留着的内容重新发；
/// - 换了父节点的，连同它下面的节点一起重新发（引擎是删掉重建的）；
/// - [isBlank] 认定什么都没有的节点不发，等它有了内容再发。
class SemanticsReconciler<T> {
  SemanticsReconciler({this.maxDetached = 512, this.isBlank});

  static const int kRoot = 0;

  /// 不在树上的节点最多留这么多个（多是已经销毁的，框架不会通知）
  final int maxDetached;

  /// 这个节点是不是什么都没有（根节点不问）
  final bool Function(SemanticsNodeUpdate<T> node)? isBlank;

  final Map<int, _Known<T>> _nodes = {};

  /// 引擎里现在的树：节点 → 子节点
  Map<int, List<int>> _sent = {};
  int _batches = 0;

  /// 留着没发、之后补发了的节点数（看修正有没有起作用）
  int get lateSent => _lateSent;
  int _lateSent = 0;

  /// 留着的、不在树上的节点数
  int get detached => _nodes.length - _sent.length;

  /// [batch] 是框架这一批发来的节点，返回这一批该发给引擎的节点
  List<SemanticsNodeUpdate<T>> apply(List<SemanticsNodeUpdate<T>> batch) {
    _batches++;
    var changed = <int>{};
    for (var node in batch) {
      var blank = node.id != kRoot && (isBlank?.call(node) ?? false);
      _nodes[node.id] = _Known(node, _batches, blank);
      changed.add(node.id);
    }
    var root = _nodes[kRoot];
    if (root == null) {
      // 根节点还没来：什么都不能发
      return const [];
    }

    // 应有的树：从根起一层层往下。一个节点只归第一个列出它的父节点，
    // 没有内容的、什么都没有的不算
    var tree = <int, List<int>>{};
    var parents = <int, int>{};
    var order = <int>[kRoot];
    var seen = <int>{kRoot};
    for (var i = 0; i < order.length; i++) {
      var id = order[i];
      var children = <int>[];
      for (var child in _nodes[id]!.update.children) {
        var known = _nodes[child];
        if (known == null || known.blank || !seen.add(child)) {
          continue;
        }
        children.add(child);
        parents[child] = id;
        order.add(child);
      }
      tree[id] = children;
    }

    var sentParents = <int, int>{};
    _sent.forEach((id, children) {
      for (var child in children) {
        sentParents[child] = id;
      }
    });

    // order 里父节点总在子节点前面
    var result = <SemanticsNodeUpdate<T>>[];
    var rebuilt = <int>{};
    for (var id in order) {
      var parent = parents[id];
      var fresh = !_sent.containsKey(id) ||
          sentParents[id] != parent ||
          (parent != null && rebuilt.contains(parent));
      if (fresh) {
        rebuilt.add(id);
        if (!changed.contains(id)) {
          _lateSent++;
        }
      }
      var children = tree[id]!;
      if (fresh ||
          changed.contains(id) ||
          !listEquals(_sent[id], children)) {
        result.add(SemanticsNodeUpdate(
          id,
          children,
          _nodes[id]!.update.payload,
        ));
      }
    }
    _sent = tree;
    _forgetOldDetached();
    return result;
  }

  void _forgetOldDetached() {
    if (_nodes.length - _sent.length <= maxDetached) {
      return;
    }
    var loose = [
      for (var entry in _nodes.entries)
        if (!_sent.containsKey(entry.key)) entry,
    ]..sort((a, b) => a.value.batch.compareTo(b.value.batch));
    for (var entry in loose.take(loose.length - maxDetached)) {
      _nodes.remove(entry.key);
    }
  }

  /// 引擎里现在的树（测试用）
  @visibleForTesting
  Map<int, List<int>> get sentTree => UnmodifiableMapView(_sent);
}
