import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/chat_status.dart';
import 'package:bots_mobile/composer.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/features.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/theme.dart';
import 'package:bots_mobile/vibe_sync.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const sizes = {
  'small phone': Size(320, 568),
  'landscape phone': Size(844, 390),
  'tablet portrait': Size(820, 1180),
  'tablet landscape': Size(1180, 820),
};

Json catalog(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync()) as Json;

void setView(WidgetTester t, Size size, {double scale = 1}) {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = size;
  t.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(t.view.reset);
  addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
}

Future<void> tap(WidgetTester t, Finder finder) async {
  await t.ensureVisible(finder.first);
  await t.pumpAndSettle();
  await t.tap(finder.first);
  await t.pumpAndSettle();
}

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
  test('every surface outside the core chat is hidden by default', () {
    const features = Features();
    for (final on in [
      features.liveBrowser,
      features.opsPanel,
      features.vcsPanel,
      features.secrets,
      features.worksheets,
      features.systemContext,
      features.vibeBar,
      features.contextMeter,
      features.modelDetails,
      features.replyLinks,
      features.botBubbles,
      features.sidebarDetails,
    ]) {
      expect(on, isFalse);
    }
  });

  // An overflow at any step fails the test.
  for (final MapEntry(key: name, value: size) in sizes.entries) {
    for (final language in ['en', 'es']) {
      for (final dark in [false, true]) {
        final mode = dark ? 'dark' : 'light';
        final strings = catalog(language);
        String text(String key) => strings[key] as String;

        Future<void> start(
          WidgetTester t, {
          bool preview = true,
          Features features = const Features(),
        }) async {
          setView(t, size, scale: 2);
          SharedPreferences.setMockInitialValues({
            'preview': preview,
            'locale': language,
            'theme_preference': mode,
            'servers': ['https://a-long-server-name.bots.example.dev'],
          });
          await t.pumpWidget(
            Bots(await SharedPreferences.getInstance(), features: features),
          );
          await t.pumpAndSettle();
        }

        Future<void> openMenu(WidgetTester t) async {
          final menu = find.byTooltip(text('menu'));
          if (menu.evaluate().isNotEmpty) await tap(t, menu);
        }

        Future<void> pick(WidgetTester t, String label) async {
          await openMenu(t);
          final item = find.text(label);
          final list = find.ancestor(
            of: find.text(text('newChat')),
            matching: find.byType(ListView),
          );
          final center = t.getCenter(list);
          while (item.evaluate().isEmpty) {
            await t.dragFrom(center, const Offset(0, -80));
            await t.pump();
          }
          await tap(t, item);
        }

        testWidgets('workspace fits a $name in $language $mode', (t) async {
          await start(t);
          expect(find.text(text('welcome')), findsOneWidget);
          expect(
            t.widget<Scaffold>(find.byType(Scaffold).first).drawer,
            size.width >= 1024 ? isNull : isNotNull,
          );

          // Thread.
          await tap(t, find.text(text('welcome')));
          expect(find.text(text('thread')), findsOneWidget);
          await tap(t, find.byTooltip(text('closeThread')));

          // Chat, with the voice row and the keyboard open.
          await tap(t, find.byTooltip(text('conversationMode')));
          t.view.viewInsets = FakeViewPadding(bottom: size.height * .4);
          await t.pumpAndSettle();
          await t.enterText(find.byType(TextField), 'Hello there. ' * 20);
          await t.pumpAndSettle();
          await tap(t, find.byTooltip(text('send')));
          t.view.resetViewInsets();
          await t.pumpAndSettle();

          // Transcript lines stay readable.
          final width = t.getSize(find.textContaining('Hello there.').first);
          expect(width.width, lessThanOrEqualTo(readableWidth));

          // Navigation, new chat and settings.
          await pick(t, 'Studio');
          await tap(t, find.byTooltip(text('newChat')));
          expect(find.text(text('greeting')), findsOneWidget);
          await pick(t, text('settings'));
          final settings = find.byType(ListView).last;
          for (var i = 0; i < 4; i++) {
            await t.drag(settings, const Offset(0, -600));
            await t.pumpAndSettle();
          }
          expect(find.text(text('switchServer')), findsOneWidget);
        });

        testWidgets('sign-in fits a $name in $language $mode', (t) async {
          await start(t, preview: false);
          expect(find.text(text('connectWorkspace')), findsOneWidget);
          await t.ensureVisible(find.text(text('guidedSetup')));
          await t.pumpAndSettle();
        });

        if (language == 'es' && dark) {
          testWidgets('hidden surfaces also fit a $name', (t) async {
            await start(t, features: Features.all);
            await pick(t, 'Studio');
            await tap(t, find.byTooltip(text('newChat')));
            await pick(t, text('settings'));
          });
        }
      }
    }
  }

  testWidgets('the sidebar collapses and keeps the unsent message', (t) async {
    setView(t, const Size(1180, 820));
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
    await t.enterText(find.byType(TextField), 'Unsent');
    expect(find.byTooltip('Menu'), findsNothing);
    await tap(t, find.byTooltip('Hide sidebar'));
    expect(find.text('Settings'), findsNothing);
    expect(find.text('Unsent'), findsOneWidget);
    // Rotate to portrait and back.
    t.view.physicalSize = const Size(820, 1180);
    await t.pumpAndSettle();
    expect(find.text('Unsent'), findsOneWidget);
    t.view.physicalSize = const Size(1180, 820);
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('Menu'));
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Unsent'), findsOneWidget);
  });

  testWidgets('the main screen hides secondary surfaces', (t) async {
    setView(t, const Size(390, 844));
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
    for (final tooltip in [
      'Live Browser',
      'Worker System Info',
      'Source Control (VCS)',
    ]) {
      expect(find.byTooltip(tooltip), findsNothing);
    }
    expect(find.byType(VibeContextBar), findsNothing);
    expect(find.text('Auto'), findsOneWidget);
    await tap(t, find.byTooltip('Menu'));
    await tap(t, find.text('Settings'));
    for (final title in [
      'Fleet Health & Recovery',
      '1Password & Core Secrets',
      'Planning worksheets',
    ]) {
      expect(find.text(title, skipOffstage: false), findsNothing);
    }
  });

  testWidgets('theme and language change from the drawer', (t) async {
    setView(t, const Size(390, 844));
    SharedPreferences.setMockInitialValues({
      'preview': true,
      'theme_preference': 'light',
    });
    final prefs = await SharedPreferences.getInstance();
    await t.pumpWidget(Bots(prefs));
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('Menu'));
    await tap(t, find.byTooltip('Theme'));
    await tap(t, find.text('Dark'));
    expect(prefs.getString('theme_preference'), 'dark');
    await tap(t, find.byTooltip('Language'));
    await tap(t, find.text('Español'));
    expect(prefs.getString('locale'), 'es');
    expect(find.text('Ajustes'), findsOneWidget);
  });

  group('new chat', () {
    late SharedPreferences prefs;
    late List<http.Request> requests;
    late bool failSend, thinking;
    late Map<String, List<Json>> messages;
    late List<Json> rooms;
    const timezone = MethodChannel('dev.blasto.bots_app/timezone');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    setUp(
      () => messenger.setMockMethodCallHandler(
        timezone,
        (_) async => 'Europe/Madrid',
      ),
    );
    tearDown(() => messenger.setMockMethodCallHandler(timezone, null));

    Future<void> open(
      WidgetTester t, {
      Map<String, Object> saved = const {},
    }) async {
      setView(t, const Size(390, 844));
      SharedPreferences.setMockInitialValues(saved);
      prefs = await SharedPreferences.getInstance();
      requests = [];
      failSend = thinking = false;
      rooms = [];
      messages = {
        'a': [
          {'id': 'old', 'sender': 'Atlas', 'text': 'Old history'},
        ],
      };
      final api = Api(
        'https://bots.example',
        'Bearer test',
        MockClient((r) async {
          final path = r.url.path;
          Object body = {};
          if (path == '/api/state') {
            body = {
              'bots': [
                {'id': 'a', 'name': 'Atlas'},
                {'id': 'b', 'name': 'Nova'},
              ],
              'rooms': rooms,
            };
          } else if (path == '/api/rooms') {
            requests.add(r);
            body = {...jsonDecode(r.body) as Json, 'id': 'r${rooms.length}'};
            rooms.add(body as Json);
          } else if (path.endsWith('/messages')) {
            final id = r.url.pathSegments[2];
            if (r.method == 'POST') {
              requests.add(r);
              if (failSend) return http.Response('{}', 500);
              (messages[id] ??= []).add({
                'id': 'm${requests.length}',
                'sender': 'You',
                'text': jsonDecode(r.body)['text'],
              });
              body = {'id': 'm${requests.length}'};
            } else {
              body = {'messages': messages[id] ?? [], 'thinking': thinking};
            }
          }
          return http.Response(jsonEncode(body), 200);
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
      expect(find.text('Old history'), findsOneWidget);
    }

    Future<void> send(WidgetTester t, String text) async {
      await t.enterText(find.byType(TextField), text);
      await tap(t, find.byTooltip('Send'));
    }

    List<String> calls() => [
      for (final r in requests) '${r.method} ${r.url.path}',
    ];

    testWidgets('creates a fresh chat with the first message only', (t) async {
      await open(t, saved: {'vibe:https://bots.example:a': 'linked'});
      await tap(t, find.byTooltip('New chat'));
      expect(find.text('Old history'), findsNothing);
      expect(find.text('How can I help today?'), findsOneWidget);
      expect(requests, isEmpty);

      await tap(t, find.byTooltip('Choose a bot'));
      await tap(t, find.text('Nova'));
      expect(find.text('Message Nova'), findsOneWidget);
      await send(t, 'Plan the launch\nwith details');
      expect(calls(), ['POST /api/rooms', 'POST /api/threads/r0/messages']);
      final room = jsonDecode(requests.first.body) as Json;
      expect(room['name'], 'Plan the launch');
      expect(room['members'], ['b']);
      expect(
        jsonDecode(requests.last.body) as Json,
        isNot(contains('vibeProjectId')),
      );
      expect(find.text('Old history'), findsNothing);
      expect(find.text('Plan the launch'), findsOneWidget);

      // The next message stays here, and the next new chat is another one.
      await send(t, 'More');
      await tap(t, find.byTooltip('New chat'));
      expect(find.text('More'), findsNothing);
      await send(t, 'Second');
      expect(calls().skip(2), [
        'POST /api/threads/r0/messages',
        'POST /api/rooms',
        'POST /api/threads/r1/messages',
      ]);
    });

    testWidgets('a failed first message keeps its text and one chat', (
      t,
    ) async {
      await open(t);
      await tap(t, find.byTooltip('New chat'));
      failSend = true;
      await send(t, 'Try this');
      expect(find.text('Something went wrong. Try again.'), findsOneWidget);
      expect(find.textContaining('500'), findsNothing);
      expect(find.text('Try this'), findsNWidgets(2));
      failSend = false;
      await tap(t, find.byTooltip('Send'));
      expect(calls(), [
        'POST /api/rooms',
        'POST /api/threads/r0/messages',
        'POST /api/threads/r0/messages',
      ]);
    });

    testWidgets('leaving a new chat drops it', (t) async {
      await open(t);
      await tap(t, find.byTooltip('New chat'));
      await t.enterText(find.byType(TextField), 'Draft');
      await tap(t, find.byTooltip('Menu'));
      await tap(t, find.text('Atlas').last);
      expect(find.text('Old history'), findsOneWidget);
      expect(find.text('Draft'), findsNothing);
      await send(t, 'Reply');
      expect(calls(), ['POST /api/threads/a/messages']);
      await tap(t, find.byTooltip('New chat'));
      expect(find.text('Draft'), findsNothing);
      expect(
        t.widget<Composer>(find.byType(Composer)).threadId,
        isNull,
        reason: 'the server rejects files for a chat it does not have',
      );
    });

    testWidgets('waiting for a reply shows one short status', (t) async {
      await open(t);
      thinking = true;
      await t.enterText(find.byType(TextField), 'Hi');
      await t.tap(find.byTooltip('Send'));
      await t.pump();
      expect(find.byType(ChatStatus), findsOneWidget);
      for (var i = 0; i < 5; i++) {
        await t.pump(const Duration(milliseconds: 50));
      }
      expect(find.text('Thinking...'), findsOneWidget);
      expect(find.byType(LinearProgressIndicator), findsNothing);
      thinking = false;
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(find.byType(ChatStatus), findsNothing);
    });
  });
}
