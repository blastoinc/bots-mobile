import 'dart:async';
import 'dart:ui';

import 'package:http/http.dart' show ClientException;

import 'domain.dart';

class BrowserSession {
  BrowserSession.fromJson(Json json)
    : _fields = json,
      sessionId = (json['sessionId'] ?? json['id'])?.toString() ?? '',
      url = json['url'] ?? '',
      title = json['title'] ?? '',
      controlOwner =
          const [
            'user',
            'human',
          ].contains(json['controller'] ?? json['controlOwner'])
          ? 'user'
          : 'ai',
      frameDataUrl = json['frameDataUrl'],
      frameUrl = json['frameUrl'],
      viewportWidth = json['viewportWidth'] ?? 1280,
      viewportHeight = json['viewportHeight'] ?? 720,
      status = json['status'] ?? 'active' {
    if (viewportWidth <= 0 || viewportHeight <= 0 || sessionId.isEmpty) {
      throw const FormatException('Invalid browser session');
    }
  }
  final Json _fields;
  final String sessionId, url, title, controlOwner, status;
  final String? frameDataUrl, frameUrl;
  final int viewportWidth, viewportHeight;
  bool get controlled => controlOwner == 'user';
}

class LiveBrowserClient {
  LiveBrowserClient(this.api);
  final Api? api;
  bool preview = false;

  final Json _demo = {
    'sessionId': 'preview',
    'url': 'https://example.org',
    'title': 'Example page',
    'status': 'Preview',
  };

  Future<BrowserSession?> current({bool allowPreview = true}) async {
    final server = api;
    if (server != null) {
      try {
        final result = await server.call('browser/sessions');
        final sessions = (result['sessions'] as List? ?? []).whereType<Json>();
        final Json? session =
            result['session'] ??
            sessions.where((s) => s['status'] == 'active').firstOrNull ??
            sessions.firstOrNull ??
            (result.containsKey('sessionId') ? result : null);
        preview = false;
        return session == null ? null : BrowserSession.fromJson(session);
      } catch (e) {
        if (!allowPreview ||
            (e is! ClientException && e is! TimeoutException)) {
          rethrow;
        }
      }
    }
    preview = true;
    return BrowserSession.fromJson(_demo);
  }

  Future<BrowserSession> _post(
    BrowserSession session,
    String action, [
    Json body = const {},
  ]) async {
    if (!session.controlled && action != 'takeover') {
      throw StateError('Take control first');
    }
    final result = preview
        ? <String, dynamic>{}
        : await api!.call(
            'browser/sessions/${Uri.encodeComponent(session.sessionId)}/$action',
            data: body,
          );
    final Json changes = result['session'] ?? result;
    final fields = {
      ...session._fields,
      if (action == 'takeover') 'controlOwner': 'user',
      if (action == 'release') 'controlOwner': 'ai',
      if (action == 'navigate') 'url': body['url'],
      ...changes,
    };
    if (preview) _demo.addAll(fields);
    return BrowserSession.fromJson(fields);
  }

  Future<BrowserSession> takeover(BrowserSession s) => _post(s, 'takeover');
  Future<BrowserSession> release(BrowserSession s) => _post(s, 'release');
  Future<BrowserSession> navigate(BrowserSession s, String url) =>
      _post(s, 'navigate', {'url': url});
  Future<BrowserSession> tap(BrowserSession s, int x, int y) =>
      _post(s, 'tap', {'x': x, 'y': y});
  Future<BrowserSession> type(BrowserSession s, String text) =>
      _post(s, 'type', {'text': text});
}

enum RemoteMode { desktop, browser, app }

enum ControlOwner { ai, human, paused }

class RemoteWindow {
  RemoteWindow.fromJson(Json j)
    : id = (j['id'] ?? '').toString(),
      title = j['title'] ?? '',
      appName = j['appName'] ?? j['app_name'] ?? '',
      focused = j['focused'] == true,
      bounds = _bounds(j['bounds']);
  final String id, title, appName;
  final bool focused;
  final Rect bounds;
  static Rect _bounds(dynamic b) => b is Map
      ? Rect.fromLTWH(
          (b['x'] ?? b['left'] ?? 0).toDouble(),
          (b['y'] ?? b['top'] ?? 0).toDouble(),
          (b['width'] ?? 0).toDouble(),
          (b['height'] ?? 0).toDouble(),
        )
      : Rect.zero;
}

