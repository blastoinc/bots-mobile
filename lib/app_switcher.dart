import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:url_launcher/url_launcher.dart';

import 'domain.dart';

const _brands = <String, (String, String?)>{
  'command-center': ('Command Center', 'blasto-command-center://'),
  'core': ('Blasto Core', null),
  'vibe': ('Blasto Vibe', 'blasto-vibe://'),
  'pulse': ('Blasto Pulse', 'blasto-pulse://'),
  'bots': ('Blasto Bots', 'blasto-bots://'),
  'admin': ('Blasto Admin', null),
};

final _origin = RegExp(
  r'^https?://([a-zA-Z0-9.-]+|\[[a-fA-F0-9:.]+\])(?::([0-9]{1,5}))?/?$',
);
final _label = RegExp(r'^[a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?$');
final _placeholder = RegExp(
  r'(^|\.)(example(\.(com|net|org))?|invalid)$|'
  r'(^|[.-])(placeholder|changeme|replace-me|your|yourdomain|example-host)([.-]|$)',
);

Uri? switcherOrigin(
  Object? value, {
  bool local = const bool.fromEnvironment('BLASTO_LOCAL_MODE'),
}) {
  if (value is! String) {
    return null;
  }
  final match = _origin.firstMatch(value);
  if (match == null) {
    return null;
  }
  final port = int.parse(match[2] ?? '443');
  if (port < 1 || port > 65535) {
    return null;
  }
  final uri = Uri.tryParse(value);
  if (uri == null) {
    return null;
  }
  final host = uri.host;
  if (uri.scheme != 'https' &&
      !(local && (host == 'localhost' || host == '127.0.0.1'))) {
    return null;
  }
  if (host.contains(':')) {
    return Uri.parseIPv6Address(host).every((byte) => byte == 0) ? null : uri;
  }
  final labels = host.split('.');
  if (host.length > 253 ||
      !labels.every(_label.hasMatch) ||
      const {'0.0.0.0', 'undefined', 'null'}.contains(host) ||
      _placeholder.hasMatch(host)) {
    return null;
  }
  // Reject ambiguous numeric hosts that browsers can reinterpret as IPs.
  if (RegExp(r'^(?:[0-9]+|0x[0-9a-f]+)$').hasMatch(labels.last)) {
    if (labels.length != 4) {
      return null;
    }
    for (final part in labels) {
      final byte = int.tryParse(part);
      if (byte == null || byte > 255 || byte.toString() != part) {
        return null;
      }
    }
  }
  return uri;
}

class SwitcherApp {
  const SwitcherApp._(this.id, this.web, this.ssoHandoff);

  final String id;
  final Uri web;
  final bool ssoHandoff;
  String get name => _brands[id]!.$1;
  String? get scheme => _brands[id]!.$2;
}

class SwitcherPayload {
  const SwitcherPayload._(this.revision, this.apps);

  final int revision;
  final List<SwitcherApp> apps;

  static SwitcherPayload? parse(Json body) {
    final block = body['switcher'];
    if (body['api_version'] != '1' ||
        block is! Json ||
        block['current_app'] != 'bots' ||
        block.length != 3) {
      return null;
    }
    final revision = block['revision'];
    final rows = block['entitled_apps'];
    if (revision is! int || revision < 0 || rows is! List || rows.length > 6) {
      return null;
    }
    final apps = <SwitcherApp>[];
    final seen = <String>{};
    for (final row in rows) {
      if (row is! Json || row.length != 6 || !row.containsKey('uri_scheme')) {
        continue;
      }
      final id = row['id'];
      final brand = _brands[id];
      final web = switcherOrigin(row['web_url']);
      final sso = row['sso_handoff'];
      if (id is String &&
          brand != null &&
          row['name'] == brand.$1 &&
          row['icon_key'] == id &&
          row['uri_scheme'] == brand.$2 &&
          web != null &&
          sso is bool &&
          seen.add(id)) {
        apps.add(SwitcherApp._(id, web, sso));
      }
    }
    return SwitcherPayload._(revision, List.unmodifiable(apps));
  }
}

/// Owned by one authenticated workspace. No state survives account changes.
class SwitcherController extends ChangeNotifier {
  SwitcherController(this._api) {
    _api?.onSuspended = _suspend;
    _api?.onSwitcherRevision = _revision;
    _api?.onSessionEnd = clear;
  }

  final Api? _api;
  SwitcherPayload? _cache;
  List<SwitcherApp> get apps => _cache?.apps ?? const [];
  bool get suspended => _suspended;
  bool _suspended = false;
  bool _ended = false;
  int _generation = 0;
  DateTime? _lastFetch;

  void _suspend() {
    _suspended = true;
    _invalidate();
  }

  void _invalidate() {
    _generation++;
    _cache = null;
    notifyListeners();
  }

  void clear() {
    if (!_ended) {
      _ended = true;
      _api?.onSuspended = null;
      _api?.onSwitcherRevision = null;
      _api?.onSessionEnd = null;
      _invalidate();
    }
  }

  @override
  void dispose() {
    clear();
    super.dispose();
  }

  void _revision(int revision) {
    if (revision >= 0 && revision != _cache?.revision) {
      unawaited(refresh());
    }
  }

  Future<void> checkRevision() async {
    if (_ended || _cache == null) {
      return;
    }
    try {
      await _api!.call('state/unread');
    } catch (_) {
      // Older hosts may lack the revision header. Resume still refreshes.
    }
  }

  Future<void> refresh({bool resumed = false}) async {
    final api = _api;
    final last = _lastFetch;
    if (api == null ||
        _ended ||
        (resumed &&
            last != null &&
            DateTime.now().difference(last) < const Duration(minutes: 1))) {
      return;
    }
    _lastFetch = DateTime.now();
    final request = ++_generation;
    SwitcherPayload? next;
    try {
      Json result;
      try {
        result = await api.call('app-switcher');
      } on ApiException catch (error) {
        if (error.statusCode != 404 && error.statusCode != 405) {
          rethrow;
        }
        if (request != _generation) {
          return;
        }
        result = await api.call('entitlements');
      }
      next = SwitcherPayload.parse(result);
    } on ApiException catch (error) {
      if (error.statusCode >= 500) {
        return;
      }
      if (error.statusCode == 402 && request == _generation) {
        _suspend();
        return;
      }
    } on FormatException {
      // Discard incompatible responses.
    } on TypeError {
      // The JSON root was not an object.
    } catch (_) {
      return;
    }
    if (request == _generation) {
      _cache = next;
      if (next != null) {
        _suspended = false;
      }
      notifyListeners();
    }
  }

  Future<bool> open(
    SwitcherApp app, {
    Future<bool> Function(Uri) probe = canLaunchUrl,
    Future<bool> Function(Uri, {required LaunchMode mode}) launch = launchUrl,
  }) async {
    bool allowed() =>
        apps.length > 1 &&
        apps.any((item) => item.id == app.id && item.web == app.web);
    if (!allowed() || app.id == 'bots') {
      return false;
    }
    final scheme = app.scheme;
    if (scheme != null) {
      final native = Uri.parse('${scheme}open');
      try {
        if (await probe(native) &&
            allowed() &&
            await launch(native, mode: LaunchMode.externalApplication)) {
          return true;
        }
      } catch (_) {
        // A registered handler can disappear between probe and launch.
      }
    }
    try {
      return allowed() && await launch(app.web, mode: LaunchMode.inAppBrowserView);
    } catch (_) {
      return false;
    }
  }
}
