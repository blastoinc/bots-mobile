import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core_sso.dart';
import 'domain.dart';

/// What the phone keeps so an account's chats show before the server answers:
/// the chat list and the newest messages of the chats read last. It is never
/// shown for another account and goes away when the account signs out.
///
/// The list is in the preferences. The messages are in files, one per chat, in
/// the temporary folder of the app, which other apps cannot read and backups
/// leave out.
class SavedChats {
  SavedChats(this.prefs, this.api);

  static const maxChats = 10, maxMessages = 50, maxCharacters = 60000;
  static const _prefix = 'saved:';

  /// Tests use a folder of their own.
  @visibleForTesting
  static String folder = Directory.systemTemp.path;

  final SharedPreferences prefs;
  final Api? api;

  /// The chats with saved messages, the one read last first.
  late List<String> _recent = [
    for (final id in read()['recent'] ?? [])
      if (id is String) id,
  ];

  /// The messages of one chat as they are in its file, so that a file is only
  /// written when they change.
  (String, String?)? _last;

  static String _keyOf(String account) => '$_prefix$account';

  static String get _root => '$folder/blasto-chats';

  static String _name(String text) => [
    for (final byte in sha256(utf8.encode(text)))
      byte.toRadixString(16).padLeft(2, '0'),
  ].join();

  /// Null in Preview, after sign-out and when nobody knows who signed in.
  String? get _key => switch (api?.account) {
    final account? => _keyOf(account),
    null => null,
  };

  File? _file(String chat) => switch (api?.account) {
    final account? => File('$_root/${_name(account)}/${_name(chat)}.json'),
    null => null,
  };

  static Object? _decode(String? text) {
    try {
      return text == null ? null : jsonDecode(text);
    } on FormatException {
      return null;
    }
  }

  void _write(String key, Object value) {
    final text = jsonEncode(value);
    if (prefs.getString(key) != text) prefs.setString(key, text);
  }

  static Json _list(SharedPreferences prefs, String? key) {
    final saved = _decode(key == null ? null : prefs.getString(key));
    return saved is Json ? saved : {};
  }

  String? _readFile(String chat) {
    final file = _file(chat);
    if (file == null) return null;
    if (_last case (final id, final text) when id == chat) return text;
    String? text;
    try {
      text = file.readAsStringSync();
    } on FileSystemException {
      // Nothing was saved, or the system cleared it.
    }
    _last = (chat, text);
    return text;
  }

  void _writeFile(String chat, String text) {
    if (_readFile(chat) == text) return;
    try {
      _file(chat)
        ?..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
      _last = (chat, text);
    } on FileSystemException {
      // Without a copy the chat only shows later.
    }
  }

  void _deleteFile(String chat) {
    if (_last?.$1 == chat) _last = null;
    try {
      _file(chat)?.deleteSync();
    } on FileSystemException {
      // It is already gone.
    }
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
      if (!ids.contains(id)) _deleteFile(id);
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

  /// Whether [chat] is the last one read.
  bool isNewest(String chat) => _recent.firstOrNull == chat;

  List<Message> messages(String chat) {
    final saved = _recent.contains(chat) ? _decode(_readFile(chat)) : null;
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
      _writeFile(chat, jsonEncode(rows.reversed.toList()));
    } else if (recent.contains(chat)) {
      _deleteFile(chat);
    }
    order.skip(maxChats).forEach(_deleteFile);
    if (order.firstOrNull != recent.firstOrNull ||
        order.length != recent.length) {
      _recent = order.take(maxChats).toList();
      _write(key, {...read(), 'recent': _recent});
    }
  }

  /// Deletes everything saved for this account. Later answers save nothing.
  Future<void> clear() async {
    final account = api?.account;
    if (account == null) return;
    api?.account = null;
    _last = null;
    _recent = [];
    final name = _name(account);
    _deleteFolders((folder) => folder == name);
    await prefs.remove(_keyOf(account));
  }

  /// Deletes what belongs to accounts that are no longer on this phone.
  static Future<void> retain(
    SharedPreferences prefs,
    List<String> accounts,
  ) async {
    final names = accounts.map(_name).toSet();
    final keys = accounts.map(_keyOf).toSet();
    _deleteFolders((folder) => !names.contains(folder));
    await Future.wait([
      for (final key in prefs.getKeys())
        if (key.startsWith(_prefix) && !keys.contains(key)) prefs.remove(key),
    ]);
  }

  static void _deleteFolders(bool Function(String name) test) {
    final root = Directory(_root);
    try {
      if (!root.existsSync()) return;
      for (final item in root.listSync()) {
        final name = item.uri.pathSegments.lastWhere((part) => part.isNotEmpty);
        if (test(name)) item.deleteSync(recursive: true);
      }
    } on FileSystemException {
      // The system may clear the folder at the same time.
    }
  }
}
