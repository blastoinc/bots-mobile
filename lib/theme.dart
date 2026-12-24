import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

const themePreferenceKey = 'theme_preference';
const themePreferences = ['system', 'light', 'dark'];

const radiusButton = 11.0;
const radiusInput = 10.0;
const radiusCard = 16.0;
const radiusSheet = 20.0;
const radiusPill = 999.0;
const touchTarget = 44.0;

/// 06 Iridescent Horizon and 03 Dusk Atelier tokens from blastoinc/branding.
class BlastoPalette {
  const BlastoPalette._({
    required this.dark,
    required this.canvas,
    required this.sunken,
    required this.surface,
    required this.raised,
    required this.alt,
    required this.ink,
    required this.muted,
    required this.line,
    required this.lineStrong,
    required this.accent,
    required this.accentPressed,
    required this.accentSoft,
    required this.onAccent,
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
      muted,
      line,
      lineStrong;
  final Color accent, accentPressed, accentSoft, onAccent;
  final Color success, successBg, successText;
  final Color warning, warningBg, warningText;
  final Color danger, dangerBg, dangerText;
  final Color info, infoBg, infoText;
  final Color queued, queuedBg, queuedText;

  static const light = BlastoPalette._(
    dark: false,
    canvas: Color(0xFFF8F7FC),
    sunken: Color(0xFFF0EEF9),
    surface: Color(0xFFFFFFFF),
    raised: Color(0xFFFFFFFF),
    alt: Color(0xFFF6F5FC),
    ink: Color(0xFF161529),
    muted: Color(0xFF5B587A),
    line: Color(0xFFE3E0F2),
    lineStrong: Color(0xFFCDC8E8),
    accent: Color(0xFF7C3AED),
    accentPressed: Color(0xFF6C23EB),
    accentSoft: Color(0xFFF3ECFF),
    onAccent: Color(0xFFFFFFFF),
    success: Color(0xFF0D9488),
    successBg: Color(0xFFE6FAF8),
    successText: Color(0xFF0B7D72),
    warning: Color(0xFFEA580C),
    warningBg: Color(0xFFFFF1E8),
    warningText: Color(0xFFBE480A),
    danger: Color(0xFFE11D48),
    dangerBg: Color(0xFFFFEBEF),
    dangerText: Color(0xFFD11B43),
    info: Color(0xFF38BDF8),
    infoBg: Color(0xFFEBF9FF),
    infoText: Color(0xFF0676A8),
    queued: Color(0xFF8B5CF6),
    queuedBg: Color(0xFFF3EDFF),
    queuedText: Color(0xFF7A44F5),
  );

  static const night = BlastoPalette._(
    dark: true,
    canvas: Color(0xFF141318),
    sunken: Color(0xFF1B1A22),
    surface: Color(0xFF1E1D24),
    raised: Color(0xFF262530),
    alt: Color(0xFF262530),
    ink: Color(0xFFF6F5FA),
    muted: Color(0xFFA4A1B5),
    line: Color(0xFF2E2C3A),
    lineStrong: Color(0xFF3F3C50),
    accent: Color(0xFFFF785A),
    accentPressed: Color(0xFFFF896E),
    accentSoft: Color.fromRGBO(255, 120, 90, 0.16),
    onAccent: Color(0xFF141318),
    success: Color(0xFF34D399),
    successBg: Color.fromRGBO(52, 211, 153, 0.15),
    successText: Color(0xFF34D399),
    warning: Color(0xFFFBBF24),
    warningBg: Color.fromRGBO(251, 191, 36, 0.15),
    warningText: Color(0xFFFBBF24),
    danger: Color(0xFFFB7185),
    dangerBg: Color.fromRGBO(251, 113, 133, 0.16),
    dangerText: Color(0xFFFB7185),
    info: Color(0xFF60A5FA),
    infoBg: Color.fromRGBO(96, 165, 250, 0.16),
    infoText: Color(0xFF60A5FA),
    queued: Color(0xFFC084FC),
    queuedBg: Color.fromRGBO(192, 132, 252, 0.16),
    queuedText: Color(0xFFC084FC),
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
    onPrimaryContainer: dark ? p.ink : p.accent,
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
    colorScheme: colors,
    scaffoldBackgroundColor: p.canvas,
    canvasColor: p.canvas,
    cardColor: p.surface,
    dividerColor: p.line,
    disabledColor: p.muted.withValues(alpha: .55),
    appBarTheme: AppBarTheme(
      backgroundColor: p.surface,
      foregroundColor: p.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      surfaceTintColor: Colors.transparent,
    ),
    drawerTheme: DrawerThemeData(backgroundColor: p.surface),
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
            backgroundColor: p.accent,
            foregroundColor: p.onAccent,
            disabledBackgroundColor: p.accent.withValues(alpha: .4),
            minimumSize: const Size(touchTarget, touchTarget),
            shape: buttonShape,
          ).copyWith(
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.disabled)) {
                return p.accent.withValues(alpha: .4);
              }
              if (states.contains(WidgetState.pressed)) return p.accentPressed;
              return p.accent;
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
        foregroundColor: p.accent,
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
      backgroundColor: p.raised,
      contentTextStyle: TextStyle(color: p.ink),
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
