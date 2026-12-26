import 'dart:convert';

import 'package:bots_mobile/chat_markdown.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/help_docs.dart';
import 'package:bots_mobile/help_screen.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Future<AppLocalizations> load(String code) =>
    AppLocalizations.delegate.load(Locale(code));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('both snapshots cover the same six citation IDs', () async {
    final en = frozenDocs(await load('en'));
    final es = frozenDocs(await load('es'));
    expect(en.map((a) => a.id).toSet(), hasLength(6));
    expect(es.map((a) => a.id), en.map((a) => a.id));
    for (final (i, article) in es.indexed) {
      expect(article.title, isNot(en[i].title));
      expect(article.body, isNot(en[i].body));
    }
  });

  test('authenticated localized requests and bounded Core response', () async {
    final requests = <http.Request>[];
    final api = Api('https://bots.example', 'Bearer test', MockClient((r) async {
      requests.add(r);
      return http.Response.bytes(utf8.encode(jsonEncode(
        r.method == 'GET'
            ? {
                'app_version': apiVersion,
                'articles': [
                  {'id': 'core-ai', 'title': 'Servidor', 'body': 'Guía'},
                ],
              }
            : {
                'answer': 'Conexión',
                'citations': [
                  {'id': 'core-ai', 'title': 'Core', 'category': 'IA'},
                  {'id': 'unknown'},
                ],
                'ai_configured': true,
                'provider': 'provider',
                'model': 'model',
                'extra': true,
              },
      )), 200);
    }));
    final client = HelpClient(api, await load('es'));
    final docs = await client.docs();
    expect(docs, hasLength(6));
    expect(docs[1].body, 'Guía');
    final answer = await client.ask([
      for (var i = 0; i < 25; i++) HelpMessage('m$i', user: i.isEven),
      HelpMessage('respuesta'),
      HelpMessage('x' * 4001, user: true),
    ]);
    expect(requests.first.url.toString(), 'https://bots.example/api/help/docs?lang=es');
    final post = requests.last;
    expect(post.method, 'POST');
    expect(post.url.path, '/api/help/ask');
    expect(post.headers['Authorization'], 'Bearer test');
    final data = jsonDecode(post.body) as Json;
    expect(data['language'], 'es');
    expect(data['platform'], 'mobile');
    expect(data['page'], 'help/assistant');
    final messages = data['messages'] as List;
    expect(messages, hasLength(24));
    expect(messages[22], {'role': 'assistant', 'content': 'respuesta'});
    expect(messages.last, {'role': 'user', 'content': 'x' * 4000});
    expect(answer.content, 'Conexión');
    expect(answer.aiConfigured, isTrue);
    expect(answer.provider, 'provider');
    expect(answer.model, 'model');
    expect(answer.citations.single, (id: 'core-ai', title: 'Core', category: 'IA'));
  });

  testWidgets('changing accounts clears help history and draft', (t) async {
    final mock = MockClient((r) async => http.Response('{}', 200));
    Future<void> showAccount(String session) async {
      await t.pumpWidget(MaterialApp(
        locale: const Locale('en'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: HelpScreen(Api('https://bots.example', session, mock)),
      ));
      await t.pumpAndSettle();
      await t.tap(find.text('Help Assistant'));
      await t.pumpAndSettle();
    }

    await showAccount('Bearer first');
    await t.enterText(find.byType(TextField).last, 'private question');
    await t.tap(find.byTooltip('Send'));
    await t.pumpAndSettle();
    expect(find.byType(ActionChip), findsWidgets);
    await t.enterText(find.byType(TextField).last, 'private draft');
    await showAccount('Bearer second');
    expect(find.text('private draft'), findsNothing);
    expect(find.text('private question'), findsNothing);
    expect(find.byType(ActionChip), findsNothing);
  });

  for (final code in ['en', 'es']) {
    final term = code == 'en' ? 'telemetry' : 'telemetria';
    test('old or unreachable server uses frozen excerpts in $code', () async {
      final api = Api('https://bots.example', 'Bearer test', MockClient((r) async {
        if (r.method == 'GET') return http.Response('', 404);
        throw http.ClientException('offline');
      }));
      final client = HelpClient(api, await load(code));
      expect(await client.docs(), same(client.frozen));
      final reply = await client.ask([HelpMessage(term, user: true)]);
      expect(reply.aiConfigured, isFalse);
      expect(reply.citations.single.id, 'browser-control');
      expect(client.frozen[3].body, contains(reply.content));
    });

    testWidgets('Help chat renders assistant Markdown in $code', (t) async {
      final strings = await load(code);
      final mock = MockClient((r) async {
        if (r.method == 'GET') return http.Response('', 404);
        return http.Response.bytes(
          utf8.encode(
            jsonEncode({
              'answer':
                  '# Help heading\n\n> Quoted note\n\n| Name | Status |\n| --- | --- |\n| Worker | Ready |\n\nUse ~~old~~ and **bold**.',
              'citations': [
                {'id': 'core-ai', 'title': 'Core', 'category': 'IA'},
              ],
              'ai_configured': true,
            }),
          ),
          200,
        );
      });
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(code),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: HelpScreen(Api('https://bots.example', 'Bearer test', mock)),
        ),
      );
      await t.pumpAndSettle();
      await t.tap(find.text(strings.helpAssistant));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '# Keep hashes');
      await t.tap(find.byTooltip(strings.send));
      await t.pumpAndSettle();
      expect(find.text('# Keep hashes'), findsOneWidget);
      expect(find.text('# Help heading'), findsNothing);
      expect(find.text('Help heading'), findsOneWidget);
      expect(find.text('> Quoted note'), findsNothing);
      expect(find.text('Quoted note'), findsOneWidget);
      expect(find.text('| Name | Status |'), findsNothing);
      expect(find.text('Worker'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);
      expect(find.textContaining('~~old~~', findRichText: true), findsNothing);
      expect(find.byType(ChatMarkdown), findsOneWidget);
    });

    testWidgets('search, filter and open an offline citation in $code', (t) async {
      final strings = await load(code);
      await t.pumpWidget(MaterialApp(
        locale: Locale(code),
        theme: theme(code == 'es'),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        home: const HelpScreen(null),
      ));
      await t.pumpAndSettle();
      expect(find.text(strings.helpStartTitle), findsOneWidget);
      await t.tap(find.text(strings.helpControlCategory));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, term);
      await t.pumpAndSettle();
      expect(find.text(strings.helpControlTitle), findsOneWidget);
      expect(find.text(strings.helpSupportTitle), findsNothing);
      await t.tap(find.text(strings.helpAssistant));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, term);
      await t.tap(find.byTooltip(strings.send));
      await t.pumpAndSettle();
      await t.tap(find.byType(ActionChip));
      await t.pumpAndSettle();
      expect(find.byType(HelpArticleScreen), findsOneWidget);
      expect(find.text(strings.helpControlTitle), findsOneWidget);
    });
  }
}
