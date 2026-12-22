import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../domain.dart';
import 'languages.dart';

class LocaleController extends ValueNotifier<Locale?> {
  LocaleController(this.prefs, Api? api) : super(null) {
    connect(api);
  }

  final SharedPreferences prefs;
  Api? _api;
  String get _key => _api == null ? 'locale' : 'locale:${_api!.url}';
  String get language =>
      value?.languageCode ??
      deviceLanguage(
        PlatformDispatcher.instance.locales.map((l) => l.languageCode),
      );

  void connect(Api? api) {
    _api?.onState = null;
    _api = api;
    final saved = normalizeLanguage(prefs.getString(_key));
    value = saved == null ? null : Locale(saved);
    api?.language = () => language;
    api?.onState = _restore;
  }

  void _restore(Json state) {
    // An empty local preference means the user explicitly selected System.
    if (prefs.getString(_key) == '') return;
    for (final source in [state['settings'], state['user'], state]) {
      if (source is! Json) continue;
      final code =
          normalizeLanguage(source['preferred_language']) ??
          (source.containsKey('preferred_language')
              ? null
              : normalizeLanguage(source['locale']));
      if (code == null) continue;
      value = Locale(code);
      prefs.setString(_key, code);
      return;
    }
  }

  Future<void> select(String code) async {
    final selected = normalizeLanguage(code);
    value = selected == null ? null : Locale(selected);
    final api = _api;
    final resolved = language;
    await prefs.setString(_key, selected ?? '');
    if (api == null || api != _api) return;
    try {
      await api.saveLanguage(resolved);
    } on Exception {
      // Older servers may lack preference support. Keep the local selection.
    }
  }

  @override
  void dispose() {
    _api?.onState = null;
    super.dispose();
  }
}
