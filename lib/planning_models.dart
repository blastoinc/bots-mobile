part of 'domain.dart';

class QuestionOption {
  QuestionOption.read(Json j)
    : value = j['value'],
      label = j['label'],
      description = j['description'],
      recommended = j['recommended'] ?? false;
  final String value, label;
  final String? description;
  final bool recommended;
  Json get json => {
    'value': value,
    'label': label,
    'description': ?description,
    if (recommended) 'recommended': true,
  };
}

class StructuredQuestion {
  factory StructuredQuestion.read(Object raw) =>
      StructuredQuestion._(raw is String ? {'question': raw} : raw as Json);
  StructuredQuestion._(Json j)
    : id = j['id'],
      question = j['question'] ?? j['prompt'] ?? '',
      inputType = j['input_type'] ?? 'text',
      allowCustom = j['allow_custom'] ?? false,
      options = [for (final o in j['options'] ?? []) QuestionOption.read(o)],
      defaultValue = j['default_value'],
      note = j['note'];
  final String? id, note;
  final String question, inputType;
  final bool allowCustom;
  final List<QuestionOption> options;
  final Object? defaultValue;
  Object? get initial {
    if (defaultValue != null) return defaultValue;
    final choices = [
      for (final o in options)
        if (o.recommended) o.value,
    ];
    return inputType == 'multiselect' ? choices : choices.firstOrNull;
  }

  Json get json => {
    'id': ?id,
    'question': question,
    'input_type': inputType,
    'allow_custom': allowCustom,
    'options': [for (final o in options) o.json],
    'default_value': ?defaultValue,
    'note': ?note,
  };
}

bool answered(Object? value) => value is List
    ? value.isNotEmpty
    : value != null && value.toString().trim().isNotEmpty;
