import 'dart:convert';

import 'package:flutter/foundation.dart' show listEquals, mapEquals;
import 'package:shared_preferences/shared_preferences.dart';

import 'attachments.dart';
import 'core/i18n/device_timezone.dart';
import 'domain.dart';
import 'saved_chats.dart';

/// Changes to one chat that show before the server answers.
class _Changes<T> {
  _Changes(this.confirmed);

  /// What the server said last. A refused change goes back to this, because
  /// the state before it may be another change that is still on its way.
  T confirmed;

  /// The newest change, the newest one confirmed and those without an answer.
  int newest = 0, known = 0;
  final waiting = <int>{};

  /// Takes a state that was read, unless a change was confirmed since.
  void read(T state) {
    if (known == 0) confirmed = state;
  }
}

class Conversations {
  Conversations(this.prefs, this.api);
  final SharedPreferences prefs;
  final Api? api;
  late final saved = SavedChats(prefs, api);
  String get scope => api?.url ?? 'demo';
  String? userId;

  /// This person may change the AI provider keys everyone uses by default.
  bool managesGlobalKeys = false;
  bool owns(Chat bot) =>
      bot.isOwner ??
      (api == null || (userId != null && userId == bot.ownerUserId));
  List<Chat> chats = [];
  final messages = <String, List<Message>>{};
  final parents = <String, String>{};

  /// Replies loaded for an open thread, by conversation and parent message.
  final replies = <(String, String), List<Message>>{};

  /// Where a bot is replying, by conversation and reply thread.
  final thinking = <(String, String?)>{};

  /// What each chat is doing, by ID: working, needs_input or done. Chats
  /// without a status are missing, and older servers send none.
  Map<String, String> activity = const {};

  /// Messages that wait for a reply to end, oldest first.
  final queued = <(String, String?), List<Message>>{};

  /// The newest message in each place that is waiting, and since when.
  final _waiting = <(String, String?), (String?, DateTime)>{};

  /// Archive, restore and delete are available in Preview and when the server
  /// advertises conversation_archive.
  late bool conversationArchive = api == null;

  /// Counts what reads changed, so the screen is only drawn again for that.
  int changes = 0;

  /// Context usage reported by the server, by conversation and reply thread.
  final usage = <(String, String?), ContextUsage?>{};
  String id() => DateTime.now().microsecondsSinceEpoch.toString();
  List<Chat> get bots => chats.where((b) => !b.group).toList();
  List<Chat> get active => chats.where((c) => !c.archived).toList();
  List<Chat> get archived => chats.where((c) => c.archived).toList();
  Chat? find(String? id) => chats.where((c) => c.id == id).firstOrNull;
  String conversationPath(String id, [String action = '']) =>
      'conversations/${Uri.encodeComponent(id)}${action.isEmpty ? '' : '/$action'}';
  List<Message> history(String id) =>
      messages.putIfAbsent(id, () => saved.messages(id));

  /// The messages of a chat, or of one of its reply threads.
  List<Message> thread(String chat, String? parent) =>
      replies[(chat, parent)] ??
      history(chat).where((m) => m.parent == parent).toList();

  /// The newest message a person or bot wrote in a chat or reply thread.
  Message? tail(String chat, String? parent) =>
      thread(chat, parent).where((m) => !m.system).lastOrNull ??
      history(chat).where((m) => m.id == parent).firstOrNull;

  /// Whether a bot is replying in a chat or reply thread. Older servers only
  /// report it for the whole chat.
  bool replying(String chat, String? parent) =>
      thinking.contains((chat, parent)) ||
      (parent != null &&
          !replies.containsKey((chat, parent)) &&
          thinking.contains((chat, null)));

  /// How long the newest message has waited for a reply.
  Duration waited(String chat, String? parent) =>
      switch (_waiting[(chat, parent)]) {
        (_, final since) => DateTime.now().difference(since),
        null => Duration.zero,
      };
  String path(String id) => 'threads/${Uri.encodeComponent(id)}/messages';

  /// What this phone knows on top of the server, such as pins and pictures.
  (Json, List<Chat>) _local() {
    final data = jsonDecode(prefs.getString('data:$scope') ?? '{}') as Json;
    return (data, [for (final j in data['chats'] ?? []) Chat.read(j)]);
  }