class RemoteSession extends BrowserSession {
  factory RemoteSession.fromJson(Json json) =>
      RemoteSession._(_canonical(json));
  static Json _canonical(Json j) {
    final fields = <String, dynamic>{};
    for (final key in [
      'sessionId',
      'mode',
      'controller',
      'url',
      'title',
      'appName',
      'viewportWidth',
      'viewportHeight',
      'scale',
      'fps',
      'quality',
      'frameDataUrl',
      'frameUrl',
      'windows',
      'activeWindowId',
      'status',
    ]) {
      final snake = key.replaceAllMapped(
        RegExp('[A-Z]'),
        (m) => '_${m[0]!.toLowerCase()}',
      );
      if (j.containsKey(key) || j.containsKey(snake)) {
        fields[key] = j[key] ?? j[snake];
      }
    }
    if (j.containsKey('id')) fields['sessionId'] ??= j['id'];
    if (j.containsKey('controlOwner') || j.containsKey('control_owner')) {
      fields['controller'] ??= j['controlOwner'] ?? j['control_owner'];
    }
    return fields;
  }

  RemoteSession._(super.j)
    : mode =
          RemoteMode.values.where((m) => m.name == j['mode']).firstOrNull ??
          RemoteMode.browser,
      controller = switch (j['controller']) {
        'human' || 'user' => ControlOwner.human,
        'paused' => ControlOwner.paused,
        _ => ControlOwner.ai,
      },
      appName = j['appName'] ?? '',
      scale = (j['scale'] as num?)?.toDouble() ?? 1,
      fps = j['fps'] ?? 0,
      quality = j['quality'] ?? 0,
      activeWindowId = j['activeWindowId']?.toString(),
      windows = (j['windows'] as List? ?? [])
          .whereType<Json>()
          .map(RemoteWindow.fromJson)
          .toList(),
      super.fromJson();
  final RemoteMode mode;
  final ControlOwner controller;
  final String appName;
  final double scale;
  final num fps, quality;
  final String? activeWindowId;
  final List<RemoteWindow> windows;
}

typedef RemotePoint = ({double nx, double ny, int x, int y});

/// The fitted frame is centered before applying the viewer transform.
RemotePoint mapRemotePoint(
  Offset position,
  Size view,
  BrowserSession session, {
  double zoom = 1,
  Offset pan = Offset.zero,
}) {
  if (view.isEmpty || zoom <= 0) throw ArgumentError('Invalid viewport');
  final w = session.viewportWidth, h = session.viewportHeight;
  final fit = view.aspectRatio > w / h ? view.height / h : view.width / w;
  final local =
      (position - pan) / zoom -
      Offset((view.width - w * fit) / 2, (view.height - h * fit) / 2);
  final nx = (local.dx / (w * fit)).clamp(0.0, 1.0);
  final ny = (local.dy / (h * fit)).clamp(0.0, 1.0);
  return (
    nx: nx,
    ny: ny,
    x: (nx * w).floor().clamp(0, w - 1),
    y: (ny * h).floor().clamp(0, h - 1),
  );
}

class Credential {
  Credential._(Json j, this.provider)
    : id = _identifier(j['item_id'] ?? j['itemId'] ?? j['id']) ?? '',
      vaultId = _identifier(j['vault_id'] ?? j['vaultId']),
      title = _label(j['title'] ?? j['label'] ?? j['name']),
      username = _label(j['username']),
      hasPassword = (j['hasPassword'] ?? j['has_password']) == true,
      hasTotp = (j['hasTotp'] ?? j['has_totp']) == true;
  final String provider, id, title, username;
  final String? vaultId;
  final bool hasPassword, hasTotp;
}

String? _identifier(Object? value) => switch (value) {
  String id when id.isNotEmpty => id,
  int id => id.toString(),
  _ => null,
};

