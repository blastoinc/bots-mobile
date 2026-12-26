import 'package:intl/date_symbol_data_local.dart';
import 'package:intl/intl.dart';

import 'languages.dart';

Future<void> initializeDateFormats() => initializeDateFormatting();

String _locale(String language) => Intl.canonicalizedLocale(
  intlLocales[normalizeLanguage(language) ?? defaultLanguage]!,
);

String formatDate(DateTime value, String language) =>
    DateFormat.yMd(_locale(language)).format(value);

String formatTime(DateTime value, String language) =>
    DateFormat.jm(_locale(language)).format(value);

String formatDateTime(DateTime value, String language) =>
    DateFormat.yMMMd(_locale(language)).add_jm().format(value);

String formatWeekday(int weekday, String language) {
  final day = weekday < 1 || weekday > 7 ? 1 : weekday;
  return DateFormat.EEEE(
    _locale(language),
  ).format(DateTime.utc(2026, 1, 4 + day));
}

String? formatTimestamp(Object? value, String language) {
  if (value is! String) return null;
  if (RegExp(r'^([01]\d|2[0-3]):[0-5]\d$').hasMatch(value)) {
    return formatTime(DateTime.parse('2000-01-01T$value:00Z'), language);
  }
  if (RegExp(r'^\d{4}-\d\d-\d\d$').hasMatch(value)) {
    return formatDate(DateTime.parse('${value}T12:00:00Z'), language);
  }
  final instant = DateTime.tryParse(value);
  return instant == null ? null : formatDateTime(instant.toLocal(), language);
}
