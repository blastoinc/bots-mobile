import 'dart:convert';

import 'package:http/http.dart' as http;

import 'blasto_url.dart';
import 'domain.dart';
import 'shared_accounts.dart';

class QrLoginException implements Exception {
  const QrLoginException({this.invalid = false});
  final bool invalid;
}

/// Canonical Blasto Core QR login link, protocol version 1.
class QrLoginLink {
  const QrLoginLink({
    required this.core,
    required this.mode,
    this.code = '',
    this.challenge = '',
  });

  final String core, mode, code, challenge;

  bool get isLink => mode == 'link' && code.isNotEmpty;
  bool get isApprove => mode == 'approve' && challenge.isNotEmpty;

  String get host => Uri.parse(normalize(core)).host;

  static QrLoginLink? parse(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.scheme != 'blasto' || uri.host != 'qr-login') {
      return null;
    }
    final query = uri.queryParameters;
    if (query['v'] != '1') return null;
    final core = query['core'] ?? '';
    if (core.isEmpty) return null;
    try {
      normalize(core);
    } on FormatException {
      return null;
    }
    final link = QrLoginLink(
      core: core,
      mode: query['mode'] ?? '',
      code: query['code'] ?? '',
      challenge: query['challenge'] ?? '',
    );
    if (!link.isLink && !link.isApprove) return null;
    return link;
  }
}

String _pick(Json json, List<String> keys) {
  for (final key in keys) {
    final value = json[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return '';
}

/// Builds a shared account from a QR redeem response.
BlastoAccount? accountFromQrRedeem(Json body, String core) {
  var source = body;
  if (body['account'] is Map) {
    source = Map<String, dynamic>.from(body['account'] as Map);
  } else if (body['tokens'] is Map) {
    source = {
      ...body,
      ...Map<String, dynamic>.from(body['tokens'] as Map),
    };
  }
  final urlRaw = _pick(source, ['blastoUrl', 'blasto_url']);
  final url = urlRaw.isEmpty ? normalize(core) : normalize(urlRaw);
  final rawAccess = _pick(source, [
    'accessToken',
    'access_token',
    'session',
    'token',
  ]);
  final access =
      rawAccess.isEmpty ||
          rawAccess.startsWith('Bearer ') ||
          rawAccess.contains('=')
      ? rawAccess
      : 'Bearer $rawAccess';
  final refresh = _pick(source, ['refreshToken', 'refresh_token']);
  final idToken = _pick(source, ['idToken', 'id_token']);
  if (access.isEmpty && refresh.isEmpty && idToken.isEmpty) return null;
  final email = _pick(source, ['email']);
  final name = _pick(source, ['displayName', 'display_name', 'name']);
  var id = _pick(source, ['id', 'sub']);
  if (id.isEmpty) {
    final claims = idTokenClaims(idToken);
    final sub = claims['sub'] is String ? claims['sub'] as String : '';
    final key = sub.isEmpty ? (email.isEmpty ? 'qr' : email) : sub;
    id = '$url|$key';
  }
  var expires = _pick(source, ['expiresAt', 'expires_at']);
  if (expires.isEmpty && source['expires_in'] is num) {
    expires = DateTime.now()
        .toUtc()
        .add(Duration(seconds: (source['expires_in'] as num).round()))
        .toIso8601String();
  }
  return BlastoAccount(
    id: id,
    blastoUrl: url,
    email: email,
    displayName: name,
    accessToken: access,
    refreshToken: refresh,
    idToken: idToken,
    expiresAt: expires,
    addedAt: DateTime.now().toUtc().toIso8601String(),
  );
}

Future<Json> _post(
  Uri uri, {
  required Json data,
  String? token,
  http.Client? client,
}) async {
  final httpClient = client ?? http.Client();
  final response = await httpClient.post(
    uri,
    headers: {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (token != null && token.isNotEmpty)
        'Authorization': token.startsWith('Bearer ') ? token : 'Bearer $token',
    },
    body: jsonEncode(data),
  );
  if (response.statusCode < 200 || response.statusCode >= 300) {
    throw const FormatException('QR request failed');
  }
  if (response.body.isEmpty) return {};
  final body = jsonDecode(response.body);
  return body is Json ? body : {};
}

/// Redeems a link-mode QR code and restores a Bots session.
Future<Api> redeemQrLogin(QrLoginLink link, {http.Client? client}) async {
  if (!link.isLink) throw const FormatException('QR link is not a sign-in');
  final core = normalize(link.core);
  final body = await _post(
    Uri.parse('$core/api/auth/qr/redeem'),
    data: {'code': link.code},
    client: client,
  );
  final account = accountFromQrRedeem(body, core);
  if (account == null) throw const FormatException('QR redeem failed');
  await SharedAccounts.instance.remember(account);
  final api = await restoreSharedAccount(account, client);
  if (api != null) return api;
  final stack = await resolveBlastoStack(account.blastoUrl, client);
  final session = account.accessToken.startsWith('Bearer ')
      ? account.accessToken
      : 'Bearer ${account.accessToken}';
  final fallback = Api(stack.botsUrl, session, client)
    ..account = account.owner;
  await fallback.call('state');
  await storage.write(key: fallback.url, value: fallback.session);
  return fallback;
}

/// Approves a challenge-mode QR code for another device.
Future<void> approveQrLogin(
  QrLoginLink link, {
  required String token,
  http.Client? client,
}) async {
  if (!link.isApprove) {
    throw const FormatException('QR link is not an approval');
  }
  if (token.isEmpty) throw const FormatException('QR approve needs a session');
  final core = normalize(link.core);
  await _post(
    Uri.parse('$core/api/auth/qr/approve'),
    data: {'challenge': link.challenge},
    token: token,
    client: client,
  );
}
