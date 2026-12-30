// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'chat_status.dart';
import 'core/i18n/date_time_format.dart';
import 'core/i18n/device_timezone.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'localization.dart';
import 'ops_panel.dart';
import 'schedule_editor.dart';
import 'schedules.dart';
import 'theme.dart';

String _summary(Schedule schedule, AppLocalizations strings) {
  final trigger = schedule.trigger;
  final time = formatTimestamp(trigger.time, strings.localeName);
  switch (trigger.kind) {
    case 'daily':
      return strings.dailyAt(time ?? strings.unknown);
    case 'weekly':
      final days = trigger.weekdays.toList()..sort();
      return strings.weeklyAt(
        days.map((day) => formatWeekday(day, strings.localeName)).join(', '),
        time ?? strings.unknown,
      );
    case 'monthly':
      return strings.monthlyAt('${trigger.day}', time ?? strings.unknown);
    case 'interval':
      final minutes = trigger.everyMinutes;
      return minutes == 60
          ? strings.everyHour
          : minutes % 60 == 0
          ? strings.everyHours('${minutes ~/ 60}')
          : strings.everyMinutes('$minutes');
    default:
      return schedule.triggerLabel ?? strings.unknown;
  }
}

String _status(ScheduleRun run, AppLocalizations strings) =>
    switch (run.status) {
      'submitted' ||
      'failed' ||
      'queued' ||
      'running' ||
      'complete' => strings.label(run.status),
      _ => strings.unknownStatus,
    };

/// When the schedule stops, or when it did.
String? _end(Schedule schedule, AppLocalizations strings) {
  String? format(String? value) => formatTimestamp(value, strings.localeName);
  if (format(schedule.endedAt) case final time?) return strings.endedAt(time);
  if (format(schedule.endsAt) case final time?) return strings.endsAt(time);
  if (schedule.maxRuns case final total?) {
    return strings.runsOf('${schedule.runCount}', '$total');
  }
  return null;
}

/// The schedules of one bot.
class SchedulesPage extends StatefulWidget {
  const SchedulesPage(this.client, this.bot, this.chats, {super.key});

  final ScheduleClient client;
  final Chat bot;

  /// Where results can go: the bot's own chat and its groups.
  final List<Chat> chats;

  @override
  State<SchedulesPage> createState() => _SchedulesPageState();
}

