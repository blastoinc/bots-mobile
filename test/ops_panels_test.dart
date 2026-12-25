import 'dart:async';
import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/features.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/live_browser.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/worker_info.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Api mockApi(MockClientHandler handler) =>
    Api('https://worker.example', 'Bearer session', MockClient(handler));

const worker = {
  'id': 'a',
  'name': 'Atlas',
  'status': 'busy',
  'os': 'Linux',
  'arch': 'arm64',
  'uptimeSeconds': 90000,
  'diskAvailableBytes': 3 << 30,
  'diskTotalBytes': 12 << 30,
  'ramAvailableBytes': 2 << 30,
  'ramTotalBytes': 4 << 30,
  'cpuCores': 4,
  'cpuLoad1m': 0.42,
  'cpuUsagePercent': 25,
  'toolchains': [
    {'name': 'docker', 'version': '27.1'},
  ],
};

void main() {
  testWidgets('browser gates input and sends scaled taps under the user lock', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(400, 850);
    addTearDown(t.view.reset);
    final calls = <(String, Json)>[];
    final client = LiveBrowserClient(
      mockApi((r) async {
        expect(r.headers['Authorization'], 'Bearer session');
        if (r.method == 'GET') {
          expect(r.url.path, '/api/browser/sessions');
          return http.Response(
            jsonEncode({
              'sessions': [
                {
                  'sessionId': 's1',
                  'url': 'https://example.org',
                  'controlOwner': 'ai',
                  'viewportWidth': 1200,
                  'viewportHeight': 600,
                },
              ],
            }),
            200,
          );
        }
        expect(r.method, 'POST');
        calls.add((r.url.path, jsonDecode(r.body) as Json));
        return http.Response('', 204);
      }),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LiveBrowserPanel(client),
      ),
    );
    await t.pumpAndSettle();
    final fields = find.byType(TextField);
    void checkLock(bool enabled) {
      expect(
        find.text(enabled ? 'You have control' : 'AI controlling'),
        findsOneWidget,
      );
      expect(t.widgetList<TextField>(fields).map((f) => f.enabled), [
        enabled,
        enabled,
      ]);
      for (final label in ['Go', 'Send']) {
        expect(
          t
                  .widget<FilledButton>(
                    find.widgetWithText(FilledButton, label),
                  )
                  .onPressed !=
              null,
          enabled,
        );
      }
    }

    Future<void> press(String label) async {
      await t.tap(find.text(label));
      await t.pumpAndSettle();
    }

    checkLock(false);
    await t.tap(find.byType(AspectRatio));
    expect(calls, isEmpty);
    await press('Take control');
    checkLock(true);
    await t.enterText(fields.first, 'https://example.org/page');
    await press('Go');
    final rect = t.getRect(find.byType(AspectRatio));
    await t.tapAt(rect.topLeft + Offset(rect.width * .25, rect.height * .75));
    await t.pumpAndSettle();
    expect(find.text('Last tap · 300, 450'), findsOneWidget);
    await t.enterText(fields.last, 'hello');
    await press('Send');
    await press('Hand back to AI');
    checkLock(false);
    const path = '/api/browser/sessions/s1';
    expect(calls.map((c) => c.$1), [
      for (final action in ['takeover', 'navigate', 'tap', 'type', 'release'])
        '$path/$action',
    ]);
    expect(calls.map((c) => c.$2), [
      {},
      {'url': 'https://example.org/page'},
      {'x': 300, 'y': 450},
      {'text': 'hello'},
      {},
    ]);
    await t.pumpWidget(const SizedBox());
  });

  test('offline previews keep browser actions local', () async {
    final api = mockApi((r) async {
      expect(r.method, 'GET');
      throw http.ClientException('offline');
    });
    final browser = LiveBrowserClient(api);
    final initial = (await browser.current())!;
    expect(browser.preview, isTrue);
    await expectLater(browser.type(initial, 'blocked'), throwsStateError);
    final owned = await browser.takeover(initial);
    expect(owned.controlled, isTrue);
    expect((await browser.release(owned)).controlled, isFalse);
    final workers = WorkerInfoClient(api);
    expect(await workers.workers(), isNotEmpty);
    expect(workers.preview, isTrue);
  });

  testWidgets('a delayed poll cannot undo takeover', (t) async {
    final pending = Completer<http.Response>();
    var reads = 0;
    http.Response sessions() => http.Response(
      jsonEncode([
        {'sessionId': 'old', 'status': 'closed'},
        {'sessionId': 'live', 'status': 'active', 'controlOwner': 'ai'},
      ]),
      200,
    );
    final client = LiveBrowserClient(
      mockApi((r) async {
        if (r.method == 'GET') {
          if (++reads == 1) return sessions();
          return pending.future;
        }
        expect(r.url.path, '/api/browser/sessions/live/takeover');
        return http.Response('', 204);
      }),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: LiveBrowserPanel(client),
      ),
    );
    await t.pumpAndSettle();
    await t.pump(const Duration(seconds: 2));
    expect(reads, 2);
    await t.tap(find.text('Take control'));
    await t.pumpAndSettle();
    pending.complete(sessions());
    await t.pumpAndSettle();
    expect(find.text('You have control'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });

  test('formats capacity and uptime', () {
    expect(formatBytes(512), '512 B');
    expect(formatBytes(1536), '1.5 KB');
    expect(formatBytes(1 << 30), '1 GB');
    expect(formatUptime(59), '59s');
    expect(formatUptime(3660), '1h 1m');
    expect(formatUptime(90000), '1d 1h');
  });

  for (final fallback in [false, true]) {
    test('worker endpoint with state fallback = $fallback', () async {
      final paths = <String>[];
      final client = WorkerInfoClient(
        mockApi((r) async {
          paths.add(r.url.path);
          if (fallback && paths.length == 1) return http.Response('', 404);
          return http.Response(
            jsonEncode({
              'workers': [worker],
            }),
            200,
          );
        }),
      );
      final info = (await client.workers()).single;
      expect(paths, ['/api/workers', if (fallback) '/api/state']);
      expect(info.id, 'a');
      expect(info.ramAvailableBytes, 2 << 30);
      expect(info.toolchains.single.version, '27.1');
    });
  }

  test('worker authorization failures stay visible', () async {
    final client = WorkerInfoClient(
      mockApi((r) async => http.Response('', 403)),
    );
    await expectLater(client.workers(), throwsA(isA<ApiException>()));
  });

  testWidgets('worker card displays and refreshes system metrics', (t) async {
    var requests = 0;
    final client = WorkerInfoClient(
      mockApi((r) async {
        requests++;
        return http.Response(
          jsonEncode({
            'workers': [worker],
          }),
          200,
        );
      }),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: WorkerInfoPanel(client),
      ),
    );
    await t.pumpAndSettle();
    for (final label in [
      'Atlas',
      'busy',
      'Linux / arm64',
      'Uptime 1d 1h',
      'Disk · 3 GB / 12 GB',
      'RAM · 2 GB / 4 GB',
      'CPU 25%',
      '4 cores',
      'Load (1m) 0.42',
      'docker 27.1',
    ]) {
      expect(find.textContaining(label), findsOneWidget);
    }
    expect(
      t
          .widgetList<LinearProgressIndicator>(
            find.byType(LinearProgressIndicator),
          )
          .map((w) => w.value),
      [.25, .5],
    );
    await t.tap(find.byTooltip('Refresh'));
    await t.pumpAndSettle();
    expect(requests, 2);
  });

  for (final wide in [false, true]) {
    testWidgets('workspace opens preview panels wide = $wide', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = Size(wide ? 960 : 360, 800);
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'preview': true});
      await t.pumpWidget(
        Bots(
          await SharedPreferences.getInstance(),
          features: const Features(liveBrowser: true, opsPanel: true),
        ),
      );
      await t.pumpAndSettle();
      for (final title in ['Live Browser', 'Worker System Info']) {
        await t.tap(find.byTooltip(title));
        await t.pumpAndSettle();
        expect(find.byType(wide ? Dialog : BottomSheet), findsOneWidget);
        expect(find.text(title), findsOneWidget);
        expect(find.textContaining('Preview ·'), findsOneWidget);
        await t.tap(find.byType(CloseButton));
        await t.pumpAndSettle();
      }
    });
  }
}
