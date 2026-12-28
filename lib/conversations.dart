import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'attachments.dart';
import 'core/i18n/device_timezone.dart';
import 'domain.dart';

class Conversations {
  Conversations(this.prefs, this.api);
  final SharedPreferences prefs;
  final Api? api;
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
  bool conversationArchive = true;

  /// Context usage reported by the server, by conversation and reply thread.
  final usage = <(String, String?), ContextUsage?>{};
  String id() => DateTime.now().microsecondsSinceEpoch.toString();
  List<Chat> get bots => chats.where((b) => !b.group).toList();
  List<Chat> get active => chats.where((c) => !c.archived).toList();
  List<Chat> get archived => chats.where((c) => c.archived).toList();
  Chat? find(String? id) => chats.where((c) => c.id == id).firstOrNull;
  String conversationPath(String id, [String action = '']) =>
      'conversations/${Uri.encodeComponent(id)}${action.isEmpty ? '' : '/$action'}';
  List<Message> history(String id) => messages.putIfAbsent(id, () => []);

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
  Future<void> load() async {
    final saved = jsonDecode(prefs.getString('data:$scope') ?? '{}') as Json;
    final local = [for (final j in saved['chats'] ?? []) Chat.read(j)];
    conversationArchive = api == null;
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
          for (final j in saved['messages']?[c.id] ?? []) Message.read(j),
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
      parents.addAll(Map<String, String>.from(saved['parents'] ?? {}));
      final state = await api!.call('state');
      final user = state['user'] ?? state['current_user'];
      userId =
          state['user_id'] ??
          state['current_user_id'] ??
          (user is Json ? user['id'] : null);
      managesGlobalKeys = state['can_manage_global_ai_keys'] == true;
      _readActivity(state['unread']);
      chats = [
        for (final j in [...state['bots'], ...state['rooms']])
          Chat.read({
            ...?local.where((c) => c.id == j['id']).firstOrNull?.editData,
            ...j,
          }),
      ];
      await loadArchiveSupport();
    }
  }

  Future<void> loadArchiveSupport() async {
    if (api == null) {
      conversationArchive = true;
      return;
    }
    try {
      final flags = (await api!.call('capabilities'))['capabilities'];
      conversationArchive =
          flags is Json && flags['conversation_archive'] == true;
    } catch (_) {
      conversationArchive = chats.any((c) => c.archived);
    }
    if (!conversationArchive) return;
    try {
      for (final row in await listConversations(archived: 'all')) {
        applyConversation(row);
      }
    } catch (_) {
      // GET /api/state already carries archived and archived_at.
    }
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

  Future<void> setArchived(Chat chat, bool archived) async {
    if (api != null) {
      final body = await api!.call(
        conversationPath(chat.id, archived ? 'archive' : 'unarchive'),
        data: {},
      );
      final conversation = body['conversation'];
      applyConversation(
        conversation is Json
            ? conversation
            : {
                'id': chat.id,
                'archived': archived,
                'archived_at': archived
                    ? DateTime.now().toUtc().toIso8601String()
                    : null,
              },
      );
    } else {
      chat.archived = archived;
      chat.archivedAt = archived
          ? DateTime.now().toUtc().toIso8601String()
          : null;
    }
    save();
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
    save();
  }

  void save() => prefs.setString(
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

  /// The bot in a chat with exactly one bot.
  Chat? partner(Chat chat) => chat.group
      ? chat.members!.length == 1
            ? find(chat.members!.single)
            : null
      : chat;

  /// Creates or updates [chat] and returns the saved version.
  Future<Chat> edit(Chat chat, bool create) async {
    if (api != null) {
      final collection = chat.group ? 'rooms' : 'bots';
      final result = await api!.call(
        create ? collection : '$collection/${chat.id}',
        update: !create,
        data: chat.editData,
      );
      chat = Chat.read({...chat.json, ...result});
    }
    if (!create) {
      final previous = find(chat.id);
      if (previous != null) {
        chat.archived = previous.archived;
        chat.archivedAt = previous.archivedAt;
      }
    }
    final index = chats.indexWhere((c) => c.id == chat.id);
    if (index < 0) {
      chats.add(chat);
    } else {
      chats[index] = chat;
    }
    save();
    return chat;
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
    final history = <Message>[];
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
      history.add(Message.read({...j, 'parent_id': p}));
    }
    messages[chat] = history;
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
    replies[key] = [
      for (final Json j in body['messages'])
        Message.read({...j, 'parent_id': parent}),
    ];
    _report(chat, parent, body);
    _progress(chat, parent, body);
  }

  void _progress(String chat, String? parent, Json body) {
    final key = (chat, parent);
    if (body['thinking'] == true) {
      thinking.add(key);
      final id = tail(chat, parent)?.id;
      if (!_waiting.containsKey(key) || _waiting[key]!.$1 != id) {
        _waiting[key] = (id, DateTime.now());
      }
    } else {
      thinking.remove(key);
      _waiting.remove(key);
    }
    _queue(key, body['queued']);
  }

  void _queue((String, String?) key, Object? rows) => queued[key] = [
    if (rows is List)
      for (final j in rows.whereType<Json>())
        Message.read({...j, 'sender_type': 'user', 'parent_id': key.$2}),
  ];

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
    activity = {
      if (found is Json)
        for (final MapEntry(:key, :value) in found.entries)
          if (value is String) key: value,
    };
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
