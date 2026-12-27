import 'dart:async';
import 'dart:math' show max;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

const themePreferenceKey = 'theme_preference';
const themePreferences = ['system', 'light', 'dark'];

const radiusButton = 11.0;
const radiusInput = 10.0;
const radiusCard = 16.0;
const radiusSheet = 20.0;
const radiusBubble = 18.0;
const radiusComposer = 24.0;
const radiusPill = 999.0;
const touchTarget = 44.0;

/// The text and code faces that Blasto Bots web uses.
const fontText = 'Geist';
const fontCode = 'GeistMono';

/// The widest a line of chat, settings or sign-in content gets.
const readableWidth = 704.0;

/// Side padding that centers content at [readableWidth].
double readableInset(double width, [double edge = 20]) =>
    max(edge, (width - readableWidth) / 2);

/// Warm Light and Focused Dark tokens. See spec/theme.blastospec.
class BlastoPalette {
  const BlastoPalette._({
    required this.dark,
    required this.canvas,
    required this.sunken,
    required this.surface,
    required this.raised,
    required this.alt,
    required this.ink,
    required this.soft,
    required this.muted,
    required this.line,
    required this.lineStrong,
    required this.accent,
    required this.accentPressed,
    required this.accentText,
    required this.accentSoft,
    required this.onAccent,
    required this.fill,
    required this.fillPressed,
    required this.success,
    required this.successBg,
    required this.successText,
    required this.warning,
    required this.warningBg,
    required this.warningText,
    required this.danger,
    required this.dangerBg,
    required this.dangerText,
    required this.info,
    required this.infoBg,
    required this.infoText,
    required this.queued,
    required this.queuedBg,
    required this.queuedText,
  });

  final bool dark;
  final Color canvas,
      sunken,
      surface,
      raised,
      alt,
      ink,
      soft,
      muted,
      line,
      lineStrong;

  /// [accentText] keeps 4.5:1 contrast as text, [fill] under [onAccent].
  final Color accent, accentPressed, accentText, accentSoft, onAccent;
  final Color fill, fillPressed;
  final Color success, successBg, successText;
  final Color warning, warningBg, warningText;
  final Color danger, dangerBg, dangerText;
  final Color info, infoBg, infoText;
  final Color queued, queuedBg, queuedText;

  static const light = BlastoPalette._(
    dark: false,
    canvas: Color(0xFFFAF9F5),
    sunken: Color(0xFFF5F4EE),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    alt: Color(0xFFEFECE2),
    ink: Color(0xFF141413),
    soft: Color(0xFF141413),
    muted: Color(0xFF69665F),
    line: Color.fromRGBO(20, 20, 19, 0.1),
    lineStrong: Color.fromRGBO(20, 20, 19, 0.16),
    accent: Color(0xFFC6613F),
    accentPressed: Color(0xFFB45534),
    accentText: Color(0xFF9A4424),
    accentSoft: Color(0xFFF6E9E2),
    onAccent: Color(0xFFFFFFFF),
    fill: Color(0xFFB45534),
    fillPressed: Color(0xFF9A4424),
    success: Color(0xFF6B8A45),
    successBg: Color(0xFFDDE5D0),
    successText: Color(0xFF4C6231),
    warning: Color(0xFFB07D1E),
    warningBg: Color(0xFFEFE2C1),
    warningText: Color(0xFF7A5813),
    danger: Color(0xFFB3372B),
    dangerBg: Color(0xFFF6DDD8),
    dangerText: Color(0xFF9C2F24),
    info: Color(0xFF4E7A93),
    infoBg: Color(0xFFD8E1E7),
    infoText: Color(0xFF36586C),
    queued: Color(0xFF7D6596),
    queuedBg: Color(0xFFE6DFEA),
    queuedText: Color(0xFF5F4B73),
  );

