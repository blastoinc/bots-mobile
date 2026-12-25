import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/features.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/vibe_sync.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late SharedPreferences prefs;
  late Api api;
  late List<http.Request> requests;
  const config = {
    'mode': 'managed',
    'backend': 'postgres',
    'isolation': 'tenant',
    'retentionLabel': '30 days',
  };
  setUp(() async {
    SharedPreferences.setMockInitialValues({'preview': true});
    prefs = await SharedPreferences.getInstance();
    requests = [];
    api = Api(
      'https://bots.example',
      'Bearer session',
      MockClient((request) async {
        requests.add(request);
        final body = switch (request.url.path) {
          '/api/vibe/projects' => {
            'projects': [
              {'id': 'p', 'name': 'Release'},
            ],
          },
          '/api/health/fleet' => {
            'status': 'Healthy',
            'healthyNodes': 2,
            'totalNodes': 3,
            'autoRecovery': true,
            'lastHeartbeat': '12:34',
          },
          '/api/storage/config' => {
            'config': {...config, 'secret': 'private'},
          },
          _ => {},
        };
        return http.Response(jsonEncode(body), 200);
      }),
    );
  });

  Future<void> tap(WidgetTester t, String label) async {
    final target = find.text(label).last;
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  test('linked chat and Vibe calls share the authenticated server', () async {
    final client = VibeSyncClient(api);
    final project = (await client.projects()).single;
    await Conversations(prefs, api).send(
      Chat('a', 'Atlas', 'Research'),
      'Discuss',
      null,
      null,
      null,
      vibeProjectId: project.id,
    );
    await client.createItem(
      projectId: project.id,
      title: 'Fix',
      description: 'Details',
      sourceThreadId: 'a',
    );
    await client.sync(project.id, 'a');
    expect(requests.map((r) => '${r.method} ${r.url.path}'), [
      'GET /api/vibe/projects',
      'POST /api/threads/a/messages',
      'POST /api/vibe/items',
      'POST /api/vibe/sync',
    ]);
    expect(
      requests.every((r) => r.headers['Authorization'] == 'Bearer session'),
      isTrue,
    );
    expect(jsonDecode(requests[1].body)['vibeProjectId'], 'p');
    expect(jsonDecode(requests[2].body), {
      'projectId': 'p',
      'title': 'Fix',
      'description': 'Details',
      'sourceThreadId': 'a',
    });
    expect(jsonDecode(requests.last.body), {'projectId': 'p', 'threadId': 'a'});
  });

  testWidgets(
    'link preview chat, create from recent messages, sync and unlink',
    (t) async {
      await t.pumpWidget(Bots(prefs, features: const Features(vibeBar: true)));
      await t.pumpAndSettle();
      await t.tap(find.byType(DropdownButton<VibeProject>));
      await t.pumpAndSettle();
      await tap(t, 'Core');
      expect(prefs.getString('vibe:demo:atlas'), 'core');
      final client = t
          .widget<VibeContextBar>(find.byType(VibeContextBar))
          .client;
      await tap(t, 'Create in Vibe');
      await t.enterText(find.byType(TextFormField).first, 'Plan release');
      await tap(t, 'Create');
      expect(client.previewItems.single, {
        'title': 'Plan release',
        'description': 'Atlas: What would you like to explore today?',
        'projectId': 'core',
        'sourceThreadId': 'atlas',
      });
      await tap(t, 'Sync context');
      expect(find.text('Synced'), findsOneWidget);
      await t.tap(find.byTooltip('Unlink Vibe project'));
      await t.pumpAndSettle();
      expect(prefs.getString('vibe:demo:atlas'), isNull);
    },
  );

  testWidgets('fleet recovery refreshes health from the server', (t) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Scaffold(
          body: ServerSettings(api, features: const Features(opsPanel: true)),
        ),
      ),
    );
    await tap(t, 'Fleet Health & Recovery');
    for (final label in [
      'Status · Healthy',
      'Healthy nodes · 2/3',
      'Auto-recovery · On',
      'Last heartbeat · 12:34\u202fPM',
    ]) {
      expect(find.text(label), findsOneWidget);
    }
    await tap(t, 'Run recovery check');
    expect(requests.map((r) => '${r.method} ${r.url.path}'), [
      'GET /api/health/fleet',
      'POST /api/health/fleet/recover',
      'GET /api/health/fleet',
    ]);
    expect(find.text('Recovery check requested'), findsOneWidget);
  });

  testWidgets(
    'storage edits only send allowed fields and never persist locally',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(
            body: ServerSettings(api, features: const Features(opsPanel: true)),
          ),
        ),
      );
      await tap(t, 'Remote Server Storage Config');
      expect(find.text('private'), findsNothing);
      expect(find.text('postgres'), findsOneWidget);
      await t.enterText(find.byType(TextFormField).last, '60 days');
      await tap(t, 'Save configuration');
      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/storage/config',
        'PUT /api/storage/config',
      ]);
      expect(jsonDecode(requests.last.body), {
        ...config,
        'retentionLabel': '60 days',
      });
      expect(prefs.getKeys(), {'preview'});
    },
  );
}