  List<Chat> _merge(Iterable<dynamic> rows, List<Chat> local) => [
    for (final j in rows)
      Chat.read({
        ...?local.where((c) => c.id == j['id']).firstOrNull?.editData,
        ...j,
      }),
  ];

  /// Shows the chats this account had here last time, until [load] is done.
  void restore() {
    final list = saved.read();
    if (list.isEmpty || chats.isNotEmpty) return;
    final (data, local) = _local();
    parents.addAll(Map<String, String>.from(data['parents'] ?? {}));
    chats = _merge(list['chats'] ?? [], local);
    conversationArchive = list['archive'] == true;
  }

  Future<void> load() async {
    // Restored chats already have their local settings.
    final (data, local) = api == null || chats.isEmpty
        ? _local()
        : (<String, dynamic>{}, const <Chat>[]);
    if (api == null) {
      chats = local.isEmpty
          ? [
              Chat('atlas', 'Atlas', 'Research and planning', pin: true),
              Chat('nova', 'Nova', 'Writing and ideas'),
              Chat(
                'studio',
                'Studio',
                'Creative team',
                members: ['atlas', 'nova'],
                pin: true,
              ),
            ]
          : local;
      for (final c in chats) {
        messages[c.id] = [
          for (final j in data['messages']?[c.id] ?? []) Message.read(j),
        ];
      }
      if (local.isEmpty) {
        history('nova').add(
          Message(
            'style',
            'Nova',
            '',
            null,
            StructuredQuestion.read({
              'question': 'Which writing style should I use?',
              'input_type': 'select',
              'allow_custom': true,
              'options': [
                {'value': 'concise', 'label': 'Concise', 'recommended': true},
                {'value': 'detailed', 'label': 'Detailed'},
              ],
            }),
          ),
        );
        history('atlas').add(
          Message('hello', 'Atlas', 'What would you like to explore today?'),
        );
      }
    } else {
      parents.addAll(Map<String, String>.from(data['parents'] ?? {}));
      final known = {for (final c in chats) c.id};
      // These do not need each other's answers.
      final archive = _loadArchive();
      final state = await api!.state();
      final user = state['user'] ?? state['current_user'];
      userId =
          state['user_id'] ??
          state['current_user_id'] ??
          (user is Json ? user['id'] : null);
      managesGlobalKeys = state['can_manage_global_ai_keys'] == true;
      _readActivity(state['unread']);
      final rows = [...state['bots'], ...state['rooms']];
      // Chats may have changed here while the server answered.
      chats = [
        ..._merge(rows, chats.isEmpty ? local : chats),
        for (final c in chats)
          if (!known.contains(c.id) && !rows.any((j) => j['id'] == c.id)) c,
      ];
      final (supported, archived) = await archive;
      conversationArchive = supported ?? chats.any((c) => c.archived);
      if (conversationArchive) archived.forEach(applyConversation);
      for (final row in rows) {
        final id = row['id'];
        if (_editing[id] case final edits?) {
          edits.read(Chat.read({...edits.confirmed.json, ...row}));
        }
        _archiving[id]?.read(conversationRecord(find(id)!));
      }
      _keep();
    }
  }

  /// Whether the server archives chats, if it says so, and their status.
  Future<(bool?, List<Json>)> _loadArchive() async {
    // GET /api/state already carries archived and archived_at, so chats work
    // without this list.
    final rows = listConversations(archived: 'all')
        .onError<Object>((_, _) => const <Json>[]);
    try {
      final flags = (await api!.call('capabilities'))['capabilities'];
      return flags is Json && flags['conversation_archive'] == true
          ? (true, await rows)
          : (false, const <Json>[]);
    } catch (_) {
      return (null, await rows);
    }
  }

  /// Takes a refused account off the screen and off the phone.
  Future<void> forget() {
    _requests.updateAll((_, version) => version + 1);
    chats = [];
    activity = const {};
    messages.clear();
    replies.clear();
    parents.clear();
    queued.clear();
    thinking.clear();
    _waiting.clear();
    usage.clear();
    return saved.clear();
  }