  static const night = BlastoPalette._(
    dark: true,
    canvas: Color(0xFF1A1A19),
    sunken: Color(0xFF141413),
    surface: Color(0xFF262624),
    raised: Color(0xFF262624),
    alt: Color(0xFF30302D),
    ink: Color(0xFFEFECE6),
    soft: Color(0xFFD2CFC5),
    muted: Color(0xFFA5A298),
    line: Color.fromRGBO(239, 236, 230, 0.09),
    lineStrong: Color.fromRGBO(239, 236, 230, 0.15),
    accent: Color(0xFFD97757),
    accentPressed: Color(0xFFE38A6C),
    accentText: Color(0xFFE39474),
    accentSoft: Color(0xFF3A2A23),
    onAccent: Color(0xFF141413),
    fill: Color(0xFFD97757),
    fillPressed: Color(0xFFE38A6C),
    success: Color(0xFFA9C088),
    successBg: Color.fromRGBO(169, 192, 136, 0.15),
    successText: Color(0xFFA9C088),
    warning: Color(0xFFD8B66C),
    warningBg: Color.fromRGBO(216, 182, 108, 0.15),
    warningText: Color(0xFFD8B66C),
    danger: Color(0xFFE5847A),
    dangerBg: Color.fromRGBO(229, 132, 122, 0.15),
    dangerText: Color(0xFFE5847A),
    info: Color(0xFF8FB3C6),
    infoBg: Color.fromRGBO(143, 179, 198, 0.15),
    infoText: Color(0xFF8FB3C6),
    queued: Color(0xFFB9A3CF),
    queuedBg: Color.fromRGBO(185, 163, 207, 0.15),
    queuedText: Color(0xFFB9A3CF),
  );

  static BlastoPalette of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? night : light;

  static BlastoPalette forDark(bool dark) => dark ? night : light;
}

enum BlastoStatus { success, warning, danger, info, queued, neutral }

({Color bg, Color text, Color border}) statusColors(
  BlastoStatus status,
  BlastoPalette palette,
) => switch (status) {
  BlastoStatus.success => (
    bg: palette.successBg,
    text: palette.successText,
    border: palette.success,
  ),
  BlastoStatus.warning => (
    bg: palette.warningBg,
    text: palette.warningText,
    border: palette.warning,
  ),
  BlastoStatus.danger => (
    bg: palette.dangerBg,
    text: palette.dangerText,
    border: palette.danger,
  ),
  BlastoStatus.info => (
    bg: palette.infoBg,
    text: palette.infoText,
    border: palette.info,
  ),
  BlastoStatus.queued => (
    bg: palette.queuedBg,
    text: palette.queuedText,
    border: palette.queued,
  ),
  BlastoStatus.neutral => (
    bg: palette.sunken,
    text: palette.muted,
    border: palette.lineStrong,
  ),
};

BlastoStatus statusKind(String value) => switch (value) {
  'passed' ||
  'merged' ||
  'Healthy' ||
  'online' ||
  'active' ||
  'complete' => BlastoStatus.success,
  'failed' || 'closed' => BlastoStatus.danger,
  'paused' || 'busy' || 'running' => BlastoStatus.warning,
  'queued' || 'draft' || 'submitted' => BlastoStatus.queued,
  'open' => BlastoStatus.info,
  _ => BlastoStatus.neutral,
};

String? parseThemePreference(Object? value) =>
    value is String && themePreferences.contains(value) ? value : null;

ThemeData theme(bool dark) => blastoTheme(dark);

