import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import 'blasto_url.dart';
import 'core_sso.dart';
import 'domain.dart';

const sharedAccountsKey = 'blasto_accounts_v1';
const sharedAccountsChannel = 'dev.blasto.shared.accounts';
const sharedKeychainGroup = '4A65AJT797.dev.blasto.shared';
const sharedKeychainService = 'dev.blasto.shared.accounts';

/// One signed-in Blasto account shared across the four mobile apps.
class BlastoAccount {
  const BlastoAccount({
    required this.id,
    required this.blastoUrl,
    required this.email,
    required this.displayName,
    required this.accessToken,
    required this.refreshToken,
    required this.idToken,
    required this.expiresAt,
    required this.addedAt,
  });

  final String id, blastoUrl, email, displayName;
  final String accessToken, refreshToken, idToken, expiresAt, addedAt;

  String get label {
    if (displayName.trim().isNotEmpty) return displayName.trim();
    if (email.trim().isNotEmpty) return email.trim();
    return Uri.tryParse(blastoUrl)?.host ?? blastoUrl;
  }

  Json toJson() => {
    'id': id,
    'blastoUrl': blastoUrl,
    'email': email,
    'displayName': displayName,
    'accessToken': accessToken,
    'refreshToken': refreshToken,
    'idToken': idToken,
    'expiresAt': expiresAt,
    'addedAt': addedAt,
  };

  static BlastoAccount? read(Object? value) {
    if (value is! Map) return null;
    final json = Map<String, dynamic>.from(value);
    String field(String key) => json[key] is String ? json[key] as String : '';
    final id = field('id'), url = field('blastoUrl');
    if (id.isEmpty || url.isEmpty) return null;
    return BlastoAccount(
      id: id,
      blastoUrl: url,
      email: field('email'),
      displayName: field('displayName'),
      accessToken: field('accessToken'),
      refreshToken: field('refreshToken'),
      idToken: field('idToken'),
      expiresAt: field('expiresAt'),
      addedAt: field('addedAt'),
    );
  }
}

/// Shared `blasto_accounts_v1` document.
class BlastoAccounts {
  const BlastoAccounts({this.activeAccountId = '', this.accounts = const []});

  final String activeAccountId;
  final List<BlastoAccount> accounts;

  BlastoAccount? get active {
    for (final account in accounts) {
      if (account.id == activeAccountId) return account;
    }
    return accounts.isEmpty ? null : accounts.first;
  }

  Json toJson() => {
    'activeAccountId': active?.id ?? activeAccountId,
    'accounts': [for (final account in accounts) account.toJson()],
  };

  String encode() => jsonEncode(toJson());

  static BlastoAccounts parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) return const BlastoAccounts();
    try {
      return read(jsonDecode(raw));
    } on FormatException {
      return const BlastoAccounts();
    }
  }

  static BlastoAccounts read(Object? value) {
    if (value is! Map) return const BlastoAccounts();
    final json = Map<String, dynamic>.from(value);
    final accounts = <BlastoAccount>[];
    final seen = <String>{};
    if (json['accounts'] is List) {
      for (final item in json['accounts'] as List) {
        final account = BlastoAccount.read(item);
        if (account == null || !seen.add(account.id)) continue;
        accounts.add(account);
      }
    }
    final active = json['activeAccountId'] is String
        ? json['activeAccountId'] as String
        : '';
    return BlastoAccounts(activeAccountId: active, accounts: accounts);
  }

  /// Later [addedAt] wins for the same account. Local active stays if present.
  BlastoAccounts merge(BlastoAccounts other) {
    final byId = {for (final account in accounts) account.id: account};
    for (final account in other.accounts) {
      final current = byId[account.id];
      if (current == null || account.addedAt.compareTo(current.addedAt) >= 0) {
        byId[account.id] = account;
      }
    }
    final merged = byId.values.toList();
    final active = merged.any((a) => a.id == activeAccountId)
        ? activeAccountId
        : other.activeAccountId;
    return BlastoAccounts(activeAccountId: active, accounts: merged);
  }

  BlastoAccounts upsert(BlastoAccount account) {
    final next = [
      for (final item in accounts)
        if (item.id != account.id) item,
      account,
    ];
    return BlastoAccounts(activeAccountId: account.id, accounts: next);
  }

  BlastoAccounts activate(String id) =>
      BlastoAccounts(activeAccountId: id, accounts: accounts);

  BlastoAccounts remove(String id) {
    final next = [
      for (final account in accounts)
        if (account.id != id) account,
    ];
    final active = activeAccountId == id
        ? (next.isEmpty ? '' : next.first.id)
        : activeAccountId;
    return BlastoAccounts(activeAccountId: active, accounts: next);
  }
}

