import 'dart:convert';

import 'package:bots_mobile/ai_keys.dart';
import 'package:bots_mobile/app_switcher.dart';
import 'package:bots_mobile/core_settings.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/theme.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:url_launcher/url_launcher.dart';

void main() {
  late List<List<Object?>> calls;
  late Json license;
  late bool core, allowed;
  late Map<String, Json> keys;
  setUp(() {
    calls = [];
    license = {'valid': true, 'plan': 'Team', 'status': 'active'};
    core = allowed = true;
    keys = {};
  });

  Json row(String id, String name, String? scheme) => {
    'id': id,
    'name': name,
    'icon_key': id,
    'web_url': 'https://$id.tenant.test',
    'uri_scheme': scheme,
    'sso_handoff': true,
  };

  Api connect() => Api(
    'https://bots.tenant.test',
    'Bearer test',
    MockClient((r) async {
      final path = r.url.path;
      Object body = {};
      if (path.endsWith('/license/status')) {
        body = license;
      } else if (path.endsWith('/app-switcher')) {
        body = {
          'api_version': '1',
          'switcher': {
            'current_app': 'bots',
            'revision': 1,
            'entitled_apps': [
              if (core) row('core', 'Blasto Core', null),
              row('bots', 'Blasto Bots', 'blasto-bots://'),
            ],
          },
        };
      } else if (path.contains('/ai/keys/')) {
        final key = path.split('/ai/keys/').last;
        if (r.method != 'GET') {
          calls.add([
            '${r.method} $key',
            if (r.body.isNotEmpty) jsonDecode(r.body),
          ]);
          if (!allowed) return http.Response('{}', 403);
          if (r.method == 'DELETE') keys.remove(key);
          if (r.method == 'PUT') {
            keys[key] = {
              'configured': true,
              'source': key.split('/').first,
              'hint': '****9f3a',
              'user_override': key.startsWith('user/'),
              'global_configured': key.startsWith('global/'),
            };
          }
        }
        body = keys[key] ?? {'configured': false, 'source': 'none'};
      }
      return http.Response(jsonEncode(body), 200);
    }),
  );

  Future<void> show(WidgetTester t, String language, Widget child) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 2400);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(language == 'es'),
        home: child,
      ),
    );
    await t.pumpAndSettle();
  }

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));

    testWidgets('Settings shows the license and opens Core in $language', (
      t,
    ) async {
      final opened = <Uri>[];
      final api = connect();
      final switcher = SwitcherController(api);
      addTearDown(switcher.dispose);
      await switcher.refresh();
      Widget page() => Scaffold(
        body: CoreSettings(
          api,
          switcher,
          key: UniqueKey(),
          userId: 'user-1',
          launch: (url, {required mode}) async {
            expect(mode, LaunchMode.inAppBrowserView);
            opened.add(url);
            return true;
          },
        ),
      );
      await show(t, language, page());
      expect(find.text('user-1'), findsOneWidget);
      expect(find.text('Team · ${l10n.licenseActive}'), findsOneWidget);
      await t.tap(find.text(l10n.machines));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.moreInCore));
      await t.pumpAndSettle();
      expect(opened, [
        Uri.parse('https://core.tenant.test/#machines'),
        Uri.parse('https://core.tenant.test'),
      ]);

      // Nothing to open when the workspace does not share its Core address.
      core = false;
      license = {'valid': true, 'mode': 'self_hosted'};
      await switcher.refresh();
      await show(t, language, page());
      expect(find.text(l10n.licenseSelfHosted), findsOneWidget);
      expect(find.byIcon(Icons.open_in_new), findsNothing);
      await t.tap(find.text(l10n.machines));
      expect(opened, hasLength(2));

      license = {'valid': false};
      await show(t, language, page());
      expect(find.text(l10n.licenseUnavailable), findsOneWidget);

      await t.tap(find.text(l10n.aiKeys));
      await t.pumpAndSettle();
      expect(find.byType(AiKeysPage), findsOneWidget);
    });

    testWidgets('AI provider keys save and clear in $language', (t) async {
      await show(t, language, AiKeysPage(connect()));
      expect(find.text(l10n.aiKeyScope), findsNothing);
      expect(
        find.text(l10n.aiNotConfigured),
        findsNWidgets(aiKeyProviders.length),
      );
      final input = find.byType(TextField).first;
      expect(t.widget<TextField>(input).obscureText, isTrue);
      await t.enterText(input, ' sk-test-9f3a ');
      await t.tap(find.text(l10n.save).first);
      await t.pumpAndSettle();
      expect(calls.single, [
        'PUT user/openai',
        {'api_key': 'sk-test-9f3a'},
      ]);
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      expect(
        find.text(l10n.detailPair(l10n.aiPersonalOverride, '****9f3a')),
        findsOneWidget,
      );
      expect(find.text(l10n.aiKeySaved), findsOneWidget);

      await t.tap(find.text(l10n.aiClearUser));
      await t.pumpAndSettle();
      expect(find.text(l10n.aiConfirmUser('OpenAI')), findsOneWidget);
      await t.tap(find.text(l10n.cancel));
      await t.pumpAndSettle();
      expect(calls, hasLength(1));
      await t.tap(find.text(l10n.aiClearUser));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, l10n.aiClearUser));
      await t.pumpAndSettle();
      expect(calls.last, ['DELETE user/openai']);
      expect(find.text(l10n.aiKeyCleared), findsOneWidget);
    });

    testWidgets('global keys need a confirmation in $language', (t) async {
      await show(t, language, AiKeysPage(connect(), managesGlobalKeys: true));
      await t.tap(find.text(l10n.aiPersonalKeys));
      await t.pumpAndSettle();
      await t.tap(find.text(l10n.aiGlobalKeys).last);
      await t.pumpAndSettle();
      expect(find.text(l10n.aiGlobalHelp), findsOneWidget);
      await t.enterText(find.byType(TextField).first, 'sk-test-9f3a');
      await t.tap(find.text(l10n.save).first);
      await t.pumpAndSettle();
      expect(calls, isEmpty);
      expect(find.text(l10n.aiConfirmSet('OpenAI')), findsOneWidget);
      allowed = false;
      await t.tap(find.text(l10n.aiSetGlobal));
      await t.pumpAndSettle();
      expect(calls.single, [
        'PUT global/openai',
        {'api_key': 'sk-test-9f3a'},
      ]);
      expect(find.text(l10n.aiKeyDenied), findsOneWidget);
    });
  }
}
