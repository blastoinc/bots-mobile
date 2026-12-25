import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/features.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/questions.dart';
import 'package:bots_mobile/system_context.dart';
import 'package:bots_mobile/worksheets.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const entry = <String, dynamic>{
  'id': 'a/b',
  'category': 'goal',
  'content': 'Ship',
  'source_service': 'Blasto Core',
  'source_ref': 'ref',
  'confidence': 0.9,
  'pinned': true,
  'active': true,
  'updated_at': '2026-12-22',
  'version': 2,
};
const question = <String, dynamic>{
  'question': 'Style?',
  'input_type': 'select',
  'allow_custom': true,
  'options': [
    {
      'value': 'a',
      'label': 'Short',
      'description': 'One line',
      'recommended': true,
    },
    {'value': 'b', 'label': 'Long'},
  ],
};

Future<void> tap(WidgetTester t, Finder f) async {
  await t.pumpAndSettle();
  await t.ensureVisible(f);
  await t.tap(f);
  await t.pumpAndSettle();
}

void main() {
  testWidgets(
    'workspace sends a preview question reply and opens both settings panels',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1100, 900);
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'preview': true});
      await t.pumpWidget(
        Bots(await SharedPreferences.getInstance(), features: Features.all),
      );
      await t.pumpAndSettle();
      await tap(t, find.text('Nova').first);
      await tap(t, find.text('Submit'));
      expect(find.text('Your answer · concise'), findsOneWidget);
      await tap(t, find.text('Settings').first);
      await tap(t, find.text('System-Wide Learned Context'));
      expect(find.byType(SystemContextPanel), findsOneWidget);
      await tap(t, find.byType(CloseButton));
      await tap(t, find.text('Planning worksheets'));
      expect(find.text('Release plan'), findsOneWidget);
    },
  );

  test('system context preserves current and legacy mobile source IDs', () {
    for (final id in ['bots-mobile', 'bots-app', 'vibe-mobile', 'vibe-app']) {
      final row = {...entry, 'source_service': id};
      expect(SystemContextEntry.read(row).json, row);
    }
  });

  test('context and question wire formats, legacy prompts and defaults', () {
    expect(SystemContextEntry.read(entry).json, entry);
    expect(StructuredQuestion.read(question).json, question);
    expect(StructuredQuestion.read('Why?').inputType, 'text');
    expect(
      StructuredQuestion.read({...question, 'default_value': 'b'}).initial,
      'b',
    );
    for (final raw in [
      {'human_question': question},
      {'kind': 'human_question', 'prompt': question},
      question,
    ]) {
      final message = Message.read({'id': 'm', ...raw});
      expect(
        Message.read(message.json).question!.options.first.description,
        'One line',
      );
    }
    expect(Message.read({'id': 'm', 'text': 'Hi'}).question, isNull);
    expect(
      Message.read({'id': 'm', 'human_question': 'Name?'}).question!.question,
      'Name?',
    );
  });
  test(
    'refresh preserves structured questions and associates replies',
    () async {
      SharedPreferences.setMockInitialValues({});
      final api = Api(
        'https://bots.example',
        '',
        MockClient((r) async {
          if (r.method == 'POST') {
            expect(jsonDecode(r.body), {
              'text': 'a',
              'parent_id': 'm',
              'model': 'auto',
            });
            return http.Response('{"id":"reply"}', 200);
          }
          return http.Response(
            jsonEncode([
              {'id': 'm', 'sender': 'Nova', ...question},
            ]),
            200,
          );
        }),
      );
      final store = Conversations(await SharedPreferences.getInstance(), api);
      await store.refresh('nova');
      expect(store.history('nova').single.question!.initial, 'a');
      await store.send(Chat('nova', 'Nova', ''), 'a', 'm', null, null);
      expect(store.parents['reply'], 'm');
    },
  );
  test(
    'context endpoints preserve session, filters, peers and encoded ids',
    () async {
      final requests = <http.Request>[];
      final client = SystemContextClient(
        Api(
          'https://bots.example',
          'Bearer test',
          MockClient((r) async {
            requests.add(r);
            expect(r.headers['Authorization'], 'Bearer test');
            expect(r.headers['X-API-Version'], '2026-12-22');
            return http.Response(
              jsonEncode({
                'entries': [entry],
                'settings': {
                  'auto_learn': true,
                  'peers': {'core_url': 'https://core.example'},
                },
              }),
              200,
            );
          }),
        ),
      );
      expect((await client.load('goal', 'a & b', true)).single.content, 'Ship');
      expect(requests.single.url.queryParameters, {
        'q': 'a & b',
        'category': 'goal',
        'include_forgotten': 'true',
      });
      await client.save(entry);
      await client.save({'pinned': false}, 'a/b');
      await client.forget('a/b');
      await client.configure({'auto_learn': false});
      await client.sync();
      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'GET /api/context/system',
        'POST /api/context/system/learn',
        'PATCH /api/context/system/a%2Fb',
        'DELETE /api/context/system/a%2Fb',
        'PUT /api/context/system/settings',
        'POST /api/context/system/sync',
      ]);
      expect(jsonDecode(requests[1].body), {'entry': entry, 'explicit': true});
      expect(
        jsonDecode(requests[4].body)['peers']['core_url'],
        'https://core.example',
      );
    },
  );
  test('worksheet creation, list, detail, submit and Markdown', () async {
    final requests = <http.Request>[];
    late Json data;
    final client = WorksheetClient(
      Api(
        'https://bots.example',
        '',
        MockClient((r) async {
          requests.add(r);
          if (r.method == 'POST' && r.url.path.endsWith('worksheets')) {
            data = {'id': 'one', ...jsonDecode(r.body) as Json};
          }
          return http.Response(
            jsonEncode(
              r.method == 'GET' && r.url.path.endsWith('worksheets')
                  ? [data]
                  : {'worksheet': data},
            ),
            200,
          );
        }),
      ),
    );
    final created = await client.create('Plan');
    expect((await client.list()).single.id, created.id);
    final sheet = await client.get('one');
    sheet.answers.addAll({
      'checks': ['tests', 'Other'],
      'release': 'pilot',
    });
    expect(PlanningWorksheet.read(sheet.json).json, sheet.json);
    final md = exportWorksheetMarkdown(sheet);
    expect(md, startsWith('# Plan'));
    expect(md, contains('## Validation'));
    expect(md, contains('Automated tests, Other'));
    expect(md, contains('Unanswered'));
    await client.submit(sheet, {'checks': 'Soon'});
    expect(requests.last.url.path, '/api/worksheets/one/submit');
    expect(jsonDecode(requests.last.body), {
      'answers': sheet.answers,
      'notes': {'checks': 'Soon'},
    });
  });
  testWidgets('manage context and filter forgotten entries in preview', (
    t,
  ) async {
    final client = SystemContextClient(null);
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: SystemContextPanel(client),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('Auto-learn'));
    expect(client.settings['auto_learn'], true);
    await tap(t, find.text('Add context'));
    await t.enterText(find.byType(TextFormField), 'Draft');
    await tap(t, find.text('Save'));
    expect(find.text('Draft'), findsOneWidget);
    await tap(t, find.byTooltip('Pin').first);
    expect(find.byTooltip('Unpin'), findsOneWidget);
    await tap(t, find.text('Edit').first);
    await t.enterText(find.byType(TextFormField), 'Revised');
    await tap(t, find.text('Save'));
    expect(find.text('Revised'), findsOneWidget);
    await tap(t, find.text('Forget').first);
    expect(find.text('Revised'), findsNothing);
    await tap(t, find.text('Include forgotten'));
    expect(find.text('Revised'), findsOneWidget);
    await t.enterText(find.byType(TextField), 'revi');
    await t.pump(const Duration(milliseconds: 350));
    await t.pumpAndSettle();
    expect(find.byType(Card), findsOneWidget);
    await tap(t, find.text('Restore'));
    expect(find.byTooltip('Unpin'), findsOneWidget);
  });
  for (final type in ['select', 'multiselect', 'text']) {
    testWidgets('answer $type in chat', (t) async {
      String? answer;
      final q = StructuredQuestion.read(
        type == 'text' ? 'Style?' : {...question, 'input_type': type},
      );
      await t.pumpWidget(
        MaterialApp(
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          home: Scaffold(
            body: QuestionCard(q, (v) async {
              answer = v;
              return true;
            }),
          ),
        ),
      );
      if (type == 'select') {
        await tap(t, find.byType(DropdownButton<String>));
        await tap(t, find.text('Long').last);
        expect(
          t
              .widget<DropdownButton<String>>(
                find.byType(DropdownButton<String>),
              )
              .value,
          'b',
        );
      }
      if (type == 'multiselect') {
        expect(
          t.widget<CheckboxListTile>(find.byType(CheckboxListTile).first).value,
          true,
        );
        await tap(t, find.text('Long'));
      }
      await t.enterText(find.byType(TextField), 'Other');
      await t.pump();
      await tap(t, find.text('Submit'));
      expect(answer, type == 'multiselect' ? 'a, b, Other' : 'Other');
      expect(find.text('Submitted'), findsOneWidget);
    });
  }
  testWidgets('jump, answer, copy draft and apply worksheet defaults', (
    t,
  ) async {
    String? copied;
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') copied = call.arguments['text'];
        return null;
      },
    );
    final client = WorksheetClient(null);
    await t.pumpWidget(
      MaterialApp(
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        home: WorksheetsPanel(client),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.text('Release plan'));
    expect(find.text('2 of 3 answered'), findsOneWidget);
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      2 / 3,
    );
    expect(find.textContaining('Pilot · Recommended'), findsOneWidget);
    final heading = find.text('Validation').last;
    final before = t.getTopLeft(heading).dy;
    await tap(t, find.text('Validation').first);
    expect(t.getTopLeft(heading).dy, lessThan(before));
    await tap(t, find.text('Peer review'));
    final answer = find.widgetWithText(TextField, 'Answer');
    await t.ensureVisible(answer);
    await t.enterText(answer, 'No regressions');
    await t.pump();
    expect(find.text('3 of 3 answered'), findsOneWidget);
    await t.enterText(find.byType(TextFormField).last, 'Before release');
    await tap(t, find.byTooltip('Copy Markdown'));
    expect(copied, contains('Automated tests, Peer review'));
    expect(copied, contains('Before release'));
    await tap(t, find.text('Submit & Apply Decisions'));
    expect(find.text('Submitted'), findsOneWidget);
    final saved = await client.get('preview');
    expect(saved.status, 'submitted');
    expect(saved.answers['success'], 'No regressions');
  });
}
