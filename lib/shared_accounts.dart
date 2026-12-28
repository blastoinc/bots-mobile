import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import 'blasto_url.dart';
import 'core_sso.dart';
import 'domain.dart';
import 'saved_chats.dart';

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

  /// Whose chats this phone may save. Null when no server said who signed in.
  String? get owner => id.endsWith('|') || id.endsWith('|qr') ? null : id;

  /// Signed in with Blasto Core, which renews the tokens.
  bool get core => idToken.isNotEmpty || refreshToken.isNotEmpty;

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

CoreSession _coreSession(
  BlastoAccount account,
  String server,
  CoreProvider provider,
  http.Client? client,
) {
  final claims = idTokenClaims(account.idToken);
  return CoreSession.shared(
    server,
    provider,
    accessToken: account.accessToken,
    idToken: account.idToken,
    refreshToken: account.refreshToken.isEmpty ? null : account.refreshToken,
    expires: DateTime.tryParse(account.expiresAt)?.toLocal() ?? DateTime.now(),
    subject: claims['sub'] is String ? claims['sub'] as String : '',
    client: client,
  );
}

/// Reopens the workspace this phone saved chats of, without the network. The
/// shared account has the newest tokens, because every Blasto app renews them.
Future<Api?> openSavedAccount(
  BlastoAccount account,
  SharedPreferences prefs, [
  http.Client? client,
]) async {
  final owner = account.owner;
  final url = owner == null ? null : SavedChats.server(prefs, owner);
  if (url == null) return null;
  final api = Api(url, account.core ? '' : account.accessToken, client);
  if (account.core) {
    String? saved;
    try {
      saved = await storage.read(key: url);
    } on PlatformException {
      return null;
    }
    final provider = saved == null ? null : CoreSession.read(saved)?.provider;
    if (provider == null) return null;
    api.core = _coreSession(account, url, provider, client);
  } else if (api.session.isEmpty) {
    return null;
  }
  return api
    ..account = owner
    ..confirmed = false;
}

/// The session this app saved last, for a phone without shared accounts.
Future<Api?> openSavedSession(
  SharedPreferences prefs, [
  http.Client? client,
]) async {
  final url = prefs.getString('url');
  if (url == null) return null;
  try {
    final session = await storage.read(key: url);
    return session == null ? null : Api.restore(url, session, client);
  } on PlatformException {
    return null;
  }
}

/// Rebuilds a Bots session from a shared account.
Future<Api?> restoreSharedAccount(
  BlastoAccount account, [
  http.Client? client,
]) async {
  try {
    final stack = await resolveBlastoStack(account.blastoUrl, client);
    if (account.core) {
      final provider =
          stack.provider ?? await discoverCore(stack.botsUrl, client);
      final session = _coreSession(account, stack.botsUrl, provider, client);
      final api = Api(stack.botsUrl, '', client)
        ..account = account.owner
        ..core = session;
      await api.call('state');
      await session.save();
      return api;
    }
    if (account.accessToken.isEmpty) return null;
    final api = Api(stack.botsUrl, account.accessToken, client)
      ..account = account.owner;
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

/// Writes rotated Core tokens back into the matching shared account.
Future<void> persistCoreSession(CoreSession session) async {
  final store = await SharedAccounts.instance.load(sync: false);
  BlastoAccount? match;
  for (final account in store.accounts) {
    final claims = idTokenClaims(account.idToken);
    final sub = claims['sub'] is String ? claims['sub'] as String : '';
    if (session.subject.isNotEmpty &&
        (sub == session.subject || account.id.endsWith('|${session.subject}'))) {
      match = account;
      break;
    }
  }
  match ??= store.active;
  if (match == null) return;
  await SharedAccounts.instance.remember(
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
