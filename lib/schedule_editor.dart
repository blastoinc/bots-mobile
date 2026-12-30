import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'core/i18n/date_time_format.dart';
import 'domain.dart';
import 'localization.dart';
import 'schedules.dart';

class ScheduleEditor extends StatefulWidget {
  const ScheduleEditor(
    this.client,
    this.bot,
    this.chats,
    this.schedule,
    this.deviceZone, {
    super.key,
  });

  final ScheduleClient client;
  final Chat bot;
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
  String get bot => widget.bot.id;
  late String destination = old == null ? bot : old!.conversationId ?? '';
  late String name = old?.name ?? '';
  late String prompt = old?.prompt ?? '';
  late String taskKind = old?.task['kind'] ?? 'research';
  late String kind = switch (original?.kind) {
    final kind? when kinds.contains(kind) => kind,
    _ => 'daily',
  };
  late String time = original?.time.isNotEmpty == true
      ? original!.time
      : '09:00';
  late final Set<int> weekdays = original?.kind == 'weekly'
      ? {...original!.weekdays}
      : {DateTime.monday};
  late int day = original?.day ?? 1;
  late int unit = (original?.everyMinutes ?? 30) % 60 == 0 ? 60 : 1;
  late String every = '${(original?.everyMinutes ?? 30) ~/ unit}';
  late final String originalEnd = old?.endsAt != null
      ? 'date'
      : old?.maxRuns != null
      ? 'runs'
      : 'never';
  late String end = originalEnd;
  late final DateTime? originalDay = switch (old?.endsAt) {
    final at? => DateUtils.dateOnly(DateTime.parse(at).toLocal()),
    _ => null,
  };
  late DateTime lastDay = originalDay ?? inAMonth();
  late String runs = '${old?.maxRuns ?? 10}';
  bool saving = false;
  String? error;

  static const kinds = {'interval', 'daily', 'weekly', 'monthly'};

  bool get flexible => widget.client.flexible;

  static DateTime inAMonth() {
    final now = DateTime.now();
    return DateTime(now.year, now.month + 1, now.day);
  }

  // Sending an unchanged trigger would reset the next deadline in Core.
  Json? triggerChange() {
    final minutes = (int.tryParse(every) ?? 0) * unit;
    if (original?.kind == kind &&
        switch (kind) {
          'interval' => minutes == original!.everyMinutes,
          'weekly' =>
            time == original!.time && setEquals(weekdays, original!.weekdays),
          'monthly' => time == original!.time && day == original!.day,
          _ => time == original!.time,
        }) {
      return null;
    }
    if (kind == 'interval') return {'kind': kind, 'every_minutes': minutes};
    // The server counts from 0 for Sunday.
    final days = [for (final day in weekdays) day % 7]..sort();
    return {
      'kind': kind,
      'time': time,
      'timezone': widget.deviceZone,
      if (kind == 'weekly')
        if (days.length == 1) 'weekday': days.single else 'weekdays': days,
      if (kind == 'monthly') 'day': day,
    };
  }

