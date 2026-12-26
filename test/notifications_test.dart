import 'dart:async';
import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class Device implements PushDevice {
  bool allowed = false;
  final deliveries = StreamController<Json>.broadcast(),
      taps = StreamController<Json>.broadcast();
  @override
  Future<bool> permission() async => allowed;
  @override
  Future<String?> token() async => 'device';
  @override
  Stream<String> get refresh => const Stream.empty();
  @override
  Stream<Json> get incoming => deliveries.stream;
  @override
  Stream<Json> get opened => taps.stream;
  @override
  Future<Json?> initial() async => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const server = 'https://bots.example.org';
  late Device device;
  late SharedPreferences prefs;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    device = Device();
  });
  test('permission gates registration, routing and unregister', () async {
    final requests = <http.Request>[];
    final api = Api(
      server,
      'Bearer test',
      MockClient((r) async {
        requests.add(r);
        return http.Response('', 204);
      }),
    );
    final routes = <(Target, bool)>[];
    final service = PushNotificationService(
      api,
      device,
      prefs,
      (t, opened) => routes.add((t, opened)),
    );
    await service.start();
    await service.setEnabled(true);
    expect(service.status, 'Permission denied');
    expect(requests, isEmpty);
    device.allowed = true;
    await service.setEnabled(true);
    expect(service.status, 'Registered');
    await service.setEnabled(true);
    service.handle({'bot_id': 'a'}, false);
    service.handle({'group_id': 'b'}, true);
    service.handle({'bot_id': 'a', 'parent_id': 'm'}, true);
    service.handle({'server': 'https://other.dev', 'bot_id': 'a'}, true);
    service.handle({}, true);
    await service.setEnabled(false);
    service.handle({'bot_id': 'a'}, true);
    expect(routes, [
      ((chat: 'a', parent: null), false),
      ((chat: 'b', parent: null), true),
      ((chat: 'a', parent: 'm'), true),
    ]);
    expect(requests.map((r) => r.url.path), [
      '/api/push/register',
      '/api/push/unregister',
    ]);
    for (final r in requests) {
      expect(r.method, 'POST');
      expect(r.headers['Authorization'], 'Bearer test');
      expect(jsonDecode(r.body)['token'], 'device');
    }
    expect(service.registered, isNull);
    service.dispose();
  });
  test('start rebinds a saved device token to the current session', () async {
    final requests = <http.Request>[];
    await prefs.setString('push:$server', 'device');
    device.allowed = true;
    final api = Api(
      server,
      'Bearer next',
      MockClient((r) async {
        requests.add(r);
        return http.Response('', 204);
      }),
    );
    final service = PushNotificationService(api, device, prefs, (_, _) {});
    await service.start();
    for (var i = 0; i < 20 && requests.isEmpty; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    expect(requests.map((r) => r.url.path), ['/api/push/register']);
    expect(requests.single.headers['Authorization'], 'Bearer next');
    expect(service.registered, 'device');
    service.dispose();
  });
  test('totals persist, clearing parent preserves unread replies', () {
    final badges = <int>[];
    final unread = Unread(prefs, 'counts', badge: (v) async => badges.add(v));
    const bot = (chat: 'a', parent: null),
        group = (chat: 'b', parent: null),
        thread = (chat: 'a', parent: 'm');
    unread
      ..receive(bot)
      ..receive(group)
      ..receive(thread)
      ..receive(thread);
    expect(unread.conversation('a'), 3);
    expect(unread.count(group), 1);
    expect(unread.total, 4);
    unread.read(bot);
    expect(unread.count(thread), 2);
    expect(Unread(prefs, 'counts', badge: (_) async {}).total, 3);
    unread
      ..read(thread)
      ..clear();
    expect(badges, [0, 1, 2, 3, 4, 3, 1, 0]);
    unread
      ..receive(bot)
      ..receive(thread)
      ..receive(group)
      ..forget('a');
    expect(unread.conversation('a'), 0);
    expect(unread.conversation('b'), 1);
    expect(Unread(prefs, 'counts', badge: (_) async {}).total, 1);
  });
  testWidgets('delivery badges, notification taps, thread chips and mark all', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 1100);
    addTearDown(t.view.reset);
    await prefs.setString('push:$server', 'device');
    device.allowed = true;
    final api = Api(
      server,
      'Bearer test',
      MockClient(
        (r) async => http.Response(
          jsonEncode(
            r.url.path.endsWith('state')
                ? {
                    'bots': [
                      {'id': 'a', 'name': 'Atlas'},
                      {'id': 'b', 'name': 'Nova'},
                    ],
                    'rooms': [
                      {
                        'id': 'g',
                        'name': 'Studio',
                        'members': ['a', 'b'],
                      },
                    ],
                  }
                : {
                    'messages': [
                      {'id': 'm', 'sender': 'Nova', 'text': 'Topic'},
                      {
                        'id': 'r',
                        'sender': 'Atlas',
                        'parent_id': 'm',
                        'text': 'Answer',
                      },
                    ],
                  },
          ),
          200,
        ),
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Workspace(prefs, api, (_, _) {}, device: device),
      ),
    );
    await t.pumpAndSettle();
    const thread = {'bot_id': 'b', 'parent_id': 'm'};
    device.deliveries
      ..add({'bot_id': 'b'})
      ..add(thread)
      ..add({'group_id': 'g'});
    await t.pumpAndSettle();
    expect(find.text('3'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    device.taps.add({'bot_id': 'b'});
    await t.pumpAndSettle();
    expect(find.text('Nova'), findsNWidgets(2));
    expect(find.text('1 reply'), findsOneWidget);
    expect(find.text('2'), findsOneWidget);
    device.taps.add(thread);
    await t.pumpAndSettle();
    expect(find.text('Answer'), findsOneWidget);
    expect(find.text('2'), findsNothing);
    device.taps.add({'group_id': 'g'});
    await t.pumpAndSettle();
    expect(find.text('Studio'), findsNWidgets(2));
    expect(find.text('1'), findsNothing);
    device.deliveries.add({'bot_id': 'b'});
    await t.pumpAndSettle();
    await t.tap(find.text('Mark all read'));
    await t.pumpAndSettle();
    expect(find.text('1'), findsNothing);
  });
}
