import 'l10n/app_localizations.dart';

/// Known technical notes from older Bots servers, keyed like the web `plainNote`.
const _plainNotes = {
  'offline': 'noteOffline',
  'badToken': 'noteAccess',
  'timedOut': 'noteSlow',
  'noReport': 'noteNoReply',
  'maxHops': 'noteHandoffs',
  'noTask': 'noteFailed',
  'http': 'noteFailed',
};

const _legacyNotes = {
  'offline': (
    en: 'Connect Blasto Core in Settings. Enter the Control Plane URL and token.',
    es: 'Conecte Blasto Core en Ajustes. Ingrese la URL del panel de control y el token.',
  ),
  'badToken': (
    en: 'Blasto Core reachable but token invalid.',
    es: 'Se pudo conectar con Blasto Core, pero el token no es válido.',
  ),
  'timedOut': (
    en: 'Blasto Core timed out.',
    es: 'Se agotó el tiempo de espera de Blasto Core.',
  ),
  'noReport': (
    en: 'Blasto Core returned no report.',
    es: 'Blasto Core no devolvió ningún informe.',
  ),
  'maxHops': (
    en: 'Maximum hop limit reached ({{limit}}).',
    es: 'Se alcanzó el límite de saltos ({{limit}}).',
  ),
  'noTask': (
    en: 'Blasto Core returned no task ID',
    es: 'Blasto Core no devolvió ningún ID de tarea',
  ),
  'http': (
    en: 'Blasto Core returned HTTP {{status}}',
    es: 'Blasto Core devolvió el código HTTP {{status}}',
  ),
};

final _rawError = RegExp(
  r'^(Blasto Core (failed|error|cancelled|canceled|expired|timeout|timed_out|needs_human|Invalid job)\b|Blasto runtime failed|[{[<]|\w*Error:)|is not valid JSON|^(fetch failed|Failed to fetch|Load failed|NetworkError|Network connection lost)',
);

final _blockedExit = RegExp(
  r'Blasto Core blocked exit code\b',
  caseSensitive: false,
);

final _authDump = RegExp(
  r'oauth|not logged in|not signed in|sign[\s-]?in|login|unauthorized|unauthenticated|authentication|CODEX_HOME|invalid[_ ]grant|refresh token|api key',
  caseSensitive: false,
);

/// Rewords known technical notes and raw Core/CLI dumps. Other text stays as sent.
String plainErrorNote(String text, AppLocalizations l10n) {
  for (final entry in _plainNotes.entries) {
    final templates = _legacyNotes[entry.key]!;
    for (final template in [templates.en, templates.es]) {
      if (_matchesTemplate(text, template)) return _note(l10n, entry.value);
    }
  }
  if (text.startsWith('Vibe sync failed.')) return l10n.noteVibe;
  if (text.contains('aborted due to timeout')) return l10n.noteSlow;
  if (_isRawDump(text)) {
    return _authDump.hasMatch(text)
        ? l10n.noteProviderSignedOut
        : l10n.noteWorkerFailed;
  }
  return _rawError.hasMatch(text) ? l10n.noteFailed : text;
}

bool _isRawDump(String text) {
  final trimmed = text.trim();
  if (_blockedExit.hasMatch(trimmed)) return true;
  if (trimmed.startsWith('{') || trimmed.startsWith('[')) {
    return _authDump.hasMatch(trimmed) ||
        trimmed.contains('"error"') ||
        trimmed.contains('"message"') ||
        trimmed.contains('OAuth');
  }
  return false;
}

bool _matchesTemplate(String text, String template) {
  final parts = template.split(RegExp(r'\{\{\w+\}\}'));
  if (parts.length == 1) return text == parts.first;
  return text.startsWith(parts.first) && text.endsWith(parts.last);
}

String _note(AppLocalizations l10n, String key) => switch (key) {
  'noteOffline' => l10n.noteOffline,
  'noteAccess' => l10n.noteAccess,
  'noteSlow' => l10n.noteSlow,
  'noteNoReply' => l10n.noteNoReply,
  'noteHandoffs' => l10n.noteHandoffs,
  _ => l10n.noteFailed,
};
