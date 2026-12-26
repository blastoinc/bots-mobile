import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/qr_login.dart';
import 'package:bots_mobile/shared_accounts.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const core = 'https://core.example';
const bots = 'https://bots.example';
const linkUri =
    'blasto://qr-login?v=1&core=https%3A%2F%2Fcore.example&mode=link&code=one-time';
const approveUri =
    'blasto://qr-login?v=1&core=https%3A%2F%2Fcore.example&mode=approve&challenge=c1';

http.Response reply(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedAccounts.instance = SharedAccounts();
    FlutterSecureStorage.setMockInitialValues({});
    SharedPreferences.setMockInitialValues({'url': bots, 'blasto_url': bots});
  });

  test('parses canonical v=1 link and approve codes', () {
    final link = QrLoginLink.parse(linkUri)!;
    expect(link.core, core);
    expect(link.code, 'one-time');
    expect(link.isLink, isTrue);
    final approve = QrLoginLink.parse(approveUri)!;
    expect(approve.challenge, 'c1');
    expect(approve.host, 'core.example');
    expect(QrLoginLink.parse('https://core.example'), isNull);
    expect(
      QrLoginLink.parse(
        'blasto://qr-login?v=2&core=https%3A%2F%2Fcore.example&mode=link&code=x',
      ),
      isNull,
    );
  });

  test('redeems a link code against the scanned Core URL', () async {
    final requests = <http.Request>[];
    final client = MockClient((r) async {
      requests.add(r);
      return switch ('${r.method} ${r.url.origin}${r.url.path}') {
        'POST $core/api/auth/qr/redeem' => reply({
          'id': '$core|alex',
          'blastoUrl': core,
          'email': 'alex@example.com',
          'displayName': 'Alex',
          'accessToken': 'qr-session',
        }),
        'GET $core/.well-known/openid-configuration' => reply({}, 404),
        'GET $bots/api/auth/status' => reply({'sso_enabled': false}),
        'GET $bots/api/state' =>
          r.headers['Authorization'] == 'Bearer qr-session'
              ? reply({})
              : reply({}, 401),
        _ => reply({}, 404),
      };
    });
    final api = await redeemQrLogin(QrLoginLink.parse(linkUri)!, client: client);
    expect(api.url, bots);
    expect(api.session, 'Bearer qr-session');
    final stored = await SharedAccounts.instance.load();
    expect(stored.activeAccountId, '$core|alex');
    expect(stored.active?.email, 'alex@example.com');
    expect(stored.active?.accessToken, 'Bearer qr-session');
    expect(
      jsonDecode(
        requests
            .firstWhere((r) => r.url.path == '/api/auth/qr/redeem')
            .body,
      ),
      {'code': 'one-time'},
    );
  });

  test('approves a challenge with the active account token', () async {
    late http.Request sent;
    final client = MockClient((r) async {
      sent = r;
      return reply({});
    });
    await approveQrLogin(
      QrLoginLink.parse(approveUri)!,
      token: 'access-1',
      client: client,
    );
    expect(sent.url.toString(), '$core/api/auth/qr/approve');
    expect(sent.headers['Authorization'], 'Bearer access-1');
    expect(jsonDecode(sent.body), {'challenge': 'c1'});
  });

  test('declares camera permission on iOS and Android', () {
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      contains('NSCameraUsageDescription'),
    );
    expect(
      File('ios/Runner/es.lproj/InfoPlist.strings').readAsStringSync(),
      contains('NSCameraUsageDescription'),
    );
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains('android.permission.CAMERA'),
    );
  });

  testWidgets('scans a QR code from the signed-out screen', (t) async {
    Api? connected;
    final client = MockClient((r) async {
      return switch ('${r.method} ${r.url.origin}${r.url.path}') {
        'POST $core/api/auth/qr/redeem' => reply({
          'access_token': 'qr-session',
          'email': 'alex@example.com',
        }),
        'GET $core/.well-known/openid-configuration' => reply({}, 404),
        'GET $bots/api/auth/status' => reply({'sso_enabled': false}),
        'GET $bots/api/state' =>
          r.headers['Authorization'] == 'Bearer qr-session'
              ? reply({})
              : reply({}, 401),
        _ => reply({}, 404),
      };
    });
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Setup(
          await SharedPreferences.getInstance(),
          (api, _) => connected = api,
          client: client,
          scanQr: (_) async => linkUri,
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Scan QR code'));
    await t.pumpAndSettle();
    expect(connected?.session, 'Bearer qr-session');
    expect(
      (await SharedAccounts.instance.load()).active?.accessToken,
      'Bearer qr-session',
    );
  });

  testWidgets('password fields advertise autofill hints', (t) async {
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Setup(
          await SharedPreferences.getInstance(),
          (_, _) {},
          client: MockClient((r) async {
            return switch ('${r.url.origin}${r.url.path}') {
              '$bots/api/auth/status' => reply({'sso_enabled': false}),
              '$core/.well-known/openid-configuration' => reply({}, 404),
              _ => reply({}, 404),
            };
          }),
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('More options'));
    await t.pumpAndSettle();
    await t.tap(find.text('Sign in with a password'));
    await t.pumpAndSettle();
    expect(find.byType(AutofillGroup), findsOneWidget);
    final fields = t.widgetList<TextField>(find.byType(TextField)).toList();
    expect(
      fields.any(
        (field) =>
            field.autofillHints?.contains(AutofillHints.username) == true &&
            field.autofillHints?.contains(AutofillHints.email) == true &&
            field.keyboardType == TextInputType.emailAddress,
      ),
      isTrue,
    );
    expect(
      fields.any(
        (field) => field.autofillHints?.contains(AutofillHints.password) == true,
      ),
      isTrue,
    );
  });

  testWidgets('approves another device from the account menu', (t) async {
    late http.Request sent;
    final client = MockClient((r) async {
      if (r.url.path == '/api/auth/qr/approve') {
        sent = r;
        return reply({});
      }
      if (r.url.path == '/api/state') {
        return reply({
          'bots': [],
          'conversations': [],
          'models': [],
        });
      }
      return reply({});
    });
    SharedPreferences.setMockInitialValues({'preview': false});
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1180, 820);
    addTearDown(t.view.reset);
    await SharedAccounts.instance.remember(
      const BlastoAccount(
        id: '$core|alex',
        blastoUrl: core,
        email: 'alex@example.com',
        displayName: 'Alex',
        accessToken: 'access-1',
        refreshToken: '',
        idToken: '',
        expiresAt: '',
        addedAt: '2026-12-26T11:00:00.000Z',
      ),
    );
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: Workspace(
          await SharedPreferences.getInstance(),
          Api(bots, 'Bearer access-1', client),
          (_, _) {},
          scanQr: (_) async => approveUri,
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.byTooltip('Account'));
    await t.pumpAndSettle();
    await t.tap(find.text('Scan QR to sign in another device'));
    await t.pumpAndSettle();
    expect(find.text('Allow sign-in on core.example?'), findsOneWidget);
    await t.tap(find.text('Allow'));
    await t.pumpAndSettle();
    expect(sent.url.toString(), '$core/api/auth/qr/approve');
    expect(sent.headers['Authorization'], 'Bearer access-1');
  });
}