ThemeData blastoTheme(bool dark) {
  final p = BlastoPalette.forDark(dark);
  final colors = ColorScheme(
    brightness: dark ? Brightness.dark : Brightness.light,
    primary: p.accent,
    onPrimary: p.onAccent,
    primaryContainer: p.accentSoft,
    onPrimaryContainer: dark ? p.ink : p.accentText,
    secondary: p.info,
    onSecondary: dark ? p.canvas : p.onAccent,
    secondaryContainer: p.infoBg,
    onSecondaryContainer: p.infoText,
    tertiary: p.success,
    onTertiary: dark ? p.canvas : p.onAccent,
    tertiaryContainer: p.successBg,
    onTertiaryContainer: p.successText,
    error: p.danger,
    onError: dark ? p.canvas : p.onAccent,
    errorContainer: p.dangerBg,
    onErrorContainer: p.dangerText,
    surface: p.surface,
    onSurface: p.ink,
    onSurfaceVariant: p.muted,
    outline: p.lineStrong,
    outlineVariant: p.line,
    surfaceContainerLowest: p.canvas,
    surfaceContainerLow: p.sunken,
    surfaceContainer: p.alt,
    surfaceContainerHigh: p.raised,
    surfaceContainerHighest: p.raised,
    inverseSurface: p.ink,
    onInverseSurface: p.canvas,
    inversePrimary: p.accentPressed,
    shadow: const Color(0xFF000000),
    scrim: const Color(0xFF000000),
  );
  final buttonShape = RoundedRectangleBorder(
    borderRadius: BorderRadius.circular(radiusButton),
  );
  final inputBorder = OutlineInputBorder(
    borderRadius: BorderRadius.circular(radiusInput),
    borderSide: BorderSide(color: p.lineStrong),
  );
  return ThemeData(
    fontFamily: fontText,
    colorScheme: colors,
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.canvas,
    cardColor: p.surface,
    dividerColor: p.line,
    disabledColor: p.muted.withValues(alpha: .55),
    appBarTheme: AppBarTheme(
      backgroundColor: p.canvas,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    drawerTheme: DrawerThemeData(
      backgroundColor: p.sunken,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusCard),
        side: BorderSide(color: p.line),
      ),
    ),
    expansionTileTheme: const ExpansionTileThemeData(
      shape: Border(),
      collapsedShape: Border(),
    ),
    cardTheme: CardThemeData(
      color: p.surface,
      elevation: 0,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusCard),
        side: BorderSide(color: p.line),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radiusSheet),
      ),
    ),
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: p.raised,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(radiusSheet)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: p.alt,
      selectedColor: p.accentSoft,
      disabledColor: p.sunken,
      labelStyle: TextStyle(color: p.ink),
      secondaryLabelStyle: TextStyle(color: p.ink),
      side: BorderSide(color: p.line),
      shape: const StadiumBorder(),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: p.surface,
      border: inputBorder,
      enabledBorder: inputBorder,
      focusedBorder: inputBorder.copyWith(
        borderSide: BorderSide(color: p.accent, width: 2),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style:
          FilledButton.styleFrom(
            foregroundColor: p.onAccent,
            minimumSize: const Size(touchTarget, touchTarget),
            shape: buttonShape,
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return p.fill.withValues(alpha: .4);
              }
              if (states.contains(WidgetState.pressed)) return p.fillPressed;
              return p.fill;
            }),
          ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: p.ink,
        minimumSize: const Size(touchTarget, touchTarget),
        side: BorderSide(color: p.lineStrong),
        shape: buttonShape,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: p.accentText,
        minimumSize: const Size(touchTarget, touchTarget),
        shape: buttonShape,
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(
        minimumSize: const Size(touchTarget, touchTarget),
        foregroundColor: p.ink,
      ),
    ),
    floatingActionButtonTheme: FloatingActionButtonThemeData(
      backgroundColor: p.accent,
      foregroundColor: p.onAccent,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: p.ink,
      contentTextStyle: TextStyle(color: p.canvas),
      shape: buttonShape,
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: p.accent),
    dividerTheme: DividerThemeData(color: p.line),
    listTileTheme: ListTileThemeData(
      iconColor: p.muted,
      textColor: p.ink,
      minVerticalPadding: 12,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? p.onAccent : p.muted,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) =>
            states.contains(WidgetState.selected) ? p.accent : p.lineStrong,
      ),
    ),
  );
}