  Future<List<Json>> listConversations({String archived = 'false'}) async {
    if (api == null) {
      return [
        for (final chat in chats)
          if (archived == 'all' ||
              (archived == 'true' || archived == 'archived') == chat.archived)
            conversationRecord(chat),
      ];
    }
    final body = await api!.call(
      'conversations?archived=${Uri.encodeQueryComponent(archived)}',
    );
    return [
      for (final row in body['conversations'] ?? [])
        if (row is Json) row,
    ];
  }

  Future<Json> readConversation(String id) async {
    if (api == null) {
      final chat = find(id);
      if (chat == null) throw ApiException(404);
      return conversationRecord(chat);
    }
    final body = await api!.call(conversationPath(id));
    final conversation = body['conversation'];
    if (conversation is! Json) throw const FormatException();
    applyConversation(conversation);
    return conversation;
  }

  Json conversationRecord(Chat chat) => {
    'id': chat.id,
    'name': chat.name,
    'kind': chat.group ? 'room' : 'bot',
    'archived': chat.archived,
    'archived_at': chat.archivedAt,
  };

  void applyConversation(Json row) {
    final chat = find(row['id'] as String?);
    if (chat == null) return;
    chat.archived = row['archived'] == true;
    chat.archivedAt = row['archived_at'] is String
        ? row['archived_at'] as String
        : null;
  }

  /// Archive changes and edits on their way, by chat.
  final _archiving = <String, _Changes<Json>>{};
  final _editing = <String, _Changes<Chat>>{};

  /// Shows a change at once and sends it. An old answer never undoes a newer
  /// change, and a refused one goes back to what the server confirmed.
  Future<T> _change<T>(
    Map<String, _Changes<T>> all,
    String id, {
    required T before,
    required T after,
    required Future<T> Function() send,
    required void Function(T state) show,
  }) async {
    final changes = all.putIfAbsent(id, () => _Changes(before));
    final version = ++changes.newest;
    changes.waiting.add(version);
    show(after);
    try {
      final state = await send();
      if (version > changes.known) {
        changes.known = version;
        changes.confirmed = state;
      }
      return state;
    } finally {
      changes.waiting.remove(version);
      if (changes.waiting.isEmpty) all.remove(id);
      // The account may be gone from this phone by now.
      if (find(id) != null) {
        if (!changes.waiting.contains(changes.newest)) show(changes.confirmed);
        save();
      }
    }
  }

  Future<void> setArchived(Chat chat, bool archived) {
    final id = chat.id, before = conversationRecord(find(id) ?? chat);
    final after = {
      ...before,
      'archived': archived,
      'archived_at': archived ? DateTime.now().toUtc().toIso8601String() : null,
    };
    return _change<Json>(
      _archiving,
      id,
      before: before,
      after: after,
      send: () async {
        final body = await api?.call(
          conversationPath(id, archived ? 'archive' : 'unarchive'),
          data: {},
        );
        final conversation = body?['conversation'];
        return conversation is Json ? conversation : after;
      },
      show: applyConversation,
    );
  }

  /// Deletes messages and dependent rows. The bot or group stays.
  Future<void> deleteConversation(Chat chat) async {
    if (api != null) {
      final body = await api!.call(conversationPath(chat.id), method: 'DELETE');
      if (body['deleted'] != true || body['id'] != chat.id) {
        throw const FormatException();
      }
    }
    messages[chat.id] = [];
    replies.removeWhere((key, _) => key.$1 == chat.id);
    thinking.removeWhere((key) => key.$1 == chat.id);
    queued.removeWhere((key, _) => key.$1 == chat.id);
    usage.removeWhere((key, _) => key.$1 == chat.id);
    chat.archived = false;
    chat.archivedAt = null;
    saved.keepMessages(chat.id, const []);
    save();
  }

  void save() {
    prefs.setString(
      'data:$scope',
      jsonEncode({
        'chats': [for (final c in chats) c.json],
        if (api == null)
          'messages': messages.map(
            (k, v) => MapEntry(k, v.map((m) => m.json).toList()),
          ),
        'parents': parents,
      }),
    );
    _keep();
  }

  void _keep() => saved.keep(chats, archive: conversationArchive);

  /// The bot in a chat with exactly one bot.
  Chat? partner(Chat chat) => chat.group
      ? chat.members!.length == 1
            ? find(chat.members!.single)
            : null
      : chat;

