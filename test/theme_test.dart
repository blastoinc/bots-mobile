import 'dart:convert';
import 'dart:io';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/theme.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json catalog(String language) =>
    jsonDecode(File('lib/l10n/app_$language.arb').readAsStringSync()) as Json;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('light and dark palettes match the locked 06 and 03 tokens', () {
    expect(BlastoPalette.light.canvas, const Color(0xFFF8F7FC));
    expect(BlastoPalette.light.sunken, const Color(0xFFF0EEF9));
    expect(BlastoPalette.light.surface, const Color(0xFFFFFFFF));
    expect(BlastoPalette.light.alt, const Color(0xFFF6F5FC));
    expect(BlastoPalette.light.ink, const Color(0xFF161529));
    expect(BlastoPalette.light.muted, const Color(0xFF5B587A));
    expect(BlastoPalette.light.line, const Color(0xFFE3E0F2));
    expect(BlastoPalette.light.lineStrong, const Color(0xFFCDC8E8));
    expect(BlastoPalette.light.accent, const Color(0xFF7C3AED));
    expect(BlastoPalette.light.accentPressed, const Color(0xFF6C23EB));
    expect(BlastoPalette.light.accentSoft, const Color(0xFFF3ECFF));
    expect(BlastoPalette.light.onAccent, const Color(0xFFFFFFFF));
    expect(BlastoPalette.light.success, const Color(0xFF0D9488));
    expect(BlastoPalette.light.successBg, const Color(0xFFE6FAF8));
    expect(BlastoPalette.light.successText, const Color(0xFF0B7D72));
    expect(BlastoPalette.light.warning, const Color(0xFFEA580C));
    expect(BlastoPalette.light.warningBg, const Color(0xFFFFF1E8));
    expect(BlastoPalette.light.warningText, const Color(0xFFBE480A));
    expect(BlastoPalette.light.danger, const Color(0xFFE11D48));
    expect(BlastoPalette.light.dangerBg, const Color(0xFFFFEBEF));
    expect(BlastoPalette.light.dangerText, const Color(0xFFD11B43));
    expect(BlastoPalette.light.info, const Color(0xFF38BDF8));
    expect(BlastoPalette.light.infoBg, const Color(0xFFEBF9FF));
    expect(BlastoPalette.light.infoText, const Color(0xFF0676A8));
    expect(BlastoPalette.light.queued, const Color(0xFF8B5CF6));
    expect(BlastoPalette.light.queuedBg, const Color(0xFFF3EDFF));
    expect(BlastoPalette.light.queuedText, const Color(0xFF7A44F5));

    expect(BlastoPalette.night.canvas, const Color(0xFF141318));
    expect(BlastoPalette.night.sunken, const Color(0xFF1B1A22));
    expect(BlastoPalette.night.surface, const Color(0xFF1E1D24));
    expect(BlastoPalette.night.raised, const Color(0xFF262530));
    expect(BlastoPalette.night.ink, const Color(0xFFF6F5FA));
    expect(BlastoPalette.night.muted, const Color(0xFFA4A1B5));
    expect(BlastoPalette.night.line, const Color(0xFF2E2C3A));
    expect(BlastoPalette.night.lineStrong, const Color(0xFF3F3C50));
    expect(BlastoPalette.night.accent, const Color(0xFFFF785A));
    expect(BlastoPalette.night.accentPressed, const Color(0xFFFF896E));
    expect(BlastoPalette.night.onAccent, const Color(0xFF141318));
    expect(BlastoPalette.night.success, const Color(0xFF34D399));
    expect(BlastoPalette.night.warning, const Color(0xFFFBBF24));
    expect(BlastoPalette.night.danger, const Color(0xFFFB7185));
    expect(BlastoPalette.night.info, const Color(0xFF60A5FA));
    expect(BlastoPalette.night.queued, const Color(0xFFC084FC));

    final light = theme(false), dark = theme(true);
    expect(light.scaffoldBackgroundColor, BlastoPalette.light.canvas);
    expect(dark.scaffoldBackgroundColor, BlastoPalette.night.canvas);
    expect(light.colorScheme.primary, BlastoPalette.light.accent);
    expect(dark.colorScheme.primary, BlastoPalette.night.accent);
    expect(
      light.filledButtonTheme.style?.shape?.resolve({}),
      isA<RoundedRectangleBorder>().having(
        (shape) => shape.borderRadius,
        'radius',
        BorderRadius.circular(radiusButton),
      ),
    );
    expect(radiusInput, 10);
    expect(radiusCard, 16);
    expect(radiusSheet, 20);
    expect(radiusPill, 999);
    expect(touchTarget, 44);
  });

  test('legacy product palette values are gone from Dart sources', () {
    const banned = [
      '0xf7f6f2',
      '0xfffefa',
      '0x1f1e1d',
      '0x282725',
      '0x302d29',
      '0xeeeae3',
      '0xad4828',
      '0xf29a75',
      '0xdedbd4',
      '0x45413d',
      '0xa9a79d',
      '0x5b5c53',
      '0xd9d9cf',
      '0x3a3936',
      '0xfffff1e6',
      '0xff2e2521',
    ];
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.dart') || file.path.contains('/l10n/')) {
        continue;
      }
      final source = file.readAsStringSync().toLowerCase();
      for (final value in banned) {
        expect(source, isNot(contains(value)), reason: '${file.path}: $value');
      }
    }
  });

  test(
    'theme_preference defaults to system and migrates the old dark flag',
    () async {
      SharedPreferences.setMockInitialValues({});
      var prefs = await SharedPreferences.getInstance();
      var themes = ThemeController(prefs);
      expect(themes.preference, 'system');
      expect(themes.mode, ThemeMode.system);
      themes.dispose();

      SharedPreferences.setMockInitialValues({'dark': true});
      prefs = await SharedPreferences.getInstance();
      themes = ThemeController(prefs);
      expect(themes.preference, 'dark');
      await themes.select('light');
      expect(prefs.getString('theme_preference'), 'light');
      expect(prefs.containsKey('dark'), isFalse);
      themes.dispose();
    },
  );

  test(
    'profile sync applies Core only when synced and keeps a newer local choice',
    () async {
      SharedPreferences.setMockInitialValues({'theme_preference': 'light'});
      final prefs = await SharedPreferences.getInstance();
      final calls = <String>[];
      var synced = true;
      var stored = 'dark';
      final api = Api(
        'https://bots.example',
        'Bearer test',
        MockClient((request) async {
          calls.add('${request.method} ${request.url.path}');
          if (request.method == 'PUT') {
            stored = jsonDecode(request.body)['theme_preference'] as String;
          }
          return http.Response(
            jsonEncode({'theme_preference': stored, 'synced': synced}),
            200,
          );
        }),
      );
      final themes = ThemeController(prefs)..connect(api);
      await Future<void>.delayed(Duration.zero);
      await themes.pull();
      expect(themes.preference, 'dark');
      expect(themes.synced, isTrue);

      synced = false;
      stored = 'light';
      await themes.pull();
      expect(themes.preference, 'dark');
      expect(themes.synced, isFalse);

      await themes.select('system');
      expect(themes.preference, 'system');
      expect(calls, contains('PUT /api/profile/theme'));
      themes.dispose();
    },
  );

  test('missing theme routes keep the device preference', () async {
    SharedPreferences.setMockInitialValues({'theme_preference': 'light'});
    final prefs = await SharedPreferences.getInstance();
    final api = Api(
      'https://old.example',
      'Bearer test',
      MockClient((_) async => http.Response('', 404)),
    );
    final themes = ThemeController(prefs)..connect(api);
    await themes.pull();
    await themes.select('dark');
    expect(themes.preference, 'dark');
    expect(themes.synced, isFalse);
    expect(prefs.getString('theme_preference'), 'dark');
    themes.dispose();
  });

  for (final code in ['en', 'es']) {
    testWidgets('settings theme choices render in $code', (t) async {
      t.view.devicePixelRatio = 1;
      t.view.physicalSize = const Size(900, 1200);
      addTearDown(t.view.reset);
      SharedPreferences.setMockInitialValues({
        'preview': true,
        'locale': code,
        'theme_preference': 'system',
      });
      final strings = catalog(code);
      await t.pumpWidget(Bots(await SharedPreferences.getInstance()));
      await t.pumpAndSettle();
      await t.tap(find.text(strings['settings'] as String).last);
      await t.pumpAndSettle();
      expect(find.text(strings['theme'] as String), findsOneWidget);
      expect(find.text(strings['themeSystem'] as String), findsOneWidget);
      await t.tap(find.text(strings['themeSystem'] as String));
      await t.pumpAndSettle();
      await t.tap(find.text(strings['themeDark'] as String).last);
      await t.pumpAndSettle();
      expect(
        Theme.of(t.element(find.text(strings['theme'] as String))).brightness,
        Brightness.dark,
      );
      expect(
        (await SharedPreferences.getInstance()).getString('theme_preference'),
        'dark',
      );
      await t.tap(find.text(strings['themeDark'] as String));
      await t.pumpAndSettle();
      await t.tap(find.text(strings['themeLight'] as String).last);
      await t.pumpAndSettle();
      expect(
        Theme.of(t.element(find.text(strings['theme'] as String))).brightness,
        Brightness.light,
      );
    });
  }

  test('English and Spanish theme labels stay in both catalogs', () {
    for (final code in ['en', 'es']) {
      final strings = catalog(code);
      for (final key in [
        'theme',
        'themeSystem',
        'themeLight',
        'themeDark',
        'themeHint',
        'themeLocalOnly',
      ]) {
        expect(
          (strings[key] as String).trim(),
          isNotEmpty,
          reason: '$code $key',
        );
      }
    }
    expect(AppLocalizations.supportedLocales, [
      const Locale('en'),
      const Locale('es'),
    ]);
  });
}
