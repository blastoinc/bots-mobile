// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'domain.dart';
import 'ops_panel.dart';
import 'questions.dart';

Json _template(String title) => {
  'kind': 'worksheet',
  'title': title,
  'summary': 'Choose a scope and decide how to validate the first release.',
  'sections': [
    {
      'id': 'scope',
      'title': 'Scope',
      'questions': [
        {
          'id': 'release',
          'prompt': 'What should we build first?',
          'input_type': 'select',
          'allow_custom': true,
          'options': [
            {'value': 'pilot', 'label': 'Pilot', 'recommended': true},
            {'value': 'full', 'label': 'Full release'},
          ],
        },
      ],
    },
    {
      'id': 'validation',
      'title': 'Validation',
      'questions': [
        {
          'id': 'checks',
          'prompt': 'Which checks should we run?',
          'input_type': 'multiselect',
          'allow_custom': true,
          'options': [
            {'value': 'tests', 'label': 'Automated tests', 'recommended': true},
            {'value': 'review', 'label': 'Peer review'},
          ],
        },
        {
          'id': 'success',
          'prompt': 'How will we measure success?',
          'input_type': 'text',
        },
      ],
    },
  ],
};

class WorksheetClient {
  WorksheetClient(this.api);
  final Api? api;
  final _demo = <String, Json>{
    'preview': {'id': 'preview', ..._template('Release plan')},
  };
  Future<List<PlanningWorksheet>> list() async {
    final rows = api == null
        ? _demo.values
        : (await api!.call('worksheets'))['worksheets'];
    return [for (final row in rows) PlanningWorksheet.read(row)];
  }

  String path(String id) => 'worksheets/${Uri.encodeComponent(id)}';
  Future<PlanningWorksheet> get(String id) async {
    final data = api == null ? _demo[id]! : await api!.call(path(id));
    return PlanningWorksheet.read(data['worksheet'] ?? data);
  }

  Future<PlanningWorksheet> create(String title) async {
    final body = _template(title);
    if (api == null) {
      final id = DateTime.now().microsecondsSinceEpoch.toString();
      _demo[id] = {'id': id, ...body};
      return get(id);
    }
    final data = await api!.call('worksheets', data: body);
    final Json row = data['worksheet'] ?? data;
    return PlanningWorksheet.read({...body, ...row});
  }

  Future<void> submit(PlanningWorksheet sheet, Json notes) async {
    if (api == null) {
      _demo[sheet.id] = {...sheet.json, 'status': 'submitted'};
    } else {
      await api!.call(
        '${path(sheet.id)}/submit',
        data: {'answers': sheet.answers, if (notes.isNotEmpty) 'notes': notes},
      );
    }
  }
}

class WorksheetsPanel extends StatefulWidget {
  const WorksheetsPanel(this.client, {super.key, this.id});
  final WorksheetClient client;
  final String? id;
  @override
  State<WorksheetsPanel> createState() => _WorksheetsPanelState();
}

class _WorksheetsPanelState extends State<WorksheetsPanel> {
  List<PlanningWorksheet> sheets = [];
  PlanningWorksheet? current;
  bool busy = false, failed = false;
  @override
  void initState() {
    super.initState();
    load(id: widget.id);
  }

