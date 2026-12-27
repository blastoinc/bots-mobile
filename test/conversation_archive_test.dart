import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/core/i18n/date_time_format.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/editor.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json catalog(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync()) as Json;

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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDateFormats);

  test('missing archive fields default to an active conversation', () {
    final chat = Chat.read({'id': 'atlas', 'name': 'Atlas'});
    expect(chat.archived, isFalse);
    expect(chat.archivedAt, isNull);
    expect(
      Chat.read({
        'id': 'atlas',
        'name': 'Atlas',
        'archived': true,
        'archived_at': '2026-01-23T17:08:00Z',
      }).archived,
      isTrue,
    );
  });

  test('preview lists, archives, restores and deletes conversations', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Conversations(await SharedPreferences.getInstance(), null);
    await store.load();
    expect(store.conversationArchive, isTrue);
    expect(await store.listConversations(), hasLength(3));
    expect(
      (await store.listConversations()).every((c) => c['archived'] == false),
      isTrue,
    );

    final atlas = store.find('atlas')!;
    await store.setArchived(atlas, true);
    expect(atlas.archived, isTrue);
    expect(atlas.archivedAt, isNotNull);
    expect(
      (await store.listConversations(archived: 'true')).single['id'],
      'atlas',
    );
    expect((await store.readConversation('atlas'))['kind'], 'bot');

    await store.setArchived(atlas, false);
    expect(atlas.archived, isFalse);
    expect(atlas.archivedAt, isNull);

    store.history('atlas').add(Message('m1', 'You', 'Hello'));
    await store.deleteConversation(atlas);
    expect(store.find('atlas'), isNotNull);
    expect(store.history('atlas'), isEmpty);
    expect(atlas.archived, isFalse);

    await store.setArchived(store.find('nova')!, true);
    final edited = await store.edit(
      Chat('nova', 'Nova edited', 'Writing and ideas', archived: false),
      false,
    );
    expect(edited.archived, isTrue);
    expect(store.find('nova')!.name, 'Nova edited');
    expect(store.find('nova')!.archived, isTrue);
  });

  test('connected archive calls the bots conversation endpoints', () async {
    SharedPreferences.setMockInitialValues({});
    final calls = <String>[];
    var archived = false;
    String? archivedAt;
    final api = Api(
      'https://bots.example',
      'Bearer test',
      MockClient((r) async {
        calls.add(
          '${r.method} ${r.url.path}${r.url.hasQuery ? '?${r.url.query}' : ''}',
        );
        final path = r.url.path;
        if (path == '/api/state') {
          return http.Response(
            jsonEncode({
              'bots': [
                {
                  'id': 'atlas',
                  'name': 'Atlas',
                  'archived': archived,
                  'archived_at': archivedAt,
                },
                {'id': 'nova', 'name': 'Nova'},
              ],
              'rooms': [],
            }),
            200,
          );
        }
        if (path == '/api/capabilities') {
          return http.Response(
            jsonEncode({
              'capabilities': {'conversation_archive': true},
            }),
            200,
          );
        }
        if (path == '/api/conversations') {
          final view = r.url.queryParameters['archived'] ?? 'false';
          final rows = [
            {
              'id': 'atlas',
              'name': 'Atlas',
              'kind': 'bot',
              'archived': archived,
              'archived_at': archivedAt,
            },
            {
              'id': 'nova',
              'name': 'Nova',
              'kind': 'bot',
              'archived': false,
              'archived_at': null,
            },
          ];
          return http.Response(
            jsonEncode({
              'conversations': [
                for (final row in rows)
                  if (view == 'all' ||
                      (view == 'true' || view == 'archived') == row['archived'])
                    row,
              ],
            }),
            200,
          );
        }
        if (path == '/api/conversations/atlas' && r.method == 'GET') {
          return http.Response(
            jsonEncode({
              'conversation': {
                'id': 'atlas',
                'name': 'Atlas',
                'kind': 'bot',
                'archived': archived,
                'archived_at': archivedAt,
              },
            }),
            200,
          );
        }
        if (path == '/api/conversations/atlas/archive') {
          archived = true;
          archivedAt = '2026-01-23T17:08:00Z';
          return http.Response(
            jsonEncode({
              'conversation': {
                'id': 'atlas',
                'name': 'Atlas',
                'kind': 'bot',
                'archived': true,
                'archived_at': archivedAt,
              },
            }),
            200,
          );
        }
        if (path == '/api/conversations/atlas/unarchive') {
          archived = false;
          archivedAt = null;
          return http.Response(
            jsonEncode({
              'conversation': {
                'id': 'atlas',
                'name': 'Atlas',
                'kind': 'bot',
                'archived': false,
                'archived_at': null,
              },
            }),
            200,
          );
        }
        if (path == '/api/conversations/atlas' && r.method == 'DELETE') {
          archived = false;
          archivedAt = null;
          return http.Response(
            jsonEncode({'deleted': true, 'id': 'atlas'}),
            200,
          );
        }
        if (path.endsWith('/messages')) {
          return http.Response(
            jsonEncode({'messages': [], 'thinking': false}),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    final store = Conversations(await SharedPreferences.getInstance(), api);
    await store.load();
    expect(store.conversationArchive, isTrue);
    expect(store.find('nova')!.archived, isFalse);
    expect(calls, contains('GET /api/conversations?archived=all'));

    await store.setArchived(store.find('atlas')!, true);
    expect(store.find('atlas')!.archived, isTrue);
    expect(store.find('atlas')!.archivedAt, '2026-01-23T17:08:00Z');
    await store.readConversation('atlas');
    await store.setArchived(store.find('atlas')!, false);
    expect(store.find('atlas')!.archived, isFalse);
    await store.deleteConversation(store.find('atlas')!);
    expect(
      calls,
      containsAll([
        'POST /api/conversations/atlas/archive',
        'GET /api/conversations/atlas',
        'POST /api/conversations/atlas/unarchive',
        'DELETE /api/conversations/atlas',
      ]),
    );
  });

  test('older servers hide archive actions', () async {
    SharedPreferences.setMockInitialValues({});
    final api = Api(
      'https://bots.example',
      'Bearer test',
      MockClient((r) async {
        if (r.url.path == '/api/state') {
          return http.Response(
            jsonEncode({
              'bots': [
                {'id': 'atlas', 'name': 'Atlas'},
              ],
              'rooms': [],
            }),
            200,
          );
        }
        if (r.url.path == '/api/capabilities') {
          return http.Response(jsonEncode({'capabilities': {}}), 200);
        }
        return http.Response('{}', 404);
      }),
    );
    final store = Conversations(await SharedPreferences.getInstance(), api);
    await store.load();
    expect(store.conversationArchive, isFalse);
    expect(store.find('atlas')!.archived, isFalse);
  });

  for (final language in ['en', 'es']) {
    for (final dark in [false, true]) {
      final strings = catalog(language);
      String text(String key) => strings[key] as String;
      final mode = dark ? 'dark' : 'light';

      testWidgets('archive, restore and delete in $language $mode', (t) async {
        t.view.devicePixelRatio = 1;
        t.view.physicalSize = const Size(390, 844);
        addTearDown(t.view.reset);
        SharedPreferences.setMockInitialValues({
          'preview': true,
          'locale': language,
          'theme_preference': mode,
        });
        await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
        await t.pumpAndSettle();

        Future<void> openMenu() async {
          final menu = find.byTooltip(text('menu'));
          if (menu.evaluate().isNotEmpty) {
            await t.tap(menu);
            await t.pumpAndSettle();
          }
        }

        Future<void> openActions(String name) async {
          await openMenu();
          await t.longPress(find.text(name).last);
          await t.pumpAndSettle();
        }

        expect(find.text(text('archived')), findsNothing);
        await openMenu();
        expect(find.text(text('archived')), findsOneWidget);
        expect(find.text(text('noArchived')), findsNothing);

        /// Archived chats have their own list in the menu.
        Future<void> show(String label) async {
          await openMenu();
          await t.tap(find.text(text(label)));
          await t.pumpAndSettle();
        }

        await show('archived');
        expect(find.text(text('noArchived')), findsOneWidget);
        await show('activeChats');
        expect(find.text(text('noArchived')), findsNothing);

        Future<void> choose(String label) async {
          await t.tap(find.widgetWithText(PopupMenuItem<VoidCallback>, label));
          await t.pumpAndSettle();
        }

        await openActions('Atlas');
        await choose(text('archiveLabel'));
        await show('archived');
        expect(find.text('Atlas'), findsWidgets);
        expect(find.text(text('noArchived')), findsNothing);

        await t.tap(find.text('Atlas').last);
        await t.pumpAndSettle();
        await openActions('Atlas');
        await choose(text('restore'));
        await openMenu();
        expect(find.text(text('noArchived')), findsOneWidget);
        await show('activeChats');

        await openActions('Nova');
        await choose(text('deleteLabel'));
        expect(
          find.text(text('deleteConversation').replaceAll('{name}', 'Nova')),
          findsOneWidget,
        );
        expect(find.text(text('deleteConversationBody')), findsOneWidget);
        await t.tap(find.text(text('cancel')));
        await t.pumpAndSettle();
        await openMenu();
        expect(find.text('Nova'), findsWidgets);

        await openActions('Nova');
        await choose(text('deleteLabel'));
        await t.tap(find.widgetWithText(FilledButton, text('deleteLabel')));
        await t.pumpAndSettle();
        await openMenu();
        expect(find.text('Nova'), findsWidgets);
      });
    }
  }

  testWidgets('archiving the open chat selects another active conversation', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
    expect(find.text('What would you like to explore today?'), findsOneWidget);

    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    await t.longPress(find.text('Atlas').last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(PopupMenuItem<VoidCallback>, 'Archive'));
    await t.pumpAndSettle();
    expect(find.text('What would you like to explore today?'), findsNothing);
  });

  testWidgets('a busy conversation cannot be deleted', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    final api = Api(
      'https://bots.example',
      'Bearer test',
      MockClient((r) async {
        final path = r.url.path;
        if (path == '/api/state') {
          return http.Response(
            jsonEncode({
              'bots': [
                {'id': 'atlas', 'name': 'Atlas'},
                {'id': 'nova', 'name': 'Nova'},
              ],
              'rooms': [],
            }),
            200,
          );
        }
        if (path == '/api/capabilities') {
          return http.Response(
            jsonEncode({
              'capabilities': {'conversation_archive': true},
            }),
            200,
          );
        }
        if (path == '/api/conversations') {
          return http.Response(
            jsonEncode({
              'conversations': [
                {
                  'id': 'atlas',
                  'name': 'Atlas',
                  'kind': 'bot',
                  'archived': false,
                  'archived_at': null,
                },
                {
                  'id': 'nova',
                  'name': 'Nova',
                  'kind': 'bot',
                  'archived': false,
                  'archived_at': null,
                },
              ],
            }),
            200,
          );
        }
        if (path == '/api/conversations/atlas' && r.method == 'DELETE') {
          return http.Response(
            jsonEncode({'error': 'Wait for this conversation to finish'}),
            400,
          );
        }
        if (path.endsWith('/messages')) {
          return http.Response(
            jsonEncode({
              'messages': [
                {'id': 'hello', 'sender': 'Atlas', 'text': 'Ready'},
              ],
              'thinking': false,
            }),
            200,
          );
        }
        return http.Response('{}', 200);
      }),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(false),
        home: Workspace(prefs, api, (_, _) {}, device: _NoPush()),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    await t.longPress(find.text('Atlas').last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(PopupMenuItem<VoidCallback>, 'Delete'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await t.pumpAndSettle();
    expect(
      find.text(
        'Wait for this conversation to finish working, then try again.',
      ),
      findsOneWidget,
    );
    expect(find.textContaining('400'), findsNothing);
    expect(find.text('Ready'), findsOneWidget);
  });

  testWidgets('editing an archived chat keeps it archived', (t) async {
    Chat? saved;
    final old = Chat(
      'atlas',
      'Atlas',
      'Research and planning',
      archived: true,
      archivedAt: '2026-12-25T12:00:00Z',
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () async {
              saved = await showDialog<Chat>(
                context: context,
                builder: (_) => Editor(false, [old], old, preview: true),
              );
            },
            child: const Text('Open'),
          ),
        ),
      ),
    );
    await t.tap(find.text('Open'));
    await t.pumpAndSettle();
    final nameField = find.byType(TextFormField).first;
    await t.ensureVisible(nameField);
    await t.tap(nameField);
    await t.enterText(nameField, 'Atlas Two');
    await t.pump();
    expect(find.widgetWithText(TextFormField, 'Atlas Two'), findsOneWidget);
    await t.tap(find.text('Save'));
    await t.pumpAndSettle();
    expect(saved!.name, 'Atlas Two');
    expect(saved!.archived, isTrue);
    expect(saved!.archivedAt, '2026-12-25T12:00:00Z');
  });

  testWidgets('deleting a conversation clears its unread badges', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({
      'preview': true,
      'unread:demo': [
        jsonEncode(['nova', null, 2]),
        jsonEncode(['nova', 'style', 1]),
      ],
    });
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    expect(find.text('3'), findsWidgets);
    expect(find.byIcon(Icons.subdirectory_arrow_right), findsOneWidget);
    await t.longPress(find.text('Nova').last);
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(PopupMenuItem<VoidCallback>, 'Delete'));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, 'Delete'));
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Menu'));
    await t.pumpAndSettle();
    expect(find.text('Nova'), findsWidgets);
    expect(find.text('3'), findsNothing);
    expect(find.byIcon(Icons.subdirectory_arrow_right), findsNothing);
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getStringList('unread:demo') ?? [], isEmpty);
  });
}
