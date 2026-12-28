import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/localization.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/shared_panel.dart';
import 'package:bots_mobile/shared_spaces.dart';
import 'package:bots_mobile/theme.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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

void main() {
  late List<List<Object?>> writes;
  late List<Json> spaces, posts;
  setUp(() {
    writes = [];
    spaces = [
      {'id': 's1', 'name': 'Launch', 'scope': 'workspace'},
    ];
    posts = [
      {
        'id': 'p1',
        'content': 'Welcome',
        'author': {'kind': 'human', 'id': 'u1', 'display_name': 'Ana'},
      },
    ];
  });

  Api connect() => Api(
    'https://bots.example',
    'Bearer test',
    MockClient((r) async {
      final path = r.url.path;
      Object body = {};
      if (path.startsWith('/api/spaces') && r.method == 'POST') {
        writes.add([path, jsonDecode(r.body)]);
        if (path == '/api/spaces') {
          final space = {'id': 's2', ...jsonDecode(r.body) as Json};
          spaces.add(space);
          body = {'space': space};
        }
      } else if (path == '/api/spaces') {
        body = {'spaces': spaces};
      } else if (path.startsWith('/api/spaces/')) {
        body = {'messages': posts};
      } else if (path == '/api/state') {
        body = {
          'bots': [
            {'id': 'a', 'name': 'Atlas'},
            {'id': 'b', 'name': 'Nova'},
          ],
          'rooms': [],
        };
      } else if (path.endsWith('/messages')) {
        body = {'messages': []};
      }
      return http.Response(jsonEncode(body), 200);
    }),
  );

  Future<void> show(WidgetTester t, String language, Widget home) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(language == 'es'),
        home: home,
      ),
    );
    await t.pumpAndSettle();
  }

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));
    final sidebar = find.byKey(const Key('sidebar'));
    Finder inMenu(String text) =>
        find.descendant(of: sidebar, matching: find.text(text));

    Future<void> openMenu(WidgetTester t) async {
      SharedPreferences.setMockInitialValues({});
      await show(
        t,
        language,
        Workspace(
          await SharedPreferences.getInstance(),
          connect(),
          (_, _) {},
          device: _NoPush(),
        ),
      );
      await t.tap(find.byTooltip(l10n.menu));
      await t.pumpAndSettle();
    }

    testWidgets('the menu searches bots and shared chats in $language', (
      t,
    ) async {
      await openMenu(t);
      for (final name in ['Atlas', 'Nova', 'Launch', l10n.sharedSpaces]) {
        expect(inMenu(name), findsOneWidget);
      }
      await t.tap(inMenu(l10n.searchChats));
      await t.pumpAndSettle();
      final search = find.descendant(
        of: sidebar,
        matching: find.byType(TextField),
      );
      await t.enterText(search, 'nov');
      await t.pumpAndSettle();
      expect(inMenu('Nova'), findsOneWidget);
      expect(inMenu('Atlas'), findsNothing);
      expect(inMenu('Launch'), findsNothing);
      await t.enterText(search, 'laun');
      await t.pumpAndSettle();
      expect(inMenu('Launch'), findsOneWidget);
      expect(inMenu('Nova'), findsNothing);
      await t.enterText(search, 'zzz');
      await t.pumpAndSettle();
      expect(inMenu(l10n.noMatchingChats), findsOneWidget);
      await t.tap(find.byTooltip(l10n.close));
      await t.pumpAndSettle();
      expect(inMenu('Atlas'), findsOneWidget);
      await t.tap(inMenu('Launch'));
      await t.pumpAndSettle();
      expect(find.text('Welcome'), findsOneWidget);
    });

    testWidgets('sharing a chat adds its bot and one person in $language', (
      t,
    ) async {
      await openMenu(t);
      await t.longPress(inMenu('Nova'));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.shareChat));
      await t.pumpAndSettle();
      expect(find.text(l10n.sharePerson), findsOneWidget);
      await t.enterText(find.byType(TextField).last, 'ana@blasto.dev');
      await t.tap(find.text(l10n.continueLabel));
      await t.pumpAndSettle();
      expect(writes, [
        [
          '/api/spaces',
          {'name': 'Nova', 'scope': 'workspace'},
        ],
        [
          '/api/spaces/s2/participants',
          {'kind': 'bot', 'bot_id': 'b', 'role': 'collaborator'},
        ],
        [
          '/api/spaces/s2/participants',
          {
            'kind': 'human',
            'user_id': 'ana@blasto.dev',
            'email': 'ana@blasto.dev',
            'role': 'collaborator',
          },
        ],
      ]);
      expect(find.widgetWithText(AppBar, 'Nova'), findsOneWidget);
      expect(find.text(l10n.messageSpace), findsOneWidget);
    });

    test('every role in a shared chat has a name in $language', () {
      expect(
        ['owner', 'admin', 'collaborator', 'viewer'].map(l10n.label),
        language == 'es'
            ? ['propietario', 'administrador', 'colaborador', 'lector']
            : ['owner', 'admin', 'collaborator', 'viewer'],
      );
    });

    testWidgets('a shared chat follows new messages in $language', (t) async {
      final client = SpacesClient(connect());
      await show(
        t,
        language,
        sharedChat(client, SharedSpace.fromJson(spaces.single)),
      );
      expect(find.text('Welcome'), findsOneWidget);
      posts = [
        ...posts,
        {
          'id': 'p2',
          'content': 'On it',
          'author': {'kind': 'bot', 'id': 'a', 'display_name': 'Atlas'},
        },
      ];
      await t.pump(const Duration(seconds: 6));
      await t.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
      expect(find.text('On it'), findsOneWidget);

      // People who can only read do not get a message box.
      await show(
        t,
        language,
        KeyedSubtree(
          key: UniqueKey(),
          child: sharedChat(
            client,
            SharedSpace.fromJson({...spaces.single, 'can_post': false}),
          ),
        ),
      );
      expect(find.text('Welcome'), findsOneWidget);
      expect(find.text(l10n.messageSpace), findsNothing);
    });
  }
}
