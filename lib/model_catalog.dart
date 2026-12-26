part of 'domain.dart';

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
}

const voices = [
  Model('Grok Voice', 'Grok', 'Realtime'),
  Model('GPT-4o Realtime', 'OpenAI', 'Realtime'),
];
