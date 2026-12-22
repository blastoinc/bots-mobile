import 'dart:ui' show Locale;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'core/i18n/languages.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';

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
    : locale = normalizeLanguage(prefs.getString('voice.locale')) ?? defaultLanguage,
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
  AppLocalizations get strings => lookupAppLocalizations(Locale(locale));
  String get title => strings.carTitle;
  Map<String, String> get labels => {
    'ask': strings.carAsk,
    'status': strings.carStatus,
    'approvals': strings.carApprovals,
    'pause': strings.carPause,
    'resume': strings.carResume,
  };
  List<Json> get items => [
    for (final entry in labels.entries)
      {'command': entry.key, 'title': entry.value, 'locale': locale},
  ];

  String? _appLanguage;

  void useAppLanguage(String value) {
    final first = _appLanguage == null;
    _appLanguage = normalizeLanguage(value) ?? defaultLanguage;
    // Keep the prompt and confirmation in the same language throughout a command.
    if (busy) return;
    final next = normalizeLanguage(prefs.getString('voice.locale')) ?? _appLanguage!;
    if (!first && next == locale) return;
    locale = next;
    reply = '';
    start();
  }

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
    if (busy || _closed) return strings.carWait;
    _transition(CarVoiceState.thinking);
    var failed = false;
    var finalReply = false;
    try {
      final words = input == 'listen'
          ? await _listen(strings.carCommandPrompt)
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
        question = await _listen(strings.carQuestionPrompt);
      }
      if (!labels.containsKey(key) || (key == 'ask' && question.isEmpty)) {
        reply = strings.carUnknown;
        failed = true;
      } else {
        try {
          reply = drivingReply(await _request(key, question));
        } on _Unavailable {
          failed = true;
          reply = strings.carOffline;
        }
      }
      finalReply = true;
      if (autoRead && source != 'siri') await _say(reply);
    } catch (_) {
      failed = true;
      if (!finalReply) {
        reply = strings.carUnavailable;
      }
    } finally {
      if (!_closed) {
        _transition(failed ? CarVoiceState.error : CarVoiceState.idle);
        if (_appLanguage case final language?) useAppLanguage(language);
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
        'ask' => strings.carDemoHeard,
        'approvals' => strings.carDemoEmpty,
        _ => _paused
            ? strings.carDemoPaused
            : strings.carDemoActive,
      };
    }

    final action = key == 'approvals' ? 'approve' : key;
    final target = demo
        ? (action == 'approve' ? strings.carBuild : 'Atlas')
        : result['target'];
    final token = result['token'];
    if (target is! String || target.trim().isEmpty || target.length > 64 ||
        RegExp(r'[.!?。！？\r\n]').hasMatch(target) ||
        (!demo && (token is! String || token.isEmpty))) {
      throw const _Unavailable();
    }
    final verb = switch (action) {
      'approve' => strings.carApproveVerb,
      'pause' => strings.carPauseVerb,
      _ => strings.carResumeVerb,
    };
    final prompt = strings.carConfirmation(verb, target);
    final answer = await _listen(demo ? strings.carDemoPrompt(prompt) : prompt);
    if (answer.toLowerCase().replaceFirst(RegExp(r'[.!]$'), '') !=
        strings.carConfirm) {
      return strings.carCancelled;
    }
    if (!demo) {
      try {
        return _answer(await _post({'command': action, 'confirmToken': token}));
      } on _Unavailable {
        return strings.carOutcomeUnknown;
      }
    }
    if (action == 'approve') {
      _approved = true;
    } else {
      _paused = action == 'pause';
    }
    return strings.carDemoConfirmed;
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
