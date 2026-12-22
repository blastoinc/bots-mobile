import 'core/i18n/languages.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';

class HelpArticle {
  const HelpArticle(this.id, this.title, this.category, this.summary, this.body,
      this.keywords);

  final String id, title, category, summary, body, keywords;

  String get index => fold('$title $category $summary $body $keywords');
}

List<HelpArticle> frozenDocs(AppLocalizations l) => [
  HelpArticle(
    'getting-started',
    l.helpStartTitle,
    l.helpStartCategory,
    l.helpStartSummary,
    l.helpStartBody,
    l.helpStartKeywords,
  ),
  HelpArticle(
    'core-ai',
    l.helpCoreTitle,
    l.helpCoreCategory,
    l.helpCoreSummary,
    l.helpCoreBody,
    l.helpCoreKeywords,
  ),
  HelpArticle(
    'shared-spaces',
    l.helpSpacesTitle,
    l.helpSpacesCategory,
    l.helpSpacesSummary,
    l.helpSpacesBody,
    l.helpSpacesKeywords,
  ),
  HelpArticle(
    'browser-control',
    l.helpControlTitle,
    l.helpControlCategory,
    l.helpControlSummary,
    l.helpControlBody,
    l.helpControlKeywords,
  ),
  HelpArticle(
    'mobile-desktop',
    l.helpAppsTitle,
    l.helpAppsCategory,
    l.helpAppsSummary,
    l.helpAppsBody,
    l.helpAppsKeywords,
  ),
  HelpArticle(
    'troubleshooting',
    l.helpSupportTitle,
    l.helpSupportCategory,
    l.helpSupportSummary,
    l.helpSupportBody,
    l.helpSupportKeywords,
  ),
];

String fold(String text) => text.toLowerCase()
    .replaceAll('á', 'a')
    .replaceAll('é', 'e')
    .replaceAll('í', 'i')
    .replaceAll('ó', 'o')
    .replaceAll(RegExp('[úü]'), 'u')
    .replaceAll('ñ', 'n');

typedef HelpCitation = ({String id, String title, String category});

class HelpMessage {
  HelpMessage(String text, {
    this.user = false,
    this.citations = const [],
    this.aiConfigured = false,
    this.provider,
    this.model,
  }) : content = String.fromCharCodes(text.trim().runes.take(4000));

  final String content;
  final bool user, aiConfigured;
  final List<HelpCitation> citations;
  final String? provider, model;

  Json toJson() => {'role': user ? 'user' : 'assistant', 'content': content};
}

String? _text(Object? value) =>
    value is String && value.trim().isNotEmpty ? value.trim() : null;

class HelpClient {
  HelpClient(this.api, AppLocalizations strings)
      : language = normalizeLanguage(strings.localeName) ?? defaultLanguage,
        frozen = frozenDocs(strings);

  final Api? api;
  final String language;
  final List<HelpArticle> frozen;

  Future<List<HelpArticle>> docs() async {
    if (api == null) return frozen;
    try {
      final data = await api!.call('help/docs?lang=$language');
      if (data['app_version'] != apiVersion ||
          (data['language'] ?? language) != language ||
          data['ok'] == false) {
        return frozen;
      }
      final articles = <String, HelpArticle>{};
      for (final row in (data['articles'] as List).whereType<Json>()) {
        final id = _text(row['id']);
        final body = _text(row['body']);
        final title = _text(row['title']);
        if (id == null || body == null || title == null) continue;
        final local = frozen.where((a) => a.id == id).firstOrNull;
        if (local == null) continue;
        articles[id] = HelpArticle(
          id,
          title,
          _text(row['category']) ?? local.category,
          _text(row['summary']) ?? local.summary,
          body,
          row['keywords'] is List
              ? (row['keywords'] as List).whereType<String>().join(' ')
              : local.keywords,
        );
      }
      return [for (final a in frozen) articles[a.id] ?? a];
    } catch (_) {
      return frozen;
    }
  }

  Future<HelpMessage> ask(List<HelpMessage> history) async {
    final question = history.last.content;
    if (api != null) {
      try {
        final data = await api!.call('help/ask', data: {
          'messages': history.skip(history.length > 24 ? history.length - 24 : 0)
              .map((m) => m.toJson()).toList(),
          'language': language,
          'platform': 'mobile',
          'page': 'help/assistant',
        });
        final answer = _text(data['answer']);
        if (answer != null && data['ok'] != false &&
            (data['language'] ?? language) == language) {
          final citations = <HelpCitation>[];
          if (data['citations'] case final List rows) {
            for (final row in rows.whereType<Json>()) {
              final doc = frozen.where((a) => a.id == row['id']).firstOrNull;
              if (doc == null) continue;
              citations.add((
                id: doc.id,
                title: _text(row['title']) ?? doc.title,
                category: _text(row['category']) ?? doc.category,
              ));
            }
          }
          return HelpMessage(
            answer,
            citations: citations,
            aiConfigured: data['ai_configured'] == true,
            provider: _text(data['provider']),
            model: _text(data['model']),
          );
        }
      } catch (_) {
        // Older deployments and disconnected devices use the same snapshot.
      }
    }
    return excerpts(question);
  }

  HelpMessage excerpts(String question) {
    const ignored = {
      'how', 'can', 'the', 'and', 'for', 'what', 'with', 'where', 'blasto',
      'como', 'que', 'los', 'las', 'una', 'con', 'para', 'puedo', 'donde',
    };
    final terms = fold(question).split(RegExp('[^a-z0-9]+'))
        .where((word) => (word.length >= 3 || word == 'ai' || word == 'ia') &&
            !ignored.contains(word)).toSet();
    int score(String text) {
      final words = fold(text).split(RegExp('[^a-z0-9]+')).toSet();
      return terms.intersection(words).length;
    }

    final scores = {
      for (final a in frozen)
        a: 3 * score(a.title) + 2 * score(a.keywords) + score(a.index),
    };
    final hits = frozen.where((a) => scores[a]! > 0).toList()
      ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    final best = (hits.isEmpty ? frozen : hits).take(2);
    String passage(HelpArticle a) => a.body.split('\n\n')
        .reduce((a, b) => score(b) > score(a) ? b : a);
    return HelpMessage(
      best.map(passage).join('\n\n'),
      citations: [
        for (final a in best) (id: a.id, title: a.title, category: a.category),
      ],
    );
  }
}
