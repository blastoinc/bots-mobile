import 'dart:ui' as ui;

import 'package:bots_mobile/domain.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('host normalization preserves deployment prefixes', () {
    expect(normalize(' Bots.Example.com/// '), 'https://bots.example.com');
    expect(normalize('blasto.yourdomain.com'), 'https://blasto.yourdomain.com');
    expect(
      normalize('https://bots.example.workers.dev:443/team/'),
      'https://bots.example.workers.dev/team',
    );
    for (final s in [
      '',
      'http://example.com',
      'https://user@example.com',
      'bad server.com',
      'a..dev',
      '-a.dev',
      'a.dev?token=x',
      'a.dev#x',
      'a.dev:65536',
      'https://',
      'not-a-host',
    ]) {
      expect(() => normalize(s), throwsFormatException, reason: s);
    }
  });
  test('dominant color ignores transparency and minority pixels', () async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(
      const Rect.fromLTWH(0, 0, 24, 48),
      Paint()..color = const Color(0xffcc4422),
    );
    canvas.drawRect(
      const Rect.fromLTWH(24, 0, 8, 48),
      Paint()..color = Colors.green,
    );
    final image = await recorder.endRecording().toImage(48, 48);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    expect(
      await dominant(bytes!.buffer.asUint8List()),
      const Color(0xffc84828),
    );
    image.dispose();
  });
  test('icon seeds and bubble contrast', () {
    expect(
      Chat('a', 'A', '', instructions: 'code').color,
      isNot(Chat('a', 'A', '', instructions: 'write').color),
    );
    for (final color in [Colors.black, Colors.white, ...Colors.primaries]) {
      for (final dark in [true, false]) {
        final b = bubble(color, dark);
        final values = [b.bg.computeLuminance(), b.text.computeLuminance()]
          ..sort();
        expect(
          (values.last + .05) / (values.first + .05),
          greaterThanOrEqualTo(4.5),
        );
        expect(b.border, isNot(b.bg));
      }
    }
  });
}
