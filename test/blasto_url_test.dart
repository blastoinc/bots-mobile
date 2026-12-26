import 'dart:convert';

import 'package:bots_mobile/blasto_url.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const bots = 'https://bots.example';
const core = 'https://core.example';
const configuration = {
  'issuer': core,
  'authorization_endpoint': '$core/authorize',
  'token_endpoint': '$core/token',
  'userinfo_endpoint': '$core/userinfo',
  'jwks_uri': '$core/.well-known/jwks.json',
  'end_session_endpoint': '$core/logout',
  'code_challenge_methods_supported': ['S256'],
};

http.Response reply(Object body, [int status = 200]) =>
    http.Response(jsonEncode(body), status);

void main() {
  late MockClient client;

  setUp(() {
    client = MockClient((r) async {
      return switch ('${r.url.origin}${r.url.path}') {
        '$bots/api/auth/status' => reply({
          'sso_enabled': true,
          'sso_login_url': '/api/auth/sso/login',
        }),
        '$bots/api/auth/sso/login' => http.Response(
          '',
          302,
          headers: {'location': '$core/authorize?client_id=bots'},
        ),
        '$core/.well-known/openid-configuration' => reply(configuration),
        _ => reply({}, 404),
      };
    });
  });

  test('resolves Bots from the Bots URL', () async {
    final stack = await resolveBlastoStack('bots.example', client);
    expect(stack.blastoUrl, bots);
    expect(stack.botsUrl, bots);
    expect(stack.coreUrl, core);
  });

  test('resolves Bots from the Core URL', () async {
    final stack = await resolveBlastoStack(core, client);
    expect(stack.blastoUrl, core);
    expect(stack.botsUrl, bots);
    expect(stack.coreUrl, core);
  });

  test('resolves sibling hosts from a base Blasto URL', () async {
    final stack = await resolveBlastoStack('blasto.example', client);
    expect(stack.blastoUrl, 'https://blasto.example');
    expect(stack.botsUrl, bots);
    expect(stack.coreUrl, core);
  });
}
