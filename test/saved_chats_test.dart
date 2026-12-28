import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/notifications.dart';
import 'package:bots_mobile/saved_chats.dart';
import 'package:bots_mobile/shared_accounts.dart';
import 'package:bots_mobile/workspace.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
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

const bots = 'https://bots.example';
const ana = '$bots|ana', ben = '$bots|ben';

BlastoAccount person(String name) => accountFromPassword(
  blastoUrl: bots,
  username: name,
  session: 'Bearer $name',
);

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

  late Directory folder;
  late List<String> calls;
  late List<Json> messages;
  late int stateStatus;
  late bool archived;
  // Hold back the answers of the server.
  Future<void>? stateHeld, chatHeld;

  final client = MockClient((r) async {
    final path = r.url.path;
    calls.add('${r.method} $path');
    if (path == '/api/state') {
      await stateHeld;
      return reply({
        'bots': [
          {
            'id': 'a',
            'name': 'Atlas',
            'is_owner': true,
            'archived': archived,
          },
          {'id': 'b', 'name': 'Nova'},
        ],
        'rooms': [],
      }, stateStatus);
    }
    if (path == '/api/threads/a/messages') {
      await chatHeld;
      if (r.method == 'POST') {
        final sent = {'id': 's', 'sender_type': 'user', 'text': 'Hello'};
        messages.add(sent);
        return reply(sent);
      }
      return reply({'messages': messages}, stateStatus);
    }
    if (path == '/api/threads/b/messages') return reply({'messages': []});
    return reply({}, 404);
  });

  Api connect([String? account = ana, String url = bots]) =>
      Api(url, 'Bearer ana', client)..account = account;

  /// The same phone after the app was closed.
  Future<Api> reopen() async =>
      (await openSavedAccount(
        person('ana'),
        await SharedPreferences.getInstance(),
        client,
      ))!;

  setUp(() async {
    calls = [];
    messages = [
      {'id': 'm', 'sender': 'Atlas', 'text': 'Saved reply'},
    ];
    stateStatus = 200;
    archived = false;
    stateHeld = chatHeld = null;
    folder = Directory.systemTemp.createTempSync('saved_chats_test');
    SavedChats.folder = folder.path;
    SharedPreferences.setMockInitialValues({});
    FlutterSecureStorage.setMockInitialValues({});
    await SharedAccounts.instance.save(const BlastoAccounts());
    messenger.setMockMethodCallHandler(timezone, (_) async => null);
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(timezone, null);
    await SharedAccounts.instance.save(const BlastoAccounts());
    folder.deleteSync(recursive: true);
  });

  /// Leaves a copy of Ana's chats on the phone.
  Future<SharedPreferences> keepCopy() async {
    final prefs = await SharedPreferences.getInstance();
    final store = Conversations(prefs, connect());
    await store.load();
    await store.refresh('a');
    calls.clear();
    return prefs;
  }

  Future<void> requests() => Future.delayed(const Duration(milliseconds: 20));

  Iterable<String> savedKeys(SharedPreferences prefs) =>
      prefs.getKeys().where((key) => key.startsWith('saved:'));

  List<File> savedFiles() =>
      folder.listSync(recursive: true).whereType<File>().toList();

  group('the copy on the phone', () {
    test('comes back for the account that saved it only', () async {
      final prefs = await keepCopy();
      final store = Conversations(prefs, connect())..restore();
      expect(store.chats.map((c) => c.name), ['Atlas', 'Nova']);
      expect(store.history('a').single.text, 'Saved reply');
      // Only the server says who owns a chat.
      expect(store.chats.first.isOwner, isNull);
      expect(store.owns(store.chats.first), isFalse);
      // The same server, another address, a part of the name, or nobody.
      for (final account in [ben, 'https://other.example|ana', '$ana ', null]) {
        final other = Conversations(prefs, connect(account))..restore();
        expect(other.chats, isEmpty, reason: account);
        expect(other.history('a'), isEmpty, reason: account);
      }
      expect(calls, isEmpty);
    });

    test('keeps messages in files, outside the preferences', () async {
      final prefs = await keepCopy();
      for (final key in prefs.getKeys()) {
        expect('${prefs.get(key)}', isNot(contains('Saved reply')));
      }
      final file = savedFiles().single;
      expect(file.readAsStringSync(), contains('Saved reply'));
      // The name does not say whose chat it is.
      final name = file.path.substring(folder.path.length);
      expect(name, isNot(anyOf(contains('ana'), contains('example'))));

      // The same messages again do not write the file again.
      file.setLastModifiedSync(DateTime(2020));
      final store = Conversations(prefs, connect())..restore();
      await store.refresh('a');
      expect(file.lastModifiedSync(), DateTime(2020));
      messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'New reply'});
      await store.refresh('a');
      expect(file.readAsStringSync(), contains('New reply'));
    });

    test('keeps a sent message without another change', () async {
      final prefs = await keepCopy();
      final store = Conversations(prefs, connect())..restore();
      await store.send(store.find('a')!, 'Hello', null, null);
      await store.refresh('a');
      final next = Conversations(prefs, connect())..restore();
      expect(next.history('a').map((m) => m.text), ['Saved reply', 'Hello']);
    });

    test('keeps the newest messages of the chats read last', () async {
      final prefs = await SharedPreferences.getInstance();
      final saved = SavedChats(prefs, connect());
      final chats = [for (var i = 0; i < 12; i++) Chat('$i', 'Bot $i', '')];
      saved.keep(chats, archive: false);
      for (final chat in chats) {
        saved.keepMessages(chat.id, [
          for (var i = 0; i < 60; i++) Message('$i', 'Bot', 'Text $i'),
        ]);
      }
      expect(saved.messages('0'), isEmpty);
      expect(saved.messages('1'), isEmpty);
      expect(saved.messages('2').map((m) => m.id), [
        for (var i = 10; i < 60; i++) '$i',
      ]);
      expect(savedFiles(), hasLength(SavedChats.maxChats));

      // Long answers count by their length.
      saved.keepMessages('2', [
        for (var i = 0; i < 9; i++) Message('$i', 'Bot', 'x' * 10000),
      ]);
      expect(saved.messages('2').map((m) => m.id).join(), '345678');

      // A deleted chat leaves no messages behind.
      saved.keep(chats.take(4).toList(), archive: false);
      expect(saved.messages('11'), isEmpty);
      expect(saved.messages('3'), isNotEmpty);
      expect(savedFiles(), hasLength(2));
      saved.keepMessages('3', const []);
      expect(saved.messages('3'), isEmpty);
      expect(savedFiles(), hasLength(1));
    });

    test('keeps what a message shows', () {
      final message = Message.read({
        'id': 'm',
        'sender': 'Atlas',
        'text': 'Done',
        'to': 'Nova',
        'schedule_name': 'Daily',
        'interrupted': true,
        'reply_count': 2,
      });
      final again = Message.read(jsonDecode(jsonEncode(message.json)) as Json);
      expect(
        (again.to, again.scheduleName, again.interrupted, again.replyCount),
        ('Nova', 'Daily', true, 2),
      );
      final note = Message.read({
        'id': 'n',
        'sender_type': 'system',
        'text': 'Note',
      });
      expect(Message.read(note.json).system, isTrue);
    });

    test('ignores a damaged copy', () async {
      final prefs = await keepCopy();
      final file = savedFiles().single..writeAsStringSync('[{');
      Conversations store() => Conversations(prefs, connect())..restore();
      expect(store().chats, hasLength(2));
      expect(store().history('a'), isEmpty);
      // The system may clear the folder.
      file.parent.deleteSync(recursive: true);
      expect(store().history('a'), isEmpty);
      await store().refresh('a');
      expect(store().history('a').single.text, 'Saved reply');

      await prefs.setString(savedKeys(prefs).single, '{');
      expect(store().chats, isEmpty);
      expect(store().history('a'), isEmpty);
    });

    test('goes away with the account', () async {
      final prefs = await keepCopy();
      final other = SavedChats(prefs, connect(ben))
        ..keep([Chat('b', 'Nova', '')], archive: false)
        ..keepMessages('b', [Message('m', 'Nova', 'Hello Ben')]);
      expect(savedFiles(), hasLength(2));
      final api = connect(), open = Conversations(prefs, api);
      await SavedChats(prefs, api).clear();
      expect(savedKeys(prefs), ['saved:$ben']);
      expect(savedFiles().single.readAsStringSync(), contains('Hello Ben'));
      // An answer that was on its way saves nothing.
      await open.refresh('a');
      expect(savedKeys(prefs), ['saved:$ben']);
      expect(savedFiles(), hasLength(1));

      await SavedChats.retain(prefs, [ben]);
      expect(other.read(), isNotEmpty);
      expect(other.messages('b'), isNotEmpty);
      await SavedChats.retain(prefs, []);
      expect(savedKeys(prefs), isEmpty);
      expect(savedFiles(), isEmpty);
    });
  });

  group('launch', () {
    test('opens the saved account without a request', () async {
      final prefs = await keepCopy();
      await SharedAccounts.instance.remember(person('ana'));
      final (api, account) = await openAtLaunch(prefs, client);
      expect((api?.url, api?.account, api?.confirmed), (bots, ana, false));
      expect(account, isNull);
      expect(calls, isEmpty);
    });

    test('notifications follow the account that opens', () async {
      final prefs = await keepCopy();
      await SharedAccounts.instance.remember(person('ana'));
      // Another account was open before.
      await prefs.setString('url', 'https://old.example');
      await prefs.setString('blasto_url', 'https://old.example');
      await openAtLaunch(prefs, client);
      expect(prefs.getString('url'), bots);
      expect(prefs.getString('blasto_url'), bots);
    });

    test('finds the server of an account without a copy', () async {
      final prefs = await keepCopy();
      await SharedAccounts.instance.remember(person('ben'));
      final (api, account) = await openAtLaunch(prefs, client);
      expect(api, isNull);
      expect(account?.id, ben);
      // Ana left this phone, so nothing of Ana's stays.
      expect(savedKeys(prefs), isEmpty);
      expect(savedFiles(), isEmpty);
      expect(calls, isEmpty);
    });

    test('startup requests go out together', () async {
      final state = Completer<void>();
      stateHeld = state.future;
      final store = Conversations(
        await SharedPreferences.getInstance(),
        connect(),
      );
      final loaded = store.load();
      await requests();
      expect(
        calls,
        unorderedEquals([
          'GET /api/state',
          'GET /api/capabilities',
          'GET /api/conversations',
        ]),
      );
      state.complete();
      await loaded;
      expect(store.chats, hasLength(2));
    });

    test('nothing is sent before the server accepts the account', () async {
      await keepCopy();
      final state = Completer<void>();
      stateHeld = state.future;
      final api = await reopen();
      final sent = api.call('threads/a/messages', data: {'text': 'Hello'});
      await requests();
      expect(calls, ['GET /api/state']);
      state.complete();
      await sent;
      expect(calls, ['GET /api/state', 'POST /api/threads/a/messages']);

      calls.clear();
      stateStatus = 401;
      final refused = await reopen();
      await expectLater(
        refused.call('threads/a/messages', data: {'text': 'Hello'}),
        throwsA(isA<ApiException>()),
      );
      await expectLater(refused.delete('bots/a'), throwsA(isA<ApiException>()));
      expect(calls.toSet(), {'GET /api/state'});
    });
  });

  /// Progress animates while a request runs, so nothing settles.
  Future<void> frames(WidgetTester t) async {
    for (var i = 0; i < 10; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  void phone(WidgetTester t) {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
  }

  Future<void> show(
    WidgetTester t,
    SharedPreferences prefs,
    Api api, {
    String language = 'en',
    Future<void> Function()? relocate,
  }) async {
    phone(t);
    await t.pumpWidget(
      MaterialApp(
        locale: Locale(language),
        localizationsDelegates: AppLocalizations.localizationsDelegates,
        supportedLocales: AppLocalizations.supportedLocales,
        theme: theme(language == 'es'),
        home: Workspace(
          prefs,
          api,
          (_, _) {},
          device: _NoPush(),
          relocate: relocate,
        ),
      ),
    );
    await t.pump();
  }

  for (final chosen in [false, true]) {
    testWidgets('a chat archived elsewhere ${chosen ? 'stays' : 'closes'} '
        'after ${chosen ? 'the person' : 'the app'} opened it', (t) async {
      final prefs = await keepCopy();
      final state = Completer<void>();
      stateHeld = state.future;
      archived = true;
      await show(t, prefs, await reopen());
      expect(find.text('Saved reply'), findsOneWidget);
      if (chosen) {
        await t.tap(find.byTooltip('Menu'));
        await frames(t);
        await t.tap(
          find.descendant(
            of: find.byType(Drawer),
            matching: find.text('Atlas'),
          ),
        );
        await frames(t);
      }
      state.complete();
      await frames(t);
      expect(find.text('Saved reply'), chosen ? findsOneWidget : findsNothing);
      expect(find.text(chosen ? 'Atlas' : 'Nova'), findsOneWidget);
    });
  }

  testWidgets('retries look for a server that moved about once a minute', (
    t,
  ) async {
    final prefs = await keepCopy();
    stateStatus = 503;
    var looks = 0;
    await show(t, prefs, await reopen(), relocate: () async => looks++);
    await frames(t);
    expect(looks, 1);
    await t.pump(const Duration(seconds: 50));
    expect(looks, 1);
    await t.pump(const Duration(seconds: 15));
    expect(looks, 2);
  });

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));

    Future<void> open(WidgetTester t, SharedPreferences prefs, Api api) =>
        show(t, prefs, api, language: language);

    testWidgets('saved chats show before the server answers in $language', (
      t,
    ) async {
      final prefs = await keepCopy();
      final state = Completer<void>(), chat = Completer<void>();
      stateHeld = state.future;
      chatHeld = chat.future;
      await open(t, prefs, await reopen());
      expect(find.text('Saved reply'), findsOneWidget);
      expect(find.text('Atlas'), findsOneWidget);
      expect(find.text(l10n.statusConnecting), findsNothing);
      expect(calls.where((call) => call.startsWith('POST')), isEmpty);

      messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'New reply'});
      chat.complete();
      await frames(t);
      // Marking the chat as read waits until the server accepts the account.
      expect(find.text('New reply'), findsOneWidget);
      expect(calls, isNot(contains('POST /api/threads/a/read')));
      state.complete();
      await frames(t);
      expect(calls, contains('POST /api/threads/a/read'));
      expect(find.text(l10n.workspaceError), findsNothing);
    });

    testWidgets('saved chats stay while the server is away in $language', (
      t,
    ) async {
      final prefs = await keepCopy();
      stateStatus = 503;
      await open(t, prefs, await reopen());
      await frames(t);
      expect(find.text('Saved reply'), findsOneWidget);
      expect(find.text(l10n.workspaceError), findsOneWidget);
      expect(calls.where((call) => call.startsWith('POST')), isEmpty);

      // The app tries again by itself.
      stateStatus = 200;
      messages.add({'id': 'n', 'sender': 'Atlas', 'text': 'New reply'});
      await t.pump(const Duration(seconds: 7));
      await frames(t);
      expect(find.text('New reply'), findsOneWidget);
      expect(find.text(l10n.workspaceError), findsNothing);
    });

    testWidgets('a refused account leaves the screen in $language', (t) async {
      final prefs = await keepCopy();
      stateStatus = 401;
      await open(t, prefs, await reopen());
      await frames(t);
      expect(find.text('Saved reply'), findsNothing);
      expect(find.text('Atlas'), findsNothing);
      expect(find.text(l10n.workspaceError), findsOneWidget);
      expect(savedKeys(prefs), isEmpty);
      expect(savedFiles(), isEmpty);
    });

    testWidgets('signing out deletes the saved chats in $language', (t) async {
      final prefs = await keepCopy();
      await SharedAccounts.instance.remember(person('ana'));
      await open(t, prefs, await reopen());
      await frames(t);
      expect(savedKeys(prefs), isNotEmpty);
      await t.tap(find.byTooltip(l10n.menu));
      await frames(t);
      await t.tap(find.byTooltip(l10n.account));
      await frames(t);
      await t.tap(find.text(l10n.signOut));
      await frames(t);
      expect(calls, contains('POST /api/logout'));
      expect(savedKeys(prefs), isEmpty);
      expect(savedFiles(), isEmpty);
    });

    testWidgets('an account without a copy connects first in $language', (
      t,
    ) async {
      phone(t);
      t.platformDispatcher.localesTestValue = [Locale(language)];
      addTearDown(t.platformDispatcher.clearLocalesTestValue);
      final prefs = await SharedPreferences.getInstance();
      final state = Completer<void>();
      stateHeld = state.future;
      await t.pumpWidget(Bots(prefs, account: person('ana'), client: client));
      await t.pump();
      expect(find.text(l10n.statusConnecting), findsOneWidget);
      state.complete();
      await frames(t);
      expect(find.text('Saved reply'), findsOneWidget);
      expect(prefs.getString('url'), bots);
      await t.pumpWidget(const SizedBox());
    });
  }
}