/// Reads Core profile claims from an ID token. Tokens stay out of logs.
Json idTokenClaims(String token) {
  try {
    final parts = token.split('.');
    if (parts.length != 3) return {};
    final body = jsonDecode(
      utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
    );
    return body is Json ? body : {};
  } on FormatException {
    return {};
  }
}

/// Platform store for the shared account document.
class SharedAccounts {
  SharedAccounts({MethodChannel? channel, this.memory})
    : channel = channel ?? const MethodChannel(sharedAccountsChannel);

  static SharedAccounts instance = SharedAccounts();

  final MethodChannel channel;
  String? memory;
  BlastoAccounts cache = const BlastoAccounts();

  Future<BlastoAccounts> load({bool sync = true}) async {
    if (sync) await this.sync();
    cache = BlastoAccounts.parse(await _read());
    return cache;
  }

  bool get _platform => Platform.environment['FLUTTER_TEST'] != 'true';

  Future<void> sync() async {
    if (!_platform) return;
    try {
      final raw = await channel.invokeMethod<String>('sync');
      if (raw != null) memory = raw;
    } on MissingPluginException {
      // Desktop hosts keep the in-memory document.
    } on PlatformException {
      // A peer app that is missing or unsigned is ignored.
    }
  }

  Future<void> save(BlastoAccounts next) async {
    cache = next;
    memory = next.encode();
    if (!_platform) return;
    try {
      await channel.invokeMethod<void>('write', memory);
    } on MissingPluginException {
      // Desktop hosts keep the document in memory.
    } on PlatformException {
      // The next launch reads whatever the platform last stored.
    }
  }

  Future<BlastoAccounts> remember(BlastoAccount account) async {
    final next = (await load(sync: false)).upsert(account);
    await save(next);
    return next;
  }

  Future<BlastoAccounts> activate(String id) async {
    final next = (await load(sync: false)).activate(id);
    await save(next);
    return next;
  }

  Future<BlastoAccounts> remove(String id) async {
    final next = (await load(sync: false)).remove(id);
    await save(next);
    return next;
  }

  Future<String?> _read() async {
    if (!_platform) return memory;
    try {
      return await channel.invokeMethod<String>('read') ?? memory;
    } on MissingPluginException {
      return memory;
    } on PlatformException {
      return memory;
    }
  }
}

/// Rebuilds a Bots session from a shared account.
Future<Api?> restoreSharedAccount(
  BlastoAccount account, [
  http.Client? client,
]) async {
  try {
    final stack = await resolveBlastoStack(account.blastoUrl, client);
    if (account.idToken.isNotEmpty || account.refreshToken.isNotEmpty) {
      final provider = await discoverCore(stack.botsUrl, client);
      final claims = idTokenClaims(account.idToken);
      final expires =
          DateTime.tryParse(account.expiresAt)?.toLocal() ?? DateTime.now();
      final session = CoreSession.shared(
        stack.botsUrl,
        provider,
        accessToken: rawAccessToken(account.accessToken),
        idToken: account.idToken,
        refreshToken: account.refreshToken.isEmpty
            ? null
            : account.refreshToken,
        expires: expires,
        subject: claims['sub'] is String ? claims['sub'] as String : '',
        client: client,
      );
      final api = Api(stack.botsUrl, '', client)..core = session;
      await api.call('state');
      await session.save();
      return api;
    }
    if (account.accessToken.isEmpty) return null;
    final api = Api(stack.botsUrl, botsSession(account.accessToken), client);
    await api.call('state');
    await storage.write(key: api.url, value: api.session);
    return api;
  } on Exception {
    return null;
  }
}

