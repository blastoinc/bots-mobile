import 'package:flutter/services.dart';

// DateTime.timeZoneName may be an abbreviation with no daylight saving rules.
const _channel = MethodChannel('dev.blasto.bots_app/timezone');

Future<String?> deviceTimezone() async {
  try {
    final zone = await _channel.invokeMethod<String>('identifier');
    return zone == null || zone.isEmpty ? null : zone;
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}