  /// Creates or updates [chat] and returns the saved version.
  Future<Chat> edit(Chat chat, bool create) async {
    Future<Chat> send() async {
      if (api == null) return chat;
      final collection = chat.group ? 'rooms' : 'bots';
      final result = await api!.call(
        create ? collection : '$collection/${chat.id}',
        update: !create,
        data: chat.editData,
      );
      return Chat.read({...chat.json, ...result});
    }

    final before = create ? null : find(chat.id);
    if (before == null) {
      chat = await send();
      _put(chat);
      save();
      return chat;
    }
    return _change(
      _editing,
      chat.id,
      before: before,
      after: chat,
      send: send,
      show: _put,
    );
  }

  /// Puts [chat] in the place of the one with its ID. Edits never archive.
  void _put(Chat chat) {
    final index = chats.indexWhere((c) => c.id == chat.id);
    if (index < 0) {
      chats.add(chat);
      return;
    }
    chat.archived = chats[index].archived;
    chat.archivedAt = chats[index].archivedAt;
    chats[index] = chat;
  }

  final _requests = <(String, String?), int>{};

  /// Counts a request, so an answer that arrives late is ignored.
  int _next((String, String?) key) =>
      _requests[key] = (_requests[key] ?? 0) + 1;

  Future<void> refresh(String chat) async {
    if (api == null) return;
    final key = (chat, null);
    final version = _next(key);
    final body = await api!.call(path(chat));
    if (version != _requests[key]) return;
    String? parent;
    bool changed = false;
    // Older servers return replies here too. Their flat histories associate
    // each bot response with the preceding user turn.
    final rows = <Message>[];
    for (final Json j in body['messages']) {
      final id = j['id'];
      if (j['sender_type'] == 'user' || j['sender'] == 'You') {
        parent = j['parent_id'] ?? parents[id];
      }
      final p = j['parent_id'] ?? parents[id] ?? parent;
      if (p != null && parents[id] != p) {
        parents[id] = p;
        changed = true;
      }
      rows.add(Message.read({...j, 'parent_id': p}));
    }
    final before = history(chat), list = _update(before, rows);
    messages[chat] = list;
    if (!identical(list, before) || !saved.isNewest(chat)) {
      saved.keepMessages(chat, list);
    }
    _report(chat, null, body);
    _progress(chat, null, body);
    if (changed) save();
  }

  /// Loads the replies to one message. The chat itself only counts them.
  Future<void> refreshThread(String chat, String parent) async {
    if (api == null) return;
    final key = (chat, parent);
    final version = _next(key);
    final body = await api!.call(
      '${path(chat)}?parent_id=${Uri.encodeQueryComponent(parent)}',
    );
    // Older servers ignore parent_id and send every message with the chat.
    if (version != _requests[key] || body['parent'] is! Json) return;
    replies[key] = _update(replies[key], [
      for (final Json j in body['messages'])
        Message.read({...j, 'parent_id': parent}),
    ]);
    _report(chat, parent, body);
    _progress(chat, parent, body);
  }

  /// The messages after a read. One that did not change stays the same object,
  /// so its row is not built again. Without any change the list stays as well.
  List<Message> _update(List<Message>? before, List<Message> after) {
    final known = {for (final m in before ?? const <Message>[]) m.id: m};
    final list = [
      for (final m in after)
        if (known[m.id] case final old? when old.same(m)) old else m,
    ];
    if (before != null && listEquals(before, list)) return before;
    changes++;
    return list;
  }

  void _progress(String chat, String? parent, Json body) {
    final key = (chat, parent);
    if (body['thinking'] == true) {
      if (thinking.add(key)) changes++;
      final id = tail(chat, parent)?.id;
      if (!_waiting.containsKey(key) || _waiting[key]!.$1 != id) {
        _waiting[key] = (id, DateTime.now());
      }
    } else {
      if (thinking.remove(key)) changes++;
      _waiting.remove(key);
    }
    _queue(key, body['queued']);
  }

  void _queue((String, String?) key, Object? rows) =>
      queued[key] = _update(queued[key], [
        if (rows is List)
          for (final j in rows.whereType<Json>())
            Message.read({...j, 'sender_type': 'user', 'parent_id': key.$2}),
      ]);

