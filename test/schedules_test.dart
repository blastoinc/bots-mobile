import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/core/i18n/date_time_format.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/schedule_editor.dart';
import 'package:bots_mobile/schedules.dart';
import 'package:bots_mobile/schedules_page.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

const flags = {
  'capabilities': {'schedules': true, 'schedules_api_version': 'v1'},
};
const flexible = {
  'capabilities': {
    'schedules': true,
    'schedules_api_version': 'v1',
    'flexible_schedules': true,
  },
};
const run = {
  'run_id': 'r',
  'schedule_id': 's',
  'job_id': 'j',
  'triggered_by': 'manual',
  'status': 'submitted',
  'started_at': '2026-10-23T13:00:00Z',
};
const item = <String, dynamic>{
  'id': 's',
  'name': 'Digest',
  'project': 'p',
  'owner_user_id': 'u',
  'source': {
    'kind': 'bots',
    'bot_id': 'b',
    'workspace_id': 'w',
    'conversation_id': 'b',
  },
  'task': {'prompt': 'Summarize', 'kind': 'research'},
  'trigger': {'kind': 'daily', 'time': '09:00', 'timezone': 'UTC'},
  'status': 'active',
  'next_run_at': '2026-10-23T13:05:00Z',
  'last_run': run,
};

http.Response response(Json data, [int code = 200]) => http.Response(
  jsonEncode({'ok': true, 'api_version': 'v1', ...data}),
  code,
);

