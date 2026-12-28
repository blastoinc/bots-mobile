import 'dart:async';

import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'attachment_widgets.dart';
import 'chat_markdown.dart';
import 'chat_status.dart';
import 'localization.dart';
import 'shared_spaces.dart';

String scopeLabel(BuildContext context, String scope) => switch (scope) {
  'system_wide' => context.l10n.systemWide,
  'shared' => context.l10n.shared,
  _ => context.l10n.workspaceScope,
};

Widget scopeBadge(BuildContext context, String scope) {
  final theme = Theme.of(context);
  return Align(
    alignment: AlignmentDirectional.centerStart,
    child: DecoratedBox(
      decoration: ShapeDecoration(
        color: theme.colorScheme.surfaceContainer,
        shape: const StadiumBorder(),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
        child: Text(
          scopeLabel(context, scope),
          style: theme.textTheme.labelSmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
        ),
      ),
    ),
  );
}

Future<void> _open(BuildContext context, Widget page) =>
    Navigator.of(context).push<void>(MaterialPageRoute(builder: (_) => page));

/// Asks for one line of text.
Future<String?> askText(BuildContext context, String title, String label) {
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
          child: Text(context.l10n.cancel),
        ),
        FilledButton(
          onPressed: () {
            if (value.isNotEmpty) Navigator.pop(context, value);
          },
          child: Text(context.l10n.continueLabel),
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
    this.every,
  });
  final String title;
  final String? backLabel;
  final Future<List<T>> Function() load;
  final Widget Function(T, Submit) tile;
  final Widget Function(Submit)? header, footer;

  /// How often new items are read while the page is open.
  final Duration? every;

  @override
  State<FeedPage<T>> createState() => _FeedPageState<T>();
}

class _FeedPageState<T> extends State<FeedPage<T>> {
  late Future<List<T>> items = widget.load();
  bool busy = false;
  Timer? timer;

