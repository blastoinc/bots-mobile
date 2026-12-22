// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'shared_spaces.dart';

String scopeLabel(String scope) => switch (scope) {
  'system_wide' => 'System-Wide',
  'shared' => 'Shared',
  _ => 'Workspace',
};

Widget scopeBadge(String scope) => Align(
  alignment: Alignment.centerLeft,
  child: Badge(label: Text(scopeLabel(scope))),
);

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

Future<String?> _input(BuildContext context, String title, String label) {
  var value = '';
  return showDialog<String>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(title),
      content: TextField(
        autofocus: true,
        decoration: InputDecoration(labelText: label),
        onChanged: (s) => value = s.trim(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () {
            if (value.isNotEmpty) Navigator.pop(context, value);
          },
          child: const Text('Continue'),
        ),
      ],
    ),
  );
}

typedef Submit = Future<void> Function(Future<void> Function() action);

class FeedPage<T> extends StatefulWidget {
  const FeedPage(
    this.title,
    this.load,
    this.tile, {
    super.key,
    this.header,
    this.footer,
    this.backLabel,
  });
  final String title;
  final String? backLabel;
  final Future<List<T>> Function() load;
  final Widget Function(T, Submit) tile;
  final Widget Function(Submit)? header, footer;

  @override
  State<FeedPage<T>> createState() => _FeedPageState<T>();
}

class _FeedPageState<T> extends State<FeedPage<T>> {
  late Future<List<T>> items = widget.load();
  bool busy = false;

  void reload() {
    setState(() {
      items = widget.load();
    });
  }

  Future<void> submit(Future<void> Function() action) async {
    if (busy || !mounted) return;
    setState(() => busy = true);
    try {
      await action();
      if (mounted) reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException ? e.message : 'Request failed. Try again.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.title),
      actions: [
        IconButton(
          tooltip: 'Refresh',
          onPressed: busy ? null : reload,
          icon: const Icon(Icons.refresh),
        ),
      ],
    ),
    body: SafeArea(
      child: AbsorbPointer(
        absorbing: busy,
        child: Column(
          children: [
            if (widget.backLabel != null)
              ListTile(
                leading: const Icon(Icons.person_outline),
                title: Text(widget.backLabel!),
                onTap: () => Navigator.pop(context),
              ),
            ?widget.header?.call(submit),
            if (busy) const LinearProgressIndicator(),
            Expanded(
              child: FutureBuilder<List<T>>(
                future: items,
                builder: (context, snapshot) {
                  if (snapshot.connectionState != ConnectionState.done) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: reload,
                        child: const Text('Could not load data. Retry'),
                      ),
                    );
                  }
                  final rows = snapshot.requireData;
                  if (rows.isEmpty) {
                    return const Center(child: Text('Nothing here yet'));
                  }
                  return ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (_, i) => widget.tile(rows[i], submit),
                  );
                },
              ),
            ),
            ?widget.footer?.call(submit),
          ],
        ),
      ),
    ),
  );
}

class SharedSpacesPage extends StatelessWidget {
  const SharedSpacesPage(this.client, {super.key});
  final SpacesClient client;

  @override
  Widget build(BuildContext context) => FeedPage<SharedSpace>(
    'Shared Spaces',
    client.spaces,
    (space, submit) => ListTile(
      leading: const Icon(Icons.groups_outlined),
      title: Text(space.name),
      subtitle: scopeBadge(space.scope),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(context, _Thread(client, space)),
    ),
    backLabel: 'Personal Workspace',
    header: (submit) => Wrap(
      children: [
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: const Text('New space'),
          onPressed: () async {
            final name = await _input(context, 'New shared space', 'Name');
            if (name != null) await submit(() => client.createSpace(name));
          },
        ),
        TextButton.icon(
          icon: const Icon(Icons.folder_shared_outlined),
          label: const Text('Project sharing'),
          onPressed: () => _open(context, _projects()),
        ),
      ],
    ),
  );

  Widget _projects() => Builder(
    builder: (context) => FeedPage<SharedProject>(
      'Shared with me',
      client.sharedProjects,
      (project, submit) => ListTile(
        title: Text(project.name),
        subtitle: SelectableText('${project.id} · ${project.role}'),
      ),
      header: (_) => TextButton.icon(
        icon: const Icon(Icons.manage_accounts_outlined),
        label: const Text('Manage my project shares'),
        onPressed: () async {
          final id = await _input(context, 'Manage shares', 'Project ID');
          if (id == null || !context.mounted) return;
          await _open(
            context,
            Builder(
              builder: (context) => FeedPage<ProjectShare>(
                'Shares · $id',
                () => client.shares(id),
                (share, submit) => ListTile(
                  title: Text(share.email ?? share.userId),
                  subtitle: Text(share.role),
                  trailing: IconButton(
                    icon: const Icon(Icons.person_remove_outlined),
                    tooltip: 'Revoke access',
                    onPressed: () =>
                        submit(() => client.revokeShare(id, share.userId)),
                  ),
                ),
                header: (submit) => TextButton.icon(
                  icon: const Icon(Icons.person_add_outlined),
                  label: const Text('Add viewer'),
                  onPressed: () async {
                    final user = await _input(
                      context,
                      'Share project',
                      'User ID',
                    );
                    if (user != null) {
                      await submit(() => client.shareProject(id, user));
                    }
                  },
                ),
              ),
            ),
          );
        },
      ),
    ),
  );
}

