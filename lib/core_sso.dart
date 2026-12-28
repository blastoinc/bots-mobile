import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:http/http.dart' as http;

import 'domain.dart';

/// Called after Core tokens are saved so shared accounts can keep up.
Future<void> Function(CoreSession session)? onCoreSessionSaved;

const coreClientId = 'bots-mobile';
const coreRedirectUri = 'blasto-bots://auth/callback';
const coreScope = 'openid profile email';
const _loginPath = '/api/auth/sso/login';
const _pendingKey = 'core-sign-in';

enum CoreFailure { failed, denied, ended }

class CoreSsoException implements Exception {
  const CoreSsoException(this.reason, [this.detail = '']);
  final CoreFailure reason;
  final String detail;
  @override
  String toString() => 'Blasto Core sign-in ${reason.name}: $detail';
}

Never _fail(String detail) =>
    throw CoreSsoException(CoreFailure.failed, detail);

/// Sends a request that reports redirects. Passing fields sends a form POST.
Future<http.Response> _send(
  http.Client? client,
  Uri url, [
  Map<String, String>? fields,
]) {
  final req = http.Request(fields == null ? 'GET' : 'POST', url)
    ..followRedirects = false
    ..headers['Accept'] = 'application/json';
  if (fields != null) req.bodyFields = fields;
  return (client?.send(req) ?? req.send())
      .then(http.Response.fromStream)
      .timeout(const Duration(seconds: 20));
}

Json _json(http.Response response) {
  try {
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    return body is Json ? body : {};
  } on FormatException {
    return {};
  }
}

