import 'dart:convert';

import 'package:bots_mobile/composer.dart';
import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/editor.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('messages always send automatic routing', () async {
    final bodies = <Object?>[];
    final store = Conversations(
      prefs,
      Api(
        'https://bots.example',
        'Bearer test',
        MockClient((request) async {
          bodies.add(jsonDecode(request.body));
          return http.Response('{"id":"m"}', 200);
        }),
      ),
    );
    final chat = Chat('a', 'Atlas', '');
    await store.send(chat, 'Hi', null, null);
    await store.send(chat, 'Hi', 'p', null);
    await store.send(chat, 'Hi', null, voices.first);
    expect(bodies, [
      {'text': 'Hi', 'send_mode': 'queue', 'model': 'auto'},
      {
        'text': 'Hi',
        'parent_id': 'p',
        'send_mode': 'queue',
        'model': 'auto',
      },
      {
        'text': 'Hi',
        'send_mode': 'queue',
        'model': 'auto',
        'voice_model': voices.first.id,
      },
    ]);
  });

  Future<void> show(
    WidgetTester t,
    Widget child, [
    String language = 'en',
  ]) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(800, 1400);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(body: child),
      ),
    );
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, Finder target) async {
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('composer hides model and voice pickers', (t) async {
    final sent = <Model?>[];
    await show(
      t,
      Composer(
        null,
        Chat('a', 'Atlas', ''),
        (text, voice, {attachmentIds = const []}) async {
          sent.add(voice);
          return true;
        },
      ),
    );
    expect(find.byTooltip('Model'), findsNothing);
    expect(find.byTooltip('Voice model'), findsNothing);
    await t.enterText(find.byType(TextField), 'Hi');
    await tap(t, find.byTooltip('Send'));
    expect(sent, [null]);
  });

  group('editor', () {
    Chat? saved;
    Future<void> open(
      WidgetTester t,
      Chat old, {
      bool group = false,
      String language = 'en',
    }) async {
      saved = null;
      await show(
        t,
        Builder(
          builder: (context) => TextButton(
            onPressed: () async => saved = await showDialog<Chat>(
              context: context,
              builder: (_) => Editor(group, [old], old),
            ),
            child: const Text('Open'),
          ),
        ),
        language,
      );
      await tap(t, find.text('Open'));
    }

    testWidgets('hides routing controls and does not send saved routing', (
      t,
    ) async {
      await open(
        t,
        Chat.read({
          'id': 'a',
          'name': 'Atlas',
          'routing': {'provider': 'codex', 'model': 'luna'},
        }),
      );
      expect(find.text('Difficulty'), findsNothing);
      expect(find.text('Model'), findsNothing);
      expect(find.text('Smart routing'), findsNothing);
      await tap(t, find.text('Save'));
      expect(saved!.editData.containsKey('routing'), isFalse);
    });

    testWidgets('localizes the editor and hides routing for groups', (t) async {
      await open(t, Chat('a', 'Atlas', ''), language: 'es');
      for (final label in [
        'Dificultad',
        'Proveedor',
        'Modelo',
        'Enrutamiento inteligente',
      ]) {
        expect(find.text(label), findsNothing, reason: label);
      }
      await tap(t, find.text('Cancelar'));
      await open(
        t,
        Chat('g', 'Studio', '', members: ['a', 'b']),
        group: true,
      );
      expect(find.text('Edit Group'), findsOneWidget);
      expect(find.text('Difficulty'), findsNothing);
      expect(find.text('Smart routing'), findsNothing);
    });
  });
}