  Future<void> load({String? id, String? title}) async {
    setState(() {
      busy = true;
      failed = false;
    });
    try {
      if (title != null) {
        current = await widget.client.create(title);
      } else if (id != null) {
        current = await widget.client.get(id);
      } else {
        current = null;
        sheets = await widget.client.list();
      }
    } catch (_) {
      failed = true;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create() async {
    var title = '';
    final result = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('New release plan'),
        content: TextField(
          autofocus: true,
          decoration: const InputDecoration(labelText: 'Worksheet title'),
          onChanged: (v) => title = v.trim(),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (title.isNotEmpty) Navigator.pop(context, title);
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
    if (result != null && mounted) load(title: result);
  }

  @override
  Widget build(BuildContext context) {
    if (current != null) {
      return WorksheetPanel(
        current!,
        widget.client,
        onBack: widget.id == null ? () => load() : null,
      );
    }
    return OpsPanel(
      'Planning worksheets',
      busy ? null : () => load(id: widget.id),
      [
        if (busy) const LinearProgressIndicator(),
        if (failed) const Text('Could not load worksheets. Try refreshing.'),
        if (widget.id == null) ...[
          FilledButton(
            onPressed: busy ? null : create,
            child: const Text('New release plan'),
          ),
          for (final s in sheets)
            ListTile(
              title: Text(s.title),
              subtitle: Text(s.status),
              onTap: busy ? null : () => load(id: s.id),
            ),
        ],
      ],
    );
  }
}

class WorksheetPanel extends StatefulWidget {
  const WorksheetPanel(this.sheet, this.client, {super.key, this.onBack});
  final PlanningWorksheet sheet;
  final WorksheetClient client;
  final VoidCallback? onBack;
  @override
  State<WorksheetPanel> createState() => _WorksheetPanelState();
}

class _WorksheetPanelState extends State<WorksheetPanel> {
  PlanningWorksheet get sheet => widget.sheet;
  late final keys = {for (final s in sheet.sections) s.id: GlobalKey()};
  late final answers = {
    for (final q in sheet.questions)
      q.id!: sheet.answers.containsKey(q.id)
          ? sheet.answers[q.id]
          : sent
          ? null
          : q.initial,
  };
  final notes = <String, dynamic>{};
  bool busy = false;
  late bool sent = sheet.status == 'submitted' || sheet.status == 'applied';
  PlanningWorksheet snapshot() => PlanningWorksheet.read({
    ...sheet.json,
    'answers': answers,
    'sections': [
      for (final s in sheet.sections)
        {
          ...s.json,
          'questions': [
            for (final q in s.questions)
              {
                ...q.worksheetJson,
                if (notes.containsKey(q.id))
                  'note': [?q.note, notes[q.id]].join(' — '),
              },
          ],
        },
    ],
  });
  void notice(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  Future<void> submit() async {
    FocusScope.of(context).unfocus();
    setState(() => busy = true);
    try {
      await widget.client.submit(snapshot(), notes);
      sent = true;
      notice(
        widget.client.api == null
            ? 'Submitted in local preview'
            : 'Decisions submitted',
      );
    } catch (_) {
      notice('Could not submit decisions. Try again.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> copy() async {
    try {
      await Clipboard.setData(
        ClipboardData(text: exportWorksheetMarkdown(snapshot())),
      );
      notice('Markdown copied');
    } catch (_) {
      notice('Could not copy Markdown');
    }
  }

  @override
  Widget build(BuildContext context) {
    final total = sheet.questions.length;
    final count = answers.values.where(answered).length;
    return Scaffold(
      appBar: AppBar(
        leading: widget.onBack == null
            ? const CloseButton()
            : BackButton(onPressed: widget.onBack),
        title: Text(sheet.title),
        actions: [
          IconButton(
            tooltip: 'Copy Markdown',
            icon: const Icon(Icons.copy),
            onPressed: copy,
          ),
        ],
      ),
      bottomNavigationBar: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: FilledButton(
            onPressed: sent || busy || count == 0 ? null : submit,
            child: Text(sent ? 'Submitted' : 'Submit & Apply Decisions'),
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            if (widget.client.api == null) const Text('Local preview'),
            Text('$count of $total answered'),
            LinearProgressIndicator(value: total == 0 ? 0 : count / total),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: Row(
                children: [
                  for (final s in sheet.sections)
                    TextButton(
                      onPressed: () => Scrollable.ensureVisible(
                        keys[s.id]!.currentContext!,
                        duration: const Duration(milliseconds: 250),
                      ),
                      child: Text(s.title),
                    ),
                ],
              ),
            ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(16),
                child: AbsorbPointer(
                  absorbing: sent || busy,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (sheet.summary != null) Text(sheet.summary!),
                      for (final s in sheet.sections) ...[
                        Text(
                          s.title,
                          key: keys[s.id],
                          style: Theme.of(context).textTheme.headlineSmall,
                        ),
                        if (s.summary != null) Text(s.summary!),
                        for (final q in s.questions)
                          Card(
                            child: Padding(
                              padding: const EdgeInsets.all(12),
                              child: Column(
                                children: [
                                  QuestionField(
                                    q,
                                    answers[q.id],
                                    (v) => setState(() => answers[q.id!] = v),
                                  ),
                                  if (!sent)
                                    TextFormField(
                                      decoration: const InputDecoration(
                                        labelText: 'Optional notes',
                                      ),
                                      maxLines: null,
                                      onChanged: (v) {
                                        if (v.trim().isEmpty) {
                                          notes.remove(q.id);
                                        } else {
                                          notes[q.id!] = v.trim();
                                        }
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
