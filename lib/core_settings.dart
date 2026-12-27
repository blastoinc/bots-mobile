// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import 'ai_keys.dart';
import 'app_switcher.dart';
import 'domain.dart';
import 'localization.dart';

/// Settings that Blasto Core manages for a connected workspace.
class CoreSettings extends StatefulWidget {
  const CoreSettings(
    this.api,
    this.switcher, {
    super.key,
    this.userId,
    this.managesGlobalKeys = false,
    this.launch = launchUrl,
  });
  final Api api;
  final SwitcherController switcher;
  final String? userId;
  final bool managesGlobalKeys;
  final Future<bool> Function(Uri, {required LaunchMode mode}) launch;

  @override
  State<CoreSettings> createState() => _CoreSettingsState();
}

class _CoreSettingsState extends State<CoreSettings> {
  late final Future<Json> license = widget.api.call('license/status');

  String licenseText(AsyncSnapshot<Json> snapshot) {
    if (snapshot.connectionState != ConnectionState.done) return '';
    final status = snapshot.data;
    if (status == null || status['valid'] != true) {
      return context.l10n.licenseUnavailable;
    }
    if (status['mode'] == 'self_hosted') return context.l10n.licenseSelfHosted;
    // A valid license is always active.
    return [
      status['plan'],
      context.l10n.licenseActive,
    ].whereType<String>().join(' · ');
  }

  Future<void> open(Uri url) async {
    try {
      if (await widget.launch(url, mode: LaunchMode.inAppBrowserView)) return;
    } catch (_) {
      // Explained below.
    }
    if (mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(context.l10n.unreachable)));
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    // Known only when the workspace shares its Blasto Core address.
    final core = widget.switcher.apps
        .where((app) => app.id == 'core')
        .firstOrNull
        ?.web;
    final external = core == null ? null : const Icon(Icons.open_in_new);
    return Column(
      children: [
        ListTile(
          title: Text(l10n.aiKeys),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => Navigator.of(context).push(
            MaterialPageRoute<void>(
              builder: (_) => AiKeysPage(
                widget.api,
                managesGlobalKeys: widget.managesGlobalKeys,
              ),
            ),
          ),
        ),
        if (widget.userId case final id?)
          ListTile(title: Text(l10n.yourAccount), subtitle: SelectableText(id)),
        FutureBuilder(
          future: license,
          builder: (context, snapshot) => ListTile(
            title: Text(l10n.licenseTitle),
            subtitle: Text(licenseText(snapshot)),
          ),
        ),
        ListTile(
          title: Text(l10n.machines),
          subtitle: Text(l10n.machinesHint),
          trailing: external,
          onTap: core == null ? null : () => open(core.resolve('/#machines')),
        ),
        ListTile(
          title: Text(l10n.moreInCore),
          trailing: external,
          onTap: core == null ? null : () => open(core),
        ),
      ],
    );
  }
}
