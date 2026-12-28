import 'dart:convert';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show compute, visibleForTesting;
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;

import 'attachments.dart';
import 'core/i18n/languages.dart';
import 'core_sso.dart';

part 'model_catalog.dart';
part 'planning_models.dart';

const apiVersion = '2026-12-22';
const storage = FlutterSecureStorage();
typedef Connect = void Function(Api?, bool);
typedef Json = Map<String, dynamic>;

class InvalidServerUrl extends FormatException {
  const InvalidServerUrl() : super('Invalid HTTPS server URL');
}

String normalize(String raw) {
  final s = raw.trim();
  final u = Uri.tryParse(s.contains('://') ? s : 'https://$s');
  if (u == null ||
      u.scheme != 'https' ||
      u.host.isEmpty ||
      !u.host.contains('.') ||
      u.host.length > 253 ||
      s.endsWith(':') ||
      u.host.split('.').any((p) => p.length > 63) ||
      u.userInfo.isNotEmpty ||
      u.hasQuery ||
      u.hasFragment ||
      RegExp(r'[\s@\\%]').hasMatch(s) ||
      u.port < 1 ||
      u.port > 65535 ||
      (!u.host.contains(':') &&
          u.host
              .split('.')
              .any(
                (p) => !RegExp(r'^[a-z0-9]([a-z0-9-]*[a-z0-9])?$').hasMatch(p),
              ))) {
    throw const InvalidServerUrl();
  }
  return u.toString().replaceFirst(RegExp(r'/+$'), '');
}

class ApiException extends FormatException {
  ApiException(this.statusCode, [this.serverMessage, this.approval])
    : super('Server returned HTTP $statusCode');
  final int statusCode;

  /// The localized explanation from the server, when it sent one.
  final String? serverMessage;

  /// The pending approval this request waits for, if it needs one.
  final Approval? approval;
}

/// A person decided not to approve an action.
class ActionCancelled implements Exception {
  const ActionCancelled();
}

/// An action that runs only after a person approves it.
class Approval {
  const Approval(this.id, this.summary);
  final String id;
  final String? summary;

  static Approval? read(int status, Json? body) {
    final approval = body?['approval'];
    if (status != 409 ||
        body?['code'] != 'approval_required' ||
        approval is! Json ||
        approval['status'] != 'pending' ||
        approval['id'] is! String) {
      return null;
    }
    final preview = approval['preview'];
    final summary = preview is Json ? preview['summary'] : null;
    final text = summary ?? approval['action'];
    return Approval(approval['id'], text is String ? text : null);
  }
}

class Api {
  Api(this.url, [this.session = '', this.client]);

  /// Restores the saved session of any sign-in method.
  factory Api.restore(String url, String saved, [http.Client? client]) {
    final core = CoreSession.read(saved, client);
    return Api(url, core == null ? saved : '', client)..core = core;
  }
  final http.Client? client;
  final String url;
  String session;

  /// Whose session this is. The phone saves chats only for a known account.
  String? account;

  /// False for a session reopened from the phone until the server accepts it.
  /// Only reads go out before that.
  bool confirmed = true;
  Future<Json>? _state;

  /// Set for shared Blasto Core sign-in only.
  CoreSession? core;
  String Function()? language;
  void Function(Json)? onState;
  VoidCallback? onSuspended;
  VoidCallback? onSessionEnd;
  ValueChanged<int>? onSwitcherRevision;

  /// Asks a person to decide. Returns true once the server recorded a yes.
  Future<bool> Function(Approval)? onApproval;
  String? _languageEndpoint;
  AttachmentPolicy? _attachmentPolicy;

  Future<void> saveLanguage(String code) async {
    final data = {'preferred_language': code, 'locale': code};
    // Only send a write if authenticated state advertises language support.
    final endpoint = _languageEndpoint;
    if (endpoint != null) {
      await call(endpoint, data: data, update: endpoint == 'settings');
    }
  }

  /// Reads the workspace. Callers at the same time share one answer.
  Future<Json> state() =>
      _state ??= _readState().whenComplete(() => _state = null);

  Future<Json> _readState() async {
    final token = core?.accessToken;
    try {
      return await call('state');
    } on ApiException catch (e) {
      // Core may have renewed a token that the server no longer accepts.
      if (e.statusCode != 401 || core?.accessToken == token) rethrow;
      return call('state');
    }
  }

  Future<void> delete(String path) async {
    await _request(path, 'DELETE');
  }