Widget _identity(SpaceParticipant p) => Icon(
  p.isBot ? Icons.smart_toy_outlined : Icons.person_outline,
  semanticLabel: p.isBot ? 'Bot' : 'Human',
);

class _Thread extends StatefulWidget {
  const _Thread(this.client, this.space);
  final SpacesClient client;
  final SharedSpace space;

  @override
  State<_Thread> createState() => _ThreadState();
}

class _ThreadState extends State<_Thread> {
  final draft = TextEditingController();
  SpacesClient get client => widget.client;
  String get id => widget.space.id;

  @override
  void dispose() {
    draft.dispose();
    super.dispose();
  }

  Widget participants() => Builder(
    builder: (context) => FeedPage<SpaceParticipant>(
      'Participants',
      () async =>
          (await client.spaces()).firstWhere((s) => s.id == id).participants,
      (p, submit) => ListTile(
        leading: _identity(p),
        title: Text(p.displayName),
        subtitle: Text("${p.isBot ? 'Bot' : 'Human'} · ${p.role}"),
        trailing: p.role == 'owner'
            ? null
            : IconButton(
                tooltip: 'Remove participant',
                icon: const Icon(Icons.remove_circle_outline),
                onPressed: () =>
                    submit(() => client.removeParticipant(id, p.id)),
              ),
      ),
      header: (submit) => Wrap(
        children: [
          for (final bot in [false, true])
            TextButton(
              onPressed: () async {
                final value = await _input(
                  context,
                  'Add participant',
                  bot ? 'Bot ID' : 'Email',
                );
                if (value != null) {
                  await submit(
                    () => client.addParticipant(
                      id,
                      email: bot ? null : value,
                      botId: bot ? value : null,
                    ),
                  );
                }
              },
              child: Text(bot ? 'Add bot' : 'Add human'),
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => FeedPage<SpaceMessage>(
    widget.space.name,
    () async {
      final rows = await client.messages(id);
      rows.sort(
        (a, b) => (b.createdAt?.millisecondsSinceEpoch ?? 0).compareTo(
          a.createdAt?.millisecondsSinceEpoch ?? 0,
        ),
      );
      return rows;
    },
    (m, submit) => ListTile(
      leading: _identity(m.author),
      title: Text(m.author.displayName),
      subtitle: Text(m.content),
    ),
    header: (_) => ListTile(
      title: const Text('Participants'),
      subtitle: scopeBadge(widget.space.scope),
      trailing: const Icon(Icons.group_outlined),
      onTap: () => _open(context, participants()),
    ),
    footer: (submit) => Padding(
      padding: const EdgeInsets.all(12),
      child: TextField(
        controller: draft,
        minLines: 1,
        maxLines: 4,
        decoration: InputDecoration(
          hintText: 'Message this space',
          suffixIcon: IconButton(
            icon: const Icon(Icons.send),
            tooltip: 'Send',
            onPressed: () {
              final content = draft.text.trim();
              if (content.isEmpty) return;
              submit(() async {
                await client.sendMessage(id, content);
                if (mounted && draft.text.trim() == content) draft.clear();
              });
            },
          ),
        ),
      ),
    ),
  );
}
