import 'dart:convert';
import 'dart:typed_data';

import 'package:bots_mobile/attachment_widgets.dart';
import 'package:bots_mobile/attachments.dart';
import 'package:bots_mobile/chat_markdown.dart';
import 'package:bots_mobile/composer.dart';
import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/shared_panel.dart';
import 'package:bots_mobile/shared_spaces.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const mb = 1024 * 1024;

const stored = {
  'id': 'f1',
  'name': 'bundle.tar.gz',
  'content_type': 'application/gzip',
  'size_bytes': 3 * mb,
  'category': 'archive',
  'download_url': '/api/attachments/f1',
  'entry_count': 12,
  'created_at': '2026-01-02T03:04:05Z',
};

const measured = {
  'model': 'Claude Sonnet',
  'context_window': 200000,
  'reply_budget': 16384,
  'input_budget': 183616,
  'used_tokens': 33051,
  'utilization_pct': 18,
  'level': 'low',
  'sections': {'system': 1},
  'memories_included': 3,
  'memories_total': 9,
  'files_included': 2,
  'files_total': 4,
  'recent_messages': 20,
  'summarized_messages': 35,
};

PendingAttachment file(String name, [int size = 10]) => PendingAttachment(
  name: name,
  size: size,
  read: () async => utf8.encode('content of $name'),
);

List<AttachmentProblem> problems(
  List<PendingAttachment> files, {
  List<PendingAttachment> existing = const [],
}) => [
  for (final e in validateAttachmentSelection(files, existing: existing))
    e.problem,
];

http.Response reply(Object body, [int status = 200]) =>
    http.Response.bytes(utf8.encode(jsonEncode(body)), status);

Api server(Future<http.Response> Function(http.Request) handler) =>
    Api('https://bots.example', 'Bearer test', MockClient(handler));

Widget app(Widget home, [String language = 'en']) => MaterialApp(
  locale: Locale(language),
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  home: home,
);

Future<void> attach(
  WidgetTester t, [
  String button = 'Attach files',
  String source = 'Choose files',
]) async {
  await t.tap(find.byTooltip(button));
  await t.pumpAndSettle();
  await t.tap(find.text(source));
  await t.pumpAndSettle();
}