Api server(Future<http.Response> Function(http.Request) handler) =>
    Api('https://bots.example', 'Bearer test', MockClient(handler));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(initializeDateFormats);
  late SharedPreferences prefs;
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
  });

  test('parse task, source, trigger, last run and absent optional fields', () {
    final schedule = Schedule.fromJson({...item, 'extra': true});
    expect(schedule.prompt, 'Summarize');
    expect(schedule.botId, 'b');
    expect(schedule.workspaceId, 'w');
    expect(schedule.conversationId, 'b');
    expect(schedule.trigger.kind, 'daily');
    expect(schedule.trigger.time, '09:00');
    expect(
      ScheduleTrigger.fromJson({
        'kind': 'weekly',
        'time': '08:30',
        'weekday': 3,
        'timezone': 'America/New_York',
      }).weekdays,
      {3},
    );
    expect(schedule.lastRun!.jobId, 'j');
    expect(schedule.lastRun!.startedAt, run['started_at']);
    final sparse = Schedule.fromJson({
      'task': 'Report',
      'trigger': {'kind': 'weekly', 'time': '08:30', 'weekday': 2},
    });
    expect(sparse.prompt, 'Report');
    expect(sparse.trigger.time, '08:30');
    expect(sparse.trigger.weekdays, {2});
    expect(sparse.endsAt, isNull);
    expect(sparse.runCount, 0);
    // The server counts from 0 for Sunday.
    Set<int> days(Json trigger) => ScheduleTrigger.fromJson(trigger).weekdays;
    expect(days({'kind': 'weekly', 'weekday': 0}), {DateTime.sunday});
    expect(days({'kind': 'weekly', 'weekday': 1, 'weekdays': [0, 1, 5]}), {
      DateTime.monday,
      DateTime.friday,
      DateTime.sunday,
    });
    expect(ScheduleTrigger.fromJson({'every_seconds': 600}).everyMinutes, 10);
    expect(sparse.nextRunAt, isNull);
    expect(sparse.lastRun, isNull);
    expect(sparse.conversationId, isNull);
    expect(Schedule.fromJson({}).prompt, isEmpty);
  });

  test('authenticated schedule routes, filters, payloads and history', () async {
    final calls = <http.Request>[];
    const root = '/api/bots/b/schedules';
    final client = ScheduleClient(server((req) async {
      calls.add(req);
      expect(req.headers['Authorization'], 'Bearer test');
      final path = req.url.path;
      if (path == '/api/capabilities') return response(flags);
      if (path.endsWith('/runs')) return response({'runs': [run]});
      if (req.method == 'GET') return response({'schedules': [item]});
      if (req.method == 'DELETE') return response({'deleted': true, 'id': 's'});
      return response({
        'schedule': {...item, if (path.endsWith('/pause')) 'status': 'paused'},
        if (path.endsWith('/run')) 'run': run,
      }, path == root ? 201 : 200);
    }));
    expect(await client.available(), isTrue);
    final list = await client.list(
      botId: 'b',
      conversationId: 'b/a & c',
      status: 'active',
    );
    expect(list.single.name, 'Digest');
    expect(calls.last.url.queryParameters, {
      'bot_id': 'b', 'conversation_id': 'b/a & c', 'status': 'active',
    });
    await client.forBot('b', conversationId: 'b', status: 'paused');
    expect(calls.last.url.queryParameters, {
      'conversation_id': 'b',
      'status': 'paused',
    });
    final input = {'task': item['task'], 'trigger': item['trigger']};
    final created = await client.create('b', input);
    expect(jsonDecode(calls.last.body), input);
    final changes = {'name': 'Update', 'conversation_id': null};
    await client.modify(created, changes);
    expect(jsonDecode(calls.last.body), changes);
    final paused = await client.pause(created);
    expect(paused.paused, isTrue);
    expect((await client.resume(paused)).paused, isFalse);
    final result = await client.run(created);
    expect(result.run.runId, 'r');
    expect(result.schedule.id, 's');
    expect((await client.runs(created)).single.triggeredBy, 'manual');
    await client.delete(created);
    expect(calls.map((r) => '${r.method} ${r.url.path}'), [
      'GET /api/capabilities',
      'GET /api/schedules',
      'GET $root',
      'POST $root',
      'PATCH $root/s',
      'POST $root/s/pause',
      'POST $root/s/resume',
      'POST $root/s/run',
      'GET $root/s/runs',
      'DELETE $root/s',
    ]);
  });

  test('reject incompatible responses and never replay a failed write', () async {
    var calls = 0;
    final client = ScheduleClient(server((req) async {
      calls++;
      if (req.method == 'DELETE') return response({'deleted': false});
      if (req.method == 'POST') return http.Response('', 503);
      return response({'api_version': 'v2', 'schedules': []});
    }));
    final schedule = Schedule.fromJson(item);
    await expectLater(client.list(), throwsFormatException);
    await expectLater(client.delete(schedule), throwsFormatException);
    await expectLater(client.run(schedule), throwsA(isA<ApiException>()));
    expect(calls, 3);
  });

  void mockDeviceTimezone() {
    const channel = MethodChannel('dev.blasto.bots_app/timezone');
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'identifier');
      return 'America/New_York';
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  test('chat adds the native timezone and preserves thread metadata', () async {
    mockDeviceTimezone();
    final api = server((r) async {
      expect(r.url.path, '/api/threads/b/messages');
      expect(jsonDecode(r.body), {
        'text': 'Daily digest',
        'timezone': 'America/New_York',
        'parent_id': 'm',
        'send_mode': 'queue',
        'model': 'auto',
      });
      return response({'id': 'reply'});
    });
    await Conversations(prefs, api).send(
      Chat('b', 'Atlas', ''),
      'Daily digest',
      'm',
    );
  });

  test('chat omits timezone when the native channel is unavailable', () async {
    final api = server((r) async {
      expect(jsonDecode(r.body), {
        'text': 'Hello',
        'send_mode': 'queue',
        'model': 'auto',
      });
      return response({'id': 'reply'});
    });
    await Conversations(prefs, api).send(Chat('b', 'Atlas', ''), 'Hello', null);
  });

  Future<void> showPage(WidgetTester t, Api api, [String lang = 'en']) async {
    // Opening the editor awaits a platform reply that fake time can't deliver.
    mockDeviceTimezone();
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 900);
    addTearDown(t.view.reset);
    final atlas = Chat('b', 'Atlas', '');
    await t.pumpWidget(MaterialApp(
      locale: Locale(lang),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      home: SchedulesPage(ScheduleClient(api), atlas, [atlas]),
    ));
    await t.pumpAndSettle();
  }

  Future<void> tap(WidgetTester t, String text) async {
    final target = find.text(text).last;
    await t.ensureVisible(target);
    await t.tap(target);
    await t.pumpAndSettle();
  }

  testWidgets('incompatible discovery disables schedule actions', (t) async {
    final calls = <String>[];
    await showPage(t, server((req) async {
      calls.add(req.url.path);
      return response({
        'capabilities': {'schedules': true, 'schedules_api_version': 'v2'},
      });
    }));
    expect(find.textContaining('unavailable on this server'), findsOneWidget);
    expect(find.text('New schedule'), findsNothing);
    expect(calls, ['/api/capabilities']);
  });

  testWidgets('Bots reports unavailable Core scheduling', (t) async {
    await showPage(t, server((r) async {
      if (r.url.path == '/api/capabilities') return response(flags);
      return response({'ok': false, 'code': 'scheduleUnavailable'}, 503);
    }));
    expect(find.textContaining('unavailable on this server'), findsOneWidget);
    expect(find.text('New schedule'), findsNothing);
  });

  testWidgets('create a weekly schedule in the device time zone', (t) async {
    final writes = <http.Request>[];
    await showPage(t, server((r) async {
      if (r.url.path == '/api/capabilities') return response(flags);
      if (r.method == 'GET') return response({'schedules': []});
      writes.add(r);
      final body = jsonDecode(r.body) as Json;
      return response({
        'schedule': {
          ...item,
          'name': body['name'] ?? item['name'],
          'trigger': body['trigger'] ?? item['trigger'],
        },
      }, 201);
    }));
    await tap(t, 'New schedule');
    await t.enterText(find.byType(TextFormField).at(0), 'Weekly digest');
    await t.enterText(find.byType(TextFormField).at(1), 'Summarize');
    await tap(t, 'Daily');
    await tap(t, 'Weekly');
    expect(find.text('Days'), findsOneWidget);
    // This server keeps one day and no end.
    expect(find.text('Ends'), findsNothing);
    await tap(t, formatWeekday(DateTime.friday, 'en'));
    await tap(t, formatWeekday(DateTime.sunday, 'en'));
    await tap(t, 'Save');
    expect(jsonDecode(writes.single.body)['trigger'], {
      'kind': 'weekly',
      'time': '09:00',
      'timezone': 'America/New_York',
      'weekday': 0,
    });
    expect(find.textContaining(formatWeekday(7, 'en')), findsOneWidget);
  });

  testWidgets('a refused schedule shows the reason from the server', (t) async {
    await showPage(t, server((r) async {
      if (r.url.path == '/api/capabilities') return response(flags);
      if (r.method == 'GET') return response({'schedules': [item]});
      return response({'ok': false, 'error': 'Update Blasto Core.'}, 409);
    }));
    await tap(t, 'Edit');
    await t.enterText(find.byType(TextFormField).first, 'Report');
    await tap(t, 'Save');
    expect(find.text('Update Blasto Core.'), findsOneWidget);
  });

  testWidgets('a second limit stays until another end is picked', (t) async {
    final both = {...item, 'ends_at': '2099-03-31T12:00:00Z', 'max_runs': 20};
    final writes = <Object?>[];
    await showPage(t, server((r) async {
      if (r.url.path == '/api/capabilities') return response(flexible);
      if (r.method == 'GET') return response({'schedules': [both]});
      writes.add(jsonDecode(r.body));
      return response({'schedule': both});
    }));
    await tap(t, 'Edit');
    await t.enterText(find.byType(TextFormField).first, 'Mail');
    await tap(t, 'Save');
    expect(writes.last, {'name': 'Mail'});
    await tap(t, 'Edit');
    // The picker opens on a saved day that is many years away.
    await tap(t, 'Last day');
    final picker = find.byType(DatePickerDialog);
    expect(picker, findsOneWidget);
    await t.tap(find.descendant(of: picker, matching: find.text('Cancel')));
    await t.pumpAndSettle();
    await tap(t, 'On a date');
    await tap(t, 'Never');
    await tap(t, 'Save');
    expect(writes.last, {'ends_at': null, 'max_runs': null});
  });

  testWidgets('an ended schedule can only start again with a new end', (
    t,
  ) async {
    final ended = {
      ...item,
      'status': 'paused',
      'next_run_at': null,
      'max_runs': 3,
      'run_count': 3,
      'ended_at': '2026-10-23T13:00:00Z',
    };
    final writes = <http.Request>[];
    await showPage(t, server((r) async {
      if (r.url.path == '/api/capabilities') return response(flexible);
      if (r.method == 'GET') return response({'schedules': [ended]});
      writes.add(r);
      return response({'schedule': item});
    }));
    expect(find.textContaining('Ended '), findsOneWidget);
    expect(find.text('Resume'), findsNothing);
    await tap(t, 'Edit');
    await tap(t, 'After a number of runs');
    await tap(t, 'Never');
    await tap(t, 'Save');
    expect(jsonDecode(writes.single.body), {'max_runs': null});
    expect(find.text('Pause'), findsOneWidget);
  });

  testWidgets('edit a name without rewriting a schedule in another time zone', (
    t,
  ) async {
    final daily = {
      ...item,
      'trigger': {
        'kind': 'daily',
        'time': '17:08',
        'timezone': 'Europe/Madrid',
      },
    };
    final writes = <http.Request>[];
    await showPage(t, server((r) async {
      if (r.url.path == '/api/capabilities') return response(flags);
      if (r.method == 'GET') return response({'schedules': [daily]});
      writes.add(r);
      final changes = jsonDecode(r.body) as Json;
      return response({'schedule': {...daily, ...changes}});
    }));
    await tap(t, 'Edit');
    await t.enterText(find.byType(TextFormField).first, 'Report');
    await tap(t, 'Save');
    expect(jsonDecode(writes.single.body), {'name': 'Report'});
  });

  for (final lang in ['en', 'es']) {
    final es = lang == 'es';

    testWidgets('create, edit without resetting, delete in $lang', (t) async {
      final writes = <http.Request>[];
      await showPage(t, server((r) async {
        if (r.url.path == '/api/capabilities') return response(flags);
        if (r.method == 'GET') return response({'schedules': []});
        writes.add(r);
        if (r.method == 'DELETE') return response({'deleted': true, 'id': 's'});
        final body = jsonDecode(r.body) as Json;
        return response({
          'schedule': {
            ...item,
            'name': body['name'] ?? item['name'],
            if (body['trigger'] != null) 'trigger': body['trigger'],
          },
        }, r.method == 'POST' ? 201 : 200);
      }), lang);
      final save = es ? 'Guardar' : 'Save';
      final delete = es ? 'Eliminar' : 'Delete';
      await tap(t, es ? 'Nueva programación' : 'New schedule');
      final editor = t.widget<ScheduleEditor>(find.byType(ScheduleEditor));
      expect(editor.deviceZone, 'America/New_York');
      await tap(t, save);
      expect(find.text(es ? 'Obligatorio' : 'Required'), findsOneWidget);
      expect(writes, isEmpty);
      await t.enterText(find.byType(TextFormField).at(0), 'Digest');
      await t.enterText(find.byType(TextFormField).at(1), 'Summarize');
      await tap(t, save);
      expect(writes.single.method, 'POST');
      expect(jsonDecode(writes.single.body), {
        'name': 'Digest',
        'task': {'kind': 'research', 'prompt': 'Summarize'},
        'trigger': {
          'kind': 'daily',
          'time': '09:00',
          'timezone': 'America/New_York',
        },
        'conversation_id': 'b',
      });
      final createdAt = formatTimestamp('09:00', lang)!;
      expect(
        find.text(es ? 'A diario a las $createdAt' : 'Daily at $createdAt'),
        findsOneWidget,
      );
      expect(find.text(es ? 'Activa' : 'Active'), findsOneWidget);
      await tap(t, es ? 'Editar' : 'Edit');
      await t.enterText(find.byType(TextFormField).first, 'Report');
      await tap(t, save);
      expect(writes.last.method, 'PATCH');
      expect(jsonDecode(writes.last.body), {'name': 'Report'});
      expect(find.text('Report'), findsOneWidget);
      await t.tap(find.byTooltip(delete));
      await t.pumpAndSettle();
      await tap(t, es ? 'Cancelar' : 'Cancel');
      expect(writes, hasLength(2));
      await t.tap(find.byTooltip(delete));
      await t.pumpAndSettle();
      await tap(t, delete);
      expect(writes.last.method, 'DELETE');
      expect(
        find.text(es ? 'Aún no hay tareas programadas' : 'No scheduled tasks yet'),
        findsOneWidget,
      );
    });

    testWidgets('every timing and end can be chosen in $lang', (t) async {
      final writes = <Json>[];
      var saved = <String, dynamic>{...item};
      await showPage(t, server((r) async {
        if (r.url.path == '/api/capabilities') return response(flexible);
        if (r.method == 'GET') {
          expect(r.url.path, '/api/bots/b/schedules');
          return response({'schedules': []});
        }
        final body = jsonDecode(r.body) as Json;
        writes.add(body);
        saved = {...saved, ...body};
        return response({'schedule': saved}, r.method == 'POST' ? 201 : 200);
      }), lang);
      final l10n = lookupAppLocalizations(Locale(lang));
      expect(find.text('${l10n.schedules} · Atlas'), findsOneWidget);
      await tap(t, l10n.newSchedule);
      await t.enterText(find.byKey(ValueKey(l10n.schedulePrompt)), 'Check mail');
      await tap(t, l10n.scheduleDaily);
      await tap(t, l10n.scheduleInterval);
      await t.enterText(find.byKey(ValueKey(l10n.scheduleEvery)), '4');
      await tap(t, l10n.save);
      expect(find.text(l10n.scheduleTooOften), findsOneWidget);
      expect(writes, isEmpty);
      await t.enterText(find.byKey(ValueKey(l10n.scheduleEvery)), '5');
      await tap(t, l10n.endNever);
      await tap(t, l10n.endDate);
      // A month from today, through the end of that day.
      final now = DateTime.now();
      final last = DateTime(now.year, now.month + 1, now.day, 23, 59, 59);
      expect(find.text(formatDate(last, lang)), findsOneWidget);
      await tap(t, l10n.save);
      expect(writes.last['trigger'], {'kind': 'interval', 'every_minutes': 5});
      expect(writes.last['ends_at'], last.toUtc().toIso8601String());
      expect(writes.last.containsKey('max_runs'), isFalse);
      expect(find.text(l10n.everyMinutes('5')), findsOneWidget);
      final shown = formatTimestamp(writes.last['ends_at'], lang)!;
      expect(find.text(l10n.endsAt(shown)), findsOneWidget);

      await tap(t, l10n.edit);
      await tap(t, l10n.scheduleInterval);
      await tap(t, l10n.scheduleWeekly);
      await tap(t, formatWeekday(DateTime.sunday, lang));
      await tap(t, l10n.endDate);
      await tap(t, l10n.endRuns);
      await t.enterText(find.byKey(ValueKey(l10n.endCount)), '20');
      await tap(t, l10n.save);
      expect(writes.last, {
        'trigger': {
          'kind': 'weekly',
          'time': '09:00',
          'timezone': 'America/New_York',
          'weekdays': [0, 1],
        },
        'ends_at': null,
        'max_runs': 20,
      });
      expect(find.text(l10n.runsOf('0', '20')), findsOneWidget);

      await tap(t, l10n.edit);
      await tap(t, l10n.scheduleWeekly);
      await tap(t, l10n.scheduleMonthly);
      expect(find.text(l10n.scheduleShortMonth), findsOneWidget);
      await tap(t, l10n.save);
      expect(writes.last, {
        'trigger': {
          'kind': 'monthly',
          'time': '09:00',
          'timezone': 'America/New_York',
          'day': 1,
        },
      });
      final nine = formatTimestamp('09:00', lang)!;
      expect(find.text(l10n.monthlyAt('1', nine)), findsOneWidget);
    });

    testWidgets('tap pause, resume, run now and recent runs in $lang', (t) async {
      final calls = <String>[];
      final daily = {
        ...item,
        'trigger': {
          'kind': 'daily',
          'time': '17:08',
          'timezone': 'Europe/Madrid',
        },
      };
      await showPage(t, server((r) async {
        final action = r.url.pathSegments.last;
        if (action == 'capabilities') return response(flags);
        if (action == 'schedules') return response({'schedules': [daily]});
        calls.add('${r.method} $action');
        if (action == 'runs') return response({'runs': [run]});
        return response({
          'schedule': {
            ...daily,
            if (action == 'pause') ...{'status': 'paused', 'next_run_at': null},
          },
          if (action == 'run') 'run': run,
        });
      }), lang);
      final wallTime = formatTimestamp('17:08', lang)!;
      final cadence = es ? 'A diario a las' : 'Daily at';
      expect(find.text('$cadence $wallTime'), findsOneWidget);
      expect(find.textContaining('Europe/Madrid'), findsNothing);
      final next = formatTimestamp(item['next_run_at'], lang)!;
      expect(find.textContaining(next), findsOneWidget);
      expect(
        find.textContaining(
          es ? 'Última ejecución · enviado' : 'Last run · submitted',
        ),
        findsOneWidget,
      );
      await tap(t, es ? 'Pausar' : 'Pause');
      expect(calls, ['POST pause']);
      expect(find.text(es ? 'En pausa' : 'Paused'), findsOneWidget);
      expect(
        find.text(es ? 'Sin próxima ejecución' : 'No upcoming run'),
        findsOneWidget,
      );
      expect(find.textContaining(next), findsNothing);
      await tap(t, es ? 'Reanudar' : 'Resume');
      expect(calls, ['POST pause', 'POST resume']);
      expect(find.text(es ? 'Activa' : 'Active'), findsOneWidget);
      expect(find.textContaining(next), findsOneWidget);
      await tap(t, es ? 'Ejecutar ahora' : 'Run now');
      await tap(t, es ? 'Ejecuciones recientes' : 'Recent runs');
      expect(calls, ['POST pause', 'POST resume', 'POST run', 'GET runs']);
      expect(
        find.text(es ? 'Manual · enviado' : 'Manual · submitted'),
        findsOneWidget,
      );
      expect(find.text(formatTimestamp(run['started_at'], lang)!), findsOneWidget);
      expect(find.textContaining('2026-10-23T'), findsNothing);
    });
  }
}
