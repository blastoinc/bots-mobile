import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/core_sso.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/saved_chats.dart';
import 'package:bots_mobile/shared_accounts.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const bots = 'https://bots.example';
const issuer = 'https://core.example';
const configuration = {
  'issuer': issuer,
  'authorization_endpoint': '$issuer/authorize',
  'token_endpoint': '$issuer/token',
  'userinfo_endpoint': '$issuer/userinfo',
  'jwks_uri': '$issuer/.well-known/jwks.json',
  'end_session_endpoint': '$issuer/logout',
  'code_challenge_methods_supported': ['S256'],
};

http.Response reply(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

String part(Object value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

/// Blasto Bots and Blasto Core in one mock client.
class Stack {
  final requests = <http.Request>[];
  Object status = {'sso_enabled': true, 'sso_login_url': '/api/auth/sso/login'};
  Json config = {...configuration};
  Json claims = {};
  String? tokenError;
  int signOutStatus = 302, stateStatus = 200, issued = 0;

  late final client = MockClient((r) async {
    requests.add(r);
    return switch ('${r.url.origin}${r.url.path}') {
      '$bots/api/auth/status' => reply(status),
      '$bots/api/auth/sso/login' => http.Response(
        '',
        302,
        headers: {'location': '$issuer/authorize?client_id=bots'},
      ),
      '$issuer/.well-known/openid-configuration' => reply(config),
      '$issuer/token' => token(),
      '$issuer/logout' => http.Response('', signOutStatus),
      '$bots/api/state' =>
        r.headers.containsKey('Authorization')
            ? reply({}, stateStatus)
            : reply({}, 401),
      '$bots/api/login' => reply({'token': 'password-session'}),
      _ => reply({}, 404),
    };
  });

  http.Response token() {
    if (tokenError != null) return reply({'error': tokenError}, 400);
    issued++;
    final body = {
      'iss': issuer,
      'aud': coreClientId,
      'azp': coreClientId,
      'sub': 'user',
      'exp': DateTime.now().millisecondsSinceEpoch ~/ 1000 + 300,
      ...claims,
    };
    return reply({
      'access_token': 'access-$issued',
      'id_token': '${part({'alg': 'RS256'})}.${part(body)}.signature',
      'refresh_token': 'refresh-$issued',
      'token_type': 'Bearer',
      'expires_in': 300,
    });
  }

  Iterable<http.Request> to(String url) =>
      requests.where((r) => '${r.url.origin}${r.url.path}' == url);

  Future<CoreSession> signIn() async {
    final attempt = await CoreSignIn.start(bots, client);
    claims = {'nonce': attempt.nonce};
    return attempt.finish(answer(attempt), client);
  }
}

Uri answer(CoreSignIn attempt, [Map<String, String>? query]) =>
    Uri.parse(coreRedirectUri).replace(
      queryParameters: query ?? {'code': 'one-time', 'state': attempt.state},
    );

Matcher failure(CoreFailure reason) =>
    throwsA(isA<CoreSsoException>().having((e) => e.reason, 'reason', reason));
final failed = failure(CoreFailure.failed);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Map<String, String> vault;
  late Stack stack;
  setUp(() {
    vault = {};
    stack = Stack();
    FlutterSecureStorage.setMockInitialValues(vault);
    SharedPreferences.setMockInitialValues({'url': bots});
  });

  group('discovery', () {
    test('finds Core through the server', () async {
      expect(await coreEnabled(bots, stack.client), isTrue);
      final provider = await discoverCore(bots, stack.client);
      expect(provider.issuer, issuer);
      expect('${provider.tokenEndpoint}', '$issuer/token');
      expect(stack.requests.every((r) => !r.followRedirects), isTrue);
    });

    test('is off for older servers and servers without Core', () async {
      stack.status = {'sso_enabled': false, 'sso_login_url': null};
      expect(await coreEnabled(bots, stack.client), isFalse);
      for (final code in [401, 404, 500]) {
        final old = MockClient((_) async => http.Response('<html>', code));
        expect(await coreEnabled(bots, old), isFalse);
      }
      final offline = MockClient((_) => throw http.ClientException('offline'));
      expect(await coreEnabled(bots, offline), isFalse);
      final session = MockClient(
        (r) async => r.url.path == '/api/auth/session'
            ? reply({
                'sso_enabled': true,
                'sso_login_url': '/api/auth/sso/login',
              })
            : reply({}, 401),
      );
      expect(await coreEnabled(bots, session), isTrue);
    });

    test('requires HTTPS, the same issuer and S256', () async {
      await expectLater(
        CoreProvider.discover('http://core.example', stack.client),
        failed,
      );
      expect(stack.requests, isEmpty);
      for (final change in <Json>[
        {'issuer': 'https://other.example'},
        {'issuer': null},
        {'authorization_endpoint': 'http://core.example/authorize'},
        {'token_endpoint': 'https://other.example/token'},
        {'token_endpoint': null},
        {
          'code_challenge_methods_supported': ['plain'],
        },
      ]) {
        stack.config = {...configuration, ...change};
        await expectLater(
          CoreProvider.discover(issuer, stack.client),
          failed,
          reason: '$change',
        );
      }
    });
  });

  group('authorization', () {
    test('SHA-256 and the S256 challenge match published vectors', () {
      String hex(String text) =>
          sha256(ascii.encode(text))
              .map((b) => b.toRadixString(16).padLeft(2, '0'))
              .join();
      expect(
        hex(''),
        'e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855',
      );
      expect(
        hex('abc'),
        'ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad',
      );
      // Two blocks.
      expect(
        hex('abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq'),
        '248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1',
      );
      // RFC 7636, appendix B.
      expect(
        codeChallenge('dBjftJeZ4CVP-mB92K27uhbUJU1p1r_wW1gFWFOEjXk'),
        'E9Melhoa2OwvFrEMTJguCHaoeK1t8URWbuGJSstw-cM',
      );
    });

    test('URL has fresh PKCE, state and nonce values', () async {
      final attempt = await CoreSignIn.start(bots, stack.client);
      final other = CoreSignIn(bots, attempt.provider);
      final url = attempt.authorizationUrl;
      expect('${url.origin}${url.path}', '$issuer/authorize');
      expect(url.queryParameters, {
        'client_id': 'bots-mobile',
        'redirect_uri': 'blasto-bots://auth/callback',
        'response_type': 'code',
        'scope': 'openid profile email',
        'state': attempt.state,
        'nonce': attempt.nonce,
        'code_challenge': codeChallenge(attempt.verifier),
        'code_challenge_method': 'S256',
      });
      for (final value in [attempt.state, attempt.nonce, attempt.verifier]) {
        expect(value, matches(r'^[\w-]{43}$'));
      }
      expect({
        attempt.state,
        attempt.nonce,
        attempt.verifier,
        other.state,
      }, hasLength(4));
    });
  });

  test('callbacks need the right address, state and code', () async {
    final attempt = await CoreSignIn.start(bots, stack.client);
    final state = attempt.state;
    expect(attempt.codeFrom(answer(attempt)), 'one-time');
    for (final link in [
      'blasto-bots://auth/callback',
      'blasto-bots://auth/callback?code=one-time',
      'blasto-bots://auth/callback?code=one-time&state=other',
      'blasto-bots://auth/callback?code=one-time&state=$state&state=$state',
      'blasto-bots://auth/callback?code=a&code=b&state=$state',
      'blasto-bots://auth/callback?code=&state=$state',
      'blasto-bots://auth/callback?error=server_error&state=$state',
      'blasto-bots://auth/callback?error=access_denied&state=other',
      'blasto-bots://auth/other?code=one-time&state=$state',
      'blasto-vibe://auth/callback?code=one-time&state=$state',
      'https://auth/callback?code=one-time&state=$state',
    ]) {
      expect(() => attempt.codeFrom(Uri.parse(link)), failed, reason: link);
    }
    expect(
      () => attempt.codeFrom(
        answer(attempt, {'error': 'access_denied', 'state': state}),
      ),
      failure(CoreFailure.denied),
    );
    // A link from elsewhere does not cancel the attempt.
    await expectLater(
      attempt.finish(answer(attempt, {'code': 'x', 'state': 'y'})),
      failed,
    );
    expect((await CoreSignIn.pending())?.verifier, attempt.verifier);
  });

  group('tokens', () {
    test('a restarted app exchanges the code once', () async {
      final started = await CoreSignIn.start(bots, stack.client);
      stack.claims = {'nonce': started.nonce};
      final attempt = (await CoreSignIn.pending())!;
      final session = await attempt.finish(answer(attempt), stack.client);
      expect(stack.to('$issuer/token').single.bodyFields, {
        'client_id': 'bots-mobile',
        'grant_type': 'authorization_code',
        'code': 'one-time',
        'redirect_uri': 'blasto-bots://auth/callback',
        'code_verifier': started.verifier,
      });
      expect(session.accessToken, 'access-1');
      expect(session.refreshToken, 'refresh-1');
      expect(session.idToken, isNotEmpty);
      expect(session.expires.isAfter(DateTime.now()), isTrue);
      expect(await session.authorization(), 'Bearer access-1');
      expect(await CoreSignIn.pending(), isNull);
    });

    test('a refused code or an unexpected ID token fails', () async {
      stack.tokenError = 'invalid_grant';
      await expectLater(stack.signIn(), failed);
      stack.tokenError = null;
      for (final claims in <Json>[
        {'nonce': 'other'},
        {'iss': 'https://other.example'},
        {'aud': 'bots'},
        {'azp': 'bots'},
        {'sub': ''},
        {'exp': 1},
      ]) {
        final attempt = await CoreSignIn.start(bots, stack.client);
        stack.claims = {'nonce': attempt.nonce, ...claims};
        await expectLater(
          attempt.finish(answer(attempt), stack.client),
          failed,
          reason: '$claims',
        );
      }
    });

    test('concurrent requests share one renewal, which is saved', () async {
      final session = await stack.signIn();
      session.expires = DateTime.now();
      final api = Api(bots, '', stack.client)..core = session;
      await Future.wait([api.call('state'), api.call('state')]);
      expect(stack.to('$issuer/token'), hasLength(2));
      expect(stack.to('$issuer/token').last.bodyFields, {
        'client_id': 'bots-mobile',
        'grant_type': 'refresh_token',
        'refresh_token': 'refresh-1',
      });
      for (final request in stack.to('$bots/api/state')) {
        expect(request.headers['Authorization'], 'Bearer access-2');
      }
      final restored = Api.restore(bots, vault[bots]!, stack.client);
      expect(restored.core?.refreshToken, 'refresh-2');
      await restored.call('state');
      expect(restored.session, 'Bearer access-2');
    });

    test('an outage keeps the session and a refusal ends it', () async {
      final session = await stack.signIn();
      await session.save();
      var ended = 0;
      session.onEnded = () => ended++;
      final api = Api(bots, '', stack.client)..core = session;
      stack
        ..stateStatus = 401
        ..tokenError = 'temporarily_unavailable';
      await expectLater(api.call('state'), throwsA(isA<ApiException>()));
      expect(ended, 0);
      expect(vault, contains(bots));
      stack.tokenError = 'invalid_grant';
      await expectLater(api.call('state'), throwsA(isA<ApiException>()));
      await session.check();
      expect(ended, 1);
      expect(vault, isNot(contains(bots)));
    });
  });

  test('sign-out ends the Core session with the ID token', () async {
    final session = await stack.signIn();
    final url = session.logoutUrl!;
    expect('${url.origin}${url.path}', '$issuer/logout');
    expect(url.queryParameters, {
      'client_id': 'bots-mobile',
      'id_token_hint': session.idToken,
    });
    expect(await session.signOut(), isTrue);
    final request = stack.to('$issuer/logout').single;
    expect(request.method, 'POST');
    expect(request.bodyFields['id_token_hint'], session.idToken);
    // A late renewal must not bring the session back.
    await session.save();
    expect(vault, isNot(contains(bots)));

    stack.signOutStatus = 500;
    expect(await (await stack.signIn()).signOut(), isFalse);
    stack.config = {...configuration}..remove('end_session_endpoint');
    final local = await stack.signIn();
    expect(local.logoutUrl, isNull);
    expect(await local.signOut(), isFalse);
  });

  test('saved password and token sessions still restore', () async {
    for (final saved in ['Bearer key', 'blasto_bots=cookie', '{}', '7']) {
      final api = Api.restore(bots, saved, stack.client);
      expect(api.core, isNull);
      expect(api.session, saved);
    }
    await Api.restore(bots, 'Bearer key', stack.client).call('state');
    expect(stack.requests.single.headers['Authorization'], 'Bearer key');
  });

  test('callback links reach the app and other links do not', () async {
    final callbacks = CoreCallbacks();
    addTearDown(callbacks.dispose);
    Future<bool> push(String link) => callbacks.didPushRouteInformation(
      RouteInformation(uri: Uri.parse(link)),
    );
    expect(await push('/settings'), isFalse);
    expect(await push('blasto-bots://bot/1'), isTrue);
    expect(callbacks.value, isNull);
    expect(await push('$coreRedirectUri?code=a&state=b'), isTrue);
    expect(callbacks.take()?.queryParameters, {'code': 'a', 'state': 'b'});
    expect(callbacks.take(), isNull);
  });

  test('iOS and Android register the callback scheme', () {
    expect(
      File('ios/Runner/Info.plist').readAsStringSync(),
      matches(
        RegExp(
          r'<key>CFBundleURLSchemes</key>\s*<array>\s*'
          r'<string>blasto-bots</string>',
        ),
      ),
    );
    expect(
      File('android/app/src/main/AndroidManifest.xml').readAsStringSync(),
      contains(
        '<data android:scheme="blasto-bots" android:host="auth" '
        'android:pathPrefix="/callback"/>',
      ),
    );
  });

  group('sign-in screen', () {
    late CoreCallbacks callbacks;
    late List<Uri> opened;
    Api? connected;

    Future<void> tap(WidgetTester t, Finder target) async {
      await t.ensureVisible(target);
      await t.tap(target);
      await t.pumpAndSettle();
    }

    Future<void> connect(WidgetTester t, [String language = 'en']) async {
      callbacks = CoreCallbacks();
      addTearDown(callbacks.dispose);
      opened = [];
      connected = null;
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Setup(
            await SharedPreferences.getInstance(),
            (api, _) => connected = api,
            callbacks: callbacks,
            client: stack.client,
            open: (url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
    }

    Future<void> passwordPath(WidgetTester t) async {
      await tap(t, find.text('More options'));
      await tap(t, find.text('Sign in with a password'));
    }

    for (final (language, label) in [
      ('en', 'Sign in with Blasto Core'),
      ('es', 'Iniciar sesión con Blasto Core'),
    ]) {
      testWidgets('signs in through the browser in $language', (t) async {
        await connect(t, language);
        await tap(t, find.text(label));
        expect(opened.single.host, 'core.example');
        final query = opened.single.queryParameters;
        stack.claims = {'nonce': query['nonce']};
        callbacks.value = Uri.parse(
          '$coreRedirectUri?code=one-time&state=${query['state']}',
        );
        await t.pumpAndSettle();
        expect(connected?.core?.accessToken, 'access-1');
        expect(vault[bots], contains('refresh-1'));
      });
    }

    testWidgets('reports a denied sign-in and keeps the password form', (
      t,
    ) async {
      await connect(t);
      await tap(t, find.text('Sign in with Blasto Core'));
      final state = opened.single.queryParameters['state'];
      callbacks.value = Uri.parse(
        '$coreRedirectUri?error=access_denied&state=$state',
      );
      await t.pumpAndSettle();
      expect(connected, isNull);
      expect(find.textContaining('did not allow'), findsOneWidget);
      expect(find.widgetWithText(TextField, 'Password'), findsOneWidget);
    });

    for (final enabled in [true, false]) {
      testWidgets('password sign-in works with Core $enabled', (t) async {
        stack.status = {
          'sso_enabled': enabled,
          'sso_login_url': enabled ? '/api/auth/sso/login' : null,
        };
        await connect(t);
        expect(find.text('Sign in with Blasto Core'), findsOneWidget);
        await passwordPath(t);
        expect(
          find.text('Sign in with Blasto Core'),
          enabled ? findsOneWidget : findsNothing,
        );
        await t.enterText(find.widgetWithText(TextField, 'Username'), 'alex');
        await t.enterText(find.widgetWithText(TextField, 'Password'), 'pass');
        await tap(t, find.widgetWithText(FilledButton, 'Sign in'));
        expect(jsonDecode(stack.to('$bots/api/login').single.body), {
          'username': 'alex',
          'password': 'pass',
        });
        expect(connected?.core, isNull);
        expect(vault[bots], 'Bearer password-session');
        expect(stack.to('$issuer/token'), isEmpty);
      });
    }

    testWidgets('password sign-in can finish a passkey challenge', (t) async {
      final opened = <Uri>[];
      Api? connected;
      SharedPreferences.setMockInitialValues({'url': bots});
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: Setup(
            await SharedPreferences.getInstance(),
            (api, _) => connected = api,
            client: MockClient((r) async {
              if (r.url.path == '/api/auth/status') {
                return reply({'sso_enabled': false});
              }
              if (r.url.path == '/api/login') {
                return reply({
                  'challenge': 'c1',
                  'methods': ['passkey'],
                });
              }
              if (r.url.path == '/api/state') {
                return r.headers['Authorization'] == 'Bearer key-session'
                    ? reply({})
                    : reply({}, 401);
              }
              return reply({}, 404);
            }),
            open: (url) async {
              opened.add(url);
              return true;
            },
          ),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text('More options'));
      await t.pumpAndSettle();
      await t.tap(find.text('Sign in with a password'));
      await t.pumpAndSettle();
      await t.enterText(find.widgetWithText(TextField, 'Username'), 'alex');
      await t.enterText(find.widgetWithText(TextField, 'Password'), 'pass');
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await t.pumpAndSettle();
      expect(find.text('Security key / Passkey (passkey)'), findsOneWidget);
      expect(find.text('Use API token'), findsNothing);
      await t.tap(find.text('Security key / Passkey (passkey)'));
      await t.pumpAndSettle();
      expect(opened.single.path, '/auth/passkey');
      expect(opened.single.queryParameters['challenge'], 'c1');
      await t.enterText(
        find.widgetWithText(TextField, 'Security key code'),
        'key-session',
      );
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, 'Sign in'));
      await t.pumpAndSettle();
      expect(connected?.session, 'Bearer key-session');
    });
  });

  testWidgets('returns to sign-in when another app signed out', (t) async {
    final session = await stack.signIn();
    await session.save();
    session.expires = DateTime.now();
    stack.tokenError = 'invalid_grant';
    await t.pumpWidget(
      Bots(
        await SharedPreferences.getInstance(),
        initial: Api(bots, '', stack.client)..core = session,
      ),
    );
    await t.pumpAndSettle();
    expect(
      find.text('Your Blasto Core session ended. Sign in again.'),
      findsOneWidget,
    );
    expect(vault, isNot(contains(bots)));
  });

  group('a saved account', () {
    /// Signs in and leaves a copy of the chats on the phone.
    Future<(BlastoAccount, SharedPreferences)> keepCopy() async {
      final session = await stack.signIn();
      await session.save();
      session.expires = DateTime.now();
      final account = accountFromCore(blastoUrl: bots, session: session);
      final prefs = await SharedPreferences.getInstance();
      SavedChats(prefs, Api(bots, '')..account = account.id)
          .keep([Chat('a', 'Atlas', '')], archive: false);
      stack.requests.clear();
      return (account, prefs);
    }

    test('reopens with the newest tokens of the Blasto apps', () async {
      final (account, prefs) = await keepCopy();
      final renewed = BlastoAccount.read({
        ...account.toJson(),
        'accessToken': 'access-9',
        'expiresAt': DateTime.now()
            .add(const Duration(minutes: 5))
            .toUtc()
            .toIso8601String(),
      })!;
      final api = (await openSavedAccount(renewed, prefs, stack.client))!;
      expect(stack.requests, isEmpty);
      await expectLater(
        api.call('bots', data: {'name': 'Nova'}),
        throwsA(isA<ApiException>()),
      );
      // The server checks the account before anything is sent.
      expect(
        [for (final r in stack.requests) '${r.method} ${r.url.path}'],
        ['GET /api/state', 'POST /api/bots'],
      );
      for (final request in stack.requests) {
        expect(request.headers['Authorization'], 'Bearer access-9');
      }
    });

    test('is found again with one question to each server', () async {
      final (account, _) = await keepCopy();
      final api = await restoreSharedAccount(account, stack.client);
      expect((api?.url, api?.account), (bots, account.id));
      expect(stack.to('$bots/api/auth/sso/login'), hasLength(1));
      expect(
        stack.to('$issuer/.well-known/openid-configuration'),
        hasLength(1),
      );
    });

    testWidgets('leaves with its chats when another app signed out', (t) async {
      final (account, prefs) = await keepCopy();
      stack.tokenError = 'invalid_grant';
      final api = await openSavedAccount(account, prefs, stack.client);
      await t.pumpWidget(Bots(prefs, initial: api));
      await t.pumpAndSettle();
      expect(
        find.text('Your Blasto Core session ended. Sign in again.'),
        findsOneWidget,
      );
      expect(prefs.getKeys().where((k) => k.startsWith('saved:')), isEmpty);
    });
  });
}
