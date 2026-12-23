// 手机竖屏（竖着的窄窗口）播放器下面这一块：设置里开启半透明（默认）时主播信息和标签栏
// 浮在聊天列表上，关闭时排在上面；切换时输入框不失去焦点；全屏顶部栏的时间到整分钟时走一格。
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/modules/live_room/chat_top_inset.dart';
import 'package:simple_live_app/modules/live_room/player/top_bar_clock.dart';

/// 播放器下面这一块高 600，两行高 [header]；body 里记下拿到的值，放一个输入框
Widget _area(
  bool translucent,
  double header, {
  required void Function(double top, bool floats) seen,
  FocusNode? focus,
  bool collapsed = false,
}) {
  return MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.topCenter,
        child: SizedBox(
          width: 400,
          height: 600,
          child: PhoneChatArea(
            translucent: translucent,
            collapsed: collapsed,
            // 页面上收起时两行用 Visibility 藏起来，高度为 0
            header: (floats) => SizedBox(
              height: collapsed ? 0 : header,
              child: ColoredBox(
                color: floats ? Colors.black26 : Colors.white,
                child: Text(floats ? "floating" : "solid"),
              ),
            ),
            body: (top, floats) {
              seen(top, floats);
              return Padding(
                padding: EdgeInsets.only(top: floats ? 0 : top),
                child: ChatTopInset(
                  top: floats ? top : 0,
                  child: Builder(
                    builder: (context) => Column(
                      children: [
                        Text("inset ${ChatTopInset.of(context)}"),
                        TextField(focusNode: focus),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    ),
  );
}

void main() {
  group('PhoneChatArea', () {
    testWidgets('半透明：两行浮在聊天上，聊天页伸到下面并拿到它们的高度', (tester) async {
      double? top;
      bool? floats;
      await tester.pumpWidget(_area(true, 110, seen: (t, f) {
        top = t;
        floats = f;
      }));
      await tester.pump();
      expect(top, 110);
      expect(floats, isTrue);
      expect(find.text("floating"), findsOneWidget);
      expect(find.text("inset 110.0"), findsOneWidget);
      // 聊天页从这一块的顶上开始
      expect(tester.getTopLeft(find.text("inset 110.0")).dy, lessThan(110));
    });

    testWidgets('关闭半透明：两行照常排，聊天页整个让开', (tester) async {
      double? top;
      bool? floats;
      await tester.pumpWidget(_area(false, 110, seen: (t, f) {
        top = t;
        floats = f;
      }));
      await tester.pump();
      expect(top, 110);
      expect(floats, isFalse);
      expect(find.text("solid"), findsOneWidget);
      expect(find.text("inset 0.0"), findsOneWidget);
      // 输入框排在两行下面
      expect(tester.getTopLeft(find.byType(TextField)).dy,
          greaterThanOrEqualTo(110));
    });

    testWidgets('键盘弹出（两行收起）时不浮；收起后再展开，第一帧就按原来的高度排', (tester) async {
      double? top;
      bool? floats;
      void seen(double t, bool f) {
        top = t;
        floats = f;
      }

      await tester.pumpWidget(_area(true, 120, seen: seen));
      await tester.pump();
      expect(top, 120);

      await tester.pumpWidget(_area(true, 120, seen: seen, collapsed: true));
      expect(top, 0);
      expect(floats, isFalse);
      await tester.pump();
      expect(find.text("inset 0.0"), findsOneWidget);

      // 展开：不用等量完的下一帧
      await tester.pumpWidget(_area(true, 120, seen: seen));
      expect(top, 120);
      expect(floats, isTrue);
    });

    testWidgets('开关半透明时输入框不失去焦点', (tester) async {
      var focus = FocusNode();
      addTearDown(focus.dispose);
      await tester
          .pumpWidget(_area(false, 140, seen: (_, __) {}, focus: focus));
      await tester.pump();
      await tester.tap(find.byType(TextField));
      await tester.pump();
      expect(focus.hasFocus, isTrue);
      await tester.enterText(find.byType(TextField), "还在");

      await tester.pumpWidget(_area(true, 140, seen: (_, __) {}, focus: focus));
      await tester.pump();
      expect(find.text("floating"), findsOneWidget);
      expect(focus.hasFocus, isTrue);
      expect(find.text("还在"), findsOneWidget);

      await tester
          .pumpWidget(_area(false, 140, seen: (_, __) {}, focus: focus));
      await tester.pump();
      expect(find.text("solid"), findsOneWidget);
      expect(focus.hasFocus, isTrue);
      expect(find.text("还在"), findsOneWidget);
    });
  });


  group('TopBarClock', () {
    testWidgets('整分钟时走一格，电脑上是 24 小时制', (tester) async {
      var now = DateTime(2026, 12, 22, 22, 58, 50);
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(body: TopBarClock(now: () => now)),
      ));
      expect(find.text("22:58"), findsOneWidget);
      now = DateTime(2026, 12, 22, 22, 59, 0);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text("22:59"), findsOneWidget);
    });

    testWidgets('量出来的宽度够放下时间', (tester) async {
      late double width;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          width = TopBarClock.widthOf(context);
          return const SizedBox();
        }),
      ));
      expect(width, greaterThan(TopBarClock.gap + 20));
      expect(width, lessThan(TopBarClock.gap + 120));
    });
  });
}
