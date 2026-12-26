import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/main.dart' show ServerSettings;
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/setup_email.dart';
import 'package:bots_mobile/setup_email_panel.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final requests = <http.Request>[];
  final api = Api(
    'https://bots.example',
    'Bearer sample',
    MockClient((r) async {
      requests.add(r);
      final body = switch (r.url.path) {
        '/api/setup/walkthrough' => {
          'steps': [
            {'id': 'server', 'status': 'complete'},
          ],
        },
        '/api/notifications/email/preferences' => {
          'preferences': {
            'mentions': false,
            'security': false,
            'passwordReset': false,
          },
        },
        '/api/email/status' => {
          'configured': true,
          'enabled': false,
          'from': 'team@example.com',
        },
        _ => {'ok': true},
      };
      return http.Response(jsonEncode(body), 200);
    }),
  );
  setUp(() {
    requests.clear();
    SharedPreferences.setMockInitialValues({});
  });

  for (final language in ['en', 'es']) {
    testWidgets('email settings expand only when requested ($language)', (t) async {
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          supportedLocales: AppLocalizations.supportedLocales,
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: const Scaffold(body: ServerSettings(null)),
        ),
      );
      final l10n = AppLocalizations.of(t.element(find.byType(ServerSettings)))!;
      expect(find.text(l10n.guidedSetup), findsOneWidget);
      expect(find.text(l10n.verifyEmail), findsNothing);
      expect(find.text(l10n.emailPreferences), findsNothing);
      await t.tap(find.text(l10n.email));
      await t.pumpAndSettle();
      expect(find.text(l10n.verifyEmail), findsOneWidget);
      expect(find.text(l10n.emailPreferences), findsOneWidget);
    });
  }

  test(
    'partial walkthrough preserves six steps and serializes status',
    () async {
      final guide = await api.walkthrough();
      expect(guide.steps, hasLength(6));
      expect(guide.steps.first.toJson()['status'], 'complete');
      expect(guide.steps[1].status, StepStatus.pending);
      expect(guide.steps.last.status, StepStatus.optional);
      await api.setDismissed(true);
      expect(requests.last.url.path, '/api/setup/walkthrough/progress');
      expect(jsonDecode(requests.last.body), {'dismissed': true});
    },
  );

  test(
    'account requests send only the fields for the selected action',
    () async {
      await api.forgotPassword('me@example.com');
      await api.resetPassword('abc', ' new password ');
      await api.requestVerification('me@example.com');
      await api.confirmVerification('xyz');
      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'POST /api/auth/forgot-password',
        'POST /api/auth/reset-password',
        'POST /api/auth/verify-email/request',
        'POST /api/auth/verify-email/confirm',
      ]);
      expect(requests.map((r) => jsonDecode(r.body)), [
        {'email': 'me@example.com'},
        {'token': 'abc', 'newPassword': ' new password '},
        {'email': 'me@example.com'},
        {'token': 'xyz'},
      ]);
    },
  );

  test('admin status separates configuration from sending', () async {
    final status = await api.emailStatus();
    expect(status.configured, isTrue);
    expect(status.enabled, isFalse);
    expect(status.from, 'team@example.com');
    await api.sendTestEmail('me@example.com');
    expect(requests.last.url.path, '/api/email/test');
    expect(jsonDecode(requests.last.body), {'to': 'me@example.com'});
    expect(
      requests.every((r) => r.headers['Authorization'] == 'Bearer sample'),
      isTrue,
    );
  });

  testWidgets('only optional email categories can be changed', (t) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SetupEmailPanel(AccountPanel.preferences, api),
      ),
    );
    await t.pumpAndSettle();
    expect(find.text('Always enabled'), findsNWidgets(2));
    for (final tile
        in t
            .widgetList<SwitchListTile>(find.byType(SwitchListTile))
            .where((tile) => tile.value)) {
      expect(tile.onChanged, isNull);
    }
    await t.tap(find.text('Mentions'));
    await t.pumpAndSettle();
    await t.tap(find.text('Save preferences'));
    await t.pumpAndSettle();
    expect(requests.last.method, 'PUT');
    expect(jsonDecode(requests.last.body), {
      'security': true,
      'passwordReset': true,
      'mentions': true,
    });
    expect(find.text('Preferences saved.'), findsOneWidget);
  });

  testWidgets('older servers keep a readable checklist without writes', (
    t,
  ) async {
    final older = Api(
      'https://bots.example',
      '',
      MockClient((r) async => http.Response('', 404)),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SetupEmailPanel(AccountPanel.setup, older),
      ),
    );
    await t.pumpAndSettle();
    expect(find.textContaining('unavailable on this server'), findsOneWidget);
    expect(find.text('Connect Blasto Bots'), findsOneWidget);
    expect(find.text('Dismiss walkthrough'), findsNothing);
    expect(find.text('Send test email'), findsNothing);
  });

  test('pairing acknowledgment posts bots-mobile once', () async {
    await api.acknowledgeMobilePairing();
    expect(requests, hasLength(1));
    expect(requests.single.method, 'POST');
    expect(requests.single.url.path, '/api/setup/walkthrough/progress');
    expect(jsonDecode(requests.single.body), {'client': 'bots-mobile'});
    await api.acknowledgeMobilePairing();
    expect(requests, hasLength(1));
    final again = Api(
      'https://bots.example',
      'Bearer sample',
      MockClient((r) async {
        requests.add(r);
        return http.Response('{"ok":true}', 200);
      }),
    );
    await again.acknowledgeMobilePairing();
    expect(requests, hasLength(1));
  });

  test('pairing acknowledgment ignores 404 and network errors', () async {
    final missing = Api(
      'https://old.example',
      'Bearer sample',
      MockClient((r) async {
        requests.add(r);
        return http.Response('', 404);
      }),
    );
    await missing.acknowledgeMobilePairing();
    expect(requests.single.url.path, '/api/setup/walkthrough/progress');
    requests.clear();
    final offline = Api(
      'https://offline.example',
      'Bearer sample',
      MockClient((_) => throw http.ClientException('offline')),
    );
    await offline.acknowledgeMobilePairing();
    expect(requests, isEmpty);
    final retry = Api(
      'https://old.example',
      'Bearer sample',
      MockClient((r) async {
        requests.add(r);
        return http.Response('{"ok":true}', 200);
      }),
    );
    await retry.acknowledgeMobilePairing();
    expect(jsonDecode(requests.single.body), {'client': 'bots-mobile'});
  });

  test('pairing acknowledgment skips unsigned sessions', () async {
    final unsigned = Api(
      'https://bots.example',
      '',
      MockClient((r) async {
        requests.add(r);
        return http.Response('{"ok":true}', 200);
      }),
    );
    await unsigned.acknowledgeMobilePairing();
    expect(requests, isEmpty);
  });

  testWidgets('forgot password advances to reset with empty secret fields', (
    t,
  ) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SetupEmailPanel(AccountPanel.forgot, api),
      ),
    );
    await t.enterText(find.byType(TextField), 'me@example.com');
    await t.tap(find.text('Send reset email'));
    await t.pumpAndSettle();
    expect(find.text('Reset token'), findsOneWidget);
    for (final field in t.widgetList<TextField>(find.byType(TextField))) {
      expect(field.obscureText, isTrue);
      expect(field.controller!.text, isEmpty);
    }
  });
}
