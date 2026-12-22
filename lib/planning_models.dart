part of 'domain.dart';

class SystemContextEntry {
  SystemContextEntry.read(Json j)
    : id = j['id'],
      category = j['category'],
      content = j['content'],
      sourceService = j['source_service'],
      sourceRef = j['source_ref'],
      confidence = j['confidence'],
      pinned = j['pinned'] ?? false,
      active = j['active'] ?? true,
      updatedAt = j['updated_at'],
      version = j['version'];
  final String id, category, content;
  final String? sourceService, sourceRef, updatedAt;
  final num? confidence;
  final int? version;
  final bool pinned, active;
  Json get json => {
    'id': id,
    'category': category,
    'content': content,
    'source_service': ?sourceService,
    'source_ref': ?sourceRef,
    'confidence': ?confidence,
    'pinned': pinned,
    'active': active,
    'updated_at': ?updatedAt,
    'version': ?version,
  };
}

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
  Json get worksheetJson => json
    ..remove('question')
    ..['prompt'] = question;
}

class WorksheetSection {
  WorksheetSection.read(Json j)
    : id = j['id'],
      title = j['title'],
      summary = j['summary'],
      questions = [
        for (final q in j['questions'] ?? []) StructuredQuestion.read(q),
      ];
  final String id, title;
  final String? summary;
  final List<StructuredQuestion> questions;
  Json get json => {
    'id': id,
    'title': title,
    'summary': ?summary,
    'questions': [for (final q in questions) q.worksheetJson],
  };
}

class PlanningWorksheet {
  PlanningWorksheet.read(Json j)
    : id = j['id'],
      title = j['title'],
      summary = j['summary'],
      status = j['status'] ?? 'draft',
      updatedAt = j['updated_at'],
      sections = [
        for (final s in j['sections'] ?? []) WorksheetSection.read(s),
      ],
      answers = Map.of(j['answers'] ?? <String, dynamic>{});
  final String id, title, status;
  final String? summary, updatedAt;
  final List<WorksheetSection> sections;
  final Json answers;
  Iterable<StructuredQuestion> get questions =>
      sections.expand((s) => s.questions);
  Json get json => {
    'id': id,
    'kind': 'worksheet',
    'title': title,
    'summary': ?summary,
    'sections': [for (final s in sections) s.json],
    'status': status,
    'answers': answers,
    'updated_at': ?updatedAt,
  };
}

bool answered(Object? value) => value is List
    ? value.isNotEmpty
    : value != null && value.toString().trim().isNotEmpty;

String exportWorksheetMarkdown(PlanningWorksheet sheet) {
  final out = StringBuffer('# ${sheet.title}\n');
  if (sheet.summary != null) out.writeln('\n${sheet.summary}');
  for (final section in sheet.sections) {
    out.writeln('\n## ${section.title}\n');
    if (section.summary != null) out.writeln(section.summary);
    for (final q in section.questions) {
      final value = sheet.answers[q.id];
      String label(Object? v) =>
          q.options.where((o) => o.value == v).firstOrNull?.label ?? '$v';
      final answer = !answered(value)
          ? 'Unanswered'
          : value is List
          ? value.map(label).join(', ')
          : label(value);
      out.writeln('- **${q.question}** $answer');
      if (q.note != null) out.writeln('  - ${q.note}');
    }
  }
  return out.toString();
}
