import 'dart:async';
import 'dart:convert';

import 'package:bots_mobile/chat_status.dart';
import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/shared_panel.dart';
import 'package:bots_mobile/theme.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Push implements PushDevice {
  final received = StreamController<Json>.broadcast();
  @override
  Future<bool> permission() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get refresh => const Stream.empty();
  @override
  Stream<Json> get incoming => received.stream;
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const timezone = MethodChannel('dev.blasto.bots_app/timezone');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  late List<String> calls;
  late List<Json> bots, messages;
  // Holds back an answer, by method, path and the message it replies to.
  late Map<String, Completer<http.Response>> held;
  late _Push push;

  setUp(() {
    messenger.setMockMethodCallHandler(timezone, (_) async => null);
    calls = [];
    held = {};
    push = _Push();
    bots = [
      {'id': 'a', 'name': 'Atlas'},
      {'id': 'b', 'name': 'Nova'},
    ];
    messages = [
      {'id': 'm', 'sender': 'Atlas', 'text': 'Topic'},
    ];
  });
  tearDown(() => messenger.setMockMethodCallHandler(timezone, null));

  Future<http.Response> server(http.Request r) async {
    final path = r.url.path, parent = r.url.queryParameters['parent_id'];
    final call = '${r.method} $path${parent == null ? '' : ' $parent'}';
    calls.add(call);
    if (held[call] case final answer?) return answer.future;
    if (path == '/api/state') return reply({'bots': bots, 'rooms': []});
    if (path == '/api/capabilities') {
      return reply({
        'capabilities': {'conversation_archive': true},
      });
    }
    if (call == 'GET /api/threads/a/messages') {
      return reply({'messages': messages});
    }
    return reply(path.endsWith('/messages') ? {'messages': []} : {});
  }

  /// Answers a held call and lets the next ones through.
  void answer(String call, Object body, [int status = 200]) =>
      held.remove(call)!.complete(reply(body, status));

  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> show(WidgetTester t, String language) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({
      'push:https://bots.example': 'token',
    });
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(language == 'es'),
        home: Workspace(
          await SharedPreferences.getInstance(),
          Api('https://bots.example', 'Bearer test', MockClient(server)),
          (_, _) {},
          device: push,
        ),
      ),
    );
  }

  Future<void> lifecycle(List<AppLifecycleState> states) async {
    for (final state in states) {
      await messenger.handlePlatformMessage(
        'flutter/lifecycle',
        const StringCodec().encodeMessage('$state'),
        (_) {},
      );
    }
  }

  group('quick changes end at what the server confirmed', () {
    const archive = 'POST /api/conversations/a/archive';
    const restore = 'POST /api/conversations/a/unarchive';
    const rename = 'PUT /api/bots/a';

    Future<Conversations> open() async {
      SharedPreferences.setMockInitialValues({});
      final store = Conversations(
        await SharedPreferences.getInstance(),
        Api('https://bots.example', 'Bearer test', MockClient(server)),
      );
      await store.load();
      return store;
    }

    Future<void> requests() => Future.delayed(const Duration(milliseconds: 20));

    Future<void> ends(Future<void> change, int status) => expectLater(
      change,
      status == 200 ? completes : throwsA(isA<ApiException>()),
    );

    // The answers in the order they arrive, and whether the chat is archived.
    for (final (answers, archived) in [
      ({archive: 500, restore: 500}, false),
      ({restore: 500, archive: 500}, false),
      ({archive: 200, restore: 500}, true),
      ({restore: 500, archive: 200}, true),
      ({restore: 200, archive: 200}, false),
    ]) {
      test('archive and restore, $answers', () async {
        final store = await open(), chat = store.find('a')!;
        held[archive] = Completer();
        held[restore] = Completer();
        final done = [
          ends(store.setArchived(chat, true), answers[archive]!),
          ends(store.setArchived(chat, false), answers[restore]!),
        ];
        await requests();
        expect(store.find('a')!.archived, isFalse);
        for (final MapEntry(key: call, value: status) in answers.entries) {
          answer(call, {}, status);
          await requests();
        }
        await Future.wait(done);
        expect(store.find('a')!.archived, archived);
      });
    }

    for (final (status, name) in [(500, 'Atlas'), (200, 'Orion')]) {
      test('two edits, $status and 500', () async {
        final store = await open();
        final first = held[rename] = Completer();
        final done = [ends(store.edit(Chat('a', 'Orion', ''), false), status)];
        await requests();
        held[rename] = Completer();
        done.add(ends(store.edit(Chat('a', 'Vega', ''), false), 500));
        await requests();
        first.complete(reply({}, status));
        await requests();
        expect(store.find('a')!.name, 'Vega');
        answer(rename, {}, 500);
        await Future.wait(done);
        expect(store.find('a')!.name, name);
      });
    }

    test('a read during an edit counts too', () async {
      final store = await open();
      held[rename] = Completer();
      final done = ends(store.edit(Chat('a', 'Orion', ''), false), 500);
      await requests();
      bots[0] = {'id': 'a', 'name': 'Lyra'};
      await store.load();
      answer(rename, {}, 500);
      await done;
      expect(store.find('a')!.name, 'Lyra');
    });
  });

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));

    /// Opens the actions of a chat in the menu and picks one.
    Future<void> choose(WidgetTester t, String chat, String action) async {
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      await t.longPress(
        find.descendant(of: find.byType(Drawer), matching: find.text(chat)),
      );
      await frames(t);
      await t.tap(find.widgetWithText(PopupMenuItem<VoidCallback>, action));
      await frames(t);
    }

    testWidgets('an archived chat leaves at once and returns if that fails in '
        '$language', (t) async {
      await show(t, language);
      await frames(t);
      expect(find.text('Topic'), findsOneWidget);
      const call = 'POST /api/conversations/a/archive';
      held[call] = Completer();
      await choose(t, 'Atlas', l10n.archiveLabel);
      expect(find.text('Topic'), findsNothing);
      expect(find.text('Nova'), findsOneWidget);

      answer(call, {}, 500);
      await frames(t);
      expect(find.text('Topic'), findsOneWidget);
      expect(find.text('Atlas'), findsOneWidget);
      expect(find.text(l10n.requestFailed), findsOneWidget);
      expect(calls.where((c) => c == call), hasLength(1));
    });

    testWidgets('a new name shows at once and goes back if that fails in '
        '$language', (t) async {
      await show(t, language);
      await frames(t);
      const call = 'PUT /api/bots/a';
      held[call] = Completer();
      Future<void> rename(String name) async {
        await choose(t, 'Atlas', l10n.edit);
        await t.enterText(find.byType(TextFormField).first, name);
        await t.pump();
        await t.tap(find.widgetWithText(FilledButton, l10n.save));
        await frames(t);
      }

      await rename('Orion');
      expect(find.text('Orion'), findsOneWidget);
      answer(call, {}, 500);
      await frames(t);
      expect(find.text('Orion'), findsNothing);
      expect(find.text('Atlas'), findsOneWidget);
      expect(find.text(l10n.requestFailed), findsOneWidget);

      held[call] = Completer();
      await rename('Orion');
      answer(call, {'id': 'a', 'name': 'Orion'});
      await frames(t);
      expect(find.text('Orion'), findsOneWidget);
    });

    testWidgets('an answer shows at once and returns if it fails in '
        '$language', (t) async {
      messages = [
        {
          'id': 'q',
          'sender': 'Atlas',
          'question': {
            'question': 'Which color?',
            'input_type': 'select',
            'options': [
              {'value': 'blue', 'label': 'Sky', 'recommended': true},
              {'value': 'red', 'label': 'Rose'},
            ],
          },
        },
      ];
      await show(t, language);
      await frames(t);
      const call = 'POST /api/threads/a/messages';
      held[call] = Completer();
      final submit = find.widgetWithText(FilledButton, l10n.submit);
      await t.tap(submit);
      await t.pump();
      expect(find.text('blue'), findsOneWidget);
      expect(find.text(l10n.submitted), findsOneWidget);
      // A second tap sends nothing and does not open the replies.
      await t.tap(find.text(l10n.submitted), warnIfMissed: false);
      await frames(t);
      expect(find.text('Which color?'), findsOneWidget);

      answer(call, {}, 500);
      await frames(t);
      expect(calls.where((c) => c == call), hasLength(1));
      expect(find.text('blue'), findsNothing);
      expect(submit, findsOneWidget);
      expect(find.text(l10n.requestFailed), findsOneWidget);

      held[call] = Completer();
      await t.tap(submit);
      await t.pump();
      final sent = {'id': 's', 'sender_type': 'user', 'text': 'blue'};
      messages.add(sent);
      answer(call, sent);
      await frames(t);
      expect(find.text('blue'), findsOneWidget);
      expect(find.text(l10n.yourAnswer('blue')), findsNothing);
      expect(find.text(l10n.submitted), findsNothing);
    });

    testWidgets('an approval closes at once and is sent once in $language', (
      t,
    ) async {
      await show(t, language);
      await frames(t);
      const send = 'POST /api/threads/a/messages';
      const approve = 'POST /api/trust/approvals/ap1/approve';
      held[send] = Completer();
      held[approve] = Completer();
      await t.enterText(find.byType(TextField), 'Post it');
      await t.pump();
      await t.tap(find.byTooltip(l10n.send));
      await t.pump();
      answer(send, {
        'code': 'approval_required',
        'approval': {
          'id': 'ap1',
          'status': 'pending',
          'action': 'chat.send',
          'preview': {'summary': 'Post the plan'},
        },
      }, 409);
      await frames(t);
      final button = find.text(l10n.approveAndRun);
      await t.tap(button);
      await t.pump();
      await t.tap(button, warnIfMissed: false);
      await frames(t);
      expect(button, findsNothing);
      expect(find.text('Post it'), findsOneWidget);
      expect(find.text(l10n.statusWorking), findsOneWidget);

      answer(approve, {}, 500);
      await frames(t);
      expect(calls.where((c) => c == approve), hasLength(1));
      expect(calls.where((c) => c == send), hasLength(1));
      expect(
        t.widget<TextField>(find.byType(TextField)).controller!.text,
        'Post it',
      );
      expect(find.text(l10n.requestFailed), findsOneWidget);
    });

    testWidgets('a chat without saved messages shows shapes first in '
        '$language', (t) async {
      const state = 'GET /api/state', chat = 'GET /api/threads/a/messages';
      messages.single['reply_count'] = 1;
      held[state] = Completer();
      held[chat] = Completer();
      await show(t, language);
      await t.pump();
      expect(find.byType(LoadingRows), findsOneWidget);
      expect(find.byType(ChatStatus), findsNothing);

      // The message box is ready before the messages.
      answer(state, {'bots': bots, 'rooms': []});
      await t.pump(const Duration(milliseconds: 100));
      await t.pump(const Duration(milliseconds: 50));
      expect(find.byType(TextField), findsOneWidget);
      expect(find.byType(LoadingRows), findsOneWidget);
      expect(find.text(l10n.greeting), findsNothing);
      await t.pump(const Duration(milliseconds: 300));
      expect(find.text(l10n.statusConnecting), findsOneWidget);

      answer(chat, {'messages': messages});
      await frames(t);
      expect(find.byType(LoadingRows), findsNothing);
      expect(find.text('Topic'), findsOneWidget);

      held['$chat m'] = Completer();
      await t.tap(find.text('Topic'));
      await frames(t);
      expect(find.byType(LoadingRows), findsOneWidget);
      answer('$chat m', {
        'parent': messages.single,
        'messages': [
          {'id': 'r', 'sender': 'Atlas', 'text': 'Details', 'parent_id': 'm'},
        ],
      });
      await frames(t);
      expect(find.byType(LoadingRows), findsNothing);
      expect(find.text('Details'), findsOneWidget);
    });

    testWidgets('a notification refreshes the chat and the list in $language', (
      t,
    ) async {
      await show(t, language);
      await frames(t);
      messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'News'});
      calls.clear();
      push.received.add({'bot_id': 'a'});
      await frames(t);
      expect(find.text('News'), findsOneWidget);
      expect(calls, contains('GET /api/state/unread'));
      expect(calls, isNot(contains('GET /api/state')));

      // The first message of a chat that this phone does not have.
      bots.add({'id': 'c', 'name': 'Vega'});
      push.received.add({'bot_id': 'c'});
      await frames(t);
      expect(calls, contains('GET /api/state'));
      expect(find.text('News'), findsOneWidget);
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      expect(find.text('Vega'), findsOneWidget);
    });

    testWidgets('coming back refreshes the chat and the list in $language', (
      t,
    ) async {
      await show(t, language);
      await frames(t);
      await lifecycle([AppLifecycleState.inactive, AppLifecycleState.hidden]);
      messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'News'});
      bots.add({'id': 'c', 'name': 'Vega'});
      calls.clear();
      const state = 'GET /api/state';
      held[state] = Completer();
      await lifecycle([AppLifecycleState.inactive, AppLifecycleState.resumed]);
      await frames(t);
      expect(find.text('Topic'), findsOneWidget);
      expect(find.text('News'), findsOneWidget);
      expect(calls.where((c) => c == state), hasLength(1));

      // A failed read leaves everything on screen, without an error.
      answer(state, {}, 503);
      await frames(t);
      expect(find.text('News'), findsOneWidget);
      expect(find.text(l10n.workspaceError), findsNothing);

      await lifecycle([
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await frames(t);
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      expect(find.text('Vega'), findsOneWidget);
    });

    testWidgets('coming back to a new chat marks no other as read in '
        '$language', (t) async {
      await show(t, language);
      await frames(t);
      await t.tap(find.byTooltip(l10n.newChat));
      await frames(t);
      messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'News'});
      calls.clear();
      await lifecycle([
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]);
      await frames(t);
      expect(find.text(l10n.greeting), findsOneWidget);
      expect(calls.where((c) => c.contains('/threads/')), isEmpty);
    });

    testWidgets('a page keeps its rows while it reads again in $language', (
      t,
    ) async {
      var next = Completer<List<String>>();
      await t.pumpWidget(
        MaterialApp(
          locale: Locale(language),
          localizationsDelegates: AppLocalizations.localizationsDelegates,
          supportedLocales: AppLocalizations.supportedLocales,
          home: FeedPage<String>(
            'Feed',
            () => next.future,
            (row, _) => Text(row),
          ),
        ),
      );
      expect(find.byType(LoadingRows), findsOneWidget);
      expect(find.byType(ChatStatus), findsNothing);
      await t.pump(const Duration(milliseconds: 250));
      expect(find.text(l10n.statusConnecting), findsOneWidget);
      next.complete(['One']);
      await t.pump();
      await t.pump();
      expect(find.text('One'), findsOneWidget);

      next = Completer();
      await t.tap(find.byTooltip(l10n.refresh));
      await t.pump();
      expect(find.text('One'), findsOneWidget);
      expect(find.byType(LoadingRows), findsNothing);
      next.complete(['Two']);
      await t.pump();
      await t.pump();
      expect(find.text('Two'), findsOneWidget);
    });
  }
}
