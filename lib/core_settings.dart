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