  Future<void> setBotScope(String id, String scope) async {
    await call(
      'bots/${Uri.encodeComponent(id)}/scope',
      method: 'PATCH',
      data: {'visibility_scope': scope},
    );
  }

  Future<AttachmentPolicy> fetchAttachmentPolicy() async =>
      _attachmentPolicy ??= AttachmentPolicy.fromJson(
        await call('attachments/policy'),
      );

  Future<AttachmentRef> uploadAttachment({
    required String name,
    required List<int> bytes,
    required String contentType,
    String? threadId,
    String? spaceId,
  }) async {
    final req = http.MultipartRequest('POST', Uri.parse('$url/api/attachments'))
      ..fields.addAll({'thread_id': ?threadId, 'space_id': ?spaceId})
      ..files.add(
        http.MultipartFile.fromBytes(
          'file',
          bytes,
          filename: name,
          contentType: http.MediaType.parse(contentType),
        ),
      );
    final res = await _send(req, _transferTimeout);
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    return AttachmentRef.fromJson(body['attachment'] as Json);
  }

  /// The workspace address of a file. It needs the session headers, so use
  /// [downloadAttachment] to read it and never open it in a browser.
  Uri attachmentUrl(String id, {bool inline = false}) => Uri.parse(
    '$url/api/attachments/${Uri.encodeComponent(id)}${inline ? '?inline=1' : ''}',
  );

  Future<Uint8List> downloadAttachment(String id) async => (await _send(
    http.Request('GET', attachmentUrl(id)),
    _transferTimeout,
  )).bodyBytes;

  Future<ContextUsage?> fetchThreadContext(
    String threadId, {
    String? parentId,
  }) async {
    final query = parentId == null
        ? ''
        : '?parent_id=${Uri.encodeQueryComponent(parentId)}';
    final body = await call(
      'threads/${Uri.encodeComponent(threadId)}/context$query',
    );
    return ContextUsage.read(body['context_usage']);
  }

  Future<Json> call(
    String path, {
    Json? data,
    bool update = false,
    String? method,
  }) async {
    final verb =
        method ??
        (data == null
            ? 'GET'
            : update
            ? 'PUT'
            : 'POST');
    try {
      return await _request(path, verb, data);
    } on ApiException catch (e) {
      final approval = e.approval, ask = onApproval;
      // Car commands need a spoken confirmation, so they never ask here.
      if (approval == null ||
          ask == null ||
          verb != 'POST' ||
          data == null ||
          data['dry_run'] == true ||
          data.containsKey('approval_id') ||
          path.startsWith('trust/') ||
          path.startsWith('car/')) {
        rethrow;
      }
      if (!await ask(approval)) throw const ActionCancelled();
      return _request(path, verb, {...data, 'approval_id': approval.id});
    }
  }

  static const _transferTimeout = Duration(minutes: 5);

  Future<http.Response> _send(
    http.BaseRequest req, [
    Duration timeout = const Duration(seconds: 20),
  ]) async {
    if (!confirmed &&
        req.method != 'GET' &&
        !req.url.path.endsWith('/api/logout')) {
      await state();
    }
    final core = this.core;
    if (core != null) session = await core.authorization();
    req
      ..followRedirects = false
      ..headers['X-API-Version'] = apiVersion;
    req.headers['Accept-Language'] =
        language?.call() ??
        deviceLanguage(
          ui.PlatformDispatcher.instance.locales.map((l) => l.languageCode),
        );
    if (session.isNotEmpty) {
      req.headers[session.startsWith('Bearer ') ? 'Authorization' : 'Cookie'] =
          session;
    }
    final res = await (client?.send(req) ?? req.send())
        .then(http.Response.fromStream)
        .timeout(timeout);
    if (res.statusCode == 401 && !req.url.path.endsWith('/api/logout')) {
      await core?.check();
    }
    if (res.statusCode >= 300) {
      final error = _errorBody(res);
      if (res.statusCode == 402 &&
          (error?['code'] == 'LICENSE_SUSPENDED' ||
              error?['error'] == 'suspended_unpaid')) {
        onSuspended?.call();
      }
      final detail = error?['error'];
      final message = detail is Json ? detail['message'] : detail;
      throw ApiException(
        res.statusCode,
        message is String && message.isNotEmpty ? message : null,
        Approval.read(res.statusCode, error),
      );
    }
    if (req.url.path.endsWith('/api/state/unread')) {
      for (final header in res.headers.entries) {
        if (header.key.toLowerCase() == 'x-blasto-switcher-revision') {
          final revision = int.tryParse(header.value);
          if (revision != null) onSwitcherRevision?.call(revision);
          break;
        }
      }
    }
    return res;
  }