  @override
  void initState() {
    super.initState();
    if (widget.every case final every?) {
      timer = Timer.periodic(every, (_) => check());
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    super.dispose();
  }

  /// Reads new items without a spinner or an error.
  Future<void> check() async {
    final state = WidgetsBinding.instance.lifecycleState;
    if (busy || (state != null && state != AppLifecycleState.resumed)) return;
    final shown = items;
    try {
      final next = await widget.load();
      if (!mounted || busy || items != shown) return;
      setState(() {
        items = SynchronousFuture(next);
      });
    } catch (_) {
      // The next check tries again.
    }
  }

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
              context.requestError(e),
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
          tooltip: context.l10n.refresh,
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
            if (busy)
              Padding(
                padding: const EdgeInsets.all(8),
                child: ChatStatus(context.l10n.statusWorking),
              ),
            Expanded(
              child: FutureBuilder<List<T>>(
                future: items,
                builder: (context, snapshot) {
                  // What was read before stays until the next answer.
                  if (snapshot.connectionState != ConnectionState.done &&
                      !snapshot.hasData) {
                    return LoadingRows(label: context.l10n.statusConnecting);
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: TextButton(
                        onPressed: reload,
                        child: Text(context.l10n.loadFailed),
                      ),
                    );
                  }
                  final rows = snapshot.requireData;
                  if (rows.isEmpty) {
                    return Center(child: Text(context.l10n.emptyFeed));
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

Widget _spaceBody(SpaceMessage m) =>
    m.author.isBot ? ChatMarkdown(m.content) : Text(m.content);

/// The messages and participants of one shared chat.
Widget sharedChat(SpacesClient client, SharedSpace space) =>
    _Thread(client, space, pickAttachments);

class SharedSpacesPage extends StatelessWidget {
  const SharedSpacesPage(
    this.client, {
    super.key,
    this.pick = pickAttachments,
  });
  final SpacesClient client;
  final PickAttachments pick;

  @override
  Widget build(BuildContext context) => FeedPage<SharedSpace>(
    context.l10n.sharedSpaces,
    client.spaces,
    (space, submit) => ListTile(
      leading: const Icon(Icons.groups_outlined),
      title: Text(space.name),
      subtitle: scopeBadge(context, space.scope),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => _open(context, _Thread(client, space, pick)),
    ),
    backLabel: context.l10n.personalWorkspace,
    header: (submit) => Wrap(
      children: [
        TextButton.icon(
          icon: const Icon(Icons.add),
          label: Text(context.l10n.newSharedSpace),
          onPressed: () async {
            final name = await askText(
              context,
              context.l10n.newSharedSpace,
              context.l10n.nameLabel,
            );
            if (name != null) await submit(() => client.createSpace(name));
          },
        ),
        TextButton.icon(
          icon: const Icon(Icons.folder_shared_outlined),
          label: Text(context.l10n.projectSharing),
          onPressed: () => _open(context, _projects()),
        ),
      ],
    ),
  );

  Widget _projects() => Builder(
    builder: (context) => FeedPage<SharedProject>(
      context.l10n.sharedWithMe,
      client.sharedProjects,
      (project, submit) => ListTile(
        title: Text(project.name),
        subtitle: SelectableText(
          context.l10n.detailPair(project.id, context.l10n.label(project.role)),
        ),
      ),
      header: (_) => TextButton.icon(
        icon: const Icon(Icons.manage_accounts_outlined),
        label: Text(context.l10n.manageProjects),
        onPressed: () async {
          final id = await askText(
            context,
            context.l10n.manageShares,
            context.l10n.projectId,
          );
          if (id == null || !context.mounted) return;
          await _open(
            context,
            Builder(
              builder: (context) => FeedPage<ProjectShare>(
                context.l10n.projectShares(id),
                () => client.shares(id),
                (share, submit) => ListTile(
                  title: Text(share.email ?? share.userId),
                  subtitle: Text(context.l10n.label(share.role)),
                  trailing: IconButton(
                    icon: const Icon(Icons.person_remove_outlined),
                    tooltip: context.l10n.revokeAccess,
                    onPressed: () =>
                        submit(() => client.revokeShare(id, share.userId)),
                  ),
                ),
                header: (submit) => TextButton.icon(
                  icon: const Icon(Icons.person_add_outlined),
                  label: Text(context.l10n.addViewer),
                  onPressed: () async {
                    final user = await askText(
                      context,
                      context.l10n.shareProject,
                      context.l10n.userId,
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

Widget _identity(BuildContext context, SpaceParticipant p) => Icon(
  p.isBot ? Icons.smart_toy_outlined : Icons.person_outline,
  semanticLabel: p.isBot ? context.l10n.bot : context.l10n.human,
);

class _Thread extends StatefulWidget {
  const _Thread(this.client, this.space, this.pick);
  final SpacesClient client;
  final SharedSpace space;
  final PickAttachments pick;

  @override
  State<_Thread> createState() => _ThreadState();
}

class _ThreadState extends State<_Thread> with AttachmentDraft<_Thread> {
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
      context.l10n.participants,
      () async =>
          (await client.spaces()).firstWhere((s) => s.id == id).participants,
      (p, submit) => ListTile(
        leading: _identity(context, p),
        title: Text(p.displayName),
        subtitle: Text(
          context.l10n.detailPair(
            p.isBot ? context.l10n.bot : context.l10n.human,
            context.l10n.label(p.role),
          ),
        ),
        // The server never removes the owner.
        trailing: p.role == 'owner' || p.id == widget.space.ownerUserId
            ? null
            : IconButton(
                tooltip: context.l10n.removeParticipant,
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
                final value = await askText(
                  context,
                  context.l10n.addParticipant,
                  bot ? context.l10n.botId : context.l10n.sharePerson,
                );
                if (value != null) {
                  await submit(
                    () => client.addParticipant(
                      id,
                      person: bot ? null : value,
                      botId: bot ? value : null,
                    ),
                  );
                }
              },
              child: Text(bot ? context.l10n.addBot : context.l10n.addHuman),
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
      leading: _identity(context, m.author),
      title: Text(m.author.displayName),
      subtitle: m.attachments.isEmpty
          ? _spaceBody(m)
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (m.content.isNotEmpty) _spaceBody(m),
                AttachmentChips(m.attachments, client.api),
              ],
            ),
    ),
    header: (_) => ListTile(
      title: Text(context.l10n.participants),
      subtitle: scopeBadge(context, widget.space.scope),
      trailing: const Icon(Icons.group_outlined),
      onTap: () => _open(context, participants()),
    ),
    every: const Duration(seconds: 6),
    footer: !widget.space.canPost ? null : (submit) => Padding(
      padding: const EdgeInsets.all(12),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          pendingFiles(enabled: !uploading),
          TextField(
            controller: draft,
            minLines: 1,
            maxLines: 4,
            decoration: InputDecoration(
              hintText: context.l10n.messageSpace,
              prefixIcon: attachButton(
                client.api,
                widget.pick,
                enabled: !uploading,
              ),
              suffixIcon: IconButton(
                icon: const Icon(Icons.send),
                tooltip: context.l10n.send,
                onPressed: () {
                  final content = draft.text.trim();
                  if (content.isEmpty && files.isEmpty) return;
                  submit(() async {
                    final ids = await uploadFiles(client.api, spaceId: id);
                    await client.sendMessage(id, content, attachmentIds: ids);
                    if (!mounted) return;
                    if (draft.text.trim() == content) draft.clear();
                    setState(() => files = const []);
                  });
                },
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
