import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

enum CarVoiceState { idle, listening, thinking, speaking, error }

String drivingReply(String text) {
  final clean = text.trim().replaceAll(RegExp(r'\s+'), ' ');
  final sentences = RegExp(r'[^.!?。！？]+[.!?。！？]*')
      .allMatches(clean)
      .take(2)
      .map((match) => match[0]!)
      .join()
      .trim();
  if (sentences.length <= 220) return sentences;
  final prefix = sentences.substring(0, 219);
  final space = prefix.lastIndexOf(' ');
  final end = space > 160
      ? space
      : RegExp(r'[\uD800-\uDBFF]$').hasMatch(prefix) ? 218 : 219;
  return '${prefix.substring(0, end)}…';
}

class CarVoiceBridge {
  const CarVoiceBridge();
  static const channel = MethodChannel('dev.blasto.bots_app/car_voice');

  Future<String> start(CarVoiceController controller) async {
    channel.setMethodCallHandler((call) async {
      final args = call.arguments as Map? ?? const {};
      final source = args['source'] as String? ?? 'unknown';
      switch (call.method) {
        case 'template':
          return controller.items;
        case 'command':
          return controller.run(args['command'] as String, source: source);
        default:
          throw MissingPluginException();
      }
    });
    try {
      return await channel.invokeMethod<String>('ready') ?? '';
    } on PlatformException {
      return '';
    } on MissingPluginException {
      return '';
    }
  }

  Future<String> listen(String locale) async =>
      await channel.invokeMethod<String>('listen', {'locale': locale})
          .timeout(const Duration(seconds: 18)) ??
      '';

  Future<void> speak(String text, String locale) =>
      channel.invokeMethod<void>('speak', {'text': text, 'locale': locale})
          .timeout(const Duration(seconds: 30));

  void stop() => channel.setMethodCallHandler(null);
}

class CarVoiceController extends ChangeNotifier {
  CarVoiceController(this.prefs, this.api, {this.bridge = const CarVoiceBridge()})
    : locale = prefs.getString('voice.locale') == 'es' ? 'es' : 'en',
      autoRead = prefs.getBool('voice.read') ?? true;

  final SharedPreferences prefs;
  final Api? api;
  final CarVoiceBridge bridge;
  String locale;
  bool autoRead;
  String platform = '';
  String reply = '';
  CarVoiceState state = CarVoiceState.idle;
  bool _closed = false;
  bool _paused = false;
  bool _approved = false;
  bool get busy => state != CarVoiceState.idle && state != CarVoiceState.error;
  String tr(String en, String es) => locale == 'es' ? es : en;
  String get title => tr('Voice & Car Mode', 'Voz y modo coche');
  Map<String, String> get labels => {
    'ask': tr('Ask my bot', 'Preguntar a mi bot'),
    'status': tr('Read active bot status', 'Leer estado de bots activos'),
    'approvals': tr('Check pending approvals', 'Revisar aprobaciones pendientes'),
    'pause': tr('Pause bot', 'Pausar bot'),
    'resume': tr('Resume bot', 'Reanudar bot'),
  };
  List<Json> get items => [
    for (final entry in labels.entries)
      {'command': entry.key, 'title': entry.value, 'locale': locale},
  ];

  Future<void> start() async {
    platform = await bridge.start(this);
    if (!_closed) notifyListeners();
  }

  void language(String value) {
    if (busy || (value != 'en' && value != 'es')) return;
    locale = value;
    reply = '';
    prefs.setString('voice.locale', value);
    start();
    notifyListeners();
  }

  void readout(bool value) {
    autoRead = value;
    prefs.setBool('voice.read', value);
    notifyListeners();
  }

  void _transition(CarVoiceState next) {
    if (_closed) throw StateError('Session closed');
    state = next;
    notifyListeners();
  }

  Future<void> _say(String text) async {
    reply = drivingReply(text);
    _transition(CarVoiceState.speaking);
    await bridge.speak(reply, locale);
  }

  Future<String> _listen(String prompt) async {
    await _say(prompt);
    _transition(CarVoiceState.listening);
    final words = await bridge.listen(locale);
    _transition(CarVoiceState.thinking);
    return words.trim();
  }

