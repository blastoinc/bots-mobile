// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';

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
                  ? "Preview · $confirmation"
                  : confirmation,
            ),
          ),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Vibe request failed. Try again.')),
        );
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
        .map((m) => '${m.sender}: ${m.text}')
        .join('\n');
    var title = recent.firstOrNull?.text.trim().split('\n').first ?? '';
    title = String.fromCharCodes(title.runes.take(90));
    final form = GlobalKey<FormState>();
    final submit = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Create in ${project.name}'),
        content: Form(
          key: form,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextFormField(
                initialValue: title,
                decoration: const InputDecoration(labelText: 'Title'),
                validator: (s) => s!.trim().isEmpty ? 'Enter a title' : null,
                onChanged: (s) => title = s.trim(),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: description,
                minLines: 3,
                maxLines: 5,
                decoration: const InputDecoration(labelText: 'Description'),
                onChanged: (s) => description = s,
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () {
              if (form.currentState!.validate()) Navigator.pop(context, true);
            },
            child: const Text('Create'),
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
        'Created in Vibe',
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
          child: const Text('Retry loading Vibe projects'),
        );
      }
      final options = snapshot.data;
      if (options == null) return const LinearProgressIndicator();
      if (options.isEmpty) return const Text('No Vibe projects available');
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
              hint: const Text('Link Vibe project'),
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
              tooltip: 'Unlink Vibe project',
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
                    ? 'Unlinked'
                    : synced
                    ? 'Synced'
                    : 'Linked',
                style: Theme.of(context).textTheme.labelSmall,
              ),
            ),
          ),
          TextButton(
            onPressed: busy || project == null ? null : () => create(project),
            child: const Text('Create in Vibe'),
          ),
          TextButton(
            onPressed: busy || project == null
                ? null
                : () => run(() async {
                    await widget.client.sync(project.id, widget.threadId);
                    synced = true;
                  }, 'Context synced'),
            child: const Text('Sync context'),
          ),
        ],
      );
    },
  );
}
