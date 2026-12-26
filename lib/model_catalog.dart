part of 'domain.dart';

/// A chat or voice model.
class Model {
  const Model(this.id);

  static const auto = Model('auto');

  final String id;
}

const voices = [Model('Grok Voice'), Model('GPT-4o Realtime')];
