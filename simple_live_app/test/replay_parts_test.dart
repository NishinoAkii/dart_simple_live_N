import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:get/get.dart';
import 'package:simple_live_app/modules/replay/replay_format.dart';
import 'package:simple_live_app/modules/replay/replay_parts.dart';
import 'package:simple_live_core/simple_live_core.dart';

LiveReplayDetail detail(int count) => LiveReplayDetail(
      id: "BV1",
      title: "【直播回放】周末杂谈",
      cover: "",
      description: "",
      userId: "1",
      userName: "",
      userAvatar: "",
      publishTime: DateTime(2026, 10, 25),
      danmakuCount: 0,
      viewCount: 0,
      parts: [
        for (var i = 0; i < count; i++)
          // 分P标题只是序号，显示为 P1、P2……
          LiveReplayPart(id: "$i", title: "${i + 1}", duration: 3600, index: i),
      ],
    );

void main() {
  group('part names', () {
    const title = "【直播回放】周末杂谈 2026年10月25日";

    test('hides names that are only the number or the video title', () {
      expect(ReplayFormat.partName("3", 2, title), "");
      expect(ReplayFormat.partName("  ", 0, title), "");
      expect(ReplayFormat.partName(title, 0, title), "");
      // 去掉“【直播回放】”前缀后与标题相同也不显示
      expect(ReplayFormat.partName("周末杂谈 2026年10月25日", 1, title), "");
    });

    test('keeps real part titles', () {
      expect(ReplayFormat.partName(" 杂谈 ", 0, title), "杂谈");
      // 序号不对应的数字仍是名称
      expect(ReplayFormat.partName("2", 0, title), "2");
    });

    test('labels', () {
      expect(ReplayFormat.partLabel("3", 2, title), "P3");
      expect(ReplayFormat.partLabel("游戏", 1, title), "P2 游戏");
    });
  });

  group('revealOffset', () {
    double? reveal(int index, double offset,
            {double viewport = 240, double maxOffset = 560}) =>
        ReplayPartList.revealOffset(
          index: index,
          extent: 40,
          offset: offset,
          viewport: viewport,
          maxOffset: maxOffset,
        );

    test('no scroll when the row is fully visible', () {
      expect(reveal(0, 0), isNull);
      expect(reveal(5, 0), isNull);
      expect(reveal(8, 200), isNull);
    });

    test('centres a row below or above the visible range', () {
      // 第 10 行（400~440）居中：400 - (240 - 40) / 2 = 300
      expect(reveal(10, 0), 300);
      expect(reveal(1, 300), 0);
      // 部分可见也滚动
      expect(reveal(6, 0), 140);
    });

    test('clamps to the scroll range', () {
      expect(reveal(19, 0), 560);
      expect(reveal(19, 0, maxOffset: 0), 0);
    });
  });

  group('ReplayPartList', () {
    late RxInt partIndex;
    late RxMap<int, int> positions;
    late List<int> selected;

    setUp(() {
      partIndex = 0.obs;
      positions = <int, int>{}.obs;
      selected = [];
    });

    Widget app(Widget child) => MaterialApp(home: Scaffold(body: child));

    ReplayPartList list(int count) => ReplayPartList(
          detail: detail(count),
          partIndex: partIndex,
          positions: positions,
          onSelect: selected.add,
        );

    ScrollPosition innerPosition(WidgetTester tester) => tester
        .state<ScrollableState>(find.descendant(
          of: find.byType(ReplayPartList),
          matching: find.byType(Scrollable),
        ))
        .position;

    testWidgets('inside the replay list: at most 6 rows, current part shown',
        (tester) async {
      partIndex.value = 8;
      await tester.pumpWidget(app(ListView(children: [list(12)])));
      await tester.pump();
      expect(tester.takeException(), isNull);
      // 6 行 × 40 = 240，居中显示 P9：8 × 40 - (240 - 40) / 2 = 220
      expect(innerPosition(tester).viewportDimension, 240);
      expect(innerPosition(tester).pixels, 220);
      expect(find.byType(Scrollbar), findsOneWidget);
      expect(find.text("P9/12"), findsOneWidget);

      // 点其他分P回调；点当前分P不处理
      await tester.tap(find.text("P10"));
      await tester.tap(find.text("P9"));
      expect(selected, [9]);

      // 切换分P后滚到新的当前P
      partIndex.value = 0;
      await tester.pumpAndSettle();
      expect(innerPosition(tester).pixels, 0);
    });

    testWidgets('mouse wheel and touch drag scroll the list', (tester) async {
      await tester.pumpWidget(app(ListView(children: [list(12)])));
      await tester.pump();
      var center = tester.getCenter(find.text("P3"));

      var mouse = TestPointer(1, PointerDeviceKind.mouse);
      await tester.sendEventToBinding(mouse.hover(center));
      await tester.sendEventToBinding(mouse.scroll(const Offset(0, 80)));
      await tester.pump();
      expect(innerPosition(tester).pixels, 80);

      // 触摸往下拖回去（开头一小段用于判定拖动）
      await tester.drag(find.text("P5"), const Offset(0, 60));
      await tester.pumpAndSettle();
      expect(innerPosition(tester).pixels, lessThan(80));
    });

    testWidgets('short lists do not scroll; watched progress is shown',
        (tester) async {
      positions[1] = 1800 * 1000;
      await tester.pumpWidget(app(ListView(children: [list(3)])));
      await tester.pump();
      expect(innerPosition(tester).viewportDimension, 120);
      expect(innerPosition(tester).maxScrollExtent, 0);
      var bars = tester.widgetList<LinearProgressIndicator>(
          find.byType(LinearProgressIndicator));
      expect(bars.map((e) => e.value), [0.5]);
    });

    testWidgets('pinned above the list: fewer rows when space is limited',
        (tester) async {
      partIndex.value = 11;
      await tester.pumpWidget(app(Column(
        children: [
          ConstrainedBox(
            constraints: const BoxConstraints(maxHeight: 150),
            child: list(12),
          ),
          const Expanded(child: SizedBox()),
        ],
      )));
      await tester.pump();
      expect(tester.takeException(), isNull);
      expect(tester.getSize(find.byType(ReplayPartList)).height,
          lessThanOrEqualTo(150));
      // 最后一P滚到可见
      expect(find.text("P12"), findsOneWidget);
      var position = innerPosition(tester);
      expect(position.pixels, position.maxScrollExtent);
    });
  });
}
