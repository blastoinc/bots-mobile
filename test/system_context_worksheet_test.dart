import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/questions.dart';
import 'package:bots_mobile/worksheets.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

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
  testWidgets('workspace sends a preview question reply', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(1100, 900);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
    await tap(t, find.text('Nova').first);
    await tap(t, find.text('Submit'));
    expect(find.text('Your answer · concise'), findsOneWidget);
    await tap(t, find.text('Settings').first);
    expect(find.text('System-Wide Learned Context'), findsNothing);
    expect(find.text('Planning worksheets'), findsNothing);
  });

  test('question wire formats, legacy prompts and defaults', () {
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
