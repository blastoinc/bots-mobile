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

double contrast(Color a, Color b) {
  final values = [a.computeLuminance(), b.computeLuminance()]..sort();
  return (values.last + .05) / (values.first + .05);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('palettes match the locked Warm Light and Focused Dark tokens', () {
    expect(BlastoPalette.light.canvas, const Color(0xFFFAF9F5));
    expect(BlastoPalette.light.sunken, const Color(0xFFF5F4EE));
    expect(BlastoPalette.light.surface, const Color(0xFFFFFFFF));
    expect(BlastoPalette.light.raised, const Color(0xFFFFFFFF));
    expect(BlastoPalette.light.alt, const Color(0xFFEFECE2));
    expect(BlastoPalette.light.ink, const Color(0xFF141413));
    expect(BlastoPalette.light.soft, const Color(0xFF141413));
    expect(BlastoPalette.light.muted, const Color(0xFF69665F));
    expect(BlastoPalette.light.line, const Color.fromRGBO(20, 20, 19, .1));
    expect(
      BlastoPalette.light.lineStrong,
      const Color.fromRGBO(20, 20, 19, .16),
    );
    expect(BlastoPalette.light.accent, const Color(0xFFC6613F));
    expect(BlastoPalette.light.accentPressed, const Color(0xFFB45534));
    expect(BlastoPalette.light.accentText, const Color(0xFF9A4424));
    expect(BlastoPalette.light.accentSoft, const Color(0xFFF6E9E2));
    expect(BlastoPalette.light.onAccent, const Color(0xFFFFFFFF));
    expect(BlastoPalette.light.fill, const Color(0xFFB45534));
    expect(BlastoPalette.light.fillPressed, const Color(0xFF9A4424));
    expect(BlastoPalette.light.success, const Color(0xFF6B8A45));
    expect(BlastoPalette.light.successBg, const Color(0xFFDDE5D0));
    expect(BlastoPalette.light.successText, const Color(0xFF4C6231));
    expect(BlastoPalette.light.warning, const Color(0xFFB07D1E));
    expect(BlastoPalette.light.warningBg, const Color(0xFFEFE2C1));
    expect(BlastoPalette.light.warningText, const Color(0xFF7A5813));
    expect(BlastoPalette.light.danger, const Color(0xFFB3372B));
    expect(BlastoPalette.light.dangerBg, const Color(0xFFF6DDD8));
    expect(BlastoPalette.light.dangerText, const Color(0xFF9C2F24));
    expect(BlastoPalette.light.info, const Color(0xFF4E7A93));
    expect(BlastoPalette.light.infoBg, const Color(0xFFD8E1E7));
    expect(BlastoPalette.light.infoText, const Color(0xFF36586C));
    expect(BlastoPalette.light.queued, const Color(0xFF7D6596));
    expect(BlastoPalette.light.queuedBg, const Color(0xFFE6DFEA));
    expect(BlastoPalette.light.queuedText, const Color(0xFF5F4B73));

    expect(BlastoPalette.night.canvas, const Color(0xFF1A1A19));
    expect(BlastoPalette.night.sunken, const Color(0xFF141413));
    expect(BlastoPalette.night.surface, const Color(0xFF262624));
    expect(BlastoPalette.night.raised, const Color(0xFF262624));
    expect(BlastoPalette.night.alt, const Color(0xFF30302D));
    expect(BlastoPalette.night.ink, const Color(0xFFEFECE6));
    expect(BlastoPalette.night.soft, const Color(0xFFD2CFC5));
    expect(BlastoPalette.night.muted, const Color(0xFFA5A298));
    expect(
      BlastoPalette.night.line,
      const Color.fromRGBO(239, 236, 230, .09),
    );
    expect(
      BlastoPalette.night.lineStrong,
      const Color.fromRGBO(239, 236, 230, .15),
    );
    expect(BlastoPalette.night.accent, const Color(0xFFD97757));
    expect(BlastoPalette.night.accentPressed, const Color(0xFFE38A6C));
    expect(BlastoPalette.night.accentText, const Color(0xFFE39474));
    expect(BlastoPalette.night.onAccent, const Color(0xFF141413));
    expect(BlastoPalette.night.accentSoft, const Color(0xFF3A2A23));
    expect(BlastoPalette.night.fill, const Color(0xFFD97757));
    expect(BlastoPalette.night.fillPressed, const Color(0xFFE38A6C));
    expect(BlastoPalette.night.success, const Color(0xFFA9C088));
    expect(BlastoPalette.night.successText, const Color(0xFFA9C088));
    expect(BlastoPalette.night.warning, const Color(0xFFD8B66C));
    expect(BlastoPalette.night.warningText, const Color(0xFFD8B66C));
    expect(BlastoPalette.night.danger, const Color(0xFFE5847A));
    expect(BlastoPalette.night.dangerText, const Color(0xFFE5847A));
    expect(BlastoPalette.night.info, const Color(0xFF8FB3C6));
    expect(BlastoPalette.night.infoText, const Color(0xFF8FB3C6));
    expect(BlastoPalette.night.queued, const Color(0xFFB9A3CF));
    expect(BlastoPalette.night.queuedText, const Color(0xFFB9A3CF));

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
    for (final (palette, surface) in [
      (BlastoPalette.light, BlastoPalette.light.canvas),
      (BlastoPalette.light, BlastoPalette.light.surface),
      (BlastoPalette.night, BlastoPalette.night.canvas),
      (BlastoPalette.night, BlastoPalette.night.raised),
    ]) {
      for (final color in [
        palette.ink,
        palette.soft,
        palette.muted,
        palette.accentText,
      ]) {
        expect(contrast(color, surface), greaterThanOrEqualTo(4.5));
      }
    }
    for (final palette in [BlastoPalette.light, BlastoPalette.night]) {
      expect(
        contrast(palette.onAccent, palette.fill),
        greaterThanOrEqualTo(4.5),
      );
    }
    for (final data in [light, dark]) {
      expect(data.textTheme.bodyMedium?.fontFamily, fontText);
    }
    expect(radiusInput, 10);
    expect(radiusCard, 16);
    expect(radiusSheet, 20);
    expect(radiusPill, 999);
    expect(touchTarget, 44);
  });

  test('Geist and Geist Mono ship with their licenses', () {
    final pubspec = File('pubspec.yaml').readAsStringSync();
    for (final family in [fontText, fontCode]) {
      expect(pubspec, contains('- family: $family\n'));
      expect(File('assets/fonts/$family-Regular.ttf').existsSync(), isTrue);
      expect(
        File('assets/fonts/$family-LICENSE.txt').readAsStringSync(),
        contains('SIL Open Font License'),
      );
    }
    expect(pubspec, isNot(contains('Inter')));
  });

  test('launch surfaces use the same canvas as the app', () {
    String read(String path) => File(path).readAsStringSync();
    const res = 'android/app/src/main/res';
    expect(read('$res/values/colors.xml'), contains('#FAF9F5'));
    expect(read('$res/values-night/colors.xml'), contains('#1A1A19'));
    for (final file in ['drawable', 'drawable-v21']) {
      expect(
        read('$res/$file/launch_background.xml'),
        contains('@color/launch_background'),
      );
    }
    for (final board in ['LaunchScreen', 'Main']) {
      expect(
        read('ios/Runner/Base.lproj/$board.storyboard'),
        contains('key="backgroundColor" name="LaunchBackground"'),
      );
    }
    final colors =
        jsonDecode(
              read(
                'ios/Runner/Assets.xcassets/LaunchBackground.colorset/'
                'Contents.json',
              ),
            )['colors']
            as List;
    final [light, dark] = [
      for (final color in colors)
        [
          for (final part in ['red', 'green', 'blue'])
            (double.parse(color['color']['components'][part]) * 255).round(),
        ],
    ];
    expect(light, [0xFA, 0xF9, 0xF5]);
    expect(dark, [0x1A, 0x1A, 0x19]);
  });

  test('legacy product palette values are gone from Dart sources', () {
    const banned = [
      // 06 Iridescent Horizon and 03 Dusk Atelier.
      '0xfff8f7fc',
      '0xfff0eef9',
      '0xff161529',
      '0xff7c3aed',
      '0xff141318',
      '0xff1e1d24',
      '0xffff785a',
      // Older themes.
      '0xf7f6f2',
      '0xfffefa',
      '0xad4828',
      '0xf29a75',
      '0xfffff1e6',
      '0xff2e2521',
      // Focused Dark and Warm Light before they matched the web app.
      '0xff242422',
      '0xffeeece4',
      '0xff1f1e1d',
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
      t.view.physicalSize = const Size(1100, 1200);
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
