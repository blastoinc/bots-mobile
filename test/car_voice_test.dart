import 'dart:async';
import 'dart:convert';

import 'package:bots_mobile/car_voice.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/main.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = CarVoiceBridge.channel;
  final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late SharedPreferences prefs;
  late CarVoiceController voice;
  late List<String> speech;
  late List<String> transcripts;

  Future<Object?> native(String method, String source, [String command = '']) {
    final response = Completer<Object?>();
    final call = MethodCall(method, {
      'source': source,
      'command': command,
      'confirmed': true,
    });
    messenger.handlePlatformMessage(
      channel.name,
      channel.codec.encodeMethodCall(call),
      (data) => response.complete(channel.codec.decodeEnvelope(data!)),
    );
    return response.future;
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    prefs = await SharedPreferences.getInstance();
    speech = [];
    transcripts = [];
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'ready':
          return 'Android Auto';
        case 'speak':
          speech.add(call.arguments['text'] as String);
          return null;
        case 'listen':
          if (transcripts.isEmpty) throw PlatformException(code: 'denied');
          return transcripts.removeAt(0);
        default:
          throw MissingPluginException();
      }
    });
    voice = CarVoiceController(prefs, null);
    await voice.start();
  });

  tearDown(() {
    voice.dispose();
    messenger.setMockMethodCallHandler(channel, null);
  });

  test('speech uses at most two sentences and 220 UTF-16 units', () {
    expect(drivingReply('  One!\n Two? Three.'), 'One! Two?');
    expect(drivingReply('Uno.Dos.Tres.'), 'Uno.Dos.');
    final long = drivingReply('${'x' * 218}😀more');
    expect(long.length, lessThanOrEqualTo(220));
    expect(long, '${'x' * 218}…');
  });

  for (final source in ['carPlay', 'androidAuto', 'siri']) {
    test('$source gets localized templates and replies without duplicate Siri speech', () async {
      final rows = await native('template', source) as List;
      expect(rows.map((row) => row['command']), voice.labels.keys);
      expect(await native('command', source, 'Read active bot status'),
          'Demo. Atlas is active.');
      expect(speech.length, source == 'siri' ? 0 : 1);
      voice.language('es');
      final spanish = await native('template', source) as List;
      expect(spanish.first['title'], 'Preguntar a mi bot');
      expect(await native('command', source, 'Leer estado de bots activos'),
          'Demo. Atlas está activo.');
    });
  }

  test('voice follows the app until a voice language is selected', () {
    voice.useAppLanguage('es-MX');
    expect(voice.title, 'Voz y modo coche');
    expect(prefs.containsKey('voice.locale'), isFalse);
    voice.language('en');
    voice.useAppLanguage('es');
    expect(voice.title, 'Voice & Car Mode');
  });

  test('microphone captures Spanish questions and visits each session state', () async {
    final states = <CarVoiceState>[];
    voice.addListener(() => states.add(voice.state));
    voice.language('es');
    transcripts.add('Preguntar a mi bot cómo va');
    expect(await voice.run('listen'), 'Demo. Atlas escuchó su pregunta.');
    expect(states, containsAllInOrder([
      CarVoiceState.speaking,
      CarVoiceState.listening,
      CarVoiceState.thinking,
      CarVoiceState.speaking,
      CarVoiceState.idle,
    ]));
    expect(speech.first, '¿Qué necesita?');
  });

  test('only a fresh spoken confirmation submits the matching approval token', () async {
    final calls = <Json>[];
    voice.dispose();
    final api = Api('https://example.org', 'Bearer test', MockClient((request) async {
      expect(request.headers['Authorization'], 'Bearer test');
      expect(request.url.path, '/api/car/voice');
      final data = jsonDecode(request.body) as Json;
      calls.add(data);
      return http.Response(jsonEncode(data['command'] == 'approve'
          ? {'reply': 'Approved. Done. Extra.'}
          : {'target': 'Atlas build', 'token': 'once'}), 200);
    }));
    voice = CarVoiceController(prefs, api);
    await voice.start();
    voice.readout(false);
    expect(await native('command', 'carPlay', 'confirm'), contains('not recognized'));
    expect(calls, isEmpty);
    transcripts.addAll(['do not confirm', 'confirm']);
    expect(await native('command', 'siri', 'approvals'), 'Cancelled.');
    expect(calls, hasLength(1));
    expect(await native('command', 'androidAuto', 'approvals'), 'Approved. Done.');
    expect(calls.last, {'command': 'approve', 'confirmToken': 'once', 'locale': 'en'});
    expect(speech, hasLength(2));
    expect(speech.first, contains('Approve Atlas build'));
    await voice.run('approvals');
    expect(voice.state, CarVoiceState.error);
    expect(calls.where((call) => call['command'] == 'approve'), hasLength(1));
  });

  test('failed write reports uncertainty and never retries', () async {
    final commands = <String>[];
    voice.dispose();
    final client = MockClient((request) async {
      final body = jsonDecode(request.body) as Json;
      commands.add(body['command'] as String);
      if (commands.length == 1) {
        return http.Response('{"target":"Atlas","token":"one"}', 200);
      }
      return http.Response('', 503);
    });
    voice = CarVoiceController(prefs, Api('https://example.org', 'test', client));
    transcripts.add('confirm');
    expect(await voice.run('pause'), contains('Outcome unknown'));
    expect(commands, ['preparePause', 'pause']);
  });

  test('confirmation cannot be shared across concurrent sessions', () async {
    transcripts.add('confirm');
    final approval = voice.run('approvals');
    expect(await voice.run('resume'), 'Please wait.');
    expect(await approval, 'Demo. Action confirmed.');
    expect(await voice.run('approvals'), contains('No pending approvals'));
    expect(transcripts, isEmpty);
  });

  test('Spanish confirmations gate pause and resume independently', () async {
    voice.language('es');
    transcripts.addAll(['confirmar', 'no', 'Confirmar.']);
    await voice.run('Pausar bot');
    expect(speech.first, 'Demo · ¿Pausar Atlas? Diga confirmar para continuar.');
    expect(await voice.run('status'), contains('en pausa'));
    expect(await voice.run('resume'), 'Cancelado.');
    expect(await voice.run('status'), contains('en pausa'));
    await voice.run('Reanudar bot');
    expect(await voice.run('status'), contains('activo'));
  });

  test('unreachable server gives a labelled demo and never requests consent', () async {
    voice.dispose();
    voice = CarVoiceController(prefs, Api('https://example.org', 'test',
        MockClient((_) async => http.Response('', 503))));
    voice.language('es');
    expect(await voice.run('approvals'), contains('Sin conexión'));
    expect(voice.state, CarVoiceState.error);
    expect(speech.single, contains('Demo'));
  });

  testWidgets('phone controls persist language and readout and run commands', (tester) async {
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(1100, 1000);
    addTearDown(tester.view.reset);
    await prefs.setBool('preview', true);
    await tester.pumpWidget(Bots(prefs));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Voice & Car Mode'));
    await tester.tap(find.text('Voice & Car Mode'));
    await tester.pumpAndSettle();
    expect(find.text('Voice & Car Mode'), findsOneWidget);
    expect(find.text('Android Auto'), findsOneWidget);
    await tester.tap(find.text('Spanish'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Leer respuestas en voz alta'));
    await tester.pumpAndSettle();
    expect(prefs.getBool('voice.read'), isFalse);
    expect(prefs.getString('voice.locale'), 'es');
    await tester.tap(find.text('Leer estado de bots activos'));
    await tester.pumpAndSettle();
    expect(find.text('Demo. Atlas está activo.'), findsOneWidget);
    expect(speech, isEmpty);
  });
}
