import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/features.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/live_browser.dart';
import 'package:bots_mobile/main.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const session = {
  'session_id': 's',
  'controller': 'user',
  'viewport_width': 1200,
  'viewport_height': 600,
  'url': 'https://example.org/login',
  'app_name': 'Work',
  'windows': [
    {
      'id': 'a',
      'title': 'Inbox',
      'appName': 'Mail',
      'bounds': {'x': 5, 'width': 500},
    },
  ],
};
const secret = 'DO-NOT-DISPLAY';
const login = {
  'title': 'Work login',
  'username': 'alex',
  'id': 'i',
  'vault_id': 'v',
  'password': secret,
  'totp': secret,
  'has_password': true,
  'hasTotp': true,
};

class Server {
  final requests = <http.Request>[];
  String controller = 'human';
  bool pending = false;
  bool legacy = false;
  late final api = Api(
    'https://server.test',
    'Bearer test',
    MockClient((r) async {
      requests.add(r);
      final path = r.url.path;
      if (r.method != 'GET') {
        if (path.endsWith('/respond')) pending = false;
        return http.Response(jsonEncode({'password': secret}), 200);
      }
      if (legacy && path == '/api/remote-sessions') {
        return http.Response('', 404);
      }
      final response = switch (path) {
        '/api/browser/sessions' => {
          'sessions': [
            {'sessionId': 'old'},
          ],
        },
        '/api/remote-sessions' => {
          'session': {...session, 'controller': controller},
        },
        '/api/remote-sessions/s/webauthn/challenges' => {
          'challenges': [
            if (pending)
              {
                'id': 'k',
                'rp_id': 'example.org',
                'origin': 'https://example.org',
                'operation': 'create',
              },
          ],
        },
        '/api/connectors/1password/status' => {
          'mode': 'Connect',
          'health': 'Healthy',
          'connect_url': 'https://user:$secret@vault.test/?token=$secret',
          'token': secret,
        },
        '/api/connectors/1password/items' => {
          'items': [login],
        },
        '/api/secrets/match' => {
          'matches': [
            {...login, 'title': 'Core login', 'id': 'core'},
          ],
        },
        '/api/secrets' => {
          'secrets': [login],
        },
        _ => throw StateError(path),
      };
      return http.Response(jsonEncode(response), 200);
    }),
  );
  late final client = RemoteControlClient(api);
  http.Request get post => requests.lastWhere((r) => r.method == 'POST');
  Json get body => jsonDecode(post.body);
}

Future<void> open(WidgetTester t, Server server) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(430, 1100);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      home: LiveBrowserPanel(server.client),
    ),
  );
  await t.pumpAndSettle();
}

Future<void> press(WidgetTester t, String text) async {
  await t.tap(find.text(text).last);
  await t.pumpAndSettle();
}