void main() {
  group('policy', () {
    const allowed = {
      AttachmentCategory.image: (
        10,
        'png jpg jpeg webp gif bmp avif heic heif',
      ),
      AttachmentCategory.pdf: (25, 'pdf'),
      AttachmentCategory.document: (15, 'docx pptx rtf odt odp epub'),
      AttachmentCategory.spreadsheet: (15, 'xlsx ods csv tsv'),
      AttachmentCategory.text: (
        5,
        'txt log md markdown json yaml yml toml ini cfg conf properties diff '
            'patch ts tsx css scss less sql graphql go rs java kt swift c h cpp '
            'hpp cs dart',
      ),
      AttachmentCategory.audio: (25, 'mp3 wav m4a ogg flac aac'),
      AttachmentCategory.video: (25, 'mp4 mov webm mkv'),
      AttachmentCategory.archive: (
        25,
        'zip tar gz tar.gz tgz bz2 tar.bz2 xz tar.xz 7z',
      ),
    };
    for (final MapEntry(key: category, value: (limit, extensions))
        in allowed.entries) {
      test('allows ${category.name} files up to $limit MB', () {
        for (final extension in extensions.split(' ')) {
          final name = 'My.File.$extension';
          expect(attachmentCategory(name), category, reason: name);
          expect(problems([file(name, limit * mb)]), isEmpty, reason: name);
          final error = validateAttachmentSelection([
            file(name, limit * mb + 1),
          ]).single;
          expect(error.problem, AttachmentProblem.tooLarge, reason: name);
          expect(error.limit, limit);
          expect(error.name, name);
        }
      });
    }

    test('blocks risky types and rejects unknown ones', () {
      for (final extension
          in 'exe sh bat ps1 js py html svg docm xlsm pptm lnk dmg iso jar'
              .split(' ')) {
        expect(
          problems([file('a.$extension'), file('B.PDF.${extension.toUpperCase()}')]),
          [AttachmentProblem.blocked, AttachmentProblem.blocked],
          reason: extension,
        );
      }
      expect(problems([file('tool.exe. ')]), [AttachmentProblem.blocked]);
      for (final name in ['README', 'a.unknown', 'archive.rar']) {
        expect(problems([file(name)]), [AttachmentProblem.unsupported]);
      }
    });

    test('compound archive suffixes win over the last extension', () {
      expect(attachmentExtension('Site.Backup.TAR.GZ'), '.tar.gz');
      expect(attachmentExtension('a.tar.bz2'), '.tar.bz2');
      expect(attachmentExtension('a.tar.xz'), '.tar.xz');
      expect(attachmentExtension('a.b.gz'), '.gz');
      expect(attachmentExtension('none'), '');
      expect(file('a.tar.gz').contentType, 'application/gzip');
      expect(file('clip.webm').contentType, 'video/webm');
      expect(file('photo.JPG').contentType, 'image/jpeg');
    });

    test('rejects empty files, more than 10 files and more than 50 MB', () {
      expect(problems([file('a.txt', 0)]), [AttachmentProblem.empty]);
      final ten = [for (var i = 0; i < 10; i++) file('$i.txt')];
      expect(problems(ten), isEmpty);
      expect(problems([file('x.txt')], existing: ten), [
        AttachmentProblem.tooMany,
      ]);
      final half = file('a.pdf', 25 * mb);
      expect(problems([half, half]), isEmpty);
      expect(problems([file('x.txt', 1)], existing: [half, half]), [
        AttachmentProblem.totalTooLarge,
      ]);
    });

    test('server policy overrides limits and defaults missing fields', () {
      final policy = AttachmentPolicy.fromJson({
        'max_attachments_per_message': 2,
        'categories': {
          'text': {
            'max_bytes': mb,
            'types': [
              {
                'content_type': 'text/plain',
                'extensions': ['.txt'],
              },
            ],
          },
        },
        'blocked_extensions': ['.new'],
      });
      expect(policy.maxFiles, 2);
      expect(policy.maxTotalBytes, 50 * mb);
      expect(policy.limits, {'.txt': mb});
      expect(policy.blocked, containsAll(['.new', '.exe']));
      expect(
        AttachmentPolicy.fromJson({}).limits,
        AttachmentPolicy.standard.limits,
      );
    });
  });

  group('parsing', () {
    test('messages keep attachments and accept their absence', () {
      final legacy = Message.read({'id': 'm', 'text': 'Hi'});
      expect(legacy.attachments, isEmpty);
      expect(legacy.json.containsKey('attachments'), isFalse);
      final message = Message.read({
        'id': 'm',
        'attachments': [stored, 'ignored'],
      });
      expect(message.text, '');
      final restored = Message.read(
        jsonDecode(jsonEncode(message.json)) as Json,
      ).attachments.single;
      expect(restored.id, 'f1');
      expect(restored.name, 'bundle.tar.gz');
      expect(restored.contentType, 'application/gzip');
      expect(restored.size, 3 * mb);
      expect(restored.category, 'archive');
      expect(restored.url, '/api/attachments/f1');
      expect(restored.extractedFileCount, 12);
      final minimal = AttachmentRef.fromJson({'id': 'x'});
      expect(minimal.extractedFileCount, isNull);
      expect(minimal.url, '/api/attachments/x');
      expect(SpaceMessage.fromJson({}).attachments, isEmpty);
    });

    test('context usage is optional and ignores unknown fields', () {
      final usage = ContextUsage.read(measured)!;
      expect(usage.model, 'Claude Sonnet');
      expect(usage.contextWindow, 200000);
      expect(usage.replyBudget, 16384);
      expect(usage.inputBudget, 183616);
      expect(usage.usedTokens, 33051);
      expect(usage.utilizationPct, 18);
      expect(usage.level, 'low');
      expect((usage.memoriesIncluded, usage.memoriesTotal), (3, 9));
      expect((usage.filesIncluded, usage.filesTotal), (2, 4));
      expect((usage.recentMessages, usage.summarizedMessages), (20, 35));
      expect(ContextUsage.read(null), isNull);
      expect(ContextUsage.read(<String, dynamic>{}), isNull);
      expect(ContextUsage.read({'utilization_pct': 5})!.filesTotal, 0);
    });
  });

  group('API', () {
    test('uploads multipart data and reads files with the session', () async {
      final requests = <http.Request>[];
      final api = server((r) async {
        requests.add(r);
        return switch (r.url.path) {
          '/api/attachments' => reply({'attachment': stored}, 201),
          '/api/attachments/f1' => http.Response.bytes([1, 2, 3], 200),
          '/api/attachments/policy' => reply({'max_total_bytes': 5}),
          _ => reply({'ok': true, 'context_usage': measured}),
        };
      });
      final uploaded = await api.uploadAttachment(
        name: 'bundle.tar.gz',
        bytes: utf8.encode('payload'),
        contentType: 'application/gzip',
        threadId: 'a',
      );
      expect(uploaded.id, 'f1');
      final upload = requests.single;
      expect(upload.method, 'POST');
      expect(upload.headers['Authorization'], 'Bearer test');
      expect(
        upload.headers['content-type'],
        startsWith('multipart/form-data; boundary='),
      );
      final body = utf8.decode(upload.bodyBytes);
      expect(body, contains('name="file"; filename="bundle.tar.gz"'));
      expect(body, contains('application/gzip'));
      expect(body, contains('payload'));
      expect(body, contains('name="thread_id"'));
      expect(body, isNot(contains('space_id')));

      expect(await api.downloadAttachment('f1'), [1, 2, 3]);
      expect(requests.last.headers['Authorization'], 'Bearer test');
      expect(
        api.attachmentUrl('a/b', inline: true).toString(),
        'https://bots.example/api/attachments/a%2Fb?inline=1',
      );
      expect((await api.fetchAttachmentPolicy()).maxTotalBytes, 5);
      final usage = await api.fetchThreadContext('a', parentId: 'm');
      expect(usage!.utilizationPct, 18);
      expect(
        requests.last.url.toString(),
        'https://bots.example/api/threads/a/context?parent_id=m',
      );
    });

    test('rejected uploads keep the server explanation', () async {
      for (final error in <Object>[
        'Blocked.',
        {'code': 'x', 'message': 'Blocked.'},
      ]) {
        final api = server((_) async => reply({'error': error}, 400));
        await expectLater(
          api.uploadAttachment(
            name: 'a.txt',
            bytes: [1],
            contentType: 'text/plain',
          ),
          throwsA(
            isA<ApiException>()
                .having((e) => e.statusCode, 'status', 400)
                .having((e) => e.serverMessage, 'message', 'Blocked.'),
          ),
        );
      }
    });

    test('threads send attachment IDs and store reported usage', () async {
      TestWidgetsFlutterBinding.ensureInitialized();
      SharedPreferences.setMockInitialValues({});
      final requests = <http.Request>[];
      var usage = true;
      final api = server((r) async {
        requests.add(r);
        final context = {if (usage) 'context_usage': measured};
        if (r.method == 'POST') return reply({'id': 'm', ...context});
        if (r.url.path.endsWith('/context')) return reply({}, 404);
        return reply({
          'messages': [
            {
              'id': 'm',
              'sender_type': 'user',
              'text': '',
              'attachments': [stored],
            },
          ],
          ...context,
        });
      });
      final store = Conversations(await SharedPreferences.getInstance(), api);
      final chat = Chat('a', 'Atlas', '');
      await store.send(chat, '', 'p', null, attachmentIds: ['f1']);
      expect(jsonDecode(requests.single.body), {
        'text': '',
        'attachment_ids': ['f1'],
        'parent_id': 'p',
        'send_mode': 'queue',
        'model': 'auto',
      });
      expect(store.usage[('a', 'p')]!.utilizationPct, 18);
      expect(store.usage[('a', null)], isNull);
      await store.refresh('a');
      expect(store.history('a').single.attachments.single.id, 'f1');
      expect(store.usage[('a', null)]!.utilizationPct, 18);

      // Older servers report nothing and are asked only once.
      usage = false;
      await store.refresh('b');
      requests.clear();
      await store.loadUsage('b', null);
      await store.loadUsage('b', null);
      expect(requests, hasLength(1));
      expect(store.usage[('b', null)], isNull);
      await store.send(chat, 'Hi', null, null);
      expect(jsonDecode(requests.last.body), {
        'text': 'Hi',
        'send_mode': 'queue',
        'model': 'auto',
      });
    });
  });

  group('composer', () {
    testWidgets('attaches several files, removes one and sends without text', (
      t,
    ) async {
      final uploads = <String>[];
      var failing = true;
      final api = server((r) async {
        if (r.url.path.endsWith('/policy')) return reply({}, 500);
        final body = utf8.decode(r.bodyBytes);
        final name = RegExp('filename="(.*?)"').firstMatch(body)![1]!;
        uploads.add(name);
        if (failing && name == 'c.csv') return reply({'error': 'Damaged.'}, 400);
        return reply({
          'attachment': {...stored, 'id': 'id-$name', 'name': name},
        }, 201);
      });
      final sent = <(String, List<String>)>[];
      await t.pumpWidget(
        app(
          Scaffold(
            body: Composer(
              api,
              Chat('a', 'Atlas', ''),
              (text, _, {attachmentIds = const []}) async {
                sent.add((text, attachmentIds));
                return true;
              },
              threadId: 'a',
              pick: (source) async {
                expect(source, AttachmentSource.files);
                return [file('a.pdf', 2 * mb), file('b.txt'), file('c.csv')];
              },
            ),
          ),
        ),
      );
      await t.tap(find.byTooltip('Send'));
      await t.pumpAndSettle();
      expect(sent, isEmpty);

      await attach(t);
      expect(find.byType(Chip), findsNWidgets(3));
      expect(find.text('a.pdf · 2 MB'), findsOneWidget);
      await t.tap(find.byTooltip('Remove b.txt'));
      await t.pumpAndSettle();
      expect(find.byType(Chip), findsNWidgets(2));

      await t.tap(find.byTooltip('Send'));
      await t.pumpAndSettle();
      expect(find.text('c.csv · Damaged.'), findsOneWidget);
      expect(find.byType(Chip), findsNWidgets(2));
      expect(sent, isEmpty);

      // A retry sends only the file that is still missing.
      failing = false;
      await t.tap(find.byTooltip('Send'));
      await t.pumpAndSettle();
      expect(uploads, ['a.pdf', 'c.csv', 'c.csv']);
      expect(sent.single.$1, '');
      expect(sent.single.$2, ['id-a.pdf', 'id-c.csv']);
      expect(find.byType(Chip), findsNothing);
    });

    for (final (language, button, source, message) in [
      (
        'en',
        'Attach files',
        'Choose photos',
        'run.exe · This file type is blocked for safety.',
      ),
      (
        'es',
        'Adjuntar archivos',
        'Elegir fotos',
        'run.exe · Este tipo de archivo está bloqueado por seguridad.',
      ),
    ]) {
      testWidgets('explains a blocked file in $language', (t) async {
        await t.pumpWidget(
          app(
            Scaffold(
              body: Composer(
                server((_) async => reply({})),
                Chat('a', 'Atlas', ''),
                (_, _, {attachmentIds = const []}) async => true,
                pick: (picked) async {
                  expect(picked, AttachmentSource.photos);
                  return [file('run.exe')];
                },
              ),
            ),
            language,
          ),
        );
        await t.pumpAndSettle();
        await attach(t, button, source);
        expect(find.text(message), findsOneWidget);
        expect(find.byType(Chip), findsNothing);
      });
    }

    testWidgets('reports servers without attachment support', (t) async {
      await t.pumpWidget(
        app(
          Scaffold(
            body: Composer(
              server((_) async => reply({}, 404)),
              Chat('a', 'Atlas', ''),
              (_, _, {attachmentIds = const []}) async => true,
              pick: (_) async => [file('a.txt')],
            ),
          ),
        ),
      );
      await attach(t);
      expect(
        find.text('This server does not support attachments yet.'),
        findsOneWidget,
      );
    });
  });

  testWidgets('message files show details and download on tap', (t) async {
    final saved = <(String, Uint8List)>[];
    final api = server((r) async {
      expect(r.url.path, '/api/attachments/f1');
      return http.Response.bytes([7], 200);
    });
    await t.pumpWidget(
      app(
        Scaffold(
          body: AttachmentChips(
            [AttachmentRef.fromJson(stored)],
            api,
            save: (file, bytes) async {
              saved.add((file.name, bytes));
              return true;
            },
          ),
        ),
      ),
    );
    expect(find.text('bundle.tar.gz'), findsOneWidget);
    expect(find.text('3 MB · Files inside: 12'), findsOneWidget);
    await t.tap(find.byType(ActionChip));
    await t.pumpAndSettle();
    expect(saved.single.$1, 'bundle.tar.gz');
    expect(saved.single.$2, [7]);
    expect(find.text('File saved'), findsOneWidget);
  });

  testWidgets('context indicator shows only the server numbers', (t) async {
    for (final (language, label, memories) in [
      ('en', 'Context 18%', 'Memories: 3 of 9'),
      ('es', 'Contexto 18%', 'Memorias: 3 de 9'),
    ]) {
      await t.pumpWidget(
        app(
          Scaffold(body: ContextIndicator(ContextUsage.read(measured)!)),
          language,
        ),
      );
      await t.pumpAndSettle();
      expect(find.text(label), findsOneWidget);
      final details = t.widget<Tooltip>(find.byType(Tooltip)).message!;
      expect(details, contains('Claude Sonnet'));
      expect(details, contains(memories));
      expect(details, contains('20'));
      expect(details, contains('35'));
    }
    Color? color(WidgetTester t) => t
        .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
        .color;
    final low = color(t);
    await t.pumpWidget(
      app(
        Scaffold(
          body: ContextIndicator(
            ContextUsage.read({
              ...measured,
              'level': 'high',
              'utilization_pct': 120,
            })!,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(color(t), isNot(low));
    expect(
      t
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      1,
    );
  });

  for (final language in ['en', 'es']) {
    testWidgets('Shared chats render bot Markdown in $language', (t) async {
      final api = server((r) async {
        switch ((r.method, r.url.path)) {
          case (_, '/api/spaces/s/messages'):
            return reply({
              'messages': [
                {
                  'id': 'bot',
                  'content':
                      '# Space heading\n\n> Quoted note\n\n| Name | Status |\n| --- | --- |\n| Worker | Ready |',
                  'author': {'kind': 'bot', 'display_name': 'Atlas'},
                },
                {
                  'id': 'human',
                  'content': '# Keep hashes',
                  'author': {'kind': 'human', 'display_name': 'Alex'},
                },
              ],
            });
          default:
            return reply({
              'spaces': [
                {'id': 's', 'name': 'Team'},
              ],
            });
        }
      });
      await t.pumpWidget(app(SharedSpacesPage(SpacesClient(api)), language));
      await t.pumpAndSettle();
      await t.tap(find.text('Team'));
      await t.pumpAndSettle();
      expect(find.text('# Keep hashes'), findsOneWidget);
      expect(find.text('# Space heading'), findsNothing);
      expect(find.text('Space heading'), findsOneWidget);
      expect(find.text('> Quoted note'), findsNothing);
      expect(find.text('Quoted note'), findsOneWidget);
      expect(find.text('| Name | Status |'), findsNothing);
      expect(find.text('Worker'), findsOneWidget);
      expect(find.text('Ready'), findsOneWidget);
      expect(find.byType(ChatMarkdown), findsOneWidget);
    });
  }

  testWidgets('Shared Spaces send and show files', (t) async {
    final messages = <Json>[];
    final posts = <Json>[];
    var uploads = '';
    final api = server((r) async {
      switch ((r.method, r.url.path)) {
        case (_, '/api/attachments/policy'):
          return reply({});
        case (_, '/api/attachments'):
          uploads = utf8.decode(r.bodyBytes);
          return reply({'attachment': stored}, 201);
        case ('POST', '/api/spaces/s/messages'):
          posts.add(jsonDecode(r.body) as Json);
          messages.add({
            'id': 'm',
            'content': '',
            'author': {'kind': 'human', 'display_name': 'Alex'},
            'attachments': [stored],
          });
          return reply({'message': messages.last});
        case (_, '/api/spaces/s/messages'):
          return reply({'messages': messages});
        default:
          return reply({
            'spaces': [
              {'id': 's', 'name': 'Team'},
            ],
          });
      }
    });
    await t.pumpWidget(
      app(
        SharedSpacesPage(
          SpacesClient(api),
          pick: (_) async => [file('bundle.tar.gz')],
        ),
      ),
    );
    await t.pumpAndSettle();
    await t.tap(find.text('Team'));
    await t.pumpAndSettle();
    await attach(t);
    expect(find.byType(Chip), findsOneWidget);
    await t.tap(find.byTooltip('Send'));
    await t.pumpAndSettle();
    expect(uploads, contains('name="space_id"'));
    expect(posts.single, {
      'content': '',
      'attachment_ids': ['f1'],
    });
    expect(find.byType(Chip), findsNothing);
    expect(find.text('Alex'), findsOneWidget);
    expect(find.text('3 MB · Files inside: 12'), findsOneWidget);
  });
}
