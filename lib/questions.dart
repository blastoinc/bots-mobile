// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'localization.dart';

class QuestionField extends StatefulWidget {
  const QuestionField(this.question, this.value, this.onChanged, {super.key});
  final StructuredQuestion question;
  final Object? value;
  final ValueChanged<Object?> onChanged;
  @override
  State<QuestionField> createState() => _QuestionFieldState();
}

class _QuestionFieldState extends State<QuestionField> {
  final custom = TextEditingController();
  StructuredQuestion get q => widget.question;
  List<String> get values {
    final v = widget.value;
    return v is List
        ? v.cast<String>()
        : v == null
        ? []
        : [v.toString()];
  }

  bool known(String v) => q.options.any((o) => o.value == v);
  @override
  void initState() {
    super.initState();
    custom.text = values.where((v) => !known(v)).join(', ');
  }

  @override
  void dispose() {
    custom.dispose();
    super.dispose();
  }

  String label(QuestionOption o) => o.recommended
      ? context.l10n.recommendedOption(context.l10n.sample(o.label))
      : context.l10n.sample(o.label);
  @override
  Widget build(BuildContext context) {
    final multi = q.inputType == 'multiselect';
    final choice = (multi || q.inputType == 'select') && q.options.isNotEmpty;
    final selected = values.where(known).firstOrNull;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.l10n.sample(q.question),
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (q.note != null) Text(q.note!),
        if (choice && multi)
          for (final o in q.options)
            CheckboxListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(label(o)),
              subtitle: o.description == null ? null : Text(o.description!),
              value: values.contains(o.value),
              onChanged: (checked) {
                final next = values.toList();
                if (checked == true) {
                  next.add(o.value);
                } else {
                  next.remove(o.value);
                }
                widget.onChanged(next);
              },
            )
        else if (choice)
          DropdownButton<String>(
            isExpanded: true,
            value: selected,
            hint: Text(context.l10n.chooseOption),
            itemHeight: null,
            selectedItemBuilder: (_) => [
              for (final o in q.options)
                Align(
                  alignment: Alignment.centerLeft,
                  child: Text(label(o), overflow: TextOverflow.ellipsis),
                ),
            ],
            items: [
              for (final o in q.options)
                DropdownMenuItem(
                  value: o.value,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Text([label(o), ?o.description].join('\n')),
                  ),
                ),
            ],
            onChanged: (v) {
              custom.clear();
              widget.onChanged(v);
            },
          ),
        if (!choice || q.allowCustom)
          TextField(
            controller: custom,
            decoration: InputDecoration(
              labelText: choice
                  ? context.l10n.customAnswer
                  : context.l10n.answer,
            ),
            maxLines: null,
            onChanged: (text) {
              final v = text.trim();
              widget.onChanged(
                choice && multi
                    ? [...values.where(known), if (v.isNotEmpty) v]
                    : v,
              );
            },
          ),
      ],
    );
  }
}

class QuestionCard extends StatefulWidget {
  const QuestionCard(this.question, this.submit, {super.key});
  final StructuredQuestion question;
  final Future<bool> Function(String) submit;
  @override
  State<QuestionCard> createState() => _QuestionCardState();
}

class _QuestionCardState extends State<QuestionCard> {
  late Object? value = widget.question.initial;
  bool sent = false;

  /// The answer counts as sent at once, until it turns out that it was not.
  Future<void> submit() async {
    setState(() => sent = true);
    final v = value;
    final ok = await widget.submit(v is List ? v.join(', ') : '$v');
    if (mounted && !ok) setState(() => sent = false);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      QuestionField(widget.question, value, (v) => setState(() => value = v)),
      // A second tap must not reach the message behind, which opens its replies.
      GestureDetector(
        onTap: () {},
        excludeFromSemantics: true,
        child: FilledButton(
          onPressed: sent || !answered(value) ? null : submit,
          child: Text(sent ? context.l10n.submitted : context.l10n.submit),
        ),
      ),
    ],
  );
}
