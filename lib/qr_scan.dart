import 'dart:io' show Platform;

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'localization.dart';

const qrScanChannel = MethodChannel('dev.blasto.bots_app/qr');

/// Opens the camera scanner, with a paste field for tests and emulators.
Future<String?> scanQrCode(BuildContext context) {
  return Navigator.of(context).push<String>(
    MaterialPageRoute(builder: (_) => const QrScanPage()),
  );
}

Future<String?> nativeQrScan({String cancel = 'Cancel'}) async {
  if (Platform.environment['FLUTTER_TEST'] == 'true') return null;
  try {
    return await qrScanChannel.invokeMethod<String>('scan', {'cancel': cancel});
  } on MissingPluginException {
    return null;
  } on PlatformException {
    return null;
  }
}

class QrScanPage extends StatefulWidget {
  const QrScanPage({super.key});
  @override
  State<QrScanPage> createState() => _QrScanPageState();
}

class _QrScanPageState extends State<QrScanPage> {
  final paste = TextEditingController();
  bool scanning = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => useCamera());
  }

  @override
  void dispose() {
    paste.dispose();
    super.dispose();
  }

  Future<void> useCamera() async {
    if (scanning) return;
    setState(() => scanning = true);
    final value = await nativeQrScan(cancel: context.l10n.cancel);
    if (!mounted) return;
    setState(() => scanning = false);
    if (value != null && value.trim().isNotEmpty) {
      Navigator.of(context).pop(value.trim());
    }
  }

  void submit() {
    final value = paste.text.trim();
    if (value.isEmpty) return;
    Navigator.of(context).pop(value);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return Scaffold(
      appBar: AppBar(title: Text(l10n.scanQrCode)),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 14,
            children: [
              FilledButton(
                onPressed: scanning ? null : useCamera,
                child: Text(l10n.useCamera),
              ),
              TextField(
                controller: paste,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                autocorrect: false,
                onSubmitted: (_) => submit(),
                decoration: InputDecoration(labelText: l10n.pasteQr),
              ),
              FilledButton(
                onPressed: submit,
                child: Text(l10n.continueLabel),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
