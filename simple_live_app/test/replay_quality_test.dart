import 'package:flutter/material.dart';
import 'package:flutter_smart_dialog/flutter_smart_dialog.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:simple_live_app/modules/replay/replay_controls.dart';
import 'package:simple_live_core/simple_live_core.dart';

void main() {
  group('ReplayQualityTile', () {
    Widget app(List<Widget> children) => MaterialApp(
          navigatorObservers: [FlutterSmartDialog.observer],
          builder: FlutterSmartDialog.init(),
          home: Scaffold(body: ListView(children: children)),
        );

    testWidgets('available 大会员 quality: pink badge, tap selects',
        (tester) async {
      var selected = 0;
      await tester.pumpWidget(app([
        ReplayQualityTile(
          quality: LiveReplayQuality(id: 120, name: "4K 超高清", badge: "大会员"),
          selected: false,
          onSelect: () => selected++,
        ),
      ]));
      expect(find.text("4K 超高清"), findsOneWidget);
      expect(find.text("大会员"), findsOneWidget);
      var box = tester.widget<Container>(
        find.ancestor(of: find.text("大会员"), matching: find.byType(Container)),
      );
      expect(
        (box.decoration as BoxDecoration).color,
        ReplayQualityBadge.vipPink,
      );
      await tester.tap(find.text("4K 超高清"));
      expect(selected, 1);
    });

    testWidgets('unavailable quality: greyed out, tap only explains',
        (tester) async {
      var selected = 0;
      await tester.pumpWidget(app([
        ReplayQualityTile(
          quality: LiveReplayQuality(
            id: 116,
            name: "1080P 60帧",
            badge: "大会员",
            available: false,
            unavailableHint: "需要大会员",
          ),
          selected: false,
          onSelect: () => selected++,
        ),
        ReplayQualityTile(
          quality: LiveReplayQuality(
            id: 80,
            name: "1080P 高清",
            badge: "登录",
            available: false,
            unavailableHint: "登录后可选",
          ),
          selected: false,
          onSelect: () => selected++,
        ),
      ]));
      var context = tester.element(find.text("1080P 60帧"));
      expect(
        tester.widget<Text>(find.text("1080P 60帧")).style?.color,
        Theme.of(context).disabledColor,
      );
      expect(find.text("登录"), findsOneWidget);

      await tester.tap(find.text("1080P 60帧"));
      await tester.pump();
      expect(selected, 0);
      expect(find.text("需要大会员"), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();

      await tester.tap(find.text("1080P 高清"));
      await tester.pump();
      expect(selected, 0);
      expect(find.text("登录后可选"), findsOneWidget);
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
    });

    testWidgets('no badge for ordinary qualities (Twitch/Kick/YouTube too)',
        (tester) async {
      await tester.pumpWidget(app([
        ReplayQualityTile(
          quality: LiveReplayQuality(id: 1080, name: "1080p60"),
          selected: true,
          onSelect: () {},
        ),
      ]));
      expect(find.byType(ReplayQualityBadge), findsNothing);
      expect(
        tester.widget<ListTile>(find.byType(ListTile)).selected,
        isTrue,
      );
    });
  });
}
