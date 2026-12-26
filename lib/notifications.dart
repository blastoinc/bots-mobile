import 'dart:async';
import 'dart:convert';

import 'package:app_badge_plus/app_badge_plus.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

typedef Target = ({String chat, String? parent});
Target? destination(Json data) {
  final id =
      data['group_id'] ?? data['room_id'] ?? data['bot_id'] ?? data['chat_id'];
  final parent = data['parent_id'] ?? data['thread_id'] ?? data['message_id'];
  if (id is! String || id.isEmpty || parent != null && parent is! String) {
    return null;
  }
  return (chat: id, parent: parent as String?);
}

Future<void> platformBadge(int count) async {
  try {
    await AppBadgePlus.updateBadge(count);
  } catch (_) {
    /* Unsupported launcher. */
  }
}

class Unread extends ChangeNotifier {
  Unread(this.prefs, this.key, {this.badge = platformBadge}) {
    restore();
  }
  void restore() {
    _counts.clear();
    for (final line in prefs.getStringList(key) ?? <String>[]) {
      final [String chat, String? parent, int count] = jsonDecode(line) as List;
      _counts[(chat: chat, parent: parent)] = count;
    }
    badge(total);
  }

  final SharedPreferences prefs;
  final String key;
  final Future<void> Function(int) badge;
  final _counts = <Target, int>{};
  int get total => _counts.values.fold(0, (a, b) => a + b);
  int count(Target target) => _counts[target] ?? 0;
  int conversation(String id) =>
      _counts.keys.where((t) => t.chat == id).fold(0, (a, t) => a + count(t));
  Iterable<Target> threads(String id) =>
      _counts.keys.where((t) => t.chat == id && t.parent != null);
  Future<void> receive(Target target) {
    _counts[target] = count(target) + 1;
    return _save();
  }

  void read(Target target) {
    if (_counts.remove(target) != null) _save();
  }

  void clear() {
    _counts.clear();
    _save();
  }

  /// Drops unread counts for a conversation whose messages were deleted.
  void forget(String chat) {
    final before = _counts.length;
    _counts.removeWhere((target, _) => target.chat == chat);
    if (_counts.length != before) _save();
  }

  Future<void> _save() async {
    final write = prefs.setStringList(key, [
      for (final t in _counts.keys) jsonEncode([t.chat, t.parent, count(t)]),
    ]);
    final update = badge(total);
    notifyListeners();
    await write;
    await update;
  }
}

@pragma('vm:entry-point')
Future<void> backgroundPush(RemoteMessage message) async {
  final data = message.data;
  final target = destination(data);
  if (target == null) return;
  final prefs = await SharedPreferences.getInstance();
  await prefs.reload();
  final server = prefs.getString('url');
  if (server == null ||
      prefs.getBool('preview') == true ||
      !prefs.containsKey('push:$server') ||
      (data['server'] != null && data['server'] != server)) {
    return;
  }
  final unread = Unread(prefs, 'unread:$server');
  await unread.receive(target);
  unread.dispose();
}

abstract interface class PushDevice {
  Future<bool> permission();
  Future<String?> token();
  Stream<String> get refresh;
  Stream<Json> get incoming;
  Stream<Json> get opened;
  Future<Json?> initial();
}

class FirebaseDevice implements PushDevice {
  FirebaseMessaging get messaging => FirebaseMessaging.instance;
  @override
  Future<bool> permission() async {
    final status = (await messaging.requestPermission()).authorizationStatus;
    return status == AuthorizationStatus.authorized ||
        status == AuthorizationStatus.provisional;
  }

  @override
  Future<String?> token() async {
    final result = Completer<String>();
    final subscription = messaging.onRegistered.listen((id) {
      if (!result.isCompleted) result.complete(id);
    });
    try {
      await messaging.register();
      return await result.future.timeout(const Duration(seconds: 20));
    } finally {
      await subscription.cancel();
    }
  }

  @override
  Stream<String> get refresh => messaging.onRegistered;
  @override
  Stream<Json> get incoming => FirebaseMessaging.onMessage.map((m) => m.data);
  @override
  Stream<Json> get opened =>
      FirebaseMessaging.onMessageOpenedApp.map((m) => m.data);
  @override
  Future<Json?> initial() async => (await messaging.getInitialMessage())?.data;
  static Future<PushDevice?> load() async {
    try {
      const options = FirebaseOptions(
        appId: String.fromEnvironment('FIREBASE_APP_ID'),
        apiKey: String.fromEnvironment('FIREBASE_API_KEY'),
        messagingSenderId: String.fromEnvironment('FIREBASE_SENDER_ID'),
        projectId: String.fromEnvironment('FIREBASE_PROJECT_ID'),
      );
      await Firebase.initializeApp(
        options: options.appId.isEmpty ? null : options,
      );
      FirebaseMessaging.onBackgroundMessage(backgroundPush);
      return FirebaseDevice();
    } catch (_) {
      return null;
    }
  }
}

class PushNotificationService extends ChangeNotifier {
  PushNotificationService(this.api, this.device, this.prefs, this.route);
  final Api api;
  final PushDevice? device;
  final SharedPreferences prefs;
  final void Function(Target, bool) route;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  String get key => 'push:${api.url}';
  String? get registered => prefs.getString(key);
  bool busy = false, closed = false;
  String? error;
  String get status =>
      error ??
      (device == null
          ? 'Firebase unavailable'
          : registered == null
          ? 'Off'
          : 'Registered');
  void handle(Json data, bool opened) {
    final target = destination(data);
    if (!closed &&
        registered != null &&
        target != null &&
        (data['server'] == null || data['server'] == api.url)) {
      route(target, opened);
    }
  }

  Future<void> start() async {
    final d = device;
    if (d == null) return;
    _subscriptions.addAll([
      d.incoming.listen((v) => handle(v, false)),
      d.opened.listen((v) => handle(v, true)),
      d.refresh.listen((v) {
        if (registered != null) setEnabled(true, v);
      }),
    ]);
    if (registered != null) {
      final initial = await d.initial();
      if (initial != null) handle(initial, true);
      if (!closed && registered != null) unawaited(bind());
    }
  }

  /// Re-registers the saved device token for the current session.
  Future<void> bind() => _update(true, rebind: true);

  Future<void> setEnabled(bool enabled, [String? refreshed]) =>
      _update(enabled, refreshed: refreshed);

  Future<void> _update(
    bool enabled, {
    String? refreshed,
    bool rebind = false,
  }) async {
    if (busy || closed) return;
    busy = true;
    error = null;
    notifyListeners();
    try {
      final old = registered;
      if (enabled) {
        if (device == null) {
          error = 'Firebase unavailable';
          return;
        }
        if (!await device!.permission()) {
          error = 'Permission denied';
          return;
        }
        final token = refreshed ?? await device!.token();
        if (token == null || token.isEmpty) {
          error = 'Device token unavailable';
          return;
        }
        if (old == token && !rebind) return;
        await api.call(
          'push/register',
          data: {'token': token, 'platform': defaultTargetPlatform.name},
        );
        await prefs.setString(key, token);
      }
      if (old != null && (!enabled || old != registered)) {
        await api.call('push/unregister', data: {'token': old});
        if (!enabled) await prefs.remove(key);
      }
    } catch (_) {
      error = 'Could not update registration. Try again.';
    } finally {
      busy = false;
      if (!closed) notifyListeners();
    }
  }

  @override
  void dispose() {
    closed = true;
    for (final sub in _subscriptions) {
      sub.cancel();
    }
    super.dispose();
  }
}
