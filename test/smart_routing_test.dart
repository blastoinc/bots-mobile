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

Json entry(
  String model,
  String? provider, {
  String family = 'Claude',
  String speed = 'deep',
  bool? connected = true,
  bool allowed = true,
}) => {
  'model': model,
  'name': model.split('/').last,
  'provider': provider,
  'family': family,
  'speed': speed,
  'tiers': <String>[],
  'connected': connected,
  'allowed': allowed,
};

final Json live = {
  'capabilities': {'smart_routing': true},
  'models': [
    entry('auto', null, family: 'Auto', speed: 'standard', connected: null),
    entry('haiku', 'claude', speed: 'fast'),
    entry('shared/opus', 'claude'),
  ],
  'core_models': [
    entry('haiku', 'claude', speed: 'fast'),
    entry('shared/opus', 'claude'),
    entry('shared/opus', 'router'),
    entry('billable', 'router', allowed: false),
    entry('luna', 'codex', connected: false),
  ],
  'providers': [
    {'provider': 'claude', 'type': 'claude', 'connected': true},
    {'provider': 'router', 'type': 'openrouter', 'connected': true},
    {'provider': 'codex', 'type': 'codex', 'connected': false},
  ],
};

List<(String, String?)> ids(ModelCatalog catalog, [String provider = '']) => [
  for (final m in catalog.choices(provider)) (m.id, m.provider),
];

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  group('catalog', () {
    test('lists each connected provider and keeps Auto separate', () {
      final catalog = ModelCatalog.read(live);
      expect(ids(catalog), [
        ('haiku', 'claude'),
        ('shared/opus', 'claude'),
        ('shared/opus', 'router'),
      ]);
      expect(ids(catalog, 'router'), [('shared/opus', 'router')]);
      expect(catalog.providers, {'claude', 'router'});
      expect(catalog.smartRouting, isTrue);
    });

    test('supports the older model shape without providers', () {
      final catalog = ModelCatalog.read({
        'models': [
          {'model': 'auto', 'family': 'Auto', 'speed': 'standard'},
          {'model': 'gpt-5', 'family': 'GPT', 'speed': 'standard'},
        ],
      });
      expect(ids(catalog), [('gpt-5', null)]);
      expect(catalog.models.single.name, 'gpt-5');
      expect(catalog.providers, isEmpty);
      expect(catalog.smartRouting, isFalse);
    });

    test('falls back to suggestions when models are missing or malformed', () {
      final suggestions = ids(const ModelCatalog());
      expect(suggestions, isNotEmpty);
      for (final Json state in <Json>[
        {},
        {'models': null, 'core_models': <Object>[], 'providers': <Object>[]},
        {
          'capabilities': 'x',
          'models': 'x',
          'core_models': {'model': 'x'},
          'providers': [null, 'x', <String, Object>{}],
        },
        {
          'models': [
            null,
            'x',
            {'model': 1},
            {'model': ' '},
          ],
        },
      ]) {
        final catalog = ModelCatalog.read(state);
        expect(ids(catalog), suggestions, reason: '$state');
        expect(catalog.providers, isEmpty, reason: '$state');
      }
    });

    test('offers only Auto when Core has nothing connected', () {
      final catalog = ModelCatalog.read({
        'models': [
          {'model': 'auto'},
        ],
        'core_models': [entry('luna', 'codex', connected: false)],
      });
      expect(ids(catalog), isEmpty);
    });
  });

  group('routing', () {
    test('defaults, normalizes and round trips', () {
      expect(BotRouting.read(null), isNull);
      expect(BotRouting.read('x'), isNull);
      expect(BotRouting.read(<String, dynamic>{})!.json, {
        'difficulty': 'auto',
        'provider': '',
        'model': '',
      });
      expect(
        BotRouting.read({
          'difficulty': 'extreme',
          'provider': 'auto',
          'model': 'auto',
          'smart_routing': null,
        })!.json,
        {'difficulty': 'auto', 'provider': '', 'model': ''},
      );
      const saved = {
        'difficulty': 'high',
        'provider': 'claude',
        'model': 'haiku',
        'smart_routing': false,
      };
      final bot = Chat.read({'id': 'a', 'name': 'Atlas', 'routing': saved});
      expect(bot.editData['routing'], saved);
      expect(Chat.read(bot.json).routing!.json, saved);
      final legacy = Chat.read({'id': 'a', 'name': 'Atlas'});
      expect(legacy.editData.containsKey('routing'), isFalse);
    });

    test('state loads the catalog and edits persist through the API', () async {
      final requests = <http.Request>[];
      final api = Api(
        'https://bots.example',
        'Bearer test',
        MockClient((request) async {
          requests.add(request);
          return http.Response(
            jsonEncode(
              request.method == 'GET'
                  ? {
                      ...live,
                      'bots': [
                        {
                          'id': 'a',
                          'name': 'Atlas',
                          'routing': {'difficulty': 'low'},
                        },
                      ],
                      'rooms': <Object>[],
                    }
                  : jsonDecode(request.body),
            ),
            200,
          );
        }),
      );
      final store = Conversations(prefs, api);
      await store.load();
      expect(store.catalog.providers, {'claude', 'router'});
      final bot = store.bots.single;
      expect(bot.routing!.difficulty, 'low');
      await store.edit(
        Chat(
          bot.id,
          bot.name,
          bot.role,
          routing: bot.routing!.copyWith(
            provider: 'router',
            model: 'shared/opus',
            smartRouting: false,
          ),
        ),
        false,
      );
      const routing = {
        'difficulty': 'low',
        'provider': 'router',
        'model': 'shared/opus',
        'smart_routing': false,
      };
      expect(requests.last.method, 'PUT');
      expect(requests.last.url.path, '/api/bots/a');
      expect(jsonDecode(requests.last.body)['routing'], routing);
      expect(store.bots.single.routing!.json, routing);
    });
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
    final opus = ModelCatalog.read(live).choices('router').single;
    await store.send(chat, 'Hi', null, null, null);
    await store.send(chat, 'Hi', 'p', opus, null);
    await store.send(
      chat,
      'Hi',
      null,
      const Model('gpt-5', 'GPT', 'standard'),
      voices.first,
    );
    expect(bodies, [
      {'text': 'Hi', 'model': 'auto'},
      {'text': 'Hi', 'parent_id': 'p', 'model': 'auto'},
      {'text': 'Hi', 'model': 'auto', 'voice_model': voices.first.id},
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
    final sent = <(Model?, Model?)>[];
    await show(
      t,
      Composer(
        null,
        Chat('a', 'Atlas', ''),
        (text, model, voice, {attachmentIds = const []}) async {
          sent.add((model, voice));
          return true;
        },
      ),
    );
    expect(find.byTooltip('Model'), findsNothing);
    expect(find.byTooltip('Voice model'), findsNothing);
    await t.enterText(find.byType(TextField), 'Hi');
    await tap(t, find.byTooltip('Send'));
    expect(sent, [(null, null)]);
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

    testWidgets('hides routing controls and keeps saved routing', (t) async {
      const pinned = BotRouting(provider: 'codex', model: 'luna');
      await open(t, Chat('a', 'Atlas', '', routing: pinned));
      expect(find.text('Difficulty'), findsNothing);
      expect(find.text('Model'), findsNothing);
      expect(find.text('Smart routing'), findsNothing);
      await tap(t, find.text('Save'));
      expect(saved!.routing!.json, pinned.json);

      await open(t, Chat('a', 'Atlas', ''));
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
