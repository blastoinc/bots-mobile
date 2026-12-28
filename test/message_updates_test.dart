import 'dart:async';
import 'dart:convert';

import 'package:bots_mobile/chat_status.dart';
import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/message_list.dart';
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

class _Push implements PushDevice {
  final tapped = StreamController<Json>.broadcast();
  @override
  Future<bool> permission() async => false;
  @override
  Future<String?> token() async => null;
  @override
  Stream<String> get refresh => const Stream.empty();
  @override
  Stream<Json> get incoming => const Stream.empty();
  @override
  Stream<Json> get opened => tapped.stream;
  @override
  Future<Json?> initial() async => null;
}

http.Response reply(Object body, [int status = 200]) => http.Response(
  jsonEncode(body),
  status,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

/// Answers like Blasto Bots with message_updates, for the one chat "a".
class _Server {
  /// The messages of the chat, and the replies to each message.
  final places = <String?, List<Json>>{null: []};

  /// Every change so far. A cursor says how many of them a reader has.
  final _changes = <(String?, String)>[];

  /// The query of every read of messages.
  final asked = <Map<String, String>>[];

  /// Holds back an answer that is ready, by parameter. A read with wait gets
  /// its answer when it is let go.
  final held = <String, Completer<void>>{};
  bool updates = true, thinking = false, lost = false;
  int pageStatus = 200;
  Json? writing;

  void put(String id, [Json more = const {}, String? parent]) {
    final list = places.putIfAbsent(parent, () => []);
    final index = list.indexWhere((m) => m['id'] == id);
    if (index < 0) {
      list.add({
        'id': id,
        'sender': 'Atlas',
        'created_at': DateTime.utc(2026)
            .add(Duration(minutes: _changes.length))
            .toIso8601String(),
        ...more,
      });
    } else {
      list[index] = {...list[index], ...more};
    }
    _changes.add((parent, id));
  }

  void remove(String id) {
    places[null]!.removeWhere((m) => m['id'] == id);
    _changes.add((null, id));
  }

  /// Fills the chat with messages m0, m1 and so on.
  void fill(int count) {
    for (var i = 0; i < count; i++) {
      put('m$i', {'text': 'Message $i'});
    }
  }

  Json _answer(Map<String, String> query) {
    final parent = query['parent_id'], all = places[parent] ?? const <Json>[];
    final body = {
      if (parent != null)
        'parent': places[null]!.firstWhere((m) => m['id'] == parent),
      'thinking': thinking,
      'writing': ?writing,
    };
    if (!updates) return {...body, 'messages': all};
    body['cursor'] =
        '${_changes.length}/$thinking/${writing?['text'] ?? ''}';
    if (query['before'] case final before?) {
      final end = all.indexWhere((m) => m['id'] == before);
      final start = end - int.parse(query['limit']!);
      return {
        ...body,
        'cursor': 'never keep this',
        'messages': all.sublist(start < 0 ? 0 : start, end),
        'has_more': start > 0,
      };
    }
    final after = query['after'];
    if (after != null && !lost) {
      final ids = {
        for (final (place, id)
            in _changes.skip(int.parse(after.split('/').first)))
          if (place == parent) id,
      };
      return {
        ...body,
        'messages': [
          for (final m in all)
            if (ids.contains(m['id'])) m,
        ],
        'removed': [
          for (final id in ids)
            if (!all.any((m) => m['id'] == id)) id,
        ],
      };
    }
    lost = false;
    final limit = after != null
        ? 50
        : int.parse(query['limit'] ?? '${all.length}');
    final start = all.length - limit;
    return {
      ...body,
      if (after != null) 'reset': true,
      'messages': all.sublist(start < 0 ? 0 : start),
      'has_more': start > 0,
    };
  }

  Future<http.Response> call(http.Request r) async {
    final path = r.url.path;
    if (path == '/api/state') {
      return reply({
        'bots': [
          {'id': 'a', 'name': 'Atlas'},
        ],
        'rooms': [],
      });
    }
    if (r.method == 'DELETE') return reply({'deleted': true, 'id': 'a'});
    if (path != '/api/threads/a/messages') return reply({});
    if (r.method == 'POST') {
      final text = (jsonDecode(r.body) as Json)['text'];
      put('sent', {'sender_type': 'user', 'text': text});
      return reply(places[null]!.last);
    }
    final query = r.url.queryParameters;
    asked.add(query);
    if (query.containsKey('wait')) await held['wait']?.future;
    final status = query.containsKey('before') ? pageStatus : 200;
    final answer = reply(_answer(query), status);
    for (final name in ['before', 'after', 'parent_id']) {
      if (query.containsKey(name)) await held[name]?.future;
    }
    return answer;
  }

  void release(String name) => held.remove(name)!.complete();

  Iterable<Map<String, String>> askedWith(String name) =>
      asked.where((query) => query.containsKey(name));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const timezone = MethodChannel('dev.blasto.bots_app/timezone');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late _Server server;
  late _Push push;

  setUp(() {
    server = _Server();
    push = _Push();
    messenger.setMockMethodCallHandler(timezone, (_) async => null);
  });
  tearDown(() => messenger.setMockMethodCallHandler(timezone, null));

  Api connect() =>
      Api('https://bots.example', 'Bearer test', MockClient(server.call));

  group('a chat asks only for changes', () {
    late Conversations store;

    setUp(() async {
      SharedPreferences.setMockInitialValues({});
      store = Conversations(await SharedPreferences.getInstance(), connect());
      server.fill(120);
    });

    Future<void> requests() => Future.delayed(const Duration(milliseconds: 20));

    List<String> ids() => [for (final m in store.history('a')) m.id];

    List<String> range(int from, int to) => [
      for (var i = from; i < to; i++) 'm$i',
    ];

    Message message(String id) => store.original('a', id)!;

    test('after it opened with the newest page', () async {
      await store.refresh('a');
      expect(server.asked.single, {'limit': '50'});
      expect(ids(), range(70, 120));
      expect(store.hasOlder('a'), isTrue);

      final cursor = store.cursor('a', null)!, kept = message('m80');
      server.put('m119', {'reply_count': 1});
      server.remove('m118');
      server.put('n', {'text': 'New'});
      await store.refresh('a');
      expect(server.asked.last, {'after': cursor});
      expect(ids(), [...range(70, 118), 'm119', 'n']);
      expect(message('m119').replyCount, 1);
      expect(message('m80'), same(kept));

      // Nothing new keeps everything as it is, so nothing is drawn again.
      final list = store.history('a'), changes = store.changes;
      await store.refresh('a', wait: true);
      expect(server.asked.last.keys, ['after', 'wait']);
      expect(store.history('a'), same(list));
      expect(store.changes, changes);
    });

    test('and keeps a change to a message in an older page that is still on '
        'its way', () async {
      await store.refresh('a');
      server.held['before'] = Completer();
      final page = store.loadOlder('a');
      await requests();
      server.put('m40', {'reply_count': 3});
      server.put('m41', {'text': 'Edited'});
      server.remove('m42');
      await store.refresh('a');
      expect(ids(), range(70, 120));

      server.release('before');
      await page;
      expect(server.asked[1], {'before': 'm70', 'limit': '50'});
      expect(ids(), [...range(20, 42), ...range(43, 120)]);
      expect(message('m40').replyCount, 3);
      expect(message('m41').text, 'Edited');

      // The next changes still start from the newest read.
      final cursor = store.cursor('a', null);
      await store.refresh('a');
      expect(server.asked.last, {'after': cursor});
      await store.loadOlder('a');
      expect(ids(), [...range(0, 42), ...range(43, 120)]);
      expect(store.hasOlder('a'), isFalse);
      await store.loadOlder('a');
      expect(server.askedWith('before'), hasLength(2));
    });

    test('until the list starts over', () async {
      await store.refresh('a');
      server.held['before'] = Completer();
      final page = store.loadOlder('a');
      await requests();
      server.put('m40', {'reply_count': 3});
      await store.refresh('a');
      server.put('n', {'text': 'New'});
      server.lost = true;
      await store.refresh('a');
      expect(ids(), [...range(71, 120), 'n']);

      // The page was for the list before.
      server.release('before');
      await page;
      expect(ids(), [...range(71, 120), 'n']);
      expect(store.hasOlder('a'), isTrue);
      await store.loadOlder('a');
      expect(ids(), [...range(21, 120), 'n']);
      expect(message('m40').replyCount, 3);
    });

    test('and asks again for an older page that failed', () async {
      await store.refresh('a');
      server.pageStatus = 500;
      await store.loadOlder('a');
      await store.loadOlder('a');
      expect(server.askedWith('before'), hasLength(1));
      server.pageStatus = 200;
      await store.refresh('a');
      await store.loadOlder('a');
      expect(ids(), range(20, 120));
    });

    test('and puts a sent message behind earlier ones', () async {
      await store.refresh('a');
      server.put('n', {'text': 'Before'});
      await store.send(Chat('a', 'Atlas', ''), 'Hello', null, null);
      expect(ids().last, 'sent');
      await store.refresh('a');
      expect(ids(), [...range(70, 120), 'n', 'sent']);
    });

    test('in a reply thread, which loads in full', () async {
      for (var i = 0; i < 60; i++) {
        server.put('r$i', {'text': 'Reply $i'}, 'm3');
      }
      await store.refresh('a');
      await store.refreshThread('a', 'm3');
      expect(server.asked.last, {'parent_id': 'm3'});
      expect(store.thread('a', 'm3'), hasLength(60));
      // This message is not in the page of the chat.
      expect(message('m3').text, 'Message 3');

      final cursor = store.cursor('a', 'm3')!;
      server.put('r60', {'text': 'Reply 60'}, 'm3');
      await store.refreshThread('a', 'm3');
      expect(server.asked.last, {'parent_id': 'm3', 'after': cursor});
      expect(store.thread('a', 'm3'), hasLength(61));

      server.lost = true;
      await store.refreshThread('a', 'm3');
      expect(server.asked.last, {'parent_id': 'm3'});
      expect(store.thread('a', 'm3'), hasLength(61));
      expect(ids(), range(70, 120));
    });

    test('and never saves or lists the words being written', () async {
      server
        ..thinking = true
        ..writing = {'bot_id': 'a', 'sender': 'Atlas', 'text': 'The plan'};
      await store.refresh('a');
      final words = store.writing('a', null)!;
      expect((words.sender, words.text), ('Atlas', 'The plan'));
      expect(ids(), range(70, 120));
      await store.refresh('a');
      expect(store.writing('a', null), same(words));

      server
        ..thinking = false
        ..writing = null
        ..put('n', {'text': 'The plan is ready'});
      await store.refresh('a');
      expect(store.writing('a', null), isNull);
      expect(ids().last, 'n');
    });

    test('and drops an answer from before the chat was deleted', () async {
      await store.refresh('a');
      server.put('n', {'text': 'New'});
      server.held['after'] = Completer();
      final read = store.refresh('a');
      await requests();
      await store.deleteConversation(Chat('a', 'Atlas', ''));
      server.release('after');
      await read;
      expect(ids(), isEmpty);
      expect(store.cursor('a', null), isNull);
    });

    test('unless the server is older', () async {
      server.updates = false;
      await store.refresh('a');
      expect(ids(), range(0, 120));
      expect(store.hasOlder('a'), isFalse);
      server.put('n', {'text': 'New'});
      await store.refresh('a', wait: true);
      expect(server.asked.last, {'limit': '50'});
      expect(ids(), [...range(0, 120), 'n']);
    });
  });

  Future<void> frames(WidgetTester t, [int count = 20]) async {
    for (var i = 0; i < count; i++) {
      await t.pump(const Duration(milliseconds: 50));
    }
  }

  Future<void> open(WidgetTester t, String language) async {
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
          connect(),
          (_, _) {},
          device: push,
        ),
      ),
    );
    await frames(t);
  }

  /// Scrolls up until a message is on screen.
  Future<void> scrollTo(WidgetTester t, String text) async {
    await t.dragUntilVisible(
      find.text(text),
      find.byType(MessageList),
      const Offset(0, 300),
    );
    await frames(t);
  }

  for (final language in ['en', 'es']) {
    final l10n = lookupAppLocalizations(Locale(language));

    /// The words of a reply that is not done, with the label for a screen
    /// reader.
    final writing = find.byWidgetPredicate(
      (w) =>
          w is Semantics &&
          w.properties.label == l10n.statusWriting &&
          w.properties.liveRegion == true,
    );

    testWidgets('older messages load near the first one in $language', (
      t,
    ) async {
      server.fill(120);
      await open(t, language);
      expect(find.text('Message 119'), findsOneWidget);
      expect(server.askedWith('before'), isEmpty);

      server.held['before'] = Completer();
      await scrollTo(t, 'Message 75');
      final read = find.text('Message 75');
      final place = t.getTopLeft(read).dy;
      expect(server.askedWith('before').single['before'], 'm70');

      // This change comes before the page with the old version.
      server.put('m50', {'reply_count': 2});
      await t.pump(const Duration(seconds: 6));
      await frames(t);
      server.release('before');
      await frames(t);
      expect(t.getTopLeft(read).dy, moreOrLessEquals(place, epsilon: 1));
      expect(server.askedWith('before'), hasLength(1));

      await scrollTo(t, 'Message 50');
      expect(find.text(l10n.replies(2)), findsOneWidget);
    });

    testWidgets('older messages that fail come with the next read in '
        '$language', (t) async {
      server
        ..fill(120)
        ..pageStatus = 500;
      await open(t, language);
      await scrollTo(t, 'Message 75');
      expect(server.askedWith('before'), hasLength(1));
      expect(find.text(l10n.requestFailed), findsNothing);

      server.pageStatus = 200;
      await t.pump(const Duration(seconds: 6));
      await frames(t);
      expect(server.askedWith('before'), hasLength(2));
      await scrollTo(t, 'Message 50');
    });

    testWidgets('the words of a reply take the place of the phrase in '
        '$language', (t) async {
      server
        ..fill(2)
        ..thinking = true
        ..held['wait'] = Completer();
      await open(t, language);
      expect(find.text(l10n.statusThinking), findsOneWidget);
      expect(server.askedWith('wait'), hasLength(1));

      for (final text in ['The plan', 'The plan is']) {
        server.writing = {'bot_id': 'a', 'sender': 'Atlas', 'text': text};
        server.release('wait');
        server.held['wait'] = Completer();
        await frames(t);
        expect(find.text(text), findsOneWidget);
        expect(find.byType(ChatStatus), findsNothing);
        // A screen reader hears the label once, and the words are not part of
        // it. Nothing moves.
        expect(writing, findsOneWidget);
        expect(
          t.getSemantics(find.text(text)),
          isNot(isSemantics(isLiveRegion: true)),
        );
        expect(t.hasRunningAnimations, isFalse);
      }

      server
        ..thinking = false
        ..writing = null
        ..put('n', {'text': 'The plan is ready'})
        ..release('wait');
      await frames(t);
      expect(find.text('The plan is ready'), findsOneWidget);
      expect(writing, findsNothing);
      expect(find.byType(ChatStatus), findsNothing);

      // Without a reply the usual pace applies.
      server.asked.clear();
      await t.pump(const Duration(seconds: 6));
      await frames(t);
      expect(server.asked.single.keys, ['after']);
    });

    testWidgets('a finished reply stays where it is read in $language', (
      t,
    ) async {
      final text = [for (var i = 0; i < 80; i++) 'Line $i'].join('\n\n');
      server
        ..fill(2)
        ..thinking = true
        ..writing = {'bot_id': 'a', 'sender': 'Atlas', 'text': text}
        ..held['wait'] = Completer();
      await open(t, language);
      await t.drag(find.byType(MessageList), const Offset(0, 1000));
      await frames(t);
      // The reply alone fills the screen.
      expect(find.text('Message 1'), findsNothing);
      final line = find.text('Line 40');
      final place = t.getTopLeft(line).dy;

      server
        ..thinking = false
        ..writing = null
        ..put('n', {'text': '$text\n\nLine 80'})
        ..put('u', {'sender_type': 'user', 'text': 'Thanks'})
        ..release('wait');
      await frames(t);
      expect(writing, findsNothing);
      expect(t.getTopLeft(line).dy, moreOrLessEquals(place, epsilon: 1));
    });

    testWidgets('a chat waits for one answer at a time in $language', (
      t,
    ) async {
      server
        ..fill(2)
        ..thinking = true
        ..held['wait'] = Completer();
      await open(t, language);
      await t.pump(const Duration(seconds: 10));
      expect(server.askedWith('wait'), hasLength(1));

      // A sent message does not wait for that answer.
      await t.enterText(find.byType(TextField), 'Hello');
      await t.pump();
      await t.tap(find.byTooltip(l10n.queueMessage));
      await frames(t);
      expect(find.text('Hello'), findsOneWidget);
      expect(server.askedWith('wait'), hasLength(2));

      // Both answers bring nothing new, and only the newest goes on.
      server.release('wait');
      server.held['wait'] = Completer();
      await frames(t, 60);
      expect(server.askedWith('wait'), hasLength(3));

      server
        ..thinking = false
        ..release('wait');
      await frames(t);
    });

    testWidgets('a reply thread shows its message from another page in '
        '$language', (t) async {
      server
        ..fill(120)
        ..put('r', {'text': 'Answer'}, 'm3')
        ..put('m3', {'reply_count': 1});
      await open(t, language);
      server.held['parent_id'] = Completer();
      push.tapped.add({'bot_id': 'a', 'parent_id': 'm3'});
      await frames(t);
      expect(find.byType(LoadingRows), findsOneWidget);
      expect(find.text(l10n.originalUnavailable), findsNothing);
      server.release('parent_id');
      await frames(t);
      expect(find.text('Message 3'), findsOneWidget);
      expect(find.text('Answer'), findsOneWidget);
      expect(find.text(l10n.originalUnavailable), findsNothing);
    });
  }
}
