// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'core/i18n/date_time_format.dart';
import 'localization.dart';
import 'vcs.dart';

class VcsPanel extends StatefulWidget {
  const VcsPanel(this.client, {super.key});
  final VcsClient client;
  @override
  State<VcsPanel> createState() => _VcsPanelState();
}

class _VcsPanelState extends State<VcsPanel> {
  String content(String value) =>
      widget.client.api == null ? context.l10n.sample(value) : value;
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
      if (!mounted) return;
      error = action == null ? context.l10n.vcsError : context.l10n.resultError;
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
        title: Text(context.l10n.mergeTitle(pr.number)),
        content: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              context.l10n.detailPair(scope.provider.label, scope.repository),
            ),
            const SizedBox(height: 12),
            Text(
              content(pr.title),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            Text(context.l10n.branches(pr.sourceBranch, pr.targetBranch)),
            Text(context.l10n.checks(context.l10n.label(pr.checksStatus.name))),
            if (pr.unresolved > 0)
              Text(
                pr.unresolved == 1
                    ? context.l10n.oneWarning
                    : context.l10n.warning(pr.unresolved),
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            const SizedBox(height: 16),
            DropdownButtonFormField<MergeMethod>(
              decoration: InputDecoration(labelText: context.l10n.strategy),
              isExpanded: true,
              initialValue: method,
              items: [
                for (final m in MergeMethod.values)
                  DropdownMenuItem(
                    value: m,
                    child: Text(context.l10n.label(m.label)),
                  ),
              ],
              onChanged: (value) => method = value!,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: Text(context.l10n.cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(context, method),
            child: Text(context.l10n.confirmMerge),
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
      child: Text(context.l10n.label(status), style: TextStyle(color: color)),
    );
  }

  Widget pullCard(PullRequestItem pr) => Card.outlined(
    key: ValueKey((provider, repository, pr.id)),
    child: Column(
      children: [
        ListTile(
          title: Text(context.l10n.pullHeading(pr.number, content(pr.title))),
          subtitle: Text(
            context.l10n.twoLines(
              context.l10n.branches(pr.sourceBranch, pr.targetBranch),
              context.l10n.checks(context.l10n.label(pr.checksStatus.name)),
            ),
          ),
          trailing: badge(pr.status.name),
        ),
        if (pr.comments.isNotEmpty)
          ExpansionTile(
            title: Text(context.l10n.reviewComments),
            subtitle: Text(
              context.l10n.reviewSummary(
                pr.comments.length - pr.unresolved,
                pr.unresolved,
              ),
            ),
            children: [
              for (final c in pr.comments)
                ListTile(
                  title: Text(content(c.body)),
                  subtitle: Text(context.l10n.detailPair(c.author, c.filePath)),
                  trailing: Icon(
                    c.resolved
                        ? Icons.check_circle_outline
                        : Icons.chat_bubble_outline,
                    semanticLabel: c.resolved
                        ? context.l10n.resolved
                        : context.l10n.unresolved,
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
                child: Text(context.l10n.merge),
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
        title: Text(context.l10n.sourceControl),
        actions: [
          IconButton(
            tooltip: context.l10n.refresh,
            onPressed: busy ? null : () => load(),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (widget.client.api == null) Text(context.l10n.previewChanges),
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
              decoration: InputDecoration(labelText: context.l10n.repository),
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
              Text(context.l10n.pipelines, style: heading),
              if (runs.isEmpty) Text(context.l10n.noRuns),
              for (final run in runs)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(content(run.name)),
                  subtitle: Wrap(
                    spacing: 8,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      badge(run.status.name),
                      Text(context.l10n.detailPair(run.branch, run.commitSha)),
                      Text(
                        formatDateTime(
                          run.updatedAt.toLocal(),
                          context.l10n.localeName,
                        ),
                      ),
                    ],
                  ),
                  trailing: TextButton(
                    onPressed:
                        run.status == PipelineStatus.queued ||
                            run.status == PipelineStatus.running
                        ? null
                        : () => load(() => widget.client.rerun(config, run.id)),
                    child: Text(context.l10n.rerun),
                  ),
                ),
              const Divider(height: 32),
              Text(context.l10n.pullRequests, style: heading),
              if (pulls.isEmpty) Text(context.l10n.noPulls),
              for (final pr in pulls) pullCard(pr),
            ],
          ],
        ),
      ),
    );
  }
}