class _SchedulesPageState extends State<SchedulesPage> {
  ScheduleClient get client => widget.client;
  List<Schedule>? items;
  bool loading = true, unavailable = false, busy = false;
  bool get locked => busy || loading;

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() => loading = true);
    try {
      unavailable = !await client.available();
      items = unavailable ? null : await client.forBot(widget.bot.id);
    } catch (e) {
      unavailable = e is ApiException && e.statusCode == 503;
      items = null;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void notify(String message) {
    ScaffoldMessenger.of(context)
        .showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> change(Future<void> Function() action) async {
    if (locked) return;
    setState(() => busy = true);
    try {
      await action();
    } catch (_) {
      if (mounted) notify(context.l10n.resultError);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> edit([Schedule? schedule]) async {
    final zone = await deviceTimezone();
    if (!mounted) return;
    final saved = await showDialog<Schedule>(
      context: context,
      barrierDismissible: false,
      builder: (_) => ScheduleEditor(
        client,
        widget.bot,
        widget.chats,
        schedule,
        zone ?? 'UTC',
      ),
    );
    if (saved == null || !mounted) return;
    if (schedule == null) {
      items!.insert(0, saved);
    } else {
      items![items!.indexOf(schedule)] = saved;
    }
  }

  Future<void> toggle(Schedule schedule) async {
    items![items!.indexOf(schedule)] = schedule.paused
        ? await client.resume(schedule)
        : await client.pause(schedule);
  }

  Future<void> remove(Schedule schedule) async {
    final strings = context.l10n;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(strings.deleteSchedule(schedule.name)),
        content: Text(strings.deleteScheduleHistory),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(strings.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(strings.deleteLabel),
          ),
        ],
      ),
    );
    if (!mounted || confirmed != true) return;
    await client.delete(schedule);
    items!.remove(schedule);
  }

  Future<void> run(Schedule schedule) async {
    final result = await client.run(schedule);
    items![items!.indexOf(schedule)] = result.schedule;
    if (mounted) {
      notify(context.l10n.lastRun(_status(result.run, context.l10n)));
    }
  }

  void history(Schedule schedule) {
    late final runs = client.runs(schedule);
    showDialog<void>(
      context: context,
      builder: (context) {
        final strings = context.l10n;
        return AlertDialog(
          title: Text(strings.recentRuns),
          content: SizedBox(
            width: 400,
            height: 360,
            child: FutureBuilder<List<ScheduleRun>>(
              future: runs,
              builder: (context, snapshot) {
                if (snapshot.hasError) return Text(strings.requestFailed);
                final rows = snapshot.data;
                if (rows == null) {
                  return LoadingRows(label: strings.statusConnecting);
                }
                if (rows.isEmpty) return Text(strings.noRuns);
                return ListView.builder(
                  itemCount: rows.length,
                  itemBuilder: (context, index) {
                    final run = rows[index];
                    final time = formatTimestamp(
                      run.startedAt,
                      strings.localeName,
                    );
                    return ListTile(
                      title: Text(time ?? strings.unknown),
                      subtitle: Text(
                        strings.detailPair(switch (run.triggeredBy) {
                          'manual' => strings.manualRun,
                          'schedule' => strings.scheduledRun,
                          _ => strings.unknown,
                        }, _status(run, strings)),
                      ),
                    );
                  },
                );
              },
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(strings.close),
            ),
          ],
        );
      },
    );
  }

  Widget card(Schedule schedule) {
    final strings = context.l10n;
    final next = formatTimestamp(schedule.nextRunAt, strings.localeName);
    final last = schedule.lastRun;
    final started = formatTimestamp(last?.startedAt, strings.localeName);
    final title = schedule.name.isEmpty ? schedule.prompt : schedule.name;
    final end = _end(schedule, strings);
    final ended = schedule.endedAt != null;
    final active = schedule.status == 'active';
    final disabled = locked || schedule.id.isEmpty || schedule.botId.isEmpty;
    final knownStatus = schedule.paused || active;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                StatusPill(
                  switch (schedule.status) {
                    'active' => strings.scheduleActive,
                    'paused' => strings.paused,
                    _ => strings.unknown,
                  },
                  status: active ? BlastoStatus.success : BlastoStatus.warning,
                ),
              ],
            ),
            Text(_summary(schedule, strings)),
            if (end != null) Text(end),
            const SizedBox(height: 8),
            Text(
              next == null
                  ? strings.noNextRun
                  : strings.detailPair(strings.nextRun, next),
            ),
            Text(
              last == null
                  ? strings.noRuns
                  : strings.lastRun(
                      started == null
                          ? _status(last, strings)
                          : strings.detailPair(_status(last, strings), started),
                    ),
            ),
            Wrap(
              children: [
                TextButton(
                  onPressed: disabled
                      ? null
                      : () => change(() => edit(schedule)),
                  child: Text(strings.edit),
                ),
                // A schedule that ended starts again with a new end.
                if (!ended)
                  TextButton(
                    onPressed: disabled || !knownStatus
                        ? null
                        : () => change(() => toggle(schedule)),
                    child: Text(
                      schedule.paused
                          ? strings.resumeSchedule
                          : strings.pauseSchedule,
                    ),
                  ),
                TextButton(
                  onPressed: disabled
                      ? null
                      : () => change(() => run(schedule)),
                  child: Text(strings.runNow),
                ),
                TextButton(
                  onPressed: disabled ? null : () => history(schedule),
                  child: Text(strings.recentRuns),
                ),
                IconButton(
                  tooltip: strings.deleteLabel,
                  onPressed: disabled
                      ? null
                      : () => change(() => remove(schedule)),
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final strings = context.l10n;
    final schedules = items;
    final title = strings.detailPair(strings.schedules, widget.bot.name);
    return OpsPanel(title, locked ? null : load, [
      // What was read before stays until the next answer.
      if (loading && schedules == null)
        LoadingRows(
          label: strings.statusConnecting,
          padding: EdgeInsets.zero,
        )
      else if (unavailable)
        Text(strings.featureUnavailable)
      else if (schedules == null)
        TextButton(onPressed: load, child: Text(strings.loadFailed))
      else ...[
        // Keep actions locked while a dialog is open, without animating behind it.
        if (locked && ModalRoute.isCurrentOf(context) == true)
          const LinearProgressIndicator(),
        FilledButton.icon(
          onPressed: locked ? null : () => change(edit),
          icon: const Icon(Icons.add),
          label: Text(strings.newSchedule),
        ),
        if (schedules.isEmpty)
          Padding(
            padding: const EdgeInsets.all(24),
            child: Text(strings.noSchedules),
          ),
        for (final schedule in schedules) card(schedule),
      ],
    ]);
  }
}
