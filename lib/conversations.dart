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
  bool owns(Chat bot) =>
      bot.isOwner ??
      (api == null || (userId != null && userId == bot.ownerUserId));
  List<Chat> chats = [];
  ModelCatalog catalog = const ModelCatalog();
  final messages = <String, List<Message>>{};
  final parents = <String, String>{};
  final thinking = <String>{};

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
      catalog = ModelCatalog.read(state);
      final user = state['user'] ?? state['current_user'];
      userId =
          state['user_id'] ??
          state['current_user_id'] ??
          (user is Json ? user['id'] : null);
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
    thinking.remove(chat.id);
    usage.removeWhere((key, _) => key.$1 == chat.id);
    chat.archived = false;
    chat.archivedAt = null;
    save();
  }

  /// Picks up providers connected in Core since the last load.
  Future<void> refreshCatalog() async {
    if (api == null) return;
    catalog = ModelCatalog.read(await api!.call('state'));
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

  final _requests = <String, int>{};
  Future<void> refresh(String chat) async {
    if (api == null) return;
    final version = _requests[chat] = (_requests[chat] ?? 0) + 1;
    final body = await api!.call(path(chat));
    if (version != _requests[chat]) return;
    if (body['thinking'] == true) {
      thinking.add(chat);
    } else {
      thinking.remove(chat);
    }
    String? parent;
    bool changed = false;
    // Flat histories associate each bot response with the preceding user turn.
    final history = <Message>[];
    for (final Json j in body['messages']) {
      final m = Message.read(j);
      if (m.sender == 'You') parent = m.parent ?? parents[m.id];
      final p = m.parent ?? parents[m.id] ?? parent;
      if (p != null && parents[m.id] != p) {
        parents[m.id] = p;
        changed = true;
      }
      history.add(
        Message(
          m.id,
          m.sender,
          m.text,
          p,
          m.question,
          m.worksheetId,
          m.attachments,
        ),
      );
    }
    messages[chat] = history;
    _report(chat, null, body);
    if (changed) save();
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
    Model? model,
    Model? voice, {
    String? vibeProjectId,
    List<String> attachmentIds = const [],
  }) async {
    if (api != null) {
      final timezone = await deviceTimezone();
      final result = await api!.call(
        path(chat.id),
        data: {
          'text': text,
          if (attachmentIds.isNotEmpty) 'attachment_ids': attachmentIds,
          'timezone': ?timezone,
          'vibeProjectId': ?vibeProjectId,
          'parent_id': ?parent,
          // Auto keeps each bot's own routing. A picked model skips it.
          'model': (model ?? Model.auto).id,
          'provider': ?model?.provider,
          if (model != null) 'smart_routing': false,
          'voice_model': ?voice?.id,
        },
      );
      _report(chat.id, parent, result);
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
