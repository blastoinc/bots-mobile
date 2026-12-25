// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'localization.dart';
import 'ops_panel.dart';
import 'theme.dart';
import 'vcs.dart';

class RepoPicker extends StatefulWidget {
  const RepoPicker({
    super.key,
    required this.client,
    required this.value,
    required this.onChanged,
    this.provider = VcsProvider.github,
    this.enabled = true,
  });

  final VcsClient client;
  final String value;
  final ValueChanged<String> onChanged;
  final VcsProvider provider;
  final bool enabled;

  @override
  State<RepoPicker> createState() => _RepoPickerState();
}

class _RepoPickerState extends State<RepoPicker> {
  Future<void> open() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      isScrollControlled: true,
      builder: (context) => RepoPickerSheet(
        client: widget.client,
        value: widget.value,
        provider: widget.provider,
      ),
    );
    if (selected != null && selected != widget.value) {
      widget.onChanged(selected);
    }
  }

  @override
  Widget build(BuildContext context) => InkWell(
    key: const Key('repo-picker'),
    onTap: widget.enabled ? open : null,
    child: InputDecorator(
      decoration: InputDecoration(
        labelText: context.l10n.repository,
        suffixIcon: const Icon(Icons.arrow_drop_down),
        enabled: widget.enabled,
      ),
      child: Text(widget.value, overflow: TextOverflow.ellipsis),
    ),
  );
}

class RepoPickerSheet extends StatefulWidget {
  const RepoPickerSheet({
    super.key,
    required this.client,
    required this.value,
    this.provider = VcsProvider.github,
  });

  final VcsClient client;
  final String value;
  final VcsProvider provider;

  @override
  State<RepoPickerSheet> createState() => _RepoPickerSheetState();
}

class _RepoPickerSheetState extends State<RepoPickerSheet> {
  final search = TextEditingController();
  final manual = TextEditingController();
  final name = TextEditingController();
  final org = TextEditingController();
  List<GithubRepo> repos = [];
  bool loading = true;
  bool creating = false;
  bool createOpen = false;
  bool privateRepo = true;
  bool disconnected = false;
  String? error;

  bool get githubLive =>
      widget.client.api != null && widget.provider == VcsProvider.github;

  @override
  void initState() {
    super.initState();
    manual.text = widget.value;
    load();
  }

  @override
  void dispose() {
    search.dispose();
    manual.dispose();
    name.dispose();
    org.dispose();
    super.dispose();
  }

  Future<void> load() async {
    setState(() {
      loading = true;
      error = null;
      disconnected = false;
    });
    try {
      if (widget.client.api == null || githubLive) {
        repos = await widget.client.githubRepos();
      } else {
        repos = [];
        disconnected = true;
      }
    } catch (_) {
      repos = [];
      disconnected = true;
      if (mounted) error = context.l10n.reposLoadError;
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  List<GithubRepo> get visible {
    final query = search.text.trim().toLowerCase();
    if (query.isEmpty) return repos;
    return [
      for (final repo in repos)
        if (repo.fullName.toLowerCase().contains(query) ||
            repo.name.toLowerCase().contains(query) ||
            repo.owner.toLowerCase().contains(query))
          repo,
    ];
  }

  Future<void> create() async {
    final repoName = name.text.trim();
    if (repoName.isEmpty) {
      setState(() => error = context.l10n.requiredField);
      return;
    }
    setState(() {
      creating = true;
      error = null;
    });
    try {
      final repo = await widget.client.createGithubRepo(
        name: repoName,
        org: org.text,
        private: privateRepo,
      );
      if (!mounted) return;
      Navigator.pop(context, repo.fullName);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        creating = false;
        error = context.l10n.repoCreateError;
      });
    }
  }

  void applyManual() {
    final value = manual.text.trim();
    if (value.isEmpty) {
      setState(() => error = context.l10n.requiredField);
      return;
    }
    Navigator.pop(context, value);
  }

  Widget badge(GithubRepo repo) => StatusPill(
    repo.private ? context.l10n.repoPrivate : context.l10n.repoPublic,
    status: repo.private ? BlastoStatus.warning : BlastoStatus.success,
  );

  @override
  Widget build(BuildContext context) {
    final inset = MediaQuery.viewInsetsOf(context).bottom;
    return SafeArea(
      child: Padding(
        padding: EdgeInsets.fromLTRB(16, 16, 16, 16 + inset),
        child: SizedBox(
          height: MediaQuery.sizeOf(context).height * 0.75,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                context.l10n.repository,
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              if (!disconnected) ...[
                TextField(
                  key: const Key('repo-search'),
                  controller: search,
                  decoration: InputDecoration(
                    labelText: context.l10n.searchRepositories,
                    prefixIcon: const Icon(Icons.search),
                  ),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 8),
                if (githubLive || widget.client.api == null)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      key: const Key('repo-create-toggle'),
                      onPressed: creating
                          ? null
                          : () => setState(() => createOpen = !createOpen),
                      icon: const Icon(Icons.add),
                      label: Text(context.l10n.createNewRepository),
                    ),
                  ),
                if (createOpen) ...[
                  TextField(
                    key: const Key('repo-create-name'),
                    controller: name,
                    decoration: InputDecoration(
                      labelText: context.l10n.repositoryName,
                    ),
                  ),
                  const SizedBox(height: 8),
                  TextField(
                    key: const Key('repo-create-org'),
                    controller: org,
                    decoration: InputDecoration(
                      labelText: context.l10n.organizationOptional,
                    ),
                  ),
                  SwitchListTile(
                    key: const Key('repo-create-private'),
                    contentPadding: EdgeInsets.zero,
                    title: Text(context.l10n.privateRepository),
                    value: privateRepo,
                    onChanged: creating
                        ? null
                        : (value) => setState(() => privateRepo = value),
                  ),
                  FilledButton(
                    key: const Key('repo-create-submit'),
                    onPressed: creating ? null : create,
                    child: Text(context.l10n.create),
                  ),
                  const SizedBox(height: 8),
                ],
              ],
              if (error != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ),
              if (loading)
                const LinearProgressIndicator()
              else if (disconnected) ...[
                if (widget.provider == VcsProvider.github) ...[
                  Text(context.l10n.githubDisconnected),
                  const SizedBox(height: 8),
                ],
                TextField(
                  key: const Key('repo-manual'),
                  controller: manual,
                  decoration: InputDecoration(
                    labelText: context.l10n.enterRepository,
                  ),
                  onSubmitted: (_) => applyManual(),
                ),
                const SizedBox(height: 8),
                FilledButton(
                  onPressed: applyManual,
                  child: Text(context.l10n.useRepository),
                ),
                TextButton(
                  onPressed: load,
                  child: Text(context.l10n.retry),
                ),
              ] else
                Expanded(
                  child: visible.isEmpty
                      ? Text(context.l10n.noMatchingRepositories)
                      : ListView.builder(
                          itemCount: visible.length,
                          itemBuilder: (context, index) {
                            final repo = visible[index];
                            return ListTile(
                              key: ValueKey(repo.fullName),
                              title: Text(repo.fullName),
                              trailing: badge(repo),
                              selected: repo.fullName == widget.value,
                              onTap: () =>
                                  Navigator.pop(context, repo.fullName),
                            );
                          },
                        ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
