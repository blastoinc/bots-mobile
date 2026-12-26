import 'domain.dart';

class ScheduleRun {
  ScheduleRun.fromJson(Json json)
    : runId = json['run_id'] ?? '',
      scheduleId = json['schedule_id'] ?? '',
      jobId = json['job_id'],
      triggeredBy = json['triggered_by'] ?? '',
      status = json['status'] ?? 'unknown',
      startedAt = json['started_at'],
      error = json['error'];

  final String runId, scheduleId, triggeredBy, status;
  final String? jobId, startedAt, error;
}

class ScheduleTrigger {
  ScheduleTrigger.fromJson(Json json)
    : kind = json['kind'] ?? '',
      seconds = json['every_seconds'] ?? (json['every_minutes'] ?? 0) * 60,
      time = json['time'] ?? '',
      timezone = json['timezone'] ?? 'UTC',
      weekday = switch (json['weekday']) {
        final int day when day >= 1 && day <= 7 => day,
        final num day when day >= 1 && day <= 7 => day.toInt(),
        _ => 1,
      },
      eventType = json['event_type'] ?? '',
      filter = json['filter'];

  final String kind, time, timezone, eventType;
  final num seconds;
  final int weekday;
  final Json? filter;
}

class Schedule {
  Schedule.fromJson(Json json)
    : id = json['id'] ?? '',
      name = json['name'] ?? '',
      project = json['project'] ?? '',
      ownerUserId = json['owner_user_id'] ?? '',
      task = json['task'] is String
          ? {'prompt': json['task']}
          : json['task'] ?? <String, dynamic>{},
      botId = json['source']?['bot_id'] ?? '',
      workspaceId = json['source']?['workspace_id'] ?? '',
      conversationId = json['source']?['conversation_id'],
      trigger = ScheduleTrigger.fromJson(json['trigger'] ?? <String, dynamic>{}),
      triggerLabel = json['trigger_label'],
      status = json['status'] ?? 'unknown',
      nextRunAt = json['next_run_at'],
      createdAt = json['created_at'],
      updatedAt = json['updated_at'],
      lastRun = json['last_run'] is Json
          ? ScheduleRun.fromJson(json['last_run'])
          : null;

  final String id, name, project, ownerUserId, botId, workspaceId, status;
  final String? conversationId, triggerLabel, nextRunAt, createdAt, updatedAt;
  final Json task;
  final ScheduleTrigger trigger;
  final ScheduleRun? lastRun;

  String get prompt => task['prompt'] ?? '';
  bool get paused => status == 'paused';
}

class ScheduleClient {
  ScheduleClient(this.api);
  final Api api;

  Future<bool> available() async {
    try {
      final flags = (await api.call('capabilities'))['capabilities'];
      return flags is Json &&
          flags['schedules'] == true &&
          flags['schedules_api_version'] == 'v1';
    } on ApiException catch (e) {
      if (e.statusCode == 404) return false;
      rethrow;
    }
  }

  String _collection(String botId) =>
      'bots/${Uri.encodeComponent(botId)}/schedules';

  String _item(Schedule schedule) =>
      '${_collection(schedule.botId)}/${Uri.encodeComponent(schedule.id)}';

  Future<Json> _call(String path, {String? method, Json? data}) async {
    final body = await api.call(path, method: method, data: data);
    if (body['ok'] != true || body['api_version'] != 'v1') {
      throw const FormatException();
    }
    return body;
  }

  Future<List<Schedule>> list({
    String? botId,
    String? conversationId,
    String? status,
  }) => _list('schedules', {
    'bot_id': ?botId,
    'conversation_id': ?conversationId,
    'status': ?status,
  });

  Future<List<Schedule>> forBot(
    String botId, {
    String? conversationId,
    String? status,
  }) => _list(_collection(botId), {
    'conversation_id': ?conversationId,
    'status': ?status,
  });

  Future<List<Schedule>> _list(String path, Map<String, String> filters) async {
    final query = filters.isEmpty ? '' : '?${Uri(queryParameters: filters).query}';
    final body = await _call('$path$query');
    return (body['schedules'] as List? ?? [])
        .whereType<Json>()
        .map(Schedule.fromJson)
        .toList();
  }

  Schedule _result(Json body, String botId, [String? id]) {
    final schedule = Schedule.fromJson(body['schedule'] as Json);
    if (schedule.id.isEmpty ||
        schedule.botId != botId ||
        (id != null && schedule.id != id)) {
      throw const FormatException();
    }
    return schedule;
  }

  Future<Schedule> create(String botId, Json input) async =>
      _result(await _call(_collection(botId), data: input), botId);

  Future<Schedule> modify(Schedule schedule, Json changes) async => _result(
    await _call(_item(schedule), method: 'PATCH', data: changes),
    schedule.botId,
    schedule.id,
  );

  Future<Schedule> _action(Schedule schedule, String action) async => _result(
    await _call('${_item(schedule)}/$action', method: 'POST'),
    schedule.botId,
    schedule.id,
  );

  Future<Schedule> pause(Schedule schedule) => _action(schedule, 'pause');
  Future<Schedule> resume(Schedule schedule) => _action(schedule, 'resume');

  Future<void> delete(Schedule schedule) async {
    final body = await _call(_item(schedule), method: 'DELETE');
    if (body['deleted'] != true || body['id'] != schedule.id) {
      throw const FormatException();
    }
  }

  Future<({Schedule schedule, ScheduleRun run})> run(Schedule schedule) async {
    final body = await _call('${_item(schedule)}/run', method: 'POST');
    return (
      schedule: _result(body, schedule.botId, schedule.id),
      run: ScheduleRun.fromJson(body['run'] as Json),
    );
  }

  Future<List<ScheduleRun>> runs(Schedule schedule) async {
    final body = await _call('${_item(schedule)}/runs');
    return (body['runs'] as List? ?? [])
        .whereType<Json>()
        .map(ScheduleRun.fromJson)
        .toList();
  }
}