/// Status and navigation bars that match the current theme.
SystemUiOverlayStyle systemBars(BuildContext context) {
  final palette = BlastoPalette.of(context);
  final style = palette.dark
      ? SystemUiOverlayStyle.light
      : SystemUiOverlayStyle.dark;
  return style.copyWith(
    statusBarColor: Colors.transparent,
    systemNavigationBarColor: palette.canvas,
    systemNavigationBarIconBrightness: palette.dark
        ? Brightness.light
        : Brightness.dark,
  );
}

const _serif = 'Georgia';
const _serifFallback = ['Noto Serif', 'serif'];

/// Greetings and page headings are serif in both themes.
TextStyle headingStyle(BuildContext context, double size) => TextStyle(
  color: BlastoPalette.of(context).ink,
  fontFamily: _serif,
  fontFamilyFallback: _serifFallback,
  fontSize: size,
  fontWeight: FontWeight.w500,
  height: 1.25,
);

/// Bot replies are serif in Warm Light and sans in Focused Dark.
TextStyle replyStyle(BuildContext context) {
  final palette = BlastoPalette.of(context);
  return TextStyle(
    color: palette.soft,
    fontFamily: palette.dark ? null : _serif,
    fontFamilyFallback: palette.dark ? null : _serifFallback,
    fontSize: palette.dark ? 16 : 17.5,
    height: 1.6,
  );
}

/// Local `theme_preference` with optional Bots `/api/profile/theme` sync.
class ThemeController extends ChangeNotifier {
  ThemeController(this.prefs) {
    preference = _read();
    if (prefs.getString(themePreferenceKey) == null &&
        prefs.containsKey('dark')) {
      unawaited(_persist());
    }
  }

  final SharedPreferences prefs;
  Api? _api;
  int _generation = 0;
  late String preference;
  bool synced = false;

  ThemeMode get mode => switch (preference) {
    'light' => ThemeMode.light,
    'dark' => ThemeMode.dark,
    _ => ThemeMode.system,
  };

  String _read() {
    final saved = parseThemePreference(prefs.getString(themePreferenceKey));
    if (saved != null) return saved;
    if (prefs.containsKey('dark')) {
      return prefs.getBool('dark') == true ? 'dark' : 'light';
    }
    return 'system';
  }

  Future<void> _persist() async {
    await prefs.setString(themePreferenceKey, preference);
    await prefs.remove('dark');
  }

  void connect(Api? api) {
    _api = api;
    synced = false;
    if (api != null) unawaited(pull());
    notifyListeners();
  }

  Future<void> pull() async {
    final api = _api;
    if (api == null) return;
    final generation = _generation;
    try {
      final body = await api.call('profile/theme');
      if (api != _api || generation != _generation) return;
      final stored = parseThemePreference(body['theme_preference']);
      synced = body['synced'] == true;
      if (synced && stored != null) {
        preference = stored;
        await _persist();
      }
      notifyListeners();
    } on Exception {
      if (api != _api || generation != _generation) return;
      synced = false;
      notifyListeners();
    }
  }

  Future<void> select(String value) async {
    final next = parseThemePreference(value) ?? 'system';
    preference = next;
    _generation++;
    final generation = _generation;
    await _persist();
    notifyListeners();
    final api = _api;
    if (api == null) {
      synced = false;
      notifyListeners();
      return;
    }
    try {
      final body = await api.call(
        'profile/theme',
        data: {'theme_preference': next},
        update: true,
      );
      if (api != _api || generation != _generation) return;
      final stored = parseThemePreference(body['theme_preference']);
      synced = body['synced'] == true;
      if (stored != null) preference = stored;
      await _persist();
      notifyListeners();
    } on Exception {
      if (api != _api || generation != _generation) return;
      synced = false;
      notifyListeners();
    }
  }
}