  /// Takes back a message that has not gone out yet.
  Future<void> removeQueued(String chat, String? parent, String id) async {
    final query = parent == null
        ? ''
        : '?parent_id=${Uri.encodeQueryComponent(parent)}';
    final body = await api!.call(
      'threads/${Uri.encodeComponent(chat)}/queue/${Uri.encodeComponent(id)}$query',
      method: 'DELETE',
    );
    _queue((chat, parent), body['queued']);
  }

  /// Reads the status of every chat. The last one stays after an error.
  Future<void> loadActivity() async {
    try {
      _readActivity(await api?.call('state/unread'));
    } catch (_) {
      // The next read tries again.
    }
  }

  void _readActivity(Object? unread) {
    final found = unread is Json ? unread['activity'] : null;
    final next = <String, String>{
      if (found is Json)
        for (final MapEntry(:key, :value) in found.entries)
          if (value is String) key: value,
    };
    if (mapEquals(activity, next)) return;
    activity = next;
    changes++;
  }

  /// Tells the server that this person has seen a chat or reply thread.
  Future<void> markRead(String chat, String? parent) async {
    try {
      await api?.call(
        'threads/${Uri.encodeComponent(chat)}/read',
        data: {'parent_id': ?parent},
      );
    } catch (_) {
      // The badge on other devices clears the next time the chat opens.
    }
  }

  void _report(String chat, String? parent, Json body) {
    final reported = ContextUsage.read(body['context_usage']);
    if (reported != null) usage[(chat, parent)] = reported;
  }

  /// Asks the server once for a conversation that has no stored usage yet.
  Future<void> loadUsage(String chat, String? parent) async {
    final key = (chat, parent);
    if (api == null || usage.containsKey(key) || history(chat).isEmpty) return;
    usage[key] = null;
    try {
      final reported = await api!.fetchThreadContext(chat, parentId: parent);
      usage[key] ??= reported;
    } catch (_) {
      // Older servers do not measure context. Chat works without it.
    }
  }

  Future<void> send(
    Chat chat,
    String text,
    String? parent,
    Model? voice, {
    List<String> attachmentIds = const [],
  }) async {
    if (api != null) {
      // An answer to an earlier read could show this message twice.
      final key = (chat.id, parent);
      _next(key);
      final timezone = await deviceTimezone();
      final result = await api!.call(
        path(chat.id),
        data: {
          'text': text,
          if (attachmentIds.isNotEmpty) 'attachment_ids': attachmentIds,
          'timezone': ?timezone,
          'parent_id': ?parent,
          // Waits its turn if a bot is already replying.
          'send_mode': 'queue',
          'model': Model.auto.id,
          'voice_model': ?voice?.id,
        },
      );
      _report(chat.id, parent, result);
      if (result['id'] is String) {
        // Shown until the next read, even if that read fails.
        final sent = Message.read({
          'text': text,
          ...result,
          'sender_type': 'user',
          'parent_id': parent,
        });
        final list = result['queued'] == true
            ? queued.putIfAbsent(key, () => [])
            : replies[key] ?? history(chat.id);
        if (!list.any((m) => m.id == sent.id)) list.add(sent);
        // The next read brings nothing new, so it would not save this message.
        if (identical(list, messages[chat.id])) {
          saved.keepMessages(chat.id, list);
        }
      }
      if (parent != null) {
        parents[result['id']] = parent;
        save();
      }
      if (chat.archived) {
        chat.archived = false;
        chat.archivedAt = null;
        save();
      }
      return;
    }
    if (chat.archived) {
      chat.archived = false;
      chat.archivedAt = null;
    }
    final list = history(chat.id);
    list.add(Message(id(), 'You', text, parent));
    final members = chat.group
        ? bots.where((b) => chat.members!.contains(b.id))
        : [chat];
    final mentioned = members.where(
      (b) => RegExp(
        '@${RegExp.escape(b.name)}(?![A-Za-z0-9_])',
        caseSensitive: false,
      ).hasMatch(text),
    );
    for (final bot in mentioned.isEmpty ? members : mentioned) {
      list.add(
        Message(
          '${id()}-${list.length}',
          bot.name,
          'Preview · I received “$text”',
          parent,
        ),
      );
    }
    save();
  }
}
