import 'domain.dart';

enum VcsProvider {
  github('GitHub'),
  bitbucket('Bitbucket'),
  origin('Origin (Cursor/Grok)');

  const VcsProvider(this.label);
  final String label;
  String get slug => name;
  String toJson() => slug;
  static VcsProvider fromJson(String value) => values.byName(value);
}

class VcsRepoConfig {
  const VcsRepoConfig({
    required this.provider,
    required this.repository,
    this.baseUrl,
    this.defaultBranch = 'main',
  });
  final VcsProvider provider;
  final String repository, defaultBranch;
  final String? baseUrl;
  Map<String, String> get scope => {
    'provider': provider.slug,
    'repo': repository,
  };
}

enum PipelineStatus { queued, running, passed, failed }

enum PullStatus { open, draft, merged, closed }

enum ChecksStatus { passed, running, failed }

enum MergeMethod {
  squash('Squash'),
  merge('Merge commit'),
  rebase('Rebase');

  const MergeMethod(this.label);
  final String label;
}

class PipelineRun {
  PipelineRun.fromJson(Json j, this.provider)
    : id = j['id'].toString(),
      name = j['name'],
      branch = j['branch'],
      commitSha = j['commitSha'],
      status = PipelineStatus.values.byName(j['status']),
      updatedAt = DateTime.parse(j['updatedAt']),
      url = j['url'] ?? '';
  final String id, name, branch, commitSha, url;
  final VcsProvider provider;
  final PipelineStatus status;
  final DateTime updatedAt;
}

class PrReviewComment {
  PrReviewComment.fromJson(Json j)
    : id = j['id'].toString(),
      author = j['author'],
      body = j['body'],
      filePath = j['filePath'] ?? '',
      resolved = j['resolved'] == true;
  final String id, author, body, filePath;
  final bool resolved;
}

class PullRequestItem {
  PullRequestItem.fromJson(Json j, this.provider)
    : id = j['id'].toString(),
      number = j['number'],
      title = j['title'],
      sourceBranch = j['sourceBranch'],
      targetBranch = j['targetBranch'],
      status = PullStatus.values.byName(j['status']),
      checksStatus = ChecksStatus.values.byName(j['checksStatus']),
      mergeable = j['mergeable'] == true,
      comments = (j['comments'] as List? ?? [])
          .cast<Json>()
          .map(PrReviewComment.fromJson)
          .toList();
  final String id, title, sourceBranch, targetBranch;
  final int number;
  final VcsProvider provider;
  final PullStatus status;
  final ChecksStatus checksStatus;
  final bool mergeable;
  final List<PrReviewComment> comments;
  int get unresolved => comments.where((c) => !c.resolved).length;
}

class VcsClient {
  VcsClient(this.api);
  final Api? api;
  final _queued = <(VcsProvider, String, String)>{};
  final _merged = <(VcsProvider, String, String)>{};

  Future<List<Json>> _list(VcsRepoConfig config, String resource) async {
    final path = Uri(path: 'vcs/$resource', queryParameters: config.scope);
    final response = await api!.call(path.toString());
    return (response[resource] as List).cast<Json>();
  }

  Future<List<PipelineRun>> pipelines(VcsRepoConfig config) async {
    final rows = api == null
        ? _previewRuns(config)
        : await _list(config, 'pipelines');
    return [for (final row in rows) PipelineRun.fromJson(row, config.provider)];
  }

  Future<List<PullRequestItem>> pulls(VcsRepoConfig config) async {
    final rows = api == null
        ? _previewPulls(config)
        : await _list(config, 'pulls');
    return [
      for (final row in rows) PullRequestItem.fromJson(row, config.provider),
    ];
  }

  Future<void> rerun(VcsRepoConfig config, String id) async {
    if (api == null) {
      _queued.add((config.provider, config.repository, id));
      return;
    }
    await api!.call(
      'vcs/pipelines/${Uri.encodeComponent(id)}/rerun',
      data: config.scope,
    );
  }

  Future<void> merge(
    VcsRepoConfig config,
    String id, {
    required MergeMethod method,
    required bool confirmed,
  }) async {
    if (!confirmed) throw StateError('Explicit merge confirmation required');
    if (api == null) {
      _merged.add((config.provider, config.repository, id));
      return;
    }
    await api!.call(
      'vcs/pulls/${Uri.encodeComponent(id)}/merge',
      data: {...config.scope, 'method': method.name, 'confirmed': true},
    );
  }

  List<Json> _previewRuns(VcsRepoConfig c) => [
    for (final (id, name, branch, sha, status) in [
      ('82', 'Tests', 'fix/retries', 'ac721de', 'passed'),
      ('81', 'Build', c.defaultBranch, '2ab5601', 'failed'),
    ])
      {
        'id': id,
        'name': '${c.provider.label} · $name',
        'branch': branch,
        'commitSha': sha,
        'status': _queued.contains((c.provider, c.repository, id))
            ? 'queued'
            : status,
        'updatedAt': id == '82' ? '2026-10-01T12:20:00Z' : '2026-10-01T12:10:00Z',
        'url': 'https://example.invalid/${c.repository}/runs/$id',
      },
  ];

  List<Json> _previewPulls(VcsRepoConfig c) => [
    for (final (number, title, branch, status, checks) in [
      (42, 'Limit retry attempts', 'fix/retries', 'open', 'passed'),
      (41, 'Add offline cache', 'feat/cache', 'draft', 'running'),
      (40, 'Update setup guide', 'docs/setup', 'merged', 'passed'),
    ])
      {
        'id': '$number',
        'number': number,
        'title': title,
        'sourceBranch': branch,
        'targetBranch': c.defaultBranch,
        'status': _merged.contains((c.provider, c.repository, '$number'))
            ? 'merged'
            : status,
        'checksStatus': checks,
        'mergeable':
            status == 'open' &&
            !_merged.contains((c.provider, c.repository, '$number')),
        'comments': number == 42
            ? [
                {
                  'id': 'a',
                  'author': 'Sam',
                  'body': 'Can we cover timeouts?',
                  'filePath': 'lib/retry.dart',
                  'resolved': false,
                },
                {
                  'id': 'b',
                  'author': 'Lee',
                  'body': 'Thanks for adding backoff.',
                  'filePath': 'lib/retry.dart',
                  'resolved': true,
                },
              ]
            : [],
      },
  ];
}
