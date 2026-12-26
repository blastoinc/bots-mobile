import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/core_sso.dart';
import 'package:bots_mobile/shared_accounts.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const account = BlastoAccount(
    id: 'https://blasto.example|alex',
    blastoUrl: 'https://blasto.example',
    email: 'alex@example.com',
    displayName: 'Alex',
    accessToken: 'access',
    refreshToken: 'refresh',
    idToken: 'id',
    expiresAt: '2026-12-26T12:00:00.000Z',
    addedAt: '2026-12-26T11:00:00.000Z',
  );

  test('round-trips the shared account document', () {
    final encoded = BlastoAccounts(
      activeAccountId: account.id,
      accounts: [account],
    ).encode();
    final parsed = BlastoAccounts.parse(encoded);
    expect(parsed.activeAccountId, account.id);
    expect(parsed.active?.email, 'alex@example.com');
    expect(parsed.toJson().keys, ['activeAccountId', 'accounts']);
    expect((parsed.toJson()['accounts'] as List).single.keys, [
      'id',
      'blastoUrl',
      'email',
      'displayName',
      'accessToken',
      'refreshToken',
      'idToken',
      'expiresAt',
      'addedAt',
    ]);
  });

  test('merges peer accounts and keeps a later copy', () {
    final local = BlastoAccounts(
      activeAccountId: account.id,
      accounts: [account],
    );
    final newer = BlastoAccount(
      id: account.id,
      blastoUrl: account.blastoUrl,
      email: account.email,
      displayName: 'Alex Rivera',
      accessToken: 'access-2',
      refreshToken: 'refresh-2',
      idToken: 'id-2',
      expiresAt: account.expiresAt,
      addedAt: '2026-12-26T12:00:00.000Z',
    );
    const other = BlastoAccount(
      id: 'https://blasto.example|sam',
      blastoUrl: 'https://blasto.example',
      email: 'sam@example.com',
      displayName: 'Sam',
      accessToken: 'access-3',
      refreshToken: '',
      idToken: '',
      expiresAt: '',
      addedAt: '2026-12-26T12:30:00.000Z',
    );
    final merged = local.merge(
      BlastoAccounts(activeAccountId: other.id, accounts: [newer, other]),
    );
    expect(merged.accounts, hasLength(2));
    expect(merged.accounts.first.displayName, 'Alex Rivera');
    expect(merged.activeAccountId, account.id);
  });

  test('persists rotated tokens only onto the matching account', () async {
    SharedAccounts.instance = SharedAccounts();
    String part(Object value) =>
        base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');
    String idToken(String sub) =>
        '${part({'alg': 'none'})}.${part({'sub': sub})}.sig';
    const first = BlastoAccount(
      id: 'https://bots.example|alex',
      blastoUrl: 'https://bots.example',
      email: 'alex@example.com',
      displayName: 'Alex',
      accessToken: 'access-a',
      refreshToken: 'refresh-a',
      idToken: '',
      expiresAt: '2026-12-26T12:00:00.000Z',
      addedAt: '2026-12-26T11:00:00.000Z',
    );
    final saved = BlastoAccount(
      id: first.id,
      blastoUrl: first.blastoUrl,
      email: first.email,
      displayName: first.displayName,
      accessToken: first.accessToken,
      refreshToken: first.refreshToken,
      idToken: idToken('alex'),
      expiresAt: first.expiresAt,
      addedAt: first.addedAt,
    );
    await SharedAccounts.instance.remember(saved);
    final provider = CoreProvider.read({
      'issuer': 'https://core.other.example',
      'authorization_endpoint': 'https://core.other.example/authorize',
      'token_endpoint': 'https://core.other.example/token',
      'code_challenge_methods_supported': ['S256'],
    });
    final other = CoreSession.shared(
      'https://bots.other.example',
      provider,
      accessToken: 'access-b',
      idToken: idToken('sam'),
      refreshToken: 'refresh-b',
      expires: DateTime.utc(2026, 12, 26, 13),
      subject: 'sam',
    );
    await persistCoreSession(other);
    var store = await SharedAccounts.instance.load();
    expect(store.accounts, hasLength(1));
    expect(store.active?.accessToken, 'access-a');
    expect(store.active?.id, saved.id);

    final samePerson = CoreSession.shared(
      'https://bots.other.example',
      provider,
      accessToken: 'access-other',
      idToken: idToken('alex'),
      refreshToken: 'refresh-other',
      expires: DateTime.utc(2026, 12, 26, 13),
      subject: 'alex',
    );
    await persistCoreSession(samePerson);
    store = await SharedAccounts.instance.load();
    expect(store.active?.accessToken, 'access-a');

    final sameServer = CoreProvider.read({
      'issuer': 'https://core.example',
      'authorization_endpoint': 'https://core.example/authorize',
      'token_endpoint': 'https://core.example/token',
      'code_challenge_methods_supported': ['S256'],
    });
    final rotated = CoreSession.shared(
      'https://bots.example',
      sameServer,
      accessToken: 'access-a2',
      idToken: idToken('alex'),
      refreshToken: 'refresh-a2',
      expires: DateTime.utc(2026, 12, 26, 14),
      subject: 'alex',
    );
    await persistCoreSession(rotated);
    store = await SharedAccounts.instance.load();
    expect(store.activeAccountId, saved.id);
    expect(store.active?.accessToken, 'access-a2');
    expect(store.active?.refreshToken, 'refresh-a2');
  });

  test('native stores use the shared contract', () {
    expect(
      File('ios/Runner/Runner.entitlements').readAsStringSync(),
      contains(r'$(AppIdentifierPrefix)dev.blasto.shared'),
    );
    expect(
      File('ios/Runner/AppDelegate.swift').readAsStringSync(),
      allOf(
        contains(sharedKeychainGroup),
        contains(sharedKeychainService),
        contains(sharedAccountsKey),
      ),
    );
    final manifest = File('android/app/src/main/AndroidManifest.xml')
        .readAsStringSync();
    expect(manifest, contains('dev.blasto.permission.SHARED_ACCOUNTS'));
    expect(manifest, contains('android:protectionLevel="signature"'));
    expect(manifest, contains(r'${applicationId}.blasto_accounts'));
    expect(manifest, contains('dev.blasto.bots_app'));
    expect(manifest, contains('dev.blasto.vibe_app'));
    expect(manifest, contains('dev.blasto.pulse_mobile'));
    expect(manifest, contains('dev.blasto.command.center'));
    expect(
      File('ios/Runner.xcodeproj/project.pbxproj').readAsStringSync(),
      contains('CODE_SIGN_ENTITLEMENTS = Runner/Runner.entitlements'),
    );
    expect(
      File(
        'android/app/src/main/kotlin/dev/blasto/bots_app/MainActivity.kt',
      ).readAsStringSync(),
      contains('BlastoAccountsProvider.push'),
    );
  });
}
