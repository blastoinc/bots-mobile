import 'dart:async';
import 'dart:convert';

import 'package:bots_mobile/chat_markdown.dart';
import 'package:bots_mobile/chat_status.dart';
import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/theme.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _NoPush implements PushDevice {
  @override
  Future<bool> permission() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get refresh => const Stream.empty();
  @override
  Stream<Json> get incoming => const Stream.empty();
  @override
  Stream<Json> get opened => const Stream.empty();
  @override
  Future<Json?> initial() async => null;
}

http.Response reply(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

const approval = {
  'code': 'approval_required',
  'approval': {
    'id': 'ap1',
    'status': 'pending',
    'action': 'chat.send',
    'preview': {'summary': 'Post the plan to Blasto Vibe'},
  },
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const timezone = MethodChannel('dev.blasto.bots_app/timezone');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() => messenger.setMockMethodCallHandler(timezone, (_) async => null));
  tearDown(() => messenger.setMockMethodCallHandler(timezone, null));

  late List<http.Request> requests;
  late List<Json> messages, others, queued, replies, reads;
  late bool thinking;
  late int readStatus;
  late Json activity;
  // Answers a send in place of the server below.
  Future<http.Response> Function(http.Request)? onSend;
  // Holds back the answer to a read of the chat.
  Future<void>? slow;

  Future<http.Response> server(http.Request r) async {
    final path = r.url.path, parent = r.url.queryParameters['parent_id'];
    if (path == '/api/threads/a/read') {
      reads.add(jsonDecode(r.body) as Json);
      return reply({}, readStatus);
    }
    if (path == '/api/state/unread') return reply({'activity': activity});
    if (r.method != 'GET') requests.add(r);
    if (path == '/api/state') {
      return reply({
        'bots': [
          {'id': 'a', 'name': 'Atlas', 'is_owner': true},
          {'id': 'b', 'name': 'Nova'},
        ],
        'rooms': [],
      });
    }
    if (path == '/api/threads/b/messages') return reply({'messages': others});
    if (path == '/api/threads/a/messages' && r.method == 'GET') {
      await slow;
      return reply({
        if (parent != null) 'parent': {'id': parent},
        'messages': parent == null ? messages : replies,
        'thinking': parent == null && thinking,
        'queued': parent == null ? queued : [],
      });
    }
    if (path == '/api/threads/a/messages') {
      if (onSend case final send?) return send(r);
      final sent = {
        'id': 's${requests.length}',
        'sender_type': 'user',
        'text': (jsonDecode(r.body) as Json)['text'],
      };
      if (thinking) {
        queued.add(sent);
        return reply({...sent, 'queued': true});
      }
      messages.add(sent);
      return reply(sent);
    }
    if (path.startsWith('/api/threads/a/queue/')) {
      queued.removeWhere((m) => m['id'] == r.url.pathSegments.last);
      return reply({'queued': queued});
    }
    if (path == '/api/trust/approvals/ap1/approve') {
      return reply({
        'approval': {'id': 'ap1', 'status': 'approved'},
      });
    }
    return reply({});
  }

  setUp(() {
    requests = [];
    messages = [
      {'id': 'm', 'sender': 'Atlas', 'text': 'Topic', 'reply_count': 2},
    ];
    others = [];
    queued = [];
    replies = [];
    reads = [];
    readStatus = 200;
    slow = null;
    thinking = false;
    activity = {};
    onSend = null;
  });

  Api connect() => Api(
    'https://bots.example',
    'Bearer test',
    MockClient(server),
  );

  /// Progress animates while a bot replies, so nothing settles.
  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(
    WidgetTester t,
    String language, {
    Map<String, Object> saved = const {},
  }) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues(saved);
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(language == 'es'),
        home: Workspace(
          await SharedPreferences.getInstance(),
          connect(),
          (_, _) {},
          device: _NoPush(),
        ),
      ),
    );
    await frames(t);
  }

  Future<void> type(WidgetTester t, String text, String button) async {
    await t.enterText(find.byType(TextField).last, text);
    await t.pump();
    await t.tap(find.byTooltip(button).last);
  }

  List<String> calls() => [
    for (final r in requests) '${r.method} ${r.url.path}',
  ];

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));

    test('progress says only what is known in $language', () {
      Message sent(Json j) =>
          Message.read({'id': 'm', 'sender_type': 'user', 'text': 'Hi', ...j});
      const now = Duration.zero;
      expect(replyProgress(l10n, null, now), l10n.statusThinking);
      expect(replyProgress(l10n, sent({}), now), l10n.statusThinking);
      expect(
        replyProgress(
          l10n,
          sent({
            'attachments': [
              {'id': 'f', 'name': 'a.pdf'},
            ],
          }),
          now,
        ),
        l10n.statusReadingFiles,
      );
      final handoff = Message.read({
        'id': 'h',
        'sender': 'Atlas',
        'text': 'Your turn',
        'to': 'Nova',
      });
      expect(replyProgress(l10n, handoff, now), l10n.statusAskingBot('Nova'));
      expect(
        replyProgress(l10n, handoff, const Duration(seconds: 21)),
        l10n.statusStillWorking,
      );
    });

    testWidgets('messages wait in the queue while a bot replies in $language', (
      t,
    ) async {
      thinking = true;
      await open(t, language);
      expect(find.byType(ChatStatus), findsOneWidget);
      expect(find.byTooltip(l10n.send), findsNothing);

      await type(t, 'First', l10n.queueMessage);
      await frames(t);
      await type(t, 'Second', l10n.queueMessage);
      await frames(t);
      expect(
        jsonDecode(requests.first.body),
        containsPair('send_mode', 'queue'),
      );
      expect(find.text(l10n.nextUp), findsOneWidget);
      expect(find.text(l10n.queuedMessage), findsOneWidget);
      expect(find.text('First'), findsOneWidget);
      expect(find.text('Second'), findsOneWidget);

      await t.tap(
        find.descendant(
          of: find.byKey(const ValueKey('queue:s1')),
          matching: find.byTooltip(l10n.removeQueued),
        ),
      );
      await frames(t);
      expect(calls().last, 'DELETE /api/threads/a/queue/s1');
      expect(find.text('First'), findsNothing);
      expect(find.text(l10n.nextUp), findsOneWidget);
      expect(find.text(l10n.queuedMessage), findsNothing);

      // The chat follows the reply without anyone refreshing it.
      thinking = false;
      messages = [...messages, ...queued];
      queued = [];
      await t.pump(const Duration(seconds: 2));
      await t.pumpAndSettle();
      expect(find.byType(ChatStatus), findsNothing);
      expect(find.text(l10n.nextUp), findsNothing);
      expect(find.text('Second'), findsOneWidget);
      expect(find.byTooltip(l10n.send), findsOneWidget);
    });

    testWidgets('a message shows at once and returns if it fails in $language', (
      t,
    ) async {
      await open(t, language);
      final answer = Completer<http.Response>();
      onSend = (_) => answer.future;
      await type(t, 'Hello', l10n.send);
      await t.pump();
      final input = find.byType(TextField);
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      expect(find.text('Hello'), findsOneWidget);

      answer.complete(reply({}, 500));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'Hello');
      expect(find.text(l10n.requestFailed), findsOneWidget);

      onSend = null;
      await t.tap(find.byTooltip(l10n.send));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, isEmpty);
      expect(find.text('Hello'), findsOneWidget);
      expect(find.text(l10n.requestFailed), findsNothing);
    });

    testWidgets('a failed message returns to a reopened chat in $language', (
      t,
    ) async {
      await open(t, language);
      final answer = Completer<http.Response>();
      onSend = (_) => answer.future;
      await type(t, 'Hello', l10n.send);
      await frames(t);
      for (final name in ['Nova', 'Atlas']) {
        await t.tap(find.byTooltip(l10n.menu));
        await frames(t);
        await t.tap(
          find.descendant(of: find.byType(Drawer), matching: find.text(name)),
        );
        await frames(t);
        expect(
          find.text('Hello'),
          name == 'Atlas' ? findsOneWidget : findsNothing,
        );
      }
      final input = find.byType(TextField);
      await t.enterText(input, 'More');

      answer.complete(reply({}, 500));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'Hello\nMore');
      expect(find.text(l10n.requestFailed), findsOneWidget);
    });

    testWidgets('failed messages return in their order in $language', (
      t,
    ) async {
      await open(t, language);
      final answer = Completer<http.Response>();
      onSend = (_) => answer.future;
      await type(t, 'One', l10n.send);
      await type(t, 'Two', l10n.send);
      final input = find.byType(TextField);
      await t.enterText(input, 'Three');
      answer.complete(reply({}, 500));
      await t.pumpAndSettle();
      expect(t.widget<TextField>(input).controller!.text, 'One\nTwo\nThree');
    });

    testWidgets('a slow message does not hold back other chats in $language', (
      t,
    ) async {
      await open(t, language);
      final answer = Completer<http.Response>();
      onSend = (_) => answer.future;
      await type(t, 'Hello', l10n.send);
      await frames(t);
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      await t.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text('Nova')),
      );
      await frames(t);
      others = [
        {'id': 'n', 'sender': 'Nova', 'text': 'Late reply'},
      ];
      await t.pump(const Duration(seconds: 7));
      await frames(t);
      expect(find.text('Late reply'), findsOneWidget);
      answer.complete(reply({'id': 's', 'sender_type': 'user', 'text': 'Hello'}));
      await t.pumpAndSettle();
    });

    testWidgets('messages keep their order in a reopened chat in $language', (
      t,
    ) async {
      await open(t, language);
      final answer = Completer<http.Response>();
      onSend = (_) => answer.future;
      List<Object?> sent() => [
        for (final r in requests)
          if (r.url.path == '/api/threads/a/messages')
            (jsonDecode(r.body) as Json)['text'],
      ];
      await type(t, 'One', l10n.send);
      await type(t, 'Two', l10n.send);
      await frames(t);
      for (final name in ['Nova', 'Atlas']) {
        await t.tap(find.byTooltip(l10n.menu));
        await frames(t);
        await t.tap(
          find.descendant(of: find.byType(Drawer), matching: find.text(name)),
        );
        await frames(t);
      }
      await type(t, 'Three', l10n.send);
      await frames(t);
      expect(sent(), ['One']);
      answer.complete(reply({'id': 's', 'sender_type': 'user', 'text': 'One'}));
      await t.pumpAndSettle();
      expect(sent(), ['One', 'Two', 'Three']);
    });

    testWidgets('replies under another page stay unread in $language', (
      t,
    ) async {
      await open(t, language);
      expect(reads, hasLength(1));
      // Schedules belong to a bot, so the menu has none of its own.
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      expect(find.text(l10n.schedules), findsNothing);
      await t.longPress(
        find.descendant(of: find.byType(Drawer), matching: find.text('Atlas')),
      );
      await frames(t);
      await t.tap(find.widgetWithText(PopupMenuItem<VoidCallback>, l10n.edit));
      await frames(t);
      await t.ensureVisible(find.text(l10n.schedules));
      await t.tap(find.text(l10n.schedules));
      await frames(t);
      expect(find.text('${l10n.schedules} · Atlas'), findsOneWidget);
      messages.add({'id': 'late', 'sender': 'Atlas', 'text': 'Late reply'});
      await t.pump(const Duration(seconds: 7));
      await frames(t);
      expect(reads, hasLength(1));
      await t.tap(find.byType(CloseButton));
      await frames(t);
      await t.tap(find.text(l10n.cancel));
      await frames(t);
      expect(find.text('Late reply'), findsOneWidget);
      expect(reads, hasLength(2));
    });

    testWidgets('replies read in the background stay unread in $language', (
      t,
    ) async {
      Future<void> go(List<AppLifecycleState> states) async {
        for (final state in states) {
          await messenger.handlePlatformMessage(
            'flutter/lifecycle',
            const StringCodec().encodeMessage('$state'),
            (_) {},
          );
        }
      }

      await open(t, language);
      expect(reads, hasLength(1));
      final hold = Completer<void>();
      slow = hold.future;
      messages.add({'id': 'late', 'sender': 'Atlas', 'text': 'Late reply'});
      await t.pump(const Duration(seconds: 7));
      await go([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      hold.complete();
      await frames(t);
      expect(reads, hasLength(1));
      await go([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await frames(t);
      expect(find.text('Late reply'), findsOneWidget);
      expect(reads, hasLength(2));
    });

    testWidgets('a chat the server did not mark as read is marked on opening '
        'in $language', (t) async {
      readStatus = 503;
      await open(t, language);
      expect(reads, hasLength(1));
      readStatus = 200;
      await t.pump(const Duration(seconds: 7));
      await frames(t);
      expect(reads, hasLength(1));
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      await t.tap(
        find.descendant(of: find.byType(Drawer), matching: find.text('Atlas')),
      );
      await frames(t);
      expect(reads, hasLength(2));
    });

    testWidgets('the menu shows what each chat is doing in $language', (
      t,
    ) async {
      activity = {'a': 'needs_input', 'b': 'later'};
      await open(t, language);
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      Finder dot(String label) => find.byWidgetPredicate(
        (w) => w is Semantics && w.properties.label == label,
      );
      expect(dot(l10n.chatNeedsInput), findsOneWidget);
      activity = {'a': 'working', 'b': 'done'};
      await t.pump(const Duration(seconds: 6));
      await frames(t);
      expect(dot(l10n.chatNeedsInput), findsNothing);
      expect(dot(l10n.chatWorking), findsOneWidget);
      expect(dot(l10n.chatDone), findsOneWidget);
      activity = {};
      await t.pump(const Duration(seconds: 2));
      await frames(t);
      expect(find.text('Atlas'), findsWidgets);
      expect(dot(l10n.chatWorking), findsNothing);
      expect(dot(l10n.chatDone), findsNothing);
    });

    testWidgets('system notes render Markdown in $language', (t) async {
      messages.add({
        'id': 'n',
        'sender_type': 'system',
        'sender': 'System',
        'text': '**Atlas** joined',
      });
      await open(t, language);
      expect(
        find.descendant(
          of: find.byType(ChatMarkdown),
          matching: find.text('Atlas joined'),
        ),
        findsOneWidget,
      );
    });

    testWidgets('a reply thread stays unread until it loads in $language', (
      t,
    ) async {
      const key = 'unread:https://bots.example';
      final badge = [
        jsonEncode(['a', 'm', 1]),
      ];
      await open(t, language, saved: {key: badge});
      final prefs = await SharedPreferences.getInstance();
      final chat = Completer<void>(), thread = Completer<void>();
      slow = chat.future;
      await t.pump(const Duration(seconds: 7));
      slow = thread.future;
      await t.tap(find.text(l10n.replies(2)));
      await frames(t);
      chat.complete();
      await frames(t);
      expect(prefs.getStringList(key), badge);
      thread.complete();
      await frames(t);
      expect(prefs.getStringList(key), isEmpty);
    });

    testWidgets('a reply thread loads its own messages in $language', (
      t,
    ) async {
      messages.add({
        'id': 'n',
        'sender_type': 'system',
        'sender': 'System',
        'text': 'Atlas joined',
      });
      replies = [
        {
          'id': 'r1',
          'sender': 'Atlas',
          'text': 'Please check',
          'to': 'Nova',
          'schedule_name': 'Weekly digest',
        },
        {
          'id': 'r2',
          'sender': 'Atlas',
          'text': 'Partial',
          'interrupted': true,
        },
      ];
      await open(t, language);
      expect(find.text('Atlas joined'), findsOneWidget);
      expect(find.text('Please check'), findsNothing);
      await t.tap(find.text(l10n.replies(2)));
      await t.pumpAndSettle();
      expect(find.text('Please check'), findsOneWidget);
      expect(find.text('Atlas → Nova'), findsOneWidget);
      expect(find.text('Weekly digest'), findsOneWidget);
      expect(find.text(l10n.stoppedReply), findsOneWidget);

      await type(t, 'Thanks', l10n.send);
      await t.pumpAndSettle();
      expect(
        jsonDecode(requests.single.body),
        containsPair('parent_id', 'm'),
      );
      expect(
        reads,
        containsAll([
          <String, dynamic>{},
          {'parent_id': 'm'},
        ]),
      );
    });

    testWidgets('an action asks for approval in the chat in $language', (
      t,
    ) async {
      await open(t, language);
      onSend = (r) async =>
          (jsonDecode(r.body) as Json).containsKey('approval_id')
          ? reply({'id': 'ok'})
          : reply(approval, 409);
      await type(t, 'Post it', l10n.send);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      expect(find.text(l10n.pendingApprovals), findsOneWidget);
      expect(find.text('Post the plan to Blasto Vibe'), findsOneWidget);
      await t.tap(find.text(l10n.approveAndRun));
      await t.pumpAndSettle();
      expect(calls(), [
        'POST /api/threads/a/messages',
        'POST /api/trust/approvals/ap1/approve',
        'POST /api/threads/a/messages',
      ]);
      expect(jsonDecode(requests.last.body), {
        ...jsonDecode(requests.first.body) as Json,
        'approval_id': 'ap1',
      });

      requests.clear();
      await type(t, 'Not this', l10n.send);
      await t.pump();
      await t.pump(const Duration(seconds: 1));
      await t.tap(find.text(l10n.deny));
      await t.pumpAndSettle();
      expect(calls(), [
        'POST /api/threads/a/messages',
        'POST /api/trust/approvals/ap1/deny',
      ]);
      expect(find.text(l10n.actionCancelled), findsOneWidget);
    });
  }

  test('approvals never skip a spoken confirmation or repeat', () async {
    var asked = 0;
    final api = Api(
      'https://bots.example',
      'Bearer test',
      MockClient((r) async {
        requests.add(r);
        return reply(approval, 409);
      }),
    )..onApproval = (_) async => ++asked > 0;
    for (final (path, data) in [
      ('car/voice', <String, dynamic>{'command': 'pause'}),
      ('trust/approvals/ap1/approve', <String, dynamic>{}),
      ('threads/a/messages', <String, dynamic>{'approval_id': 'ap1'}),
      ('threads/a/messages', <String, dynamic>{'dry_run': true}),
    ]) {
      await expectLater(
        api.call(path, data: data),
        throwsA(isA<ApiException>()),
        reason: path,
      );
    }
    expect(asked, 0);
    expect(requests, hasLength(4));

    // One approval allows one more try.
    await expectLater(
      api.call('spaces', data: {'name': 'Launch'}),
      throwsA(isA<ApiException>()),
    );
    expect(asked, 1);
    expect(requests, hasLength(6));
  });

  test('older servers keep replies in the chat history', () async {
    SharedPreferences.setMockInitialValues({});
    final store = Conversations(
      await SharedPreferences.getInstance(),
      Api(
        'https://old.example',
        'Bearer test',
        MockClient(
          (_) async => reply({
            'messages': [
              {'id': 'm', 'sender': 'You', 'text': 'Topic'},
              {'id': 'r', 'sender': 'Atlas', 'text': 'Reply', 'parent_id': 'm'},
            ],
            'thinking': true,
          }),
        ),
      ),
    );
    await store.refresh('a');
    await store.refreshThread('a', 'm');
    expect(store.thread('a', 'm').single.id, 'r');
    expect(store.replying('a', 'm'), isTrue);
    expect(store.queued[('a', null)], isEmpty);
  });
}
