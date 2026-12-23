part of 'domain.dart';

String _name(Object? value) => value is String ? value.trim() : '';

/// Bots treats a missing, empty or "auto" name as no choice.
String _pin(Object? value) => switch (_name(value)) {
  'auto' => '',
  final name => name,
};

/// A chat or voice model. Several providers can serve the same [id].
class Model {
  const Model(
    this.id,
    this.family,
    this.speed, {
    String? name,
    this.provider,
    this.usable = true,
  }) : name = name ?? id;

  static const auto = Model('auto', '', '');

  final String id, name, family, speed;
  final String? provider;

  /// False only when Core reports the model as disconnected or not allowed.
  final bool usable;

  static Model? read(Object? j) {
    if (j is! Json) return null;
    final id = _name(j['model']);
    if (id.isEmpty) return null;
    final name = _name(j['name']), provider = _pin(j['provider']);
    return Model(
      id,
      _name(j['family']),
      _name(j['speed']),
      name: name.isEmpty ? null : name,
      provider: provider.isEmpty ? null : provider,
      usable: j['connected'] != false && j['allowed'] != false,
    );
  }

  @override
  bool operator ==(Object other) =>
      other is Model && other.id == id && other.provider == provider;
  @override
  int get hashCode => Object.hash(id, provider);
}

const voices = [
  Model('Grok Voice', 'Grok', 'Realtime'),
  Model('GPT-4o Realtime', 'OpenAI', 'Realtime'),
];

// The suggestions Bots shows when Core reports no catalog.
const _suggestions = [
  Model('claude-opus-5-6', 'Claude', 'deep'),
  Model('claude-sonnet-5-6', 'Claude', 'standard'),
  Model('claude-haiku-5-5', 'Claude', 'fast'),
  Model('gpt-5', 'GPT', 'standard'),
  Model('gpt-5-mini', 'GPT', 'fast'),
  Model('gpt-5-codex', 'GPT', 'deep'),
  Model('grok-4', 'Grok', 'standard'),
  Model('grok-code-fast-1', 'Grok', 'fast'),
  Model('gemini-2.5-pro', 'Gemini', 'deep'),
  Model('gemini-2.5-flash', 'Gemini', 'fast'),
];

/// The models and providers in `GET /api/state`. Auto is always available, so
/// [models] leaves it out. The defaults serve Preview.
class ModelCatalog {
  const ModelCatalog({
    this.models = _suggestions,
    this.providers = const {},
    this.smartRouting = true,
  });

  final List<Model> models;
  final Set<String> providers;
  final bool smartRouting;

  factory ModelCatalog.read(Json state) {
    List<Model> parse(Object? rows) => [
      if (rows is List)
        for (final row in rows) ?Model.read(row),
    ];
    final live = parse(state['core_models']), listed = parse(state['models']);
    final served = {
      for (final m in live)
        if (m.usable) m.id,
    };
    // `models` has one entry per name. Prefer the entries for each provider.
    final models = listed.isEmpty && live.isEmpty
        ? _suggestions
        : {
            ...listed.where((m) => !served.contains(m.id)),
            ...live,
          }.where((m) => m.id != Model.auto.id).toList();
    final rows = state['providers'];
    return ModelCatalog(
      models: models,
      providers: {
        if (rows is List)
          for (final row in rows)
            if (row is Json &&
                row['connected'] != false &&
                _pin(row['provider']).isNotEmpty)
              _pin(row['provider']),
        for (final m in models)
          if (m.usable) ?m.provider,
      },
      smartRouting: switch (state['capabilities']) {
        {'smart_routing': true} => true,
        _ => false,
      },
    );
  }

  /// Usable models, limited to [provider] unless it is empty. A model without
  /// a known provider fits any of them.
  Iterable<Model> choices([String provider = '']) => models.where(
    (m) =>
        m.usable &&
        (provider.isEmpty || m.provider == null || m.provider == provider),
  );

  /// The model a bot pins, even if Core no longer reports it.
  Model? pinned(BotRouting? routing) {
    if (routing == null || routing.model.isEmpty) return null;
    final BotRouting(:model, :provider) = routing;
    return choices(provider).where((m) => m.id == model).firstOrNull ??
        Model(model, '', '', provider: provider.isEmpty ? null : provider);
  }
}

/// A bot's saved routing. Empty names and a null [smartRouting] keep the
/// server defaults.
class BotRouting {
  const BotRouting({
    this.difficulty = 'auto',
    this.provider = '',
    this.model = '',
    this.smartRouting,
  });

  static const difficulties = ['auto', 'low', 'medium', 'high'];

  final String difficulty, provider, model;
  final bool? smartRouting;

  static BotRouting? read(Object? j) {
    if (j is! Json) return null;
    final difficulty = _name(j['difficulty']);
    final smart = j['smart_routing'];
    return BotRouting(
      difficulty: difficulties.contains(difficulty) ? difficulty : 'auto',
      provider: _pin(j['provider']),
      model: _pin(j['model']),
      smartRouting: smart is bool ? smart : null,
    );
  }

  BotRouting copyWith({
    String? difficulty,
    String? provider,
    String? model,
    bool? smartRouting,
  }) => BotRouting(
    difficulty: difficulty ?? this.difficulty,
    provider: provider ?? this.provider,
    model: model ?? this.model,
    smartRouting: smartRouting ?? this.smartRouting,
  );

  // Bots merges routing, so empty names are sent to clear saved ones.
  Json get json => {
    'difficulty': difficulty,
    'provider': provider,
    'model': model,
    'smart_routing': ?smartRouting,
  };
}
