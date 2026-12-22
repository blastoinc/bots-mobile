// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'remote_control.dart';
import 'ops_panel.dart';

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
      setState(
        () => error = 'The remote view changed. Reopen Passwords & Secrets.',
      );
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
          error = 'Could not fill. Check control and try again.';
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
              'Passwords & Secrets',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            Text(
              '${widget.session.appName} ${Uri.tryParse(widget.session.url)?.host ?? ''}',
            ),
            TextField(
              decoration: const InputDecoration(
                labelText: 'Search logins',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (v) => setState(() => query = v.trim().toLowerCase()),
            ),
            if (error != null) Text(error!),
            for (final (index, source) in sources.indexed)
              FutureBuilder(
                future: source,
                builder: (context, snapshot) {
                  final name = index == 0 ? 'Core Secrets' : '1Password';
                  if (snapshot.hasError) return Text('$name unavailable');
                  if (!snapshot.hasData) return const LinearProgressIndicator();
                  final matches = snapshot.requireData.where(
                    (c) => '${c.title} ${c.username}'.toLowerCase().contains(
                      query,
                    ),
                  );
                  if (matches.isEmpty) return Text('No matches in $name');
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
                                        ('Fill User', ['username']),
                                      if (c.hasPassword)
                                        ('Fill Password', ['password']),
                                      if (c.hasPassword &&
                                          c.username.isNotEmpty)
                                        ('Fill Both', ['username', 'password']),
                                      if (c.hasTotp) ('Fill TOTP', ['totp']),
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
      error = 'Unable to update metadata.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('1Password & Core Secrets')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        FutureBuilder(
          future: status,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Text('1Password status unavailable');
            }
            final s = snapshot.data;
            if (s == null) return const LinearProgressIndicator();
            return ListTile(
              title: const Text('1Password'),
              subtitle: Text(
                [
                  s.mode,
                  s.health,
                  s.connectUrl,
                ].where((v) => v.isNotEmpty).join(' · '),
              ),
            );
          },
        ),
        const Divider(),
        Text('Core Secrets', style: Theme.of(context).textTheme.titleMedium),
        const Text(
          'Enter metadata only. Keep passwords and codes on the server.',
        ),
        if (widget.client.api != null) ...[
          TextField(
            controller: label,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Login label'),
          ),
          TextField(
            controller: username,
            enabled: !busy,
            decoration: const InputDecoration(labelText: 'Username'),
          ),
          FilledButton(
            onPressed: busy ? null : () => update(),
            child: const Text('Add metadata'),
          ),
        ],
        if (error != null) Text(error!),
        FutureBuilder(
          future: items,
          builder: (context, snapshot) {
            if (snapshot.hasError) {
              return const Text('Core Secrets unavailable');
            }
            if (!snapshot.hasData) return const LinearProgressIndicator();
            if (snapshot.requireData.isEmpty) {
              return const Text('No saved logins');
            }
            return Column(
              children: [
                for (final c in snapshot.requireData)
                  ListTile(
                    title: Text(c.title),
                    subtitle: Text(c.username),
                    trailing: IconButton(
                      tooltip: 'Delete metadata',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: busy
                          ? null
                          : () async {
                              final confirmed = await showDialog<bool>(
                                context: context,
                                builder: (context) => AlertDialog(
                                  title: Text('Delete ${c.title}?'),
                                  actions: [
                                    TextButton(
                                      onPressed: () => Navigator.pop(context),
                                      child: const Text('Cancel'),
                                    ),
                                    FilledButton(
                                      onPressed: () =>
                                          Navigator.pop(context, true),
                                      child: const Text('Delete'),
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