String _label(dynamic value) => value is String ? value : '';

class ConnectorStatus {
  ConnectorStatus.fromJson(Json j)
    : mode = _label(j['mode']),
      health = _label(
        j['health'] ??
            j['status'] ??
            (j['connected'] == true ? 'Connected' : 'Disconnected'),
      ),
      connectUrl = _origin(j['connectUrl'] ?? j['connect_url']);
  final String mode, health, connectUrl;
}

String _origin(dynamic value) {
  final uri = Uri.tryParse(_label(value));
  return uri != null &&
          uri.host.isNotEmpty &&
          ['https', 'http'].contains(uri.scheme)
      ? uri.origin
      : '';
}

class KeyChallenge {
  KeyChallenge.fromJson(Json j)
    : id = _identifier(j['id'] ?? j['challenge_id'] ?? j['challengeId']) ?? '',
      rpId = _label(j['rpId'] ?? j['rp_id']),
      origin = _label(j['origin']),
      operation =
          const [
            'create',
            'register',
            'registration',
          ].contains(j['operation'] ?? j['type'])
          ? 'Register'
          : 'Sign In';
  final String id, rpId, origin, operation;
}

class RemoteControlClient extends LiveBrowserClient {
  RemoteControlClient(super.api);
  bool legacy = false;
  String _path(BrowserSession s) =>
      'remote-sessions/${Uri.encodeComponent(s.sessionId)}';
  @override
  Future<BrowserSession?> current({bool allowPreview = true}) async {
    if (legacy) return super.current(allowPreview: allowPreview);
    if (api != null) {
      try {
        final data = await api!.call('remote-sessions');
        final rows =
            ((data['sessions'] ?? data['remote-sessions']) as List? ?? [])
                .whereType<Json>();
        final Json? row =
            data['session'] ??
            rows.where((r) => r['status'] == 'active').firstOrNull ??
            rows.firstOrNull ??
            (data.keys.any(const ['sessionId', 'id', 'session_id'].contains)
                ? data
                : null);
        preview = false;
        return row == null ? null : RemoteSession.fromJson(row);
      } on ApiException catch (e) {
        if (![404, 405, 501].contains(e.statusCode)) rethrow;
        legacy = true;
        return super.current(allowPreview: allowPreview);
      } catch (e) {
        if (!allowPreview ||
            (e is! ClientException && e is! TimeoutException)) {
          rethrow;
        }
      }
    }
    preview = true;
    return RemoteSession.fromJson(
      _demo..putIfAbsent(
        'windows',
        () => [
          {'id': 'example', 'title': 'Example page', 'appName': 'Browser'},
        ],
      ),
    );
  }

  Future<RemoteSession> _send(
    RemoteSession s,
    String action,
    Json body, [
    Json patch = const {},
  ]) async {
    if (!s.controlled &&
        !['takeover', 'pause_ai', 'release_to_ai'].contains(action)) {
      throw StateError('Take control first');
    }
    final result = preview
        ? <String, dynamic>{}
        : await api!.call('${_path(s)}/$action', data: body);
    final fields = {
      ...s._fields,
      ...patch,
      ...RemoteSession._canonical(result['session'] ?? result),
    };
    if (preview) _demo.addAll(fields);
    return RemoteSession.fromJson(fields);
  }

