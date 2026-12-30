import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/app_switcher.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/switcher_bar.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:url_launcher/url_launcher.dart';

Json row(String id, String name) => {
  'id': id,
  'name': name,
  'icon_key': id,
  'web_url': 'https://$id.tenant.test',
  'uri_scheme': id == 'core' ? null : 'blasto-$id://',
  'sso_handoff': true,
};

List<Json> rows() => [
  row('core', 'Blasto Core'),
  row('vibe', 'Blasto Vibe'),
  row('bots', 'Blasto Bots'),
];

Json payload({int revision = 4, List<Json>? apps}) => {
  'api_version': '1',
  'switcher': {
    'current_app': 'bots',
    'revision': revision,
    'entitled_apps': apps ?? rows(),
  },
};

http.Response success([List<Json>? apps]) =>
    http.Response(jsonEncode(payload(apps: apps)), 200);

Api server(MockClientHandler handler) =>
    Api('https://bots.tenant.test', 'Bearer sample', MockClient(handler));

void main() {
  test('accepts only configured origins and explicitly local HTTP', () {
    for (final bad in [
      null,
      '',
      'http://tenant.test',
      'https://',
      'https://user@host',
      'https://host/path',
      'https://host?a',
      'https://host#fragment',
      'https://host:0',
      'https://host:65536',
      'https://a..b',
      'https://example.com',
      'https://a.example',
      'https://placeholder.test',
      'https://your-domain.test',
      'https://0.0.0.0',
      'https://[::]',
      'https://256.1.2.3',
      'https://a.1',
      'http://localhost.evil.test',
    ]) {
      expect(switcherOrigin(bad, local: true), isNull, reason: '$bad');
    }
    for (final host in ['localhost', '127.0.0.1']) {
      final url = 'http://$host:8080/';
      expect(switcherOrigin(url, local: false), isNull);
      expect(switcherOrigin(url, local: true), Uri.parse(url));
    }
    expect(switcherOrigin('https://[::1]:8443')?.port, 8443);
  });

  test('v1 keeps server order and omits malformed or duplicate entries', () {
    expect(SwitcherPayload.parse(payload(revision: -1)), isNull);
    expect(SwitcherPayload.parse(payload()..['api_version'] = '2'), isNull);
    final ordered = rows();
    final parsed = SwitcherPayload.parse(
      payload(
        apps: [
          ordered.last,
          ordered.first,
          ordered.first,
          {...ordered[1], 'uri_scheme': 'other://'},
          {...ordered[1], 'web_url': 'https://vibe.invalid'},
          {...ordered[1], 'icon_key': 'admin'},
        ],
      ),
    )!;
    expect(parsed.apps.map((app) => app.id), ['bots', 'core']);
    expect(parsed.revision, 4);
    final admin = {...row('admin', 'Blasto Admin'), 'uri_scheme': null};
    expect(SwitcherPayload.parse(payload(apps: [admin]))!.apps, isEmpty);
  });

  test(
    'authenticated fallback, resume throttle and revision changes',
    () async {
      final paths = <String>[];
      final headers = <String?>[];
      final changed = Completer<void>();
      final controller = SwitcherController(
        server((request) async {
          paths.add(request.url.path);
          headers.add(request.headers['authorization']);
          if (request.url.path.endsWith('unread')) {
            return http.Response(
              '{}',
              200,
              headers: {'X-Blasto-Switcher-Revision': '5'},
            );
          }
          if (request.url.path.endsWith('app-switcher')) {
            return http.Response('', 404);
          }
          return paths.length == 2 ? success() : success([rows().last]);
        }),
      );
      addTearDown(controller.dispose);
      await controller.refresh();
      await controller.refresh(resumed: true);
      expect(paths, ['/api/app-switcher', '/api/entitlements']);
      expect(controller.apps, hasLength(3));
      controller.addListener(() {
        if (controller.apps.length == 1) {
          changed.complete();
        }
      });
      await controller.checkRevision();
      await changed.future.timeout(
        const Duration(seconds: 2),
        onTimeout: () =>
            fail('Expected one app after revision 5. Requests: $paths'),
      );
      expect(headers, everyElement('Bearer sample'));
      expect(paths, [
        '/api/app-switcher',
        '/api/entitlements',
        '/api/state/unread',
        '/api/app-switcher',
        '/api/entitlements',
      ]);
    },
  );

  test(
    'cache is session scoped and only a refused switcher read clears it',
    () async {
      final pending = Completer<http.Response>();
      var status = 200;
      final api = server((request) async {
        if (request.url.path.endsWith('state')) {
          return http.Response('{"code":"LICENSE_SUSPENDED"}', 402);
        }
        if (status == 0) {
          return pending.future;
        }
        if (status == -1) {
          throw http.ClientException('offline');
        }
        return status == 200 ? success() : http.Response('', status);
      });
      final controller = SwitcherController(api);
      await controller.refresh();
      final cached = controller.apps;
      for (status in [-1, 503]) {
        await controller.refresh();
        expect(controller.apps, same(cached));
      }
      expect(SwitcherController(null).apps, isEmpty);
      status = 0;
      final read = controller.refresh();
      await expectLater(api.call('state'), throwsA(isA<ApiException>()));
      expect(controller.apps, same(cached));
      pending.complete(success());
      await read;
      expect(controller.apps, hasLength(3));
      status = 402;
      await controller.refresh();
      expect(controller.apps, isEmpty);
      expect(await controller.open(cached[1]), isFalse);
      status = 503;
      await controller.refresh();
      expect(controller.apps, isEmpty);
    },
  );

  test('logout cancels an outstanding native probe and web fallback', () async {
    final api = server((_) async => success());
    final controller = SwitcherController(api);
    await controller.refresh();
    final pending = Completer<bool>();
    var launches = 0;
    final result = controller.open(
      controller.apps[1],
      probe: (_) => pending.future,
      launch: (_, {required mode}) async {
        launches++;
        return true;
      },
    );
    api.onSessionEnd!();
    expect(controller.apps, isEmpty);
    pending.complete(true);
    expect(await result, isFalse);
    expect(launches, 0);
    await controller.refresh();
    expect(controller.apps, isEmpty);
  });

  test('native probe, credential-free launch and browser fallbacks', () async {
    final controller = SwitcherController(server((_) async => success()));
    await controller.refresh();
    for (final scenario in [
      'installed',
      'missing',
      'probe',
      'failed',
      'throw',
      'core',
    ]) {
      final probes = <Uri>[];
      final launches = <(String, LaunchMode)>[];
      final target = controller.apps[scenario == 'core' ? 0 : 1];
      final opened = await controller.open(
        target,
        probe: (uri) async {
          probes.add(uri);
          if (scenario == 'probe') {
            throw StateError('probe');
          }
          return scenario != 'missing';
        },
        launch: (uri, {required mode}) async {
          launches.add((uri.toString(), mode));
          if (mode == LaunchMode.inAppBrowserView) {
            return true;
          }
          if (scenario == 'throw') {
            throw StateError('launch');
          }
          return scenario == 'installed';
        },
      );
      expect(opened, isTrue);
      expect(probes, [if (scenario != 'core') Uri.parse('blasto-vibe://open')]);
      expect(launches, [
        if (['installed', 'failed', 'throw'].contains(scenario))
          ('blasto-vibe://open', LaunchMode.externalApplication),
        if (scenario != 'installed')
          (target.web.toString(), LaunchMode.inAppBrowserView),
      ]);
    }
  });

  for (final lang in ['en', 'es']) {
    testWidgets('static mark, accessible sheet and revocation in $lang', (
      t,
    ) async {
      final catalog =
          jsonDecode(File('lib/l10n/app_$lang.arb').readAsStringSync()) as Json;
      expect(
        catalog.keys.where((key) => key.startsWith('switcher_')),
        hasLength(12),
      );
      var response = success([rows().last]);
      final controller = SwitcherController(server((_) async => response));
      await controller.refresh();
      await t.pumpWidget(
        MaterialApp(
          theme: ThemeData.dark(),
          locale: Locale(lang),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Scaffold(appBar: AppBar(title: SwitcherMark(controller))),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byIcon(Icons.expand_more), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      await t.tap(find.text('Blasto Bots'), warnIfMissed: false);
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(
        t.widgetList<DecoratedBox>(find.byType(DecoratedBox)).any((box) {
          final decoration = box.decoration;
          return decoration is BoxDecoration &&
              decoration.border ==
                  Border.all(
                    color: const Color(0xFFA5A298).withValues(alpha: 0.70),
                  );
        }),
        isTrue,
      );
      response = success();
      await controller.refresh();
      await t.pumpAndSettle();
      expect(
        t.getSize(find.byType(TextButton)).height,
        greaterThanOrEqualTo(48),
      );
      await t.tap(find.byIcon(Icons.expand_more));
      await t.pumpAndSettle();
      expect(
        find.text(catalog['switcher_sheet_title'] as String),
        findsOneWidget,
      );
      expect(find.byIcon(Icons.check), findsOneWidget);
      expect(find.text('Blasto Admin'), findsNothing);
      expect(
        t.getTopLeft(find.text('Blasto Core')).dy,
        lessThan(t.getTopLeft(find.text('Blasto Vibe')).dy),
      );
      expect(
        find.byWidgetPredicate(
          (widget) =>
              widget is Semantics &&
              widget.properties.selected == true &&
              widget.properties.hint == catalog['switcher_current_badge'],
        ),
        findsOneWidget,
      );
      await t.tap(find.byIcon(Icons.check));
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      await t.tap(find.byIcon(Icons.expand_more));
      await t.pumpAndSettle();
      response = http.Response('{"code":"LICENSE_SUSPENDED"}', 402);
      await controller.refresh();
      await t.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byIcon(Icons.expand_more), findsNothing);
    });
  }
}
