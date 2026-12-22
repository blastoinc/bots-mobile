// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'localization.dart';
import 'ops_panel.dart';
import 'remote_control.dart';

class CredentialsSheet extends StatefulWidget {
  const CredentialsSheet(
    this.client,
    this.session, {
    required this.canFill,
    super.key,
  });
  final RemoteControlClient client;
  final RemoteSession session;
  final bool Function() canFill;
  @override
  State<CredentialsSheet> createState() => _CredentialsSheetState();
}

class _CredentialsSheetState extends State<CredentialsSheet> {
  String query = '';
  bool busy = false;
  String? error;
  late final sources = [
    for (final one in [false, true])
      widget.client.credentials(session: widget.session, onePassword: one),
  ];

  Future<void> fill(Credential item, List<String> fields) async {
    if (busy) return;
    if (!widget.canFill()) {
      setState(() => error = context.l10n.remoteChanged);
      return;
    }
    setState(() => busy = true);
    try {
      await widget.client.fillCredential(widget.session, item, fields);
      if (mounted) Navigator.pop(context, true);
    } catch (_) {
      if (mounted) {
        setState(() {
          busy = false;
          error = context.l10n.fillError;
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              context.l10n.passwordsSecrets,
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              context.l10n.spaceSeparated(
                widget.session.appName,
                Uri.tryParse(widget.session.url)?.host ?? '',
              ),
            ),
            TextField(
              decoration: InputDecoration(
                labelText: context.l10n.searchLogins,
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            ),
            if (error != null) Text(error!),
            for (final (index, source) in sources.indexed)
              FutureBuilder(
                future: source,
                builder: (context, snapshot) {
                  final name = index == 0
                      ? context.l10n.coreSecrets
                      : context.l10n.onePassword;
                  if (snapshot.hasError) {
                    return Text(context.l10n.sourceUnavailable(name));
                  }
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  final matches = snapshot.requireData.where(
                    (c) => '${c.title} ${c.username}'.toLowerCase().contains(
                      query,
                    ),
                  );
                  if (matches.isEmpty) {
                    return Text(context.l10n.noMatches(name));
                  }
                  return Column(
                    children: [
                      for (final c in matches)
                        Card(
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                StatusPill(
                                  name,
                                  Theme.of(context).colorScheme.primary,
                                ),
                                Text(
                                  c.title,
                                  style: Theme.of(context)
                                      .textTheme
                                      .titleMedium,
                                ),
                                Text(c.username),
                                Wrap(
                                  children: [
                                    for (final (label, fields) in [
                                      if (c.username.isNotEmpty)
                                        (context.l10n.fillUser, ['username']),
                                      if (c.hasPassword)
                                        (
                                          context.l10n.fillPassword,
                                          ['password'],
                                        ),
                                      if (c.hasPassword &&
                                          c.username.isNotEmpty)
                                        (
                                          context.l10n.fillBoth,
                                          ['username', 'password'],
                                        ),
                                      if (c.hasTotp)
                                        (context.l10n.fillTotp, ['totp']),
                                    ])
                                      TextButton(
                                        onPressed: busy
                                            ? null
                                            : () => fill(c, fields),
                                        child: Text(label),
                                      ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  );
                },
              ),
          ],
        ),
      ),
    ),
  );
}

class SecretsSettings extends StatefulWidget {
  const SecretsSettings(this.client, {super.key});
  final RemoteControlClient client;
  @override
  State<SecretsSettings> createState() => _SecretsSettingsState();
}

class _SecretsSettingsState extends State<SecretsSettings> {
  late final status = widget.client.status();
  late Future<List<Credential>> items = widget.client.credentials();
  final label = TextEditingController(), username = TextEditingController();
  bool busy = false;
  String? error;
  @override
  void dispose() {
    label.dispose();
    username.dispose();
    super.dispose();
  }

  Future<void> update([Credential? item]) async {
    if (busy || item == null && label.text.trim().isEmpty) return;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (item == null) {
        await widget.client.addSecret(label.text.trim(), username.text.trim());
        if (!mounted) return;
        label.clear();
        username.clear();
      } else {
        await widget.client.deleteSecret(item.id);
      }
      if (mounted) items = widget.client.credentials();
    } catch (_) {
      if (mounted) error = context.l10n.metadataError;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.l10n.secretsSettings)),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FutureBuilder(
          future: status,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text(context.l10n.onePasswordError);
            }
            final s = snapshot.data;
            if (s == null) return const LinearProgressIndicator();
            return ListTile(
              title: Text(context.l10n.onePassword),
              subtitle: Text(
                [
                  context.l10n.sample(s.mode),
                  context.l10n.label(s.health),
                  s.connectUrl,
                ].where((v) => v.isNotEmpty).join(' · '),
              ),
            );
          },
        ),
        const Divider(),
        Text(
          context.l10n.coreSecrets,
          style: Theme.of(context).textTheme.titleMedium,
        ),
        Text(context.l10n.metadataNotice),
        if (widget.client.api != null) ...[
          TextField(
            controller: label,
            enabled: !busy,
            decoration: InputDecoration(labelText: context.l10n.loginLabel),
          ),
          TextField(
            controller: username,
            enabled: !busy,
            decoration: InputDecoration(labelText: context.l10n.username),
          ),
          FilledButton(
            onPressed: busy ? null : () => update(),
            child: Text(context.l10n.addMetadata),
          ),
        ],
        if (error != null) Text(error!),
        FutureBuilder(
          future: items,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return Text(context.l10n.coreSecretsError);
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            if (snapshot.requireData.isEmpty) {
              return Text(context.l10n.noLogins);
            }
            return Column(
              children: [
                for (final c in snapshot.requireData)
                  ListTile(
                    title: Text(c.title),
                    subtitle: Text(c.username),
                    trailing: IconButton(
                      tooltip: context.l10n.deleteMetadata,
                      icon: const Icon(Icons.delete_outline),
                      onPressed: busy
                          ? null
                          : () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: Text(
                                    context.l10n.confirmDelete(c.title),
                                  ),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: Text(context.l10n.cancel),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(context, true),
                                      child: Text(context.l10n.deleteLabel),
                                    ),
                                  ],
                                ),
                              );
                              if (mounted && confirmed == true) await update(c);
                            },
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
}
