// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';
import 'localization.dart';

class VibeProject {
  VibeProject.fromJson(Json j)
    : id = j['id'],
      name = j['name'],
      repo = j['repo'] ?? '',
      subProjects = [
        for (final p in j['subProjects'] ?? []) p is String ? p : p['name'],
      ],
      lastSyncedAt = DateTime.tryParse(j['lastSyncedAt'] ?? '');

  final String id, name, repo;
  final List<String> subProjects;
  final DateTime? lastSyncedAt;
}

class VibeSyncClient {
  VibeSyncClient(this.api);
  final Api? api;
  String linkKey(String threadId) => "vibe:${api?.url ?? 'demo'}:$threadId";
  final previewItems = <Json>[];

  Future<List<VibeProject>> projects() async {
    final data =
        await api?.call('vibe/projects') ??
        {
          'projects': [
            {
              'id': 'bots',
              'name': 'Blasto Bots',
              'repo': 'blastoinc/bots',
              'subProjects': ['Mobile'],
            },
            {'id': 'core', 'name': 'Core', 'repo': 'blastoinc/core'},
          ],
        };
    return [for (final p in data['projects']) VibeProject.fromJson(p)];
  }

  Future<void> createItem({
    required String projectId,
    required String title,
    required String description,
    required String sourceThreadId,
  }) async {
    final data = {
      'projectId': projectId,
      'title': title,
      'description': description,
      'sourceThreadId': sourceThreadId,
    };
    if (api == null) {
      previewItems.add(data);
    } else {
      await api!.call('vibe/items', data: data);
    }
  }

  Future<void> sync(String projectId, String threadId) async {
    await api?.call(
      'vibe/sync',
      data: {'projectId': projectId, 'threadId': threadId},
    );
  }
}

class VibeContextBar extends StatefulWidget {
  const VibeContextBar(
    this.client,
    this.prefs,
    this.threadId,
    this.messages, {
    super.key,
  });
  final VibeSyncClient client;
  final SharedPreferences prefs;
  final String threadId;
  final List<Message> messages; // Newest first.

  @override
  State<VibeContextBar> createState() => _VibeContextBarState();
}

class _VibeContextBarState extends State<VibeContextBar> {
  String get linkKey => widget.client.linkKey(widget.threadId);
  late Future<List<VibeProject>> projects = widget.client.projects();
  bool busy = false, synced = false;

  Future<void> run(Future<void> Function() action, String confirmation) async {
    setState(() => busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              widget.client.api == null
                  ? context.l10n.previewResult(confirmation)
                  : confirmation,
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.l10n.vibeError)));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> create(VibeProject project) async {
    final recent = widget.messages.take(4);
    var description = recent
        .toList()
        .reversed
        .map(
          (m) =>
              '${m.sender == 'You' ? context.l10n.you : m.sender}: ${context.messageText(m, widget.client.api == null)}',
        )
        .join('\n');
    var title = recent.isEmpty
        ? ''
        : context
              .messageText(recent.first, widget.client.api == null)
              .trim()
              .split('\n')
              .first;
    title = String.fromCharCodes(title.runes.take(90));
    final form = GlobalKey<FormState>();
    final submit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text(context.l10n.createIn(project.name)),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: title,
                decoration: InputDecoration(labelText: context.l10n.titleLabel),
                validator: (s) =>
                    s!.trim().isEmpty ? context.l10n.enterTitle : null,
                onChanged: (s) => title = s.trim(),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: description,
                minLines: 3,
                maxLines: 5,
                decoration: InputDecoration(
                  labelText: context.l10n.description,
                ),
                onChanged: (s) => description = s,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: Text(context.l10n.create),
          ),
        ],
      ),
    );
    if (submit == true && mounted) {
      await run(
        () => widget.client.createItem(
          projectId: project.id,
          title: title,
          description: description,
          sourceThreadId: widget.threadId,
        ),
        context.l10n.created,
      );
    }
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<List<VibeProject>>(
    future: projects,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return TextButton(
          onPressed: () => setState(() => projects = widget.client.projects()),
          child: Text(context.l10n.retryProjects),
        );
      }
      final options = snapshot.data;
      if (options == null) return const LinearProgressIndicator();
      if (options.isEmpty) return Text(context.l10n.noProjects);
      final id = widget.prefs.getString(linkKey);
      final project = options.where((p) => p.id == id).firstOrNull;
      final colors = Theme.of(context).colorScheme;
      return Wrap(
        crossAxisAlignment: WrapCrossAlignment.center,
        alignment: WrapAlignment.center,
        spacing: 6,
        children: [
          SizedBox(
            width: 156,
            child: DropdownButton<VibeProject>(
              isExpanded: true,
              underline: const SizedBox(),
              value: project,
              hint: Text(context.l10n.linkProject),
              items: [
                for (final p in options)
                  DropdownMenuItem(
                    value: p,
                    child: Text(p.name, overflow: TextOverflow.ellipsis),
                  ),
              ],
              onChanged: busy
                  ? null
                  : (p) {
                      widget.prefs.setString(linkKey, p!.id);
                      setState(() => synced = false);
                    },
            ),
          ),
          if (project != null)
            IconButton(
              tooltip: context.l10n.unlinkProject,
              icon: const Icon(Icons.link_off),
              onPressed: busy
                  ? null
                  : () {
                      widget.prefs.remove(linkKey);
                      setState(() => synced = false);
                    },
            ),
          DecoratedBox(
            decoration: ShapeDecoration(
              shape: const StadiumBorder(),
              color: synced
                  ? colors.tertiaryContainer
                  : colors.surfaceContainerHighest,
            ),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
              child: Text(
                project == null
                    ? context.l10n.unlinked
                    : synced
                    ? context.l10n.synced
                    : context.l10n.linked,
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
          TextButton(
            onPressed: busy || project == null ? null : () => create(project),
            child: Text(context.l10n.createVibe),
          ),
          TextButton(
            onPressed: busy || project == null
                ? null
                : () => run(() async {
                    await widget.client.sync(project.id, widget.threadId);
                    synced = true;
                  }, context.l10n.contextSynced),
            child: Text(context.l10n.syncContext),
          ),
        ],
      );
    },
  );
}