  @override
  Future<BrowserSession> takeover(BrowserSession s) => s is RemoteSession
      ? _send(s, 'takeover', {}, {'controller': 'human'})
      : super.takeover(s);
  @override
  Future<BrowserSession> release(BrowserSession s) => s is RemoteSession
      ? _send(s, 'release_to_ai', {}, {'controller': 'ai'})
      : super.release(s);
  Future<RemoteSession> pauseAi(RemoteSession s) =>
      _send(s, 'pause_ai', {}, {'controller': 'paused'});
  @override
  Future<BrowserSession> navigate(BrowserSession s, String url) =>
      s is RemoteSession
      ? _send(s, 'navigate', {'url': url}, {'url': url})
      : super.navigate(s, url);
  Future<RemoteSession> focus(
    RemoteSession s,
    RemoteMode mode, [
    String? windowId,
  ]) => _send(
    s,
    'focus',
    {'mode': mode.name, 'window_id': ?windowId},
    {'mode': mode.name, 'activeWindowId': windowId},
  );
  @override
  Future<BrowserSession> tap(BrowserSession s, int x, int y) =>
      s is RemoteSession
      ? input(
          s,
          'click',
          point: mapRemotePoint(
            Offset(x.toDouble(), y.toDouble()),
            Size(s.viewportWidth.toDouble(), s.viewportHeight.toDouble()),
            s,
          ),
        )
      : super.tap(s, x, y);
  @override
  Future<BrowserSession> type(BrowserSession s, String text) =>
      s is RemoteSession
      ? input(s, 'type_text', text: text)
      : super.type(s, text);
  Future<RemoteSession> input(
    RemoteSession s,
    String type, {
    RemotePoint? point,
    RemotePoint? from,
    int? deltaY,
    String? text,
    List<String>? keys,
  }) => _send(s, 'input', {
    'type': type,
    if (point != null) ...{
      'x': point.x,
      'y': point.y,
      'nx': point.nx,
      'ny': point.ny,
    },
    if (from != null) ...{'from_x': from.x, 'from_y': from.y},
    'delta_y': ?deltaY,
    'text': ?text,
    'keys': ?keys,
  });

  Future<List<Credential>> credentials({
    RemoteSession? session,
    bool onePassword = false,
  }) async {
    if (api == null || preview) return [];
    final path = onePassword
        ? 'connectors/1password/items'
        : session == null
        ? 'secrets'
        : 'secrets/match';
    final query = session == null
        ? ''
        : Uri(
            queryParameters: {
              if (session.url.isNotEmpty) 'url': _origin(session.url),
              if (session.appName.isNotEmpty) 'app_name': session.appName,
            },
          ).toString();
    final data = await api!.call('$path$query');
    final rows =
        data['matches'] ??
        data['items'] ??
        data['secrets'] ??
        data['match'] ??
        [];
    return (rows is Json ? [rows] : rows as List)
        .whereType<Json>()
        .map((j) => Credential._(j, onePassword ? '1password' : 'core'))
        .where((c) => c.id.isNotEmpty)
        .toList();
  }

  Future<ConnectorStatus> status() async => ConnectorStatus.fromJson(
    api == null
        ? {'mode': 'Preview'}
        : await api!.call('connectors/1password/status'),
  );
  Future<void> addSecret(String label, String username) async {
    await api!.call('secrets', data: {'label': label, 'username': username});
  }

  Future<void> deleteSecret(String id) =>
      api!.delete('secrets/${Uri.encodeComponent(id)}');
  Future<void> fillCredential(
    RemoteSession s,
    Credential item,
    List<String> fields,
  ) async {
    if (!s.controlled ||
        preview ||
        fields.isEmpty ||
        !fields.every(const ['username', 'password', 'totp'].contains)) {
      throw StateError('Fill unavailable');
    }
    await api!.call(
      '${_path(s)}/fill-credential',
      data: {
        'provider': item.provider,
        'item_id': item.id,
        if (item.vaultId != null) 'vault_id': item.vaultId,
        'fields': fields,
      },
    );
  }

  Future<List<KeyChallenge>> challenges(RemoteSession s) async {
    if (preview) return [];
    final data = await api!.call('${_path(s)}/webauthn/challenges');
    return (data['challenges'] as List? ?? [])
        .whereType<Json>()
        .where((j) => const [null, 'pending', 'active'].contains(j['status']))
        .map(KeyChallenge.fromJson)
        .where((c) => c.id.isNotEmpty)
        .toList();
  }

  Future<void> respond(
    RemoteSession s,
    KeyChallenge challenge, {
    required bool approve,
  }) async {
    if (preview) throw StateError('Unavailable in preview');
    await api!.call(
      '${_path(s)}/webauthn/challenges/${Uri.encodeComponent(challenge.id)}/respond',
      data: {'action': approve ? 'approve' : 'cancel'},
    );
  }
}