void main() {
  test('letterbox, zoom and pan map to bounded remote pixels', () {
    final s = RemoteSession.fromJson(session);
    expect(s.controller, ControlOwner.human);
    expect(s.windows.single.bounds.width, 500);
    expect(mapRemotePoint(const Offset(100, 250), const Size(400, 400), s), (
      nx: .25,
      ny: .75,
      x: 300,
      y: 450,
    ));
    expect(
      mapRemotePoint(
        const Offset(100, 250),
        const Size(400, 200),
        s,
        zoom: 2,
        pan: const Offset(-100, -50),
      ),
      (nx: .25, ny: .75, x: 300, y: 450),
    );
    expect(mapRemotePoint(const Offset(-30, 300), const Size(700, 200), s), (
      nx: 0.0,
      ny: 1.0,
      x: 0,
      y: 599,
    ));
    expect(mapRemotePoint(const Offset(800, -10), const Size(700, 200), s), (
      nx: 1.0,
      ny: 0.0,
      x: 1199,
      y: 0,
    ));
  });
  test(
    'older server falls back to browser actions and preview stays local',
    () async {
      final old = Server()..legacy = true;
      final current = (await old.client.current())!;
      await old.client.takeover(current);
      expect(old.post.url.path, '/api/browser/sessions/old/takeover');
      final preview = RemoteControlClient(null);
      final s = (await preview.current())! as RemoteSession;
      await expectLater(preview.input(s, 'click'), throwsStateError);
      expect((await preview.takeover(s)).controlled, isTrue);
      expect(preview.preview, isTrue);
    },
  );

  testWidgets('pause, take control, switch surfaces and release', (t) async {
    final server = Server()..controller = 'ai';
    await open(t, server);
    expect(find.text('AI Controlling'), findsOneWidget);
    await press(t, 'Pause AI');
    expect(server.post.url.path, endsWith('/pause_ai'));
    expect(find.text('Paused'), findsOneWidget);
    await press(t, 'Take Over');
    expect(find.text('You Have Control'), findsOneWidget);
    await press(t, 'Full Desktop');
    expect(server.body, {'mode': 'desktop'});
    await press(t, 'Window Picker');
    await press(t, 'Inbox');
    expect(server.body, {'mode': 'app', 'window_id': 'a'});
    await press(t, 'Browser');
    expect(server.body, {'mode': 'browser'});
    await press(t, 'Hand Back to AI');
    expect(server.post.url.path, endsWith('/release_to_ai'));
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('zoomed taps, relative cursor, click controls and keyboard', (
    t,
  ) async {
    final server = Server();
    await open(t, server);
    await t.tap(find.byTooltip('Zoom in'));
    await t.pumpAndSettle();
    final rect = t.getRect(find.byType(InteractiveViewer));
    await t.tapAt(rect.center + Offset(rect.width * .25, 0));
    await t.pumpAndSettle();
    expect(server.body['nx'], closeTo(.7, .001));
    expect(server.body['type'], 'click');
    await press(t, '100%');
    await press(t, 'Fit');
    await press(t, 'Trackpad Mouse Mode');
    await t.drag(find.byType(InteractiveViewer), const Offset(-80, 0));
    await t.pumpAndSettle();
    expect(server.body['type'], 'mouse_move');
    expect(server.body['nx'], lessThan(.7));
    for (final (label, type) in [
      ('Left Click', 'click'),
      ('Right Click', 'right_click'),
      ('Double Click', 'double_click'),
      ('Scroll Up', 'scroll'),
      ('Scroll Down', 'scroll'),
    ]) {
      await press(t, label);
      expect(server.body['type'], type);
    }
    await press(t, 'Drag');
    await t.drag(find.byType(InteractiveViewer), const Offset(55, 0));
    await t.pumpAndSettle();
    expect(server.body['type'], 'drag');
    await press(t, 'Direct Tap');
    await t.tap(find.byTooltip('Virtual Keyboard'));
    await t.pumpAndSettle();
    await press(t, 'Tab');
    expect(server.body, {
      'type': 'shortcut',
      'keys': ['Tab'],
    });
    await t.enterText(find.byType(TextField).first, 'hello');
    await press(t, 'Send');
    expect(server.body, {'type': 'type_text', 'text': 'hello'});
    await t.pumpWidget(const SizedBox());
  });

  testWidgets('only safe fields reach credential UI and fill request', (
    t,
  ) async {
    final server = Server();
    await open(t, server);
    await t.tap(find.byTooltip('Passwords & Secrets'));
    await t.pumpAndSettle();
    expect(find.text('Core login'), findsOneWidget);
    expect(find.text('Work login'), findsOneWidget);
    expect(find.textContaining(secret), findsNothing);
    expect(find.text('Fill TOTP'), findsNWidgets(2));
    await t.enterText(find.byType(TextField).last, 'work');
    await t.pumpAndSettle();
    expect(find.text('Core login'), findsNothing);
    await press(t, 'Fill Both');
    expect(server.post.url.path, '/api/remote-sessions/s/fill-credential');
    expect(server.body, {
      'provider': '1password',
      'item_id': 'i',
      'vault_id': 'v',
      'fields': ['username', 'password'],
    });
    expect(server.requests.every((r) => !r.body.contains(secret)), isTrue);
    expect(find.textContaining(secret), findsNothing);
    await t.pumpWidget(const SizedBox());
  });
  testWidgets('open credential sheet rejects fill after control changes', (
    t,
  ) async {
    final server = Server();
    await open(t, server);
    await t.tap(find.byTooltip('Passwords & Secrets'));
    await t.pumpAndSettle();
    server.controller = 'ai';
    await t.pump(const Duration(seconds: 2));
    await t.pumpAndSettle();
    await press(t, 'Fill TOTP');
    expect(find.textContaining('The remote view changed'), findsOneWidget);
    expect(server.requests.where((r) => r.method == 'POST'), isEmpty);
    await t.pumpWidget(const SizedBox());
  });

  test(
    'Core fill accepts only field names and strips URL credentials',
    () async {
      final server = Server();
      final s = RemoteSession.fromJson({
        ...session,
        'url': 'https://alex:$secret@example.org/login?token=$secret',
      });
      final item = (await server.client.credentials(session: s)).single;
      expect(server.requests.last.url.queryParameters, {
        'url': 'https://example.org',
        'app_name': 'Work',
      });
      await expectLater(
        server.client.fillCredential(s, item, [secret]),
        throwsStateError,
      );
      for (final field in ['username', 'password', 'totp']) {
        await server.client.fillCredential(s, item, [field]);
        expect(server.body['provider'], 'core');
        expect(server.body['fields'], [field]);
      }
      expect(
        server.requests.every(
          (r) => !r.body.contains(secret) && !r.url.toString().contains(secret),
        ),
        isTrue,
      );
    },
  );

  for (final action in ['Approve', 'Cancel']) {
    testWidgets('security key $action', (t) async {
      final server = Server()..pending = true;
      await open(t, server);
      await press(t, 'Security Key · Register');
      expect(find.text('example.org'), findsOneWidget);
      expect(find.text('https://example.org'), findsOneWidget);
      await press(t, action);
      expect(
        server.post.url.path,
        '/api/remote-sessions/s/webauthn/challenges/k/respond',
      );
      expect(server.body, {'action': action.toLowerCase()});
      expect(find.text('Security Key · Register'), findsNothing);
      await t.pumpWidget(const SizedBox());
    });
  }
  testWidgets('settings strip tokens and create and delete metadata', (
    t,
  ) async {
    final server = Server();
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: Scaffold(
          body: ServerSettings(
            server.api,
            features: const Features(secrets: true),
          ),
        ),
      ),
    );
    await press(t, '1Password & Core Secrets');
    expect(find.text('Connect · Healthy · https://vault.test'), findsOneWidget);
    expect(find.text('Work login'), findsOneWidget);
    expect(find.textContaining(secret), findsNothing);
    await t.enterText(find.byType(TextField).first, 'Mail');
    await t.enterText(find.byType(TextField).last, 'alex');
    await press(t, 'Add metadata');
    expect(server.body, {'label': 'Mail', 'username': 'alex'});
    await t.tap(find.byTooltip('Delete metadata'));
    await t.pumpAndSettle();
    await press(t, 'Delete');
    expect(
      server.requests.any(
        (r) => r.method == 'DELETE' && r.url.path == '/api/secrets/i',
      ),
      isTrue,
    );
  });
}