  /// Holds only what changed, so a server without ends never sees one. A second
  /// limit stays until another kind of end is picked.
  Json endChange() {
    final picked = end != originalEnd;
    final endsAt = end != 'date'
        ? null
        : lastDay == originalDay
        ? old!.endsAt
        : DateTime(lastDay.year, lastDay.month, lastDay.day, 23, 59, 59)
              .toUtc()
              .toIso8601String();
    final maxRuns = end == 'runs' ? int.parse(runs) : null;
    return {
      if (endsAt != old?.endsAt && (picked || end == 'date')) 'ends_at': endsAt,
      if (maxRuns != old?.maxRuns && (picked || end == 'runs'))
        'max_runs': maxRuns,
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
      ...endChange(),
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
        error = switch (e) {
          ApiException(statusCode: 400 || 409) =>
            e.serverMessage ?? context.l10n.checkFields,
          _ => context.l10n.resultError,
        };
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

  Future<void> pickLastDay() async {
    final today = DateUtils.dateOnly(DateTime.now());
    final limit = DateTime(today.year + 10, today.month, today.day);
    final selected = await showDatePicker(
      context: context,
      initialDate: lastDay.isBefore(today) ? today : lastDay,
      firstDate: today,
      // The saved day may be further away, and the picker must reach it.
      lastDate: lastDay.isAfter(limit) ? lastDay : limit,
    );
    if (selected != null && mounted) setState(() => lastDay = selected);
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

  FormFieldValidator<String> wholeNumber(int low, int high, String message) =>
      (value) {
        final number = int.tryParse(value?.trim() ?? '');
        return number == null || number < low || number > high ? message : null;
      };

  /// Several days need a server that keeps them. An older one gets one day.
  void pickDay(int day, bool selected) => setState(() {
    if (!flexible) weekdays.clear();
    if (selected || weekdays.length < 2) {
      weekdays.add(day);
    } else {
      weekdays.remove(day);
    }
  });

  String? requiredValue(String? value) =>
      value == null || value.trim().isEmpty ? context.l10n.requiredField : null;

  Widget field(
    String label,
    String value,
    ValueChanged<String> change, {
    int lines = 1,
    bool optional = false,
    bool number = false,
    FormFieldValidator<String>? validate,
  }) => TextFormField(
    key: ValueKey(label),
    initialValue: value,
    decoration: InputDecoration(labelText: label),
    onChanged: (text) => change(text.trim()),
    maxLines: lines,
    keyboardType: number ? TextInputType.number : null,
    validator: validate ?? (optional ? null : requiredValue),
  );

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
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
                    if (flexible || kind == 'interval')
                      'interval': strings.scheduleInterval,
                    'daily': strings.scheduleDaily,
                    'weekly': strings.scheduleWeekly,
                    if (flexible || kind == 'monthly')
                      'monthly': strings.scheduleMonthly,
                  }, (v) => kind = v),
                  if (kind == 'interval') ...[
                    field(
                      strings.scheduleEvery,
                      every,
                      (v) => every = v,
                      number: true,
                      validate: wholeNumber(
                        unit == 1 ? 5 : 1,
                        525600 ~/ unit,
                        strings.scheduleTooOften,
                      ),
                    ),
                    choice(strings.scheduleUnit, '$unit', {
                      '1': strings.unitMinutes,
                      '60': strings.unitHours,
                    }, (v) => unit = int.parse(v)),
                  ],
                  if (kind == 'weekly')
                    InputDecorator(
                      decoration: InputDecoration(
                        labelText: strings.scheduleDays,
                      ),
                      child: Wrap(
                        spacing: 6,
                        children: [
                          for (var day = 1; day <= 7; day++)
                            FilterChip(
                              label: Text(
                                formatWeekday(day, strings.localeName),
                              ),
                              selected: weekdays.contains(day),
                              onSelected: (on) => pickDay(day, on),
                            ),
                        ],
                      ),
                    ),
                  if (kind == 'monthly') ...[
                    choice(strings.scheduleMonthDay, '$day', {
                      for (var day = 1; day <= 31; day++) '$day': '$day',
                    }, (v) => day = int.parse(v)),
                    Text(strings.scheduleShortMonth),
                  ],
                  if (kind != 'interval')
                    ListTile(
                      title: Text(strings.scheduleTime),
                      trailing: Text(
                        formatTimestamp(time, strings.localeName) ??
                            strings.unknown,
                      ),
                      onTap: pickTime,
                    ),
                  if (flexible || end != 'never')
                    choice(strings.scheduleEnd, end, {
                      'never': strings.endNever,
                      'date': strings.endDate,
                      'runs': strings.endRuns,
                    }, (v) => end = v),
                  if (end == 'date')
                    ListTile(
                      title: Text(strings.endLastDay),
                      trailing: Text(formatDate(lastDay, strings.localeName)),
                      onTap: pickLastDay,
                    ),
                  if (end == 'runs')
                    field(
                      strings.endCount,
                      runs,
                      (v) => runs = v,
                      number: true,
                      validate: wholeNumber(1, 100000, strings.checkFields),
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
