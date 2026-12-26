import 'package:bots_mobile/main.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Future<void> preview(WidgetTester t, [double width = 1100]) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = Size(width, 900);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder f) async {
    await t.ensureVisible(f.first);
    await t.tap(f.first);
    await t.pumpAndSettle();
  }

  testWidgets('chat keeps model and voice choices automatic', (t) async {
    await preview(t);
    expect(find.byTooltip('Model'), findsNothing);
    expect(find.byTooltip('Voice model'), findsNothing);
    await tap(t, find.byTooltip('Conversation mode'));
    expect(find.byTooltip('Voice model'), findsNothing);
    expect(find.text('Voice preview'), findsOneWidget);
  });
  testWidgets('pinned groups and bots can be unpinned and pinned', (t) async {
    await preview(t);
    await tap(t, find.text('Atlas').first);
    await tap(t, find.byTooltip('More options'));
    await tap(t, find.text('Unpin'));
    await tap(t, find.byTooltip('More options'));
    expect(find.text('Pin'), findsOneWidget);
    await tap(t, find.text('Pin'));
    await tap(t, find.text('Studio'));
    await t.enterText(find.byType(TextField), '@Nova hi');
    await tap(t, find.byTooltip('Send'));
    expect(find.textContaining('Preview · I received'), findsOneWidget);
    expect(find.text('Nova'), findsNWidgets(2));
  });
  for (final width in [390.0, 760.0, 1100.0]) {
    testWidgets('thread reply and nested reply at $width', (t) async {
      await preview(t, width);
      expect(
        find.byTooltip('Menu'),
        width < 1024 ? findsOneWidget : findsNothing,
      );
      await tap(t, find.textContaining('explore today'));
      expect(find.text('Thread'), findsOneWidget);
      expect(
        find.byType(BottomSheet),
        width < 760 ? findsOneWidget : findsNothing,
      );
      await t.enterText(find.byType(TextField).last, 'Details');
      await tap(t, find.byTooltip('Send').last);
      expect(find.text('2 replies'), findsOneWidget);
      await tap(t, find.text('Details'));
      expect(find.textContaining('Preview · I received'), findsNothing);
      await tap(t, find.byTooltip('Back'));
      expect(find.textContaining('Preview · I received'), findsOneWidget);
    });
  }
}
