// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'domain.dart';
import 'localization.dart';
import 'shared_panel.dart';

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

class VibeActivity {
  VibeActivity.fromJson(Json j)
    : id = j['id'] ?? '',
      projectId = j['project_id'] ?? j['projectId'] ?? '',
      botId = j['bot_id'] ?? j['botId'],
      botName = j['bot_name'],
      kind = j['kind'] ?? 'note',
      message = j['message'] ?? '',
      tags = List<String>.from(j['tags'] ?? []),
      marked = j['marked'] ?? false,
      markLabel = j['mark_label'],
      targetRef = j['target_ref'],
      createdAt = DateTime.tryParse(j['created_at'] ?? '');

  final String id, projectId, kind, message;
  final String? botId, botName, markLabel, targetRef;
  final List<String> tags;
  final bool marked;
  final DateTime? createdAt;
}

class VibeSyncClient {
  VibeSyncClient(this.api);
  final Api? api;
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

  final _previewActivity = <VibeActivity>[];

  String _activityPath(String id) =>
      'vibe/projects/${Uri.encodeComponent(id)}/activity';

  Future<List<VibeActivity>> activity({String? projectId}) async {
    if (api == null) {
      return _previewActivity
          .where((a) => projectId == null || a.projectId == projectId)
          .toList();
    }
    final data = await api!.call(
      projectId == null ? 'vibe/activity' : _activityPath(projectId),
    );
    return [
      for (final entry
          in data['activity'] ?? data['activities'] ?? data['entries'] ?? [])
        VibeActivity.fromJson(entry),
    ];
  }

  Future<void> postActivity(
    String projectId, {
    required String message,
    String? botId,
    String? kind,
    List<String>? tags,
    bool? marked,
    String? markLabel,
    String? targetRef,
  }) async {
    final data = {
      'bot_id': ?botId,
      'kind': ?kind,
      'message': message,
      'tags': ?tags,
      'marked': ?marked,
      'mark_label': ?markLabel,
      'target_ref': ?targetRef,
    };
    if (api == null) {
      _previewActivity.insert(
        0,
        VibeActivity.fromJson({
          ...data,
          'project_id': projectId,
          'created_at': DateTime.now().toIso8601String(),
        }),
      );
    } else {
      await api!.call(_activityPath(projectId), data: data);
    }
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

class _ActivityPage extends StatelessWidget {
  const _ActivityPage(this.client, this.project, this.bot);
  final VibeSyncClient client;
  final VibeProject project;
  final Chat bot;

  Future<void> compose(BuildContext context, Submit submit) async {
    var message = '', label = '', target = '';
    var marked = false;
    final post = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, update) => AlertDialog(
          scrollable: true,
          title: Text(context.l10n.postAs(bot.name)),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                autofocus: true,
                maxLines: 3,
                decoration: InputDecoration(labelText: context.l10n.activity),
                onChanged: (value) => update(() => message = value.trim()),
              ),
              CheckboxListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.markItem),
                value: marked,
                onChanged: (value) => update(() {
                  marked = value!;
                  if (!marked) label = target = '';
                }),
              ),
              if (marked) ...[
                TextField(
                  decoration: InputDecoration(
                    labelText: context.l10n.itemReference,
                  ),
                  onChanged: (value) => target = value.trim(),
                ),
                TextField(
                  decoration: InputDecoration(
                    labelText: context.l10n.markLabel,
                  ),
                  onChanged: (value) => label = value.trim(),
                ),
              ],
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: Text(context.l10n.cancel),
            ),
            FilledButton(
              onPressed: message.isEmpty
                  ? null
                  : () => Navigator.pop(context, true),
              child: Text(context.l10n.post),
            ),
          ],
        ),
      ),
    );
    if (post == true) {
      await submit(
        () => client.postActivity(
          project.id,
          botId: bot.id,
          message: message,
          marked: marked,
          markLabel: marked && label.isNotEmpty ? label : null,
          targetRef: marked && target.isNotEmpty ? target : null,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => FeedPage<VibeActivity>(
    context.l10n.vibeProject(project.name),
    () async {
      final entries = await client.activity(projectId: project.id);
      return entries.where((a) => a.botId != null).toList()..sort(
        (a, b) => (b.createdAt?.millisecondsSinceEpoch ?? 0).compareTo(
          a.createdAt?.millisecondsSinceEpoch ?? 0,
        ),
      );
    },
    (entry, _) => ListTile(
      leading: Icon(entry.marked ? Icons.flag : Icons.smart_toy_outlined),
      title: Text(entry.message),
      subtitle: Text(
        [
          entry.botName ?? (entry.botId == bot.id ? bot.name : entry.botId!),
          if (entry.marked) entry.markLabel ?? context.l10n.marked,
          ?entry.targetRef,
          if (entry.createdAt != null)
            formatDateTime(entry.createdAt!.toLocal(), context.l10n.localeName),
        ].join(' · '),
      ),
    ),
    header: (submit) => TextButton.icon(
      onPressed: () => compose(context, submit),
      icon: const Icon(Icons.add),
      label: Text(context.l10n.postActivity(bot.name)),
    ),
  );
}