  static const _large = 50 * 1024;

  static Object? _decode(Uint8List bytes) => jsonDecode(utf8.decode(bytes));

  /// Reads a large answer beside the screen's work, so nothing stutters. The
  /// switch costs more than it saves for a small one. Widget tests replace this,
  /// because their clock does not wait for an isolate.
  @visibleForTesting
  static Future<Object?> Function(Uint8List bytes) decodeLarge = (bytes) =>
      compute(_decode, bytes);

  static Json? _errorBody(http.Response res) {
    try {
      final body = jsonDecode(utf8.decode(res.bodyBytes));
      return body is Json ? body : null;
    } on FormatException {
      return null;
    }
  }

  Future<Json> _request(String path, String method, [Json? data]) async {
    final req = http.Request(method, Uri.parse('$url/api/$path'));
    if (data != null) {
      req.headers['Content-Type'] = 'application/json';
      req.body = jsonEncode(data);
    }
    final res = await _send(req);
    final bytes = res.bodyBytes;
    final decoded = bytes.isEmpty
        ? <String, dynamic>{}
        : bytes.length > _large
        ? await decodeLarge(bytes)
        : _decode(bytes);
    final body = decoded is List
        ? <String, dynamic>{req.url.pathSegments.last: decoded}
        : decoded as Json;
    if (path == 'state') confirmed = true;
    if (path == 'state' && session.isNotEmpty) {
      bool supportsLanguage(Object? source) =>
          source is Json &&
          (source.containsKey('preferred_language') ||
              source.containsKey('locale'));
      if (supportsLanguage(body['settings'])) {
        _languageEndpoint = 'settings';
      } else if (supportsLanguage(body) || supportsLanguage(body['user'])) {
        _languageEndpoint = 'preferences';
      }
      onState?.call(body);
    }
    if (path.startsWith('login')) {
      final token = body['token'] ?? body['access_token'];
      session = token != null
          ? 'Bearer $token'
          : res.headers['set-cookie']?.split(';').first ?? session;
    }
    return body;
  }
}

Color seed(String s) {
  var h = 0;
  for (final c in s.runes) {
    h = (31 * h + c) & 0x7fffffff;
  }
  return HSLColor.fromAHSL(1, (h % 360).toDouble(), .56, .39).toColor();
}

Future<Color> dominant(Uint8List bytes) async {
  final codec = await ui.instantiateImageCodec(
    bytes,
    targetWidth: 48,
    targetHeight: 48,
  );
  final image = (await codec.getNextFrame()).image;
  try {
    final pixels = (await image.toByteData(
      format: ui.ImageByteFormat.rawStraightRgba,
    ))!;
    final bins = <int, int>{};
    var best = 0, count = 0;
    for (var i = 0; i < pixels.lengthInBytes; i += 4) {
      if (pixels.getUint8(i + 3) < 128) continue;
      final rgb = (pixels.getUint32(i) >> 8) & 0xf0f0f0;
      final n = bins[rgb] = (bins[rgb] ?? 0) + 1;
      if (n > count) {
        count = n;
        best = rgb;
      }
    }
    return count == 0 ? seed('fallback') : Color(0xff080808 | best);
  } finally {
    image.dispose();
    codec.dispose();
  }
}

({Color bg, Color border, Color text}) bubble(Color color, bool dark) {
  final base = dark ? const Color(0xFF262624) : const Color(0xFFFAF9F5);
  return (
    bg: Color.lerp(base, color, .17)!,
    border: Color.lerp(base, color, .48)!,
    text: dark ? const Color(0xFFEFECE6) : const Color(0xFF141413),
  );
}

