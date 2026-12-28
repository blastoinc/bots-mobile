import 'dart:convert';

import 'package:bots_mobile/chat_markdown.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/message_list.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/theme.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoPush implements PushDevice {
  @override
  Future<bool> permission() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get refresh => const Stream.empty();
  @override
  Stream<Json> get incoming => const Stream.empty();
  @override
  Stream<Json> get opened => const Stream.empty();
  @override
  Future<Json?> initial() async => null;
}

http.Response reply(Object body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const timezone = MethodChannel('dev.blasto.bots_app/timezone');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  final inIsolate = Api.decodeLarge;

  late List<Json> messages;
  late int large;

  setUp(() {
    messenger.setMockMethodCallHandler(timezone, (_) async => null);
    messages = [
      for (var i = 0; i < 500; i++)
        {'id': 'm$i', 'sender': 'Atlas', 'text': 'Message $i'},
    ];
    large = 0;
    Api.decodeLarge = (bytes) async {
      large++;
      return jsonDecode(utf8.decode(bytes));
    };
  });
  tearDown(() {
    messenger.setMockMethodCallHandler(timezone, null);
    Api.decodeLarge = inIsolate;
  });

  Future<http.Response> server(http.Request r) async {
    final path = r.url.path;
    if (path == '/api/state') {
      return reply({
        'bots': [
          {'id': 'a', 'name': 'Atlas'},
          {'id': 'b', 'name': 'Nova'},
        ],
        'rooms': [],
      });
    }
    if (path == '/api/threads/a/messages' && r.method == 'GET') {
      final parent = r.url.queryParameters['parent_id'];
      return reply({
        if (parent != null) 'parent': {'id': parent},
        'messages': parent == null ? messages : [],
      });
    }
    if (path == '/api/threads/a/messages') {
      final sent = {
        'id': 'sent',
        'sender_type': 'user',
        'text': (jsonDecode(r.body) as Json)['text'],
      };
      messages.add(sent);
      return reply(sent);
    }
    return reply(path.endsWith('/messages') ? {'messages': []} : {});
  }

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  /// The open chat asks the server again after six seconds.
  Future<void> poll(WidgetTester t) async {
    await t.pump(const Duration(seconds: 6));
    await frames(t);
  }

  Future<void> open(WidgetTester t, String language) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(language == 'es'),
        home: Workspace(
          await SharedPreferences.getInstance(),
          Api('https://bots.example', 'Bearer test', MockClient(server)),
          (_, _) {},
          device: _NoPush(),
        ),
      ),
    );
    await frames(t);
  }

  Future<void> scroll(WidgetTester t, double up) async {
    await t.drag(find.byType(MessageList), Offset(0, up));
    await t.pumpAndSettle();
  }

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));

    testWidgets('a long chat builds only the rows near the screen in '
        '$language', (t) async {
      await open(t, language);
      expect(find.text('Message 499'), findsOneWidget);
      expect(
        find.byType(ChatMarkdown, skipOffstage: false).evaluate().length,
        lessThan(60),
      );
      expect(find.text('Message 0', skipOffstage: false), findsNothing);
    });

    testWidgets('what a person reads stays in place in $language', (t) async {
      await open(t, language);
      await scroll(t, 400);
      final read = find.text('Message 488');
      final place = t.getTopLeft(read);

      messages.addAll([
        {'id': 'n1', 'sender': 'Atlas', 'text': 'New\n\nand\n\ntall'},
        {'id': 'n2', 'sender': 'Atlas', 'text': 'Newest'},
      ]);
      await poll(t);
      expect(t.getTopLeft(read).dy, moreOrLessEquals(place.dy, epsilon: 1));
      expect(find.text('Newest'), findsNothing);

      // Older messages come above, and a deleted one leaves below.
      messages.insert(0, {'id': 'old', 'sender': 'Atlas', 'text': 'Old'});
      messages.removeWhere((m) => m['id'] == 'n1');
      await poll(t);
      expect(t.getTopLeft(read).dy, moreOrLessEquals(place.dy, epsilon: 1));

      // At the newest message, the chat follows the next one.
      await scroll(t, -5000);
      expect(find.text('Newest'), findsOneWidget);
      messages.add({'id': 'n3', 'sender': 'Atlas', 'text': 'Next'});
      await poll(t);
      expect(find.text('Next'), findsOneWidget);
    });

    testWidgets('each chat keeps its place and unsent text in $language', (
      t,
    ) async {
      await open(t, language);
      await scroll(t, 400);
      final input = find.byType(TextField), read = find.text('Message 488');
      await t.enterText(input, 'Later');
      await frames(t);
      final place = t.getTopLeft(read);
      // These arrive below, and nobody has scrolled past them yet.
      messages.addAll([
        {'id': 'n1', 'sender': 'Atlas', 'text': 'New\n\nand\n\ntall'},
        {'id': 'n2', 'sender': 'Atlas', 'text': 'Newest'},
      ]);
      await poll(t);

      for (final name in ['Nova', 'Atlas']) {
        await t.tap(find.byTooltip(l10n.menu));
        await frames(t);
        await t.tap(
          find.descendant(of: find.byType(Drawer), matching: find.text(name)),
        );
        await frames(t);
        expect(
          t.widget<TextField>(input).controller!.text,
          name == 'Atlas' ? 'Later' : isEmpty,
        );
      }
      expect(t.getTopLeft(read).dy, moreOrLessEquals(place.dy, epsilon: 1));

      // A person who sends a message wants to see it.
      await t.tap(find.byTooltip(l10n.send));
      await t.pumpAndSettle();
      expect(find.text('Later'), findsOneWidget);
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
    });

    testWidgets('unsent text stays when the phone is turned in $language', (
      t,
    ) async {
      await open(t, language);
      await t.tap(find.text('Message 499'));
      await frames(t);
      expect(find.text(l10n.thread), findsOneWidget);
      final input = find.byType(TextField).last;
      await t.enterText(input, 'Later');
      t.view.physicalSize = const Size(1000, 800);
      await frames(t);
      expect(find.byType(TextField), findsNWidgets(2));
      expect(t.widget<TextField>(input).controller!.text, 'Later');
    });

    testWidgets('only what changed is built again in $language', (t) async {
      await open(t, language);
      final built = <Type>[];
      debugOnRebuildDirtyWidget = (e, _) => built.add(e.widget.runtimeType);
      try {
        await poll(t);
        expect(built, isNot(contains(Workspace)));
        expect(built, isNot(contains(ChatMarkdown)));

        messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'New'});
        await poll(t);
      } finally {
        debugOnRebuildDirtyWidget = null;
      }
      expect(find.text('New'), findsOneWidget);
      // The new message, and the one before it, which may get a line.
      expect(
        built.where((v) => v == ChatMarkdown).length,
        inInclusiveRange(1, 2),
      );
    });
  }

  testWidgets('only a large answer is read beside the screen', (t) async {
    await open(t, 'en');
    expect(large, 0);
    messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'x ' * 30000});
    messages.add({'id': 'n2', 'sender': 'Atlas', 'text': 'Newest'});
    await poll(t);
    expect(large, 1);
    expect(find.text('Newest'), findsOneWidget);
  });

  test('a large answer comes back complete from the isolate', () async {
    Api.decodeLarge = inIsolate;
    final text = 'ñ' * 60000;
    final api = Api(
      'https://bots.example',
      'Bearer test',
      MockClient((_) async => reply({'text': text})),
    );
    expect(await api.call('health'), {'text': text});
  });

  test('a large answer that is not JSON is refused', () async {
    Api.decodeLarge = inIsolate;
    final api = Api(
      'https://bots.example',
      'Bearer test',
      MockClient(
        (_) async => http.Response.bytes(List.filled(60 * 1024, 0), 200),
      ),
    );
    await expectLater(api.call('health'), throwsFormatException);
  });
}
