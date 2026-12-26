import 'dart:io';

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