class Chat {
  Chat(
    this.id,
    this.name,
    this.role, {
    this.visibilityScope = 'workspace',
    this.workspaceId = 'default',
    this.ownerUserId,
    this.isOwner,
    this.instructions = '',
    this.members,
    this.pin = false,
    this.archived = false,
    this.archivedAt,
    this.prompt = '',
    this.bytes,
    this.tint,
  });
  final String id, name, role, instructions, prompt;
  String visibilityScope;
  final String workspaceId;
  final String? ownerUserId;
  final bool? isOwner;
  final List<String>? members;
  bool pin;
  bool archived;
  String? archivedAt;
  final Uint8List? bytes;
  final Color? tint;
  bool get group => members != null;
  Color get color =>
      tint ?? seed(prompt.isEmpty ? '$name$instructions' : prompt);
  Json get json => {
    ...editData,
    if (!group) 'visibility_scope': visibilityScope,
    'workspace_id': workspaceId,
    'owner_user_id': ?ownerUserId,
    'is_owner': ?isOwner,
    'archived': archived,
    'archived_at': archivedAt,
  };
  Json get editData => {
    'id': id,
    'name': name,
    'role': role,
    'system_instructions': instructions,
    'members': members,
    'description': role,
    'pin': pin,
    'prompt': prompt,
    if (bytes != null) 'image': base64Encode(bytes!),
    if (tint != null) 'color': tint!.toARGB32(),
  };
  factory Chat.read(Json j) => Chat(
    j['id'],
    j['name'],
    j['role'] ?? j['description'] ?? '',
    visibilityScope: j['visibility_scope'] == 'system_wide'
        ? 'system_wide'
        : 'workspace',
    workspaceId: j['workspace_id'] ?? 'default',
    ownerUserId: j['owner_user_id'] ?? j['user_id'],
    isOwner: j['is_owner'],
    instructions: j['system_instructions'] ?? '',
    members: (j['members'] as List?)?.cast<String>(),
    pin: j['pin'] ?? false,
    archived: j['archived'] == true,
    archivedAt: j['archived_at'] is String ? j['archived_at'] as String : null,
    prompt: j['prompt'] ?? '',
    bytes: j['image'] == null ? null : base64Decode(j['image']),
    tint: j['color'] == null ? null : Color(j['color']),
  );
}

bool _sameJson(Object? a, Object? b) => switch ((a, b)) {
  (final Map a, final Map b) =>
    a.length == b.length &&
        a.entries.every(
          (e) => b.containsKey(e.key) && _sameJson(e.value, b[e.key]),
        ),
  (final List a, final List b) =>
    a.length == b.length &&
        a.indexed.every((e) => _sameJson(e.$2, b[e.$1])),
  _ => a == b,
};

class Message {
  Message(
    this.id,
    this.sender,
    this.text, [
    this.parent,
    this.question,
    this.attachments = const [],
  ]);
  final String id, sender, text;
  final String? parent;
  final StructuredQuestion? question;
  final List<AttachmentRef> attachments;

  /// The bot this message was passed to.
  String? to;
  String? scheduleName;

  /// The reply was stopped before it was complete.
  bool interrupted = false;

  /// A note from Blasto Bots, not from a person or a bot.
  bool system = false;

  /// Replies the server counted. They load when the thread opens.
  int replyCount = 0;

  /// When the server got this message, as it sent it.
  String? createdAt;
  Json get json => {
    'id': id,
    'sender': sender,
    'text': text,
    'parent_id': parent,
    'created_at': ?createdAt,
    'question': ?question?.json,
    if (attachments.isNotEmpty)
      'attachments': [for (final a in attachments) a.json],
    'to': ?to,
    'schedule_name': ?scheduleName,
    if (interrupted) 'interrupted': true,
    if (system) 'sender_type': 'system',
    if (replyCount > 0) 'reply_count': replyCount,
  };

  /// Whether [other] shows the same.
  bool same(Message other) =>
      identical(this, other) || _sameJson(json, other.json);

  factory Message.read(Json j) {
    final human = j['human_question'];
    final raw =
        (human is String || human is Json ? human : null) ??
        j['question'] ??
        (human == true ||
                j['kind'] == 'human_question' ||
                j['type'] == 'human_question' ||
                j.containsKey('input_type')
            ? j['prompt'] ?? j['text']
            : null);
    String? text(String key) =>
        j[key] is String && j[key] != '' ? j[key] as String : null;
    final replies = j['reply_count'];
    return Message(
      j['id'],
      j['sender_type'] == 'user' ? 'You' : j['sender'] ?? 'Blasto Bots',
      j['text'] ?? '',
      j['parent_id'],
      raw == null
          ? null
          : StructuredQuestion.read(
              raw is Json ? raw : {...j, 'question': raw},
            ),
      AttachmentRef.list(j['attachments']),
    )
      ..to = text('to')
      ..scheduleName = text('schedule_name')
      ..interrupted = j['interrupted'] == true
      ..system = j['sender_type'] == 'system'
      ..replyCount = replies is int ? replies : 0
      ..createdAt = text('created_at');
  }
}