BlastoAccount accountFromCore({
  required String blastoUrl,
  required CoreSession session,
}) {
  final claims = idTokenClaims(session.idToken);
  final email = claims['email'] is String ? claims['email'] as String : '';
  final name = claims['name'] is String
      ? claims['name'] as String
      : claims['preferred_username'] is String
      ? claims['preferred_username'] as String
      : '';
  final now = DateTime.now().toUtc().toIso8601String();
  return BlastoAccount(
    id: '$blastoUrl|${session.subject.isEmpty ? email : session.subject}',
    blastoUrl: blastoUrl,
    email: email,
    displayName: name,
    accessToken: session.accessToken,
    refreshToken: session.refreshToken ?? '',
    idToken: session.idToken,
    expiresAt: session.expires.toUtc().toIso8601String(),
    addedAt: now,
  );
}

/// Core access tokens stay raw. Password sessions keep a Bearer prefix.
String rawAccessToken(String value) =>
    value.startsWith('Bearer ') ? value.substring(7).trim() : value;

String botsSession(String value) {
  if (value.isEmpty || value.startsWith('Bearer ') || value.contains('=')) {
    return value;
  }
  return 'Bearer $value';
}

String _hostBase(String host) {
  if (host.startsWith('bots.')) return host.substring(5);
  if (host.startsWith('core.')) return host.substring(5);
  return host;
}

bool accountMatchesSession(BlastoAccount account, CoreSession session) {
  if (session.subject.isEmpty) return false;
  final claims = idTokenClaims(account.idToken);
  final sub = claims['sub'] is String ? claims['sub'] as String : '';
  if (sub != session.subject && !account.id.endsWith('|${session.subject}')) {
    return false;
  }
  final accountHost = Uri.tryParse(account.blastoUrl)?.host ?? '';
  if (accountHost.isEmpty) return false;
  final hosts = <String>{
    if (Uri.tryParse(session.server)?.host case final host?
        when host.isNotEmpty)
      host,
    if (Uri.tryParse(session.provider.issuer)?.host case final host?
        when host.isNotEmpty)
      host,
  };
  return hosts.any((host) => relatedHost(accountHost, host));
}

bool relatedHost(String accountHost, String sessionHost) {
  if (accountHost == sessionHost) return true;
  if (_hostBase(accountHost) == _hostBase(sessionHost)) return true;
  return sessionHost == 'bots.$accountHost' ||
      sessionHost == 'core.$accountHost' ||
      accountHost == 'bots.$sessionHost' ||
      accountHost == 'core.$sessionHost';
}

/// Writes rotated Core tokens back into the matching shared account.
Future<void> persistCoreSession(CoreSession session) async {
  final store = await SharedAccounts.instance.load(sync: false);
  BlastoAccount? match;
  for (final account in store.accounts) {
    if (accountMatchesSession(account, session)) {
      match = account;
      break;
    }
  }
  if (match == null) return;
  final next = [
    for (final account in store.accounts)
      if (account.id != match.id)
        account
      else
        BlastoAccount(
          id: match.id,
          blastoUrl: match.blastoUrl,
          email: match.email,
          displayName: match.displayName,
          accessToken: session.accessToken,
          refreshToken: session.refreshToken ?? '',
          idToken: session.idToken,
          expiresAt: session.expires.toUtc().toIso8601String(),
          addedAt: DateTime.now().toUtc().toIso8601String(),
        ),
  ];
  await SharedAccounts.instance.save(
    BlastoAccounts(activeAccountId: store.activeAccountId, accounts: next),
  );
}

BlastoAccount accountFromPassword({
  required String blastoUrl,
  required String username,
  required String session,
}) {
  final now = DateTime.now().toUtc().toIso8601String();
  return BlastoAccount(
    id: '$blastoUrl|$username',
    blastoUrl: blastoUrl,
    email: username.contains('@') ? username : '',
    displayName: username,
    accessToken: session,
    refreshToken: '',
    idToken: '',
    expiresAt: '',
    addedAt: now,
  );
}
