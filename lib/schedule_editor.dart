// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'core/i18n/date_time_format.dart';
import 'domain.dart';
import 'localization.dart';
import 'schedules.dart';

class ScheduleEditor extends StatefulWidget {
  const ScheduleEditor(
    this.client,
    this.chats,
    this.schedule,
    this.deviceZone, {
    super.key,
  });

  final ScheduleClient client;
  final List<Chat> chats;
  final Schedule? schedule;
  final String deviceZone;

  @override
  State<ScheduleEditor> createState() => _ScheduleEditorState();
}

class _ScheduleEditorState extends State<ScheduleEditor> {
  final form = GlobalKey<FormState>();
  Schedule? get old => widget.schedule;
  ScheduleTrigger? get original => old?.trigger;
  late final bots = widget.chats.where((c) => !c.group).toList();
  late String bot = old?.botId ?? bots.first.id;
  late String destination = old == null ? bot : old!.conversationId ?? '';
  late String name = old?.name ?? '';
  late String prompt = old?.prompt ?? '';
  late String taskKind = old?.task['kind'] ?? 'research';
  late String kind = original?.kind == 'weekly' ? 'weekly' : 'daily';
  late String time = original?.kind == 'daily' || original?.kind == 'weekly'
      ? original!.time
      : '09:00';
  late int weekday = original?.kind == 'weekly' ? original!.weekday : 1;
  bool saving = false;
  String? error;

  // Sending an unchanged trigger would reset the next deadline in Core.
  Json? triggerChange() {
    final sameKind = original?.kind == kind;
    if (sameKind &&
        time == original!.time &&
        widget.deviceZone == original!.timezone &&
        (kind != 'weekly' || weekday == original!.weekday)) {
      return null;
    }
    return {
      'kind': kind,
      'time': time,
      'timezone': widget.deviceZone,
      if (kind == 'weekly') 'weekday': weekday,
    };
  }

  Future<void> save() async {
    if (saving || !form.currentState!.validate()) return;
    final schedule = old;
    final data = <String, dynamic>{
      if (name.isNotEmpty && name != schedule?.name) 'name': name,
      if (prompt != schedule?.prompt ||
          taskKind != (schedule?.task['kind'] ?? 'research'))
        'task': {'prompt': prompt, 'kind': taskKind},
      if (destination != (schedule?.conversationId ?? ''))
        'conversation_id': destination.isEmpty ? null : destination,
      'trigger': ?triggerChange(),
    };
    if (data.isEmpty) {
      Navigator.pop(context);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final saved = schedule == null
          ? await widget.client.create(bot, data)
          : await widget.client.modify(schedule, data);
      if (mounted) Navigator.pop(context, saved);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        saving = false;
        error = e is ApiException && e.statusCode == 400
            ? context.l10n.checkFields
            : context.l10n.resultError;
      });
    }
  }

  Future<void> pickTime() async {
    final parts = time.split(':');
    final selected = await showTimePicker(
      context: context,
      initialTime: TimeOfDay(
        hour: int.tryParse(parts.first) ?? 9,
        minute: int.tryParse(parts.last) ?? 0,
      ),
    );
    if (selected == null || !mounted) return;
    String two(int n) => n.toString().padLeft(2, '0');
    setState(() => time = '${two(selected.hour)}:${two(selected.minute)}');
  }

  Widget choice(
    String label,
    String current,
    Map<String, String> options,
    ValueChanged<String>? select,
  ) => DropdownButtonFormField<String>(
    key: ValueKey(label),
    decoration: InputDecoration(labelText: label),
    initialValue: current,
    isExpanded: true,
    items: [
      if (!options.containsKey(current))
        DropdownMenuItem(value: current, child: Text(context.l10n.unknown)),
      for (final item in options.entries)
        DropdownMenuItem(
          value: item.key,
          child: Text(item.value, overflow: TextOverflow.ellipsis),
        ),
    ],
    onChanged: select == null ? null : (value) => setState(() => select(value!)),
  );

  String? requiredValue(String? value) =>
      value == null || value.trim().isEmpty ? context.l10n.requiredField : null;

  Widget field(
    String label,
    String value,
    ValueChanged<String> change, {
    int lines = 1,
    bool optional = false,
    FormFieldValidator<String>? validate,
  }) => TextFormField(
    key: ValueKey(label),
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    onChanged: (text) => change(text.trim()),
    maxLines: lines,
    validator: validate ?? (optional ? null : requiredValue),
  );

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final botNames = {for (final b in bots) b.id: b.name};
    botNames.putIfAbsent(bot, () => bot);
    final destinations = {
      bot: strings.directChat,
      for (final c in widget.chats)
        if (c.members?.contains(bot) == true) c.id: c.name,
      '': strings.noDelivery,
    };
    if (old?.conversationId case final id?) {
      destinations.putIfAbsent(id, () => strings.originalThread);
    }
    return PopScope(
      canPop: !saving,
      child: AlertDialog(
        title: Text(old == null ? strings.newSchedule : strings.editSchedule),
        scrollable: true,
        content: SizedBox(
          width: 440,
          child: AbsorbPointer(
            absorbing: saving,
            child: Form(
              key: form,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                spacing: 12,
                children: [
                  choice(
                    strings.bot,
                    bot,
                    botNames,
                    old == null ? (id) => destination = bot = id : null,
                  ),
                  field(
                    strings.nameLabel,
                    name,
                    (v) => name = v,
                    optional: old == null,
                  ),
                  field(
                    strings.schedulePrompt,
                    prompt,
                    (v) => prompt = v,
                    lines: 3,
                  ),
                  choice(strings.taskType, taskKind, {
                    'research': strings.taskResearch,
                    'code': strings.taskCode,
                    'plan': strings.taskPlan,
                  }, (v) => taskKind = v),
                  choice(
                    strings.deliverTo,
                    destination,
                    destinations,
                    (v) => destination = v,
                  ),
                  choice(strings.scheduleTrigger, kind, {
                    'daily': strings.scheduleDaily,
                    'weekly': strings.scheduleWeekly,
                  }, (v) => kind = v),
                  if (kind == 'weekly')
                    choice(
                      strings.scheduleDay,
                      '$weekday',
                      {
                        for (var day = 1; day <= 7; day++)
                          '$day': formatWeekday(day, strings.localeName),
                      },
                      (v) => weekday = int.parse(v),
                    ),
                  ListTile(
                    title: Text(strings.scheduleTime),
                    trailing: Text(
                      formatTimestamp(time, strings.localeName) ??
                          strings.unknown,
                    ),
                    onTap: pickTime,
                  ),
                  if (saving) const LinearProgressIndicator(),
                  if (error != null)
                    Text(
                      error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: saving ? null : () => Navigator.pop(context),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: saving ? null : save,
            child: Text(strings.save),
          ),
        ],
      ),
    );
  }
}
