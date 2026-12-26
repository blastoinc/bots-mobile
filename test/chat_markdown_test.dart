import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/chat_markdown.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/plain_error_note.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json catalog(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync()) as Json;

const markdown = '''
# Report
## Findings
- First item
- Second item
1. Numbered one
2. Numbered two
> Quoted finding
| Name | Status |
| --- | --- |
| Worker | Ready |
Use **bold** and *italic* plus `code` and ~~old~~.
```
print(1)
```
See [Blasto](https://blasto.dev).
''';

const authDump =
    'Blasto Core blocked exit code 1: CODEX_HOME is not set. Not logged in. {"error":"oauth"}';
const workerDump =
    'Blasto Core blocked exit code 1: process failed with stderr dump';
const jsonDump = '{"error":"upstream failed","message":"exit 1"}';

Map<String, Object?> saved(List<Map<String, Object?>> messages) => {
  'chats': [
    {
      'id': 'atlas',
      'name': 'Atlas',
      'role': 'Research and planning',
      'pin': true,
    },
  ],
  'messages': {'atlas': messages},
};

Future<void> start(
  WidgetTester t, {
  required List<Map<String, Object?>> messages,
  String language = 'en',
}) async {
  t.view.devicePixelRatio = 1;
  t.view.physicalSize = const Size(1100, 1200);
  addTearDown(t.view.reset);
  SharedPreferences.setMockInitialValues({
    'preview': true,
    'locale': language,
    'data:demo': jsonEncode(saved(messages)),
  });
  await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
  await t.pumpAndSettle();
}