/// SHA-256 for PKCE. The app has no direct dependency on a crypto package.
Uint8List sha256(List<int> input) {
  int rotate(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xffffffff;
  final padded = Uint8List((input.length + 72) & ~63)
    ..setAll(0, input)
    ..[input.length] = 0x80;
  final data = ByteData.sublistView(padded)
    ..setUint64(padded.length - 8, input.length * 8);
  final hash = Uint32List.fromList(_initial);
  final w = Uint32List(64);
  for (var offset = 0; offset < padded.length; offset += 64) {
    for (var i = 0; i < 16; i++) {
      w[i] = data.getUint32(offset + i * 4);
    }
    for (var i = 16; i < 64; i++) {
      final a = w[i - 15], b = w[i - 2];
      final s0 = rotate(a, 7) ^ rotate(a, 18) ^ (a >> 3);
      final s1 = rotate(b, 17) ^ rotate(b, 19) ^ (b >> 10);
      w[i] = w[i - 16] + s0 + w[i - 7] + s1;
    }
    var [a, b, c, d, e, f, g, h] = hash;
    for (var i = 0; i < 64; i++) {
      final s1 = rotate(e, 6) ^ rotate(e, 11) ^ rotate(e, 25);
      final choice = (e & f) ^ (~e & 0xffffffff & g);
      final t1 = h + s1 + choice + _round[i] + w[i];
      final s0 = rotate(a, 2) ^ rotate(a, 13) ^ rotate(a, 22);
      final majority = (a & b) ^ (a & c) ^ (b & c);
      h = g;
      g = f;
      f = e;
      e = (d + t1) & 0xffffffff;
      d = c;
      c = b;
      b = a;
      a = (t1 + s0 + majority) & 0xffffffff;
    }
    for (final (i, value) in [a, b, c, d, e, f, g, h].indexed) {
      hash[i] += value;
    }
  }
  final result = ByteData(32);
  for (final (i, value) in hash.indexed) {
    result.setUint32(i * 4, value);
  }
  return result.buffer.asUint8List();
}

const _initial = [
  0x6a09e667, 0xbb67ae85, 0x3c6ef372, 0xa54ff53a, 0x510e527f, 0x9b05688c,
  0x1f83d9ab, 0x5be0cd19,
];
const _round = [
  0x428a2f98, 0x71374491, 0xb5c0fbcf, 0xe9b5dba5, 0x3956c25b, 0x59f111f1,
  0x923f82a4, 0xab1c5ed5, 0xd807aa98, 0x12835b01, 0x243185be, 0x550c7dc3,
  0x72be5d74, 0x80deb1fe, 0x9bdc06a7, 0xc19bf174, 0xe49b69c1, 0xefbe4786,
  0x0fc19dc6, 0x240ca1cc, 0x2de92c6f, 0x4a7484aa, 0x5cb0a9dc, 0x76f988da,
  0x983e5152, 0xa831c66d, 0xb00327c8, 0xbf597fc7, 0xc6e00bf3, 0xd5a79147,
  0x06ca6351, 0x14292967, 0x27b70a85, 0x2e1b2138, 0x4d2c6dfc, 0x53380d13,
  0x650a7354, 0x766a0abb, 0x81c2c92e, 0x92722c85, 0xa2bfe8a1, 0xa81a664b,
  0xc24b8b70, 0xc76c51a3, 0xd192e819, 0xd6990624, 0xf40e3585, 0x106aa070,
  0x19a4c116, 0x1e376c08, 0x2748774c, 0x34b0bcb5, 0x391c0cb3, 0x4ed8aa4a,
  0x5b9cca4f, 0x682e6ff3, 0x748f82ee, 0x78a5636f, 0x84c87814, 0x8cc70208,
  0x90befffa, 0xa4506ceb, 0xbef9a3f7, 0xc67178f2,
];

String _encode(List<int> bytes) =>
    base64Url.encode(bytes).replaceAll('=', '');

String _random() {
  final random = Random.secure();
  return _encode([for (var i = 0; i < 32; i++) random.nextInt(256)]);
}

String codeChallenge(String verifier) =>
    _encode(sha256(ascii.encode(verifier)));

/// Core's OpenID Connect endpoints. All of them stay on the issuer's origin.
class CoreProvider {
  const CoreProvider._(
    this.issuer,
    this.authorizationEndpoint,
    this.tokenEndpoint,
    this.endSessionEndpoint,
  );
  final String issuer;
  final Uri authorizationEndpoint, tokenEndpoint;
  final Uri? endSessionEndpoint;

  factory CoreProvider.read(Json json, {String? issuer}) {
    final name = json['issuer'];
    final base = name is String ? Uri.tryParse(name) : null;
    if (base == null ||
        base.scheme != 'https' ||
        base.host.isEmpty ||
        base.origin != name ||
        (issuer != null && issuer != name)) {
      _fail('issuer does not match');
    }
    Uri? endpoint(String key) {
      final value = json[key];
      final uri = value is String ? Uri.tryParse(value) : null;
      return uri != null &&
              uri.scheme == 'https' &&
              uri.host.isNotEmpty &&
              uri.origin == name &&
              uri.userInfo.isEmpty &&
              !uri.hasFragment
          ? uri
          : null;
    }

    final authorization = endpoint('authorization_endpoint');
    final token = endpoint('token_endpoint');
    final methods = json['code_challenge_methods_supported'];
    if (authorization == null ||
        token == null ||
        (methods is List && !methods.contains('S256'))) {
      _fail('unsupported configuration');
    }
    return CoreProvider._(
      base.origin,
      authorization,
      token,
      endpoint('end_session_endpoint'),
    );
  }

  static Future<CoreProvider> discover(
    String issuer, [
    http.Client? client,
  ]) async {
    final base = Uri.tryParse(issuer);
    if (base == null || base.scheme != 'https' || base.host.isEmpty) {
      _fail('issuer must use HTTPS');
    }
    final response = await _send(
      client,
      base.resolve('/.well-known/openid-configuration'),
    );
    if (response.statusCode != 200) _fail('no configuration');
    return CoreProvider.read(_json(response), issuer: issuer);
  }

  Json get json => {
    'issuer': issuer,
    'authorization_endpoint': '$authorizationEndpoint',
    'token_endpoint': '$tokenEndpoint',
    if (endSessionEndpoint != null)
      'end_session_endpoint': '$endSessionEndpoint',
  };
}

/// Whether a Blasto Bots server offers Core sign-in. Older servers do not.
Future<bool> coreEnabled(String server, [http.Client? client]) async {
  // Bots answers with the same fields at either path.
  for (final path in ['/api/auth/status', '/api/auth/session']) {
    try {
      final response = await _send(client, Uri.parse('$server$path'));
      if (response.statusCode != 200) continue;
      final body = _json(response);
      if (body['sso_enabled'] is bool) {
        return body['sso_enabled'] == true &&
            body['sso_login_url'] == _loginPath;
      }
    } on Exception {
      // Password sign-in stays available.
    }
  }
  return false;
}

/// Finds the Core that a server redirects to for sign-in.
Future<CoreProvider> discoverCore(String server, [http.Client? client]) async {
  final response = await _send(client, Uri.parse('$server$_loginPath'));
  final target = Uri.tryParse(response.headers['location'] ?? '');
  if (target == null || target.scheme != 'https' || target.host.isEmpty) {
    _fail('server did not redirect to Core');
  }
  final provider = await CoreProvider.discover(target.origin, client);
  if (target.path != provider.authorizationEndpoint.path) {
    _fail('server redirected elsewhere');
  }
  return provider;
}

bool isCoreCallback(Uri uri) =>
    uri.scheme == 'blasto-bots' &&
    uri.host == 'auth' &&
    uri.path == '/callback' &&
    !uri.hasPort &&
    uri.userInfo.isEmpty;

/// One sign-in attempt. Kept in secure storage while the browser is open,
/// because the system may close the app in the background.
class CoreSignIn {
  CoreSignIn(this.server, this.provider)
    : state = _random(),
      nonce = _random(),
      verifier = _random(),
      started = DateTime.now();
  CoreSignIn._(
    this.server,
    this.provider,
    this.state,
    this.nonce,
    this.verifier,
    this.started,
  );
  final String server, state, nonce, verifier;
  final CoreProvider provider;
  final DateTime started;

  static Future<CoreSignIn> start(String server, [http.Client? client]) async {
    final attempt = CoreSignIn(server, await discoverCore(server, client));
    await storage.write(key: _pendingKey, value: jsonEncode(attempt.json));
    return attempt;
  }

  static Future<CoreSignIn?> pending() async {
    final saved = await storage.read(key: _pendingKey);
    if (saved == null) return null;
    if (jsonDecode(saved) case {
      'server': final String server,
      'provider': final Json provider,
      'state': final String state,
      'nonce': final String nonce,
      'verifier': final String verifier,
      'started': final int started,
    }) {
      return CoreSignIn._(
        server,
        CoreProvider.read(provider),
        state,
        nonce,
        verifier,
        DateTime.fromMillisecondsSinceEpoch(started),
      );
    }
    return null;
  }

  Json get json => {
    'server': server,
    'provider': provider.json,
    'state': state,
    'nonce': nonce,
    'verifier': verifier,
    'started': started.millisecondsSinceEpoch,
  };

  Uri get authorizationUrl => provider.authorizationEndpoint.replace(
    queryParameters: {
      'client_id': coreClientId,
      'redirect_uri': coreRedirectUri,
      'response_type': 'code',
      'scope': coreScope,
      'state': state,
      'nonce': nonce,
      'code_challenge': codeChallenge(verifier),
      'code_challenge_method': 'S256',
    },
  );

  /// The authorization code from a callback that belongs to this attempt.
  String codeFrom(Uri callback) {
    if (!isCoreCallback(callback)) _fail('unexpected callback');
    final Map<String, List<String>> query;
    try {
      query = callback.queryParametersAll;
    } on FormatException {
      _fail('malformed callback');
    }
    String? single(String key) {
      if (query[key] case [final value] when value.isNotEmpty) return value;
      return null;
    }

    if (single('state') != state) _fail('state does not match');
    if (DateTime.now().difference(started) > const Duration(minutes: 15)) {
      _fail('sign-in expired');
    }
    if (query.containsKey('error')) {
      throw CoreSsoException(
        single('error') == 'access_denied'
            ? CoreFailure.denied
            : CoreFailure.failed,
        'Core returned an error',
      );
    }
    return single('code') ?? _fail('no code');
  }

  Future<CoreSession> finish(Uri callback, [http.Client? client]) async {
    final code = codeFrom(callback);
    // A code works once. A callback for another attempt keeps this one.
    await storage.delete(key: _pendingKey);
    final session = CoreSession._(server, provider, client);
    try {
      await session._grant({
        'grant_type': 'authorization_code',
        'code': code,
        'redirect_uri': coreRedirectUri,
        'code_verifier': verifier,
      }, nonce: nonce);
    } on CoreSsoException catch (e) {
      // There is no session to end yet.
      _fail(e.detail);
    }
    return session;
  }
}

/// A signed-in Core session. It renews its own access token.
class CoreSession {
  CoreSession._(this.server, this.provider, this.client);

  /// Restores a shared account session discovered from another Blasto app.
  factory CoreSession.shared(
    String server,
    CoreProvider provider, {
    required String accessToken,
    required String idToken,
    String? refreshToken,
    required DateTime expires,
    String subject = '',
    http.Client? client,
  }) => CoreSession._(server, provider, client)
    ..accessToken = accessToken
    ..idToken = idToken
    ..refreshToken = refreshToken
    ..expires = expires
    ..subject = subject;

  final String server;
  final CoreProvider provider;
  final http.Client? client;
  String accessToken = '', idToken = '', subject = '';
  String? refreshToken;
  DateTime expires = DateTime.fromMillisecondsSinceEpoch(0);

  /// Called once when Core ended the session, for example from another app.
  void Function()? onEnded;
  Future<void>? _renewal;
  bool _closed = false;

  /// Restores a session saved by [save]. Returns null for anything else.
  static CoreSession? read(String saved, [http.Client? client]) {
    try {
      if (jsonDecode(saved) case {
        'server': final String server,
        'provider': final Json provider,
        'access_token': final String access,
        'id_token': final String id,
        'sub': final String subject,
        'expires': final int expires,
      } && final Json json) {
        final refresh = json['refresh_token'];
        return CoreSession._(server, CoreProvider.read(provider), client)
          ..accessToken = access
          ..idToken = id
          ..subject = subject
          ..refreshToken = refresh is String ? refresh : null
          ..expires = DateTime.fromMillisecondsSinceEpoch(expires);
      }
    } on FormatException {
      return null;
    } on CoreSsoException {
      return null;
    }
    return null;
  }

  Future<void> save() async {
    if (_closed) return;
    await onCoreSessionSaved?.call(this);
    if (_closed) return;
    await storage.write(
      key: server,
      value: jsonEncode({
        'server': server,
        'provider': provider.json,
        'access_token': accessToken,
        'id_token': idToken,
        'refresh_token': ?refreshToken,
        'sub': subject,
        'expires': expires.millisecondsSinceEpoch,
      }),
    );
  }

  Future<void> _grant(Map<String, String> fields, {String? nonce}) async {
    final response = await _send(client, provider.tokenEndpoint, {
      'client_id': coreClientId,
      ...fields,
    });
    final body = _json(response);
    if (response.statusCode != 200) {
      throw CoreSsoException(
        body['error'] == 'invalid_grant'
            ? CoreFailure.ended
            : CoreFailure.failed,
        'Core refused the token request',
      );
    }
    if (body case {
      'access_token': final String access,
      'id_token': final String id,
      'token_type': final String type,
    } when access.isNotEmpty && type.toLowerCase() == 'bearer') {
      final sub = _subject(id, nonce);
      final refresh = body['refresh_token'], lifetime = body['expires_in'];
      accessToken = access;
      idToken = id;
      subject = sub;
      if (refresh is String && refresh.isNotEmpty) refreshToken = refresh;
      expires = DateTime.now().add(
        Duration(seconds: lifetime is int && lifetime > 0 ? lifetime : 300),
      );
      return;
    }
    _fail('invalid token response');
  }

  /// Checks an ID token's claims. It comes straight from the token endpoint
  /// over TLS, which OpenID Connect Core 3.1.3.7 accepts in place of a
  /// signature check. Blasto Bots verifies the access token itself.
  String _subject(String token, String? nonce) {
    final parts = token.split('.');
    Object? claims;
    try {
      if (parts.length == 3) {
        claims = jsonDecode(
          utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))),
        );
      }
    } on FormatException {
      _fail('malformed ID token');
    }
    if (claims case {
      'iss': final String issuer,
      'aud': final Object audience,
      'sub': final String sub,
      'exp': final num exp,
    } && final Json json) {
      final party = json['azp'];
      final now = DateTime.now().millisecondsSinceEpoch / 1000;
      if (issuer == provider.issuer &&
          (audience == coreClientId ||
              (audience is List && audience.contains(coreClientId))) &&
          (party == null || party == coreClientId) &&
          sub.isNotEmpty &&
          (subject.isEmpty || sub == subject) &&
          (nonce == null || json['nonce'] == nonce) &&
          exp > now - 300) {
        return sub;
      }
    }
    _fail('invalid ID token');
  }

  /// The Authorization header for Blasto Bots, renewed shortly before expiry.
  Future<String> authorization() async {
    if (DateTime.now().isAfter(expires.subtract(const Duration(seconds: 30)))) {
      await refresh();
    }
    return 'Bearer $accessToken';
  }

  /// Renews the tokens. Core accepts each refresh token once, so concurrent
  /// requests share one renewal.
  Future<void> refresh() => _renewal ??= _refresh().whenComplete(() {
    _renewal = null;
  });

  Future<void> _refresh() async {
    try {
      final token = refreshToken;
      if (_closed || token == null) {
        throw const CoreSsoException(CoreFailure.ended, 'no refresh token');
      }
      await _grant({'grant_type': 'refresh_token', 'refresh_token': token});
    } on CoreSsoException catch (e) {
      if (e.reason == CoreFailure.ended && !_closed) {
        close();
        try {
          await storage.delete(key: server);
        } on PlatformException {
          // Core refuses the saved tokens on the next start as well.
        }
        onEnded?.call();
      }
      rethrow;
    }
    try {
      await save();
    } on PlatformException {
      // Storage can be locked with the phone. The next renewal saves again.
    }
  }

  /// Asks Core about the session after the server refused its token.
  Future<void> check() async {
    try {
      await refresh();
    } on Exception {
      // The refused request reports its own error.
    }
  }

  /// Stops renewing and saving on this device.
  void close() => _closed = true;

  /// Core's sign-out page, for when [signOut] could not reach Core.
  Uri? get logoutUrl => provider.endSessionEndpoint?.replace(
    queryParameters: {'client_id': coreClientId, 'id_token_hint': idToken},
  );

  /// Ends the Core session for every Blasto app. False if Core did not confirm.
  Future<bool> signOut() async {
    close();
    final endpoint = provider.endSessionEndpoint;
    if (endpoint == null) return false;
    try {
      final response = await _send(client, endpoint, {
        'client_id': coreClientId,
        'id_token_hint': idToken,
      });
      return response.statusCode >= 200 && response.statusCode < 400;
    } on Exception {
      return false;
    }
  }
}

/// Holds the latest callback link that the system browser sent to the app.
/// Create it before the app widget, which would treat the link as a route.
class CoreCallbacks extends ValueNotifier<Uri?> with WidgetsBindingObserver {
  CoreCallbacks() : super(_launchLink()) {
    WidgetsBinding.instance.addObserver(this);
  }

  static Uri? _launchLink() {
    final uri = Uri.tryParse(
      WidgetsBinding.instance.platformDispatcher.defaultRouteName,
    );
    return uri != null && isCoreCallback(uri) ? uri : null;
  }

  Uri? take() {
    final uri = value;
    value = null;
    return uri;
  }

  @override
  Future<bool> didPushRouteInformation(
    RouteInformation routeInformation,
  ) async {
    final uri = routeInformation.uri;
    if (uri.scheme != 'blasto-bots') return false;
    if (isCoreCallback(uri)) value = uri;
    return true;
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}
