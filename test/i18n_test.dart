import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:bots_mobile/core/i18n/date_time_format.dart';
import 'package:bots_mobile/core/i18n/languages.dart';
import 'package:bots_mobile/core/i18n/locale_controller.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json catalog(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync()) as Json;

Iterable<File> get sources =>
    Directory('lib')
        .listSync(recursive: true)
        .whereType<File>()
        .where((f) => f.path.endsWith('.dart') && !f.path.contains('/l10n/'));

List<String> placeholders(String value) =>
    RegExp(r'\{\{?\s*(\w+)\s*\}\}?')
        .allMatches(value)
        .map((m) => m[1]!)
        .toList()
      ..sort();

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDateFormats);

  test(
    'ARB catalogs are complete, valid and have identical placeholder metadata',
    () {
      final en = catalog('en'), es = catalog('es');
      expect(en['@@locale'], 'en');
      expect(es['@@locale'], 'es');
      expect(es.keys, unorderedEquals(en.keys));
      expect(AppLocalizations.supportedLocales, [
        const Locale('en'),
        const Locale('es'),
      ]);
      for (final key in en.keys) {
        if (key == '@@locale') continue;
        if (key.startsWith('@')) {
          expect(en.containsKey(key.substring(1)), isTrue, reason: key);
          expect(es[key]['placeholders'], en[key]['placeholders'], reason: key);
          continue;
        }
        for (final data in [en, es]) {
          final value = data[key] as String;
          expect(value.trim(), isNotEmpty, reason: key);
          final declared = data['@$key']?['placeholders'] as Map?;
          expect(
            placeholders(value).toSet(),
            unorderedEquals(declared?.keys ?? []),
            reason: key,
          );
        }
        expect(placeholders(es[key]), placeholders(en[key]), reason: key);
      }
      final reference = RegExp(r'(?:\.l10n|\bstrings)\s*\.\s*(\w+)');
      for (final file in sources) {
        final source = file.readAsStringSync();
        expect(
          source,
          isNot(matches(RegExp(r'''\bText\(\s*['"]'''))),
          reason: file.path,
        );
        for (final ref in reference.allMatches(source)) {
          final key = ref[1]!;
          if (const {'label', 'sample', 'localeName'}.contains(key)) continue;
          expect(
            en.containsKey(key) && es.containsKey(key),
            isTrue,
            reason: '${file.path}: $key',
          );
        }
      }
    },
  );

  test('Spanish UI, Help and voice prompts use formal usted', () {
    final informal = RegExp(
      r'(?:(?<![\p{L}\p{N}_])(?:'
      r'tú|tu|tus|ti|contigo|tuy[oa]s?|te|puedes|quieres|tienes|decides|'
      r'necesitas|debes|sabes|haces|eliges|cambias|cambiáis|digas|puedas|quieras|'
      r'tengas|hagas|necesites|suscribes|podrías|estés|salgas|alojas|'
      r'inténtalo|pruébalo|guárdalo|dale|mantén|haz|pon|di|'
      // Require a command context for words that also serve as nouns.
      r'(?:prueba|descarga|consulta)\s+(?:el|la|los|las|un|una|su|sus|otro|otra|Blasto))|'
      r'(?:^|[.!?·:,]\s+|¡)(?:prueba a|empieza|comienza|crea|elige|configura|'
      r'contacta|instala|ingresa|'
      r'abre|selecciona|escribe|revisa|guarda|pulsa|usa|vuelve|lee|descubre|'
      r'conoce|conecta|cambia|añade|agrega|envía|ejecuta|conserva|toma|'
      r'observa|termina|ahorra|inicia|introduce|comprueba|pega|actualiza|'
      r'toca|busca|pide|solicita|invita|asigna|vincula|investiga|habla|'
      r'pregunta sobre|pregunta cómo|espera un|activa el|activa la|'
      r'reconoce comandos|compara|devuelve|omite|oculta)'
      r')(?![\p{L}\p{N}_])',
      caseSensitive: false,
      unicode: true,
      multiLine: true,
    );
    void check(String source, String value) {
      expect(value, isNot(matches(informal)), reason: source);
      expect(value, isNot(contains('—')), reason: source);
    }

    // The six offline articles and the Help Assistant live in the ARB.
    catalog('es').forEach((key, value) {
      if (!key.startsWith('@')) check('app_es.arb: $key', value);
    });
    final guide = File('docs/CAR_VOICE.md');
    for (final line in guide.readAsLinesSync()) {
      if (line.startsWith('| ')) check(guide.path, line.split('|')[2].trim());
    }

    // Only read translated values and Spanish branches, skipping English
    // keys, identifiers and the other side of each fallback.
    final translation = RegExp(r'=\s*"((?:[^"\\]|\\.)*)"\s*;');
    final branch = RegExp(
      r'''(?:\b(?:es|isSpanish|spanish)\s*\?|if\s*\(\s*(?:es|isSpanish|spanish)\s*\)|'''
      r'''['"]es['"]\s*(?:\?|:|=>))\s*(['"])((?:\\.|(?!\1)[^\\\n])*)\1''',
    );
    for (final file in [
      ...sources,
      for (final root in ['ios/Runner', 'android/app/src/main'])
        ...Directory(root).listSync(recursive: true).whereType<File>(),
    ]) {
      final path = file.path;
      final strings = path.contains('/es.lproj/') && path.endsWith('.strings');
      if (!strings && !RegExp(r'\.(dart|swift|kt)$').hasMatch(path)) continue;
      final pattern = strings ? translation : branch;
      for (final match in pattern.allMatches(file.readAsStringSync())) {
        check(path, match[strings ? 1 : 2]!);
      }
    }
  });

  test('UI copy and Dart sources have no em dashes', () {
    for (final code in ['en', 'es']) {
      final file = 'lib/l10n/app_$code.arb';
      expect(File(file).readAsStringSync(), isNot(contains('—')), reason: file);
    }
    for (final file in sources) {
      expect(file.readAsStringSync(), isNot(contains('—')), reason: file.path);
    }
  });

  test('UI uses the shared formatter and never hardcodes English dates', () {
    final forbidden = RegExp(
      r'''\bDateFormat\b|toLocale(?:Date|Time)?String\(\s*['"]en[-_]US|'''
      r'''['"](?:Jan(?:uary)?|Feb(?:ruary)?|Mar(?:ch)?|Apr(?:il)?|May|Jun(?:e)?|Jul(?:y)?|Aug(?:ust)?|Sep(?:tember)?|Oct(?:ober)?|Nov(?:ember)?|Dec(?:ember)?|Mon(?:day)?|Tue(?:sday)?|Wed(?:nesday)?|Thu(?:rsday)?|Fri(?:day)?|Sat(?:urday)?|Sun(?:day)?|AM|PM)['"]''',
    );
    for (final file in sources) {
      if (file.path.endsWith('/date_time_format.dart')) continue;
      expect(
        file.readAsStringSync(),
        isNot(matches(forbidden)),
        reason: file.path,
      );
    }
  });

  test('dates, instants and wall clocks use US and Spanish conventions', () {
    final date = DateTime.utc(2026, 1, 23, 17, 8);
    expect(formatDate(date, 'en-US'), '1/23/2026');
    expect(formatDate(date, 'es-ES'), '23/1/2026');
    expect(formatDate(date, 'fr'), formatDate(date, 'en'));
    expect(formatTime(date, 'en'), matches(r'5:08\s*PM'));
    expect(formatTime(date, 'es'), '17:08');
    expect(formatDateTime(date, 'en'), contains('Jan'));
    expect(formatDateTime(date, 'es'), contains('ene'));
    expect(formatTimestamp('2026-01-23', 'es-MX'), '23/1/2026');
    expect(formatTimestamp('17:08', 'en'), formatTime(date, 'en'));
    expect(
      formatTimestamp(date.toIso8601String(), 'es'),
      formatDateTime(date.toLocal(), 'es'),
    );
    expect(formatTimestamp('invalid', 'es'), isNull);
  });

  test('language negotiation respects order, weights and unsupported tags', () {
    expect(intlLocales, {'en': 'en-US', 'es': 'es-ES'});
    for (final tag in ['ES', 'es-MX', 'es-419']) {
      expect(normalizeLanguage(tag), 'es');
    }
    expect(normalizeLanguage('en-GB'), 'en');
    expect(normalizeLanguage('fr'), isNull);
    expect(deviceLanguage(['de', 'es-MX', 'en']), 'es');
    expect(deviceLanguage(['fr']), 'en');
    expect(languageFromAcceptLanguage('fr, en;q=0.4, es-419;Q=0.8'), 'es');
    expect(languageFromAcceptLanguage('es;q=.5,en;q=.5'), 'es');
    expect(languageFromAcceptLanguage('es;q=0, en;q=2, fr'), isNull);
  });

  for (final core in [true, false]) {
    test('restore and sync ${core ? "Core" : "Bots"} preferences', () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final calls = <String>[];
      final api = Api(
        'https://bots.example',
        'Bearer test',
        MockClient((req) async {
          calls.add('${req.method} ${req.url.path}');
          if (req.url.path == '/api/state') {
            return http.Response(
              core
                  ? '{"preferred_language":"es-MX"}'
                  : '{"settings":{"locale":"es"}}',
              200,
            );
          }
          expect(req.headers['Accept-Language'], 'en');
          expect(jsonDecode(req.body), {
            'preferred_language': 'en',
            'locale': 'en',
          });
          return http.Response('{}', 200);
        }),
      );
      final controller = LocaleController(prefs, api);
      await api.call('state');
      expect(controller.value, const Locale('es'));
      await controller.select('en');
      expect(calls, [
        'GET /api/state',
        if (core) 'POST /api/preferences' else 'PUT /api/settings',
      ]);
      controller.dispose();
      final restored = LocaleController(prefs, api);
      expect(restored.value, const Locale('en'));
      restored.dispose();
    });
  }

  test(
    'legacy state keeps the preference local without changing server settings',
    () async {
      SharedPreferences.setMockInitialValues({});
      final prefs = await SharedPreferences.getInstance();
      final api = Api(
        'https://old.example',
        'Bearer test',
        MockClient((request) async {
          expect(request.method, 'GET');
          return http.Response('{"settings":{}}', 200);
        }),
      );
      final controller = LocaleController(prefs, api);
      await api.call('state');
      await controller.select('es');
      await api.call('state');
      expect(controller.language, 'es');
      controller.dispose();
    },
  );

  testWidgets('Spanish device locale localizes preview on a phone', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    t.platformDispatcher.localesTestValue = [
      const Locale('fr'),
      const Locale('es', 'MX'),
    ];
    addTearDown(t.platformDispatcher.clearLocalesTestValue);
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
    await t.pumpAndSettle();
    expect(find.text('¿Qué le gustaría explorar hoy?'), findsOneWidget);
    expect(find.byTooltip('Enviar'), findsOneWidget);
  });

  testWidgets(
    'Settings switches immediately and persists System Default and Spanish',
    (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(1100, 1200);
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({'preview': true});
      final prefs = await SharedPreferences.getInstance();
      await t.pumpWidget(Bots(prefs));
      await t.pumpAndSettle();
      Future<void> tap(String label) async {
        final target = find.text(label).last;
        await t.ensureVisible(target);
        await t.tap(target);
        await t.pumpAndSettle();
      }

      await tap('Settings');
      await tap('System Default');
      await tap('Español');
      expect(find.text('Idioma'), findsOneWidget);
      expect(prefs.getString('locale'), 'es');
      await tap('Español');
      await tap('Predeterminado del sistema');
      expect(find.text('Language'), findsOneWidget);
      expect(prefs.getString('locale'), '');
    },
  );
}