void expectMarkdown(WidgetTester t) {
  expect(find.text('# Report'), findsNothing);
  expect(find.text('## Findings'), findsNothing);
  expect(find.text('Report'), findsOneWidget);
  expect(find.text('Findings'), findsOneWidget);
  expect(find.text('- First item'), findsNothing);
  expect(find.text('First item'), findsOneWidget);
  expect(find.text('Second item'), findsOneWidget);
  expect(find.text('Numbered one'), findsOneWidget);
  expect(find.text('Numbered two'), findsOneWidget);
  expect(find.textContaining('**bold**', findRichText: true), findsNothing);
  expect(find.textContaining('bold', findRichText: true), findsWidgets);
  expect(find.textContaining('italic', findRichText: true), findsWidgets);
  expect(find.textContaining('`code`'), findsNothing);
  expect(find.textContaining('code', findRichText: true), findsWidgets);
  expect(find.text('> Quoted finding'), findsNothing);
  expect(find.text('Quoted finding'), findsOneWidget);
  expect(find.text('| Name | Status |'), findsNothing);
  expect(find.text('Name'), findsOneWidget);
  expect(find.text('Status'), findsOneWidget);
  expect(find.text('Worker'), findsOneWidget);
  expect(find.text('Ready'), findsOneWidget);
  expect(find.textContaining('~~old~~', findRichText: true), findsNothing);
  expect(find.textContaining('old', findRichText: true), findsWidgets);
  expect(find.text('print(1)'), findsOneWidget);
  expect(find.textContaining('[Blasto]', findRichText: true), findsNothing);
  expect(find.textContaining('See Blasto', findRichText: true), findsWidgets);
  expect(find.byType(ChatMarkdown), findsWidgets);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('plainErrorNote rewrites raw Core dumps and keeps ordinary text', () {
    final en = lookupAppLocalizations(const Locale('en'));
    final es = lookupAppLocalizations(const Locale('es'));
    expect(plainErrorNote(authDump, en), en.noteProviderSignedOut);
    expect(plainErrorNote(workerDump, en), en.noteWorkerFailed);
    expect(plainErrorNote(jsonDump, en), en.noteWorkerFailed);
    expect(
      plainErrorNote('{"error":"OAuth token expired"}', en),
      en.noteProviderSignedOut,
    );
    expect(plainErrorNote('Blasto Core timed out.', en), en.noteSlow);
    expect(
      plainErrorNote('Please review the report.', en),
      'Please review the report.',
    );
    expect(
      plainErrorNote('[Blasto](https://blasto.dev)', en),
      '[Blasto](https://blasto.dev)',
    );
    expect(plainErrorNote('<https://blasto.dev>', en), '<https://blasto.dev>');
    expect(plainErrorNote(authDump, es), es.noteProviderSignedOut);
    expect(plainErrorNote(workerDump, es), es.noteWorkerFailed);
    expect(catalog('en')['noteProviderSignedOut'], en.noteProviderSignedOut);
    expect(catalog('es')['noteWorkerFailed'], es.noteWorkerFailed);
  });

  test('parseMarkdown reads headings, lists, quotes, tables, code and links', () {
    final blocks = parseMarkdown(markdown);
    expect(blocks.whereType<MdHeading>().map((b) => b.text), [
      'Report',
      'Findings',
    ]);
    expect(blocks.whereType<MdList>().map((b) => b.items), [
      ['First item', 'Second item'],
      ['Numbered one', 'Numbered two'],
    ]);
    expect(
      blocks.whereType<MdQuote>().single.blocks.whereType<MdParagraph>().single.text,
      'Quoted finding',
    );
    final table = blocks.whereType<MdTable>().single;
    expect(table.headers, ['Name', 'Status']);
    expect(table.rows, [
      ['Worker', 'Ready'],
    ]);
    expect(blocks.whereType<MdCode>().single.text, 'print(1)');
    expect(
      blocks.whereType<MdParagraph>().any((b) => b.text.contains('[Blasto]')),
      isTrue,
    );
    expect(
      blocks.whereType<MdParagraph>().any((b) => b.text.contains('~~old~~')),
      isTrue,
    );
    final continued = parseMarkdown(
      '3. Restart the service\n4. Verify the result',
    );
    expect(continued.whereType<MdList>().single.start, 3);
    expect(continued.whereType<MdList>().single.items, [
      'Restart the service',
      'Verify the result',
    ]);
  });

  testWidgets('underscores in identifiers and balanced link URLs stay intact', (
    t,
  ) async {
    await start(
      t,
      messages: [
        {
          'id': 'ids',
          'sender': 'Atlas',
          'text': 'Use app_en.arb and app_es.arb. See [Function](https://en.wikipedia.org/wiki/Function_(mathematics)).',
        },
      ],
    );
    expect(
      find.textContaining('app_en.arb and app_es.arb', findRichText: true),
      findsOneWidget,
    );
    expect(find.textContaining('appen.arb', findRichText: true), findsNothing);
    expect(
      find.textContaining('See Function', findRichText: true),
      findsOneWidget,
    );
    expect(
      find.textContaining('(mathematics)', findRichText: true),
      findsNothing,
    );
  });

  for (final language in ['en', 'es']) {
    testWidgets('channel and thread render Markdown in $language', (t) async {
      await start(
        t,
        language: language,
        messages: [
          {'id': 'root', 'sender': 'Atlas', 'text': markdown},
          {
            'id': 'reply',
            'sender': 'Atlas',
            'text': '## Thread heading\n- Thread item',
            'parent_id': 'root',
          },
          {
            'id': 'mine',
            'sender': 'You',
            'sender_type': 'user',
            'text': '# Keep hashes',
          },
        ],
      );
      expectMarkdown(t);
      expect(find.text('# Keep hashes'), findsOneWidget);

      await t.tap(find.text('Report'));
      await t.pumpAndSettle();
      expect(find.text(catalog(language)['thread'] as String), findsOneWidget);
      expect(find.text('## Thread heading'), findsNothing);
      expect(find.text('Thread heading'), findsOneWidget);
      expect(find.text('- Thread item'), findsNothing);
      expect(find.text('Thread item'), findsOneWidget);
    });

    testWidgets('legacy Core notes render as plain language in $language', (
      t,
    ) async {
      final strings = catalog(language);
      await start(
        t,
        language: language,
        messages: [
          {'id': 'auth', 'sender': 'Atlas', 'text': authDump},
          {'id': 'fail', 'sender': 'System', 'text': workerDump},
          {'id': 'thread-root', 'sender': 'Atlas', 'text': 'Open this thread'},
          {
            'id': 'thread-error',
            'sender': 'System',
            'text': jsonDump,
            'parent_id': 'thread-root',
          },
        ],
      );
      expect(find.text(authDump), findsNothing);
      expect(find.text(workerDump), findsNothing);
      expect(
        find.text(strings['noteProviderSignedOut'] as String),
        findsOneWidget,
      );
      expect(find.text(strings['noteWorkerFailed'] as String), findsOneWidget);

      await t.tap(find.text('Open this thread'));
      await t.pumpAndSettle();
      expect(find.text(jsonDump), findsNothing);
      expect(find.text(strings['noteWorkerFailed'] as String), findsWidgets);
    });
  }
}
