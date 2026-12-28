import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

/// What the phone keeps so an account's chats show before the server answers:
/// the chat list and the newest messages of the chats read last. It is never
/// shown for another account and goes away when the account signs out.
class SavedChats {
  SavedChats(this.prefs, this.api);

  static const maxChats = 10, maxMessages = 50, maxCharacters = 60000;
  static const _prefix = 'saved:';

  final SharedPreferences prefs;
  final Api? api;

  /// The chats with saved messages, the one read last first.
  late List<String> _recent = [
    for (final id in read()['recent'] ?? [])
      if (id is String) id,
  ];

  /// Quoted, so one account or chat ID is never the start of another.
  static String _keyOf(String account) => '$_prefix${jsonEncode(account)}';

  /// Null in Preview, after sign-out and when nobody knows who signed in.
  String? get _key => switch (api?.account) {
    final account? => _keyOf(account),
    null => null,
  };

  static Object? _decode(SharedPreferences prefs, String? key) {
    try {
      return jsonDecode(key == null ? 'null' : prefs.getString(key) ?? 'null');
    } on FormatException {
      return null;
    }
  }

  void _write(String key, Object value) {
    final text = jsonEncode(value);
    if (prefs.getString(key) != text) prefs.setString(key, text);
  }

  static Json _list(SharedPreferences prefs, String? key) {
    final saved = _decode(prefs, key);
    return saved is Json ? saved : {};
  }

  /// The server that last accepted [account].
  static String? server(SharedPreferences prefs, String account) {
    final url = _list(prefs, _keyOf(account))['url'];
    return url is String ? url : null;
  }

  /// The chat list as [keep] saved it, or an empty map.
  Json read() => _list(prefs, _key);

  /// Saves the chat list, and drops the messages of chats that are gone.
  /// Pictures stay with the other local settings, and only the server says who
  /// owns a chat.
  void keep(List<Chat> chats, {required bool archive}) {
    final key = _key;
    if (key == null) return;
    final ids = {for (final chat in chats) chat.id};
    for (final id in _recent) {
      if (!ids.contains(id)) prefs.remove('$key:$id');
    }
    _recent = _recent.where(ids.contains).toList();
    _write(key, {
      'url': api!.url,
      'archive': archive,
      'chats': [
        for (final chat in chats)
          chat.json
            ..remove('image')
            ..remove('is_owner'),
      ],
      'recent': _recent,
    });
  }

  List<Message> messages(String chat) {
    final key = _key;
    final saved = key == null ? null : _decode(prefs, '$key:$chat');
    return [
      if (saved is List)
        for (final row in saved)
          if (row is Json) Message.read(row),
    ];
  }

  /// Saves the newest messages of a chat, and drops the chat read longest ago.
  void keepMessages(String chat, List<Message> messages) {
    final key = _key;
    if (key == null) return;
    final rows = <Json>[];
    var size = 0;
    for (final message in messages.reversed.take(maxMessages)) {
      size += message.text.length;
      if (size > maxCharacters) break;
      rows.add(message.json);
    }
    final recent = _recent;
    final order = [
      if (rows.isNotEmpty) chat,
      ...recent.where((id) => id != chat),
    ];
    if (rows.isNotEmpty) {
      _write('$key:$chat', rows.reversed.toList());
    } else if (recent.contains(chat)) {
      prefs.remove('$key:$chat');
    }
    for (final id in order.skip(maxChats)) {
      prefs.remove('$key:$id');
    }
    if (order.firstOrNull != recent.firstOrNull ||
        order.length != recent.length) {
      _recent = order.take(maxChats).toList();
      _write(key, {...read(), 'recent': _recent});
    }
  }

  /// Deletes everything saved for this account. Later answers save nothing.
  Future<void> clear() async {
    final key = _key;
    api?.account = null;
    if (key != null) await _remove(prefs, (saved) => saved.startsWith(key));
  }

  /// Deletes what belongs to accounts that are no longer on this phone.
  static Future<void> retain(SharedPreferences prefs, List<String> accounts) {
    final keys = accounts.map(_keyOf).toList();
    return _remove(
      prefs,
      (saved) => saved.startsWith(_prefix) && !keys.any(saved.startsWith),
    );
  }

  static Future<void> _remove(
    SharedPreferences prefs,
    bool Function(String key) test,
  ) => Future.wait([
    for (final key in prefs.getKeys())
      if (test(key)) prefs.remove(key),
  ]);
}
