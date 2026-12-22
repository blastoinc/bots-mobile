// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'vcs.dart';

class VcsPanel extends StatefulWidget {
  const VcsPanel(this.client, {super.key});
  final VcsClient client;
  @override
  State<VcsPanel> createState() => _VcsPanelState();
}

class _VcsPanelState extends State<VcsPanel> {
  VcsProvider provider = VcsProvider.github;
  String repository = 'blastoinc/bots';
  List<PipelineRun> runs = [];
  List<PullRequestItem> pulls = [];
  bool busy = false;
  String? error;
  VcsRepoConfig get config =>
      VcsRepoConfig(provider: provider, repository: repository);

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load([Future<void> Function()? action]) async {
    final scope = config;
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await action?.call();
      final result = await (
        widget.client.pipelines(scope),
        widget.client.pulls(scope),
      ).wait;
      runs = result.$1;
      pulls = result.$2;
    } catch (_) {
      error = action == null
          ? 'Could not load source control. Check the repository and connection.'
          : 'Could not verify the result. Refresh before trying again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> confirm(PullRequestItem pr) async {
    final scope = config;
    var method = MergeMethod.squash;
    final selection = await showDialog<MergeMethod>(
      context: context,
      builder: (context) => AlertDialog(
        scrollable: true,
        title: Text('Merge #${pr.number}?'),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('${scope.provider.label} · ${scope.repository}'),
            const SizedBox(height: 12),
            Text(pr.title, style: Theme.of(context).textTheme.titleMedium),
            Text('${pr.sourceBranch} → ${pr.targetBranch}'),
            Text('Checks: ${pr.checksStatus.name}'),
            if (pr.unresolved > 0)
              Text(
                'Warning: ${pr.unresolved} unresolved review ${pr.unresolved == 1 ? "comment" : "comments"}',
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 16),
            DropdownButtonFormField<MergeMethod>(
              decoration: const InputDecoration(labelText: 'Merge strategy'),
              isExpanded: true,
              initialValue: method,
              items: [
                for (final m in MergeMethod.values)
                  DropdownMenuItem(value: m, child: Text(m.label)),
              ],
              onChanged: (value) => method = value!,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, method),
            child: const Text('Confirm Merge'),
          ),
        ],
      ),
    );
    if (selection != null && mounted) {
      await load(
        () => widget.client.merge(
          scope,
          pr.id,
          method: selection,
          confirmed: true,
        ),
      );
    }
  }

  Widget badge(String status) {
    final colors = Theme.of(context).colorScheme;
    final color = switch (status) {
      'passed' || 'merged' => colors.tertiary,
      'failed' => colors.error,
      _ => colors.secondary,
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.1),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(status, style: TextStyle(color: color)),
    );
  }

  Widget pullCard(PullRequestItem pr) => Card.outlined(
    key: ValueKey((provider, repository, pr.id)),
    child: Column(
      children: [
        ListTile(
          title: Text('#${pr.number} · ${pr.title}'),
          subtitle: Text(
            '${pr.sourceBranch} → ${pr.targetBranch}\nChecks: ${pr.checksStatus.name}',
          ),
          trailing: badge(pr.status.name),
        ),
        if (pr.comments.isNotEmpty)
          ExpansionTile(
            title: const Text('Review comments'),
            subtitle: Text(
              '${pr.comments.length - pr.unresolved} resolved · ${pr.unresolved} unresolved',
            ),
            children: [
              for (final c in pr.comments)
                ListTile(
                  title: Text(c.body),
                  subtitle: Text('${c.author} · ${c.filePath}'),
                  trailing: Icon(
                    c.resolved
                        ? Icons.check_circle_outline
                        : Icons.chat_bubble_outline,
                    semanticLabel: c.resolved ? 'Resolved' : 'Unresolved',
                  ),
                ),
            ],
          ),
        if (pr.status == PullStatus.open)
          Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: FilledButton.tonal(
                onPressed: pr.mergeable ? () => confirm(pr) : null,
                child: const Text('Merge...'),
              ),
            ),
          ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final heading = Theme.of(context).textTheme.titleMedium;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Source Control'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.client.api == null)
              const Text('Preview · Changes stay on this device'),
            Wrap(
              spacing: 8,
              children: [
                for (final p in VcsProvider.values)
                  ChoiceChip(
                    label: Text(p.label),
                    selected: p == provider,
                    onSelected: busy
                        ? null
                        : (_) {
                            provider = p;
                            load();
                          },
                  ),
              ],
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              initialValue: repository,
              decoration: const InputDecoration(labelText: 'Repository'),
              items: [
                for (final name in [
                  'blastoinc/bots',
                  'blastoinc/core',
                  'blastoinc/vibe',
                ])
                  DropdownMenuItem(value: name, child: Text(name)),
              ],
              onChanged: busy
                  ? null
                  : (value) {
                      repository = value!;
                      load();
                    },
            ),
            const SizedBox(height: 20),
            if (busy)
              const LinearProgressIndicator()
            else if (error != null)
              Text(
                error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              )
            else ...[
              Text('Actions / Pipelines', style: heading),
              if (runs.isEmpty) const Text('No recent runs'),
              for (final run in runs)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(run.name),
                  subtitle: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      badge(run.status.name),
                      Text('${run.branch} · ${run.commitSha}'),
                    ],
                  ),
                  trailing: TextButton(
                    onPressed:
                        run.status == PipelineStatus.queued ||
                            run.status == PipelineStatus.running
                        ? null
                        : () => load(() => widget.client.rerun(config, run.id)),
                    child: const Text('Re-run'),
                  ),
                ),
              const Divider(height: 32),
              Text('Pull Requests', style: heading),
              if (pulls.isEmpty) const Text('No pull requests'),
              for (final pr in pulls) pullCard(pr),
            ],
          ],
        ),
      ),
    );
  }
}
