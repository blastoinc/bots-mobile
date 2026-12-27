import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/questions.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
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
    // The answer goes into the chat, below the question.
    expect(find.text('concise'), findsOneWidget);
    expect(find.text('Submit'), findsNothing);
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
              'send_mode': 'queue',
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
      await store.send(Chat('nova', 'Nova', ''), 'a', 'm', null);
      expect(store.parents['reply'], 'm');
    },
  );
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
}
