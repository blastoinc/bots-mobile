const supportedLanguages = ['en', 'es'];
const defaultLanguage = 'en';
const intlLocales = {'en': 'en-US', 'es': 'es-ES'};

String? normalizeLanguage(Object? tag) {
  if (tag is! String) return null;
  final primary = tag.trim().split(RegExp('[-_]')).first.toLowerCase();
  return supportedLanguages.contains(primary) ? primary : null;
}

String? languageFromAcceptLanguage(String? header) {
  String? best;
  double weight = 0;
  for (final entry in header?.split(',') ?? <String>[]) {
    final parts = entry.split(';');
    final language = normalizeLanguage(parts.first);
    final quality = parts
        .skip(1)
        .where((p) => RegExp(r'^\s*q\s*=', caseSensitive: false).hasMatch(p))
        .firstOrNull;
    final q = quality == null
        ? 1.0
        : double.tryParse(quality.split('=').last.trim());
    if (language != null && q != null && q > weight && q <= 1) {
      best = language;
      weight = q;
    }
  }
  return best;
}

String deviceLanguage(Iterable<String> tags) =>
    tags.map(normalizeLanguage).nonNulls.firstOrNull ?? defaultLanguage;
