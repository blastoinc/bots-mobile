import 'dart:convert';

import 'package:http/http.dart' as http;

import 'core_sso.dart';
import 'domain.dart';

/// The Bots origin and optional Core issuer found from a Blasto URL.
class BlastoStack {
  const BlastoStack({
    required this.blastoUrl,
    required this.botsUrl,
    this.coreUrl,
    this.provider,
  });
  final String blastoUrl, botsUrl;
  final String? coreUrl;

  /// Set when the Bots server itself named this Core.
  final CoreProvider? provider;
}

/// Finds Bots and Core from the customer's Blasto URL.
///
/// The entered origin may be Bots, Core or a shared base host. Sibling
/// `bots.` and `core.` hosts are tried when the first origin is not Bots.
Future<BlastoStack> resolveBlastoStack(
  String raw, [
  http.Client? client,
]) async {
  final entered = normalize(raw);
  final origin = Uri.parse(entered).origin;

  // Neither answer depends on the other.
  final botsHere = _isBots(entered, client);
  final coreHere = await _coreIssuer(origin, client);
  if (coreHere != null) {
    final bots = await botsHere
        ? entered
        : await _firstBots(_botsCandidates(entered).skip(1), client);
    if (bots == null) throw const FormatException('Blasto Bots was not found');
    return BlastoStack(blastoUrl: entered, botsUrl: bots, coreUrl: coreHere);
  }

  if (await botsHere) {
    final provider = await _coreFromBots(entered, client);
    return BlastoStack(
      blastoUrl: entered,
      botsUrl: entered,
      coreUrl: provider?.issuer,
      provider: provider,
    );
  }

  for (final candidate in _botsCandidates(entered).skip(1)) {
    if (await _isBots(candidate, client)) {
      final provider = await _coreFromBots(candidate, client);
      return BlastoStack(
        blastoUrl: entered,
        botsUrl: candidate,
        coreUrl: provider?.issuer,
        provider: provider,
      );
    }
  }

  for (final candidate in _coreCandidates(entered)) {
    final issuer = await _coreIssuer(Uri.parse(candidate).origin, client);
    if (issuer == null) continue;
    final bots = await _firstBots(_botsCandidates(candidate), client);
    if (bots != null) {
      return BlastoStack(blastoUrl: entered, botsUrl: bots, coreUrl: issuer);
    }
  }

  throw const FormatException('Blasto was not found');
}

List<String> _botsCandidates(String entered) {
  final uri = Uri.parse(entered);
  final host = uri.host;
  final found = <String>[entered];
  void add(String nextHost) {
    final next = _withHost(uri, nextHost);
    if (!found.contains(next)) found.add(next);
  }

  if (host.startsWith('core.')) {
    add('bots.${host.substring(5)}');
  } else if (!host.startsWith('bots.')) {
    final parts = host.split('.');
    if (parts.length >= 2 && parts.first == 'blasto') {
      add(['bots', ...parts.skip(1)].join('.'));
    }
    if (parts.length >= 3) add(['bots', ...parts.skip(1)].join('.'));
    add('bots.$host');
  }
  return found;
}

List<String> _coreCandidates(String entered) {
  final uri = Uri.parse(entered);
  final host = uri.host;
  final found = <String>[];
  void add(String nextHost) {
    final next = _withHost(uri, nextHost);
    if (next != entered && !found.contains(next)) found.add(next);
  }

  if (host.startsWith('bots.')) {
    add('core.${host.substring(5)}');
  } else if (!host.startsWith('core.')) {
    final parts = host.split('.');
    if (parts.length >= 2 && parts.first == 'blasto') {
      add(['core', ...parts.skip(1)].join('.'));
    }
    if (parts.length >= 3) add(['core', ...parts.skip(1)].join('.'));
    add('core.$host');
  }
  return found;
}

String _withHost(Uri uri, String host) =>
    uri.replace(host: host).toString().replaceFirst(RegExp(r'/+$'), '');

Future<String?> _firstBots(
  Iterable<String> candidates,
  http.Client? client,
) async {
  for (final candidate in candidates) {
    if (await _isBots(candidate, client)) return candidate;
  }
  return null;
}

Future<CoreProvider?> _coreFromBots(String bots, http.Client? client) async {
  if (!await coreEnabled(bots, client)) return null;
  try {
    return await discoverCore(bots, client);
  } on Exception {
    return null;
  }
}

Future<String?> _coreIssuer(String origin, http.Client? client) async {
  try {
    return (await CoreProvider.discover(origin, client)).issuer;
  } on Exception {
    return null;
  }
}

Future<bool> _isBots(String server, http.Client? client) async {
  for (final path in ['/api/auth/status', '/api/auth/session']) {
    final response = await _get(client, Uri.parse('$server$path'));
    if (response == null || response.statusCode != 200) continue;
    final body = _json(response);
    if (body['sso_enabled'] is bool || body['authenticated'] is bool) {
      return true;
    }
  }
  final state = await _get(client, Uri.parse('$server/api/state'));
  return state != null && [200, 401, 403, 302].contains(state.statusCode);
}

Future<http.Response?> _get(http.Client? client, Uri url) async {
  try {
    final req = http.Request('GET', url)
      ..followRedirects = false
      ..headers['Accept'] = 'application/json';
    return await (client?.send(req) ?? req.send())
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 20));
  } on Exception {
    return null;
  }
}

Json _json(http.Response response) {
  try {
    final body = jsonDecode(utf8.decode(response.bodyBytes));
    return body is Json ? body : {};
  } on FormatException {
    return {};
  }
}