  Future<String> run(String input, {String source = 'phone'}) async {
    if (busy || _closed) return tr('Please wait.', 'Espera un momento.');
    _transition(CarVoiceState.thinking);
    var failed = false;
    var finalReply = false;
    try {
      final words = input == 'listen'
          ? await _listen(tr('What do you need?', '¿Qué necesitas?'))
          : input;
      final command = words.trim().toLowerCase().replaceFirst(RegExp(r'[.!?]+$'), '');
      var key = command;
      var question = '';
      for (final entry in labels.entries) {
        final phrase = entry.value.toLowerCase();
        if (command == phrase) key = entry.key;
        if (entry.key == 'ask' && command.startsWith('$phrase ')) {
          key = 'ask';
          question = words.substring(phrase.length).trim();
        }
      }
      if (key == 'ask' && question.isEmpty) {
        question = await _listen(tr('Ask your question.', 'Haz tu pregunta.'));
      }
      if (!labels.containsKey(key) || (key == 'ask' && question.isEmpty)) {
        reply = tr('Command not recognized.', 'No reconocí el comando.');
        failed = true;
      } else {
        try {
          reply = drivingReply(await _request(key, question));
        } on _Unavailable {
          failed = true;
          reply = tr('Offline. Demo: Atlas is active.',
              'Sin conexión. Demo: Atlas está activo.');
        }
      }
      finalReply = true;
      if (autoRead && source != 'siri') await _say(reply);
    } catch (_) {
      failed = true;
      if (!finalReply) {
        reply = tr('Voice unavailable. Check microphone access.',
            'Voz no disponible. Revisa el permiso del micrófono.');
      }
    } finally {
      if (!_closed) {
        _transition(failed ? CarVoiceState.error : CarVoiceState.idle);
      }
    }
    return reply;
  }

  Future<Json> _post(Json data) async {
    try {
      return await api!.call('car/voice', data: {...data, 'locale': locale})
          .timeout(const Duration(seconds: 8));
    } catch (_) {
      throw const _Unavailable();
    }
  }

  Future<String> _request(String key, String question) async {
    final demo = api == null;
    final result = demo
        ? <String, dynamic>{}
        : await _post({
            'command': switch (key) {
              'pause' => 'preparePause',
              'resume' => 'prepareResume',
              _ => key,
            },
            if (key == 'ask') 'question': question,
          });
    if (key == 'status' || key == 'ask' ||
        (key == 'approvals' && (demo ? _approved : result['token'] == null))) {
      if (!demo) return _answer(result);
      return switch (key) {
        'ask' => tr('Demo. Atlas heard you.', 'Demo. Atlas te escuchó.'),
        'approvals' => tr('Demo. No pending approvals.', 'Demo. Sin aprobaciones pendientes.'),
        _ => _paused
            ? tr('Demo. Atlas is paused.', 'Demo. Atlas está en pausa.')
            : tr('Demo. Atlas is active.', 'Demo. Atlas está activo.'),
      };
    }

    final action = key == 'approvals' ? 'approve' : key;
    final target = demo
        ? (action == 'approve' ? tr('Atlas build', 'compilación de Atlas') : 'Atlas')
        : result['target'];
    final token = result['token'];
    if (target is! String || target.trim().isEmpty || target.length > 64 ||
        RegExp(r'[.!?。！？\r\n]').hasMatch(target) ||
        (!demo && (token is! String || token.isEmpty))) {
      throw const _Unavailable();
    }
    final verb = switch (action) {
      'approve' => tr('Approve', 'Aprobar'),
      'pause' => tr('Pause', 'Pausar'),
      _ => tr('Resume', 'Reanudar'),
    };
    final prefix = demo ? 'Demo — ' : '';
    final answer = await _listen(tr(
      '$prefix$verb $target? Say confirm to proceed.',
      '$prefix¿$verb $target? Di confirmar para continuar.',
    ));
    if (answer.toLowerCase().replaceFirst(RegExp(r'[.!]$'), '') !=
        tr('confirm', 'confirmar')) {
      return tr('Cancelled.', 'Cancelado.');
    }
    if (!demo) {
      try {
        return _answer(await _post({'command': action, 'confirmToken': token}));
      } on _Unavailable {
        return tr('Outcome unknown. Check on your phone when parked.',
            'Resultado desconocido. Revisa el teléfono al estacionar.');
      }
    }
    if (action == 'approve') {
      _approved = true;
    } else {
      _paused = action == 'pause';
    }
    return tr('Demo. Action confirmed.', 'Demo. Acción confirmada.');
  }

  String _answer(Json result) {
    final text = result['reply'];
    if (text is String && drivingReply(text).isNotEmpty) return text;
    throw const _Unavailable();
  }

  @override
  void dispose() {
    _closed = true;
    bridge.stop();
    super.dispose();
  }
}

class _Unavailable implements Exception {
  const _Unavailable();
}
