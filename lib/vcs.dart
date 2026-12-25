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

class GithubRepo {
  GithubRepo({
    required this.fullName,
    required this.name,
    required this.owner,
    required this.private,
    this.htmlUrl = '',
    this.defaultBranch = 'main',
  });

  factory GithubRepo.fromJson(Json j) {
    final owner = _ownerOf(j);
    final name = '${j['name'] ?? ''}';
    final full =
        '${j['full_name'] ?? j['fullName'] ?? (owner.isEmpty || name.isEmpty ? '' : '$owner/$name')}';
    return GithubRepo(
      fullName: full,
      name: name.isEmpty && full.contains('/')
          ? full.substring(full.indexOf('/') + 1)
          : name,
      owner: owner.isEmpty && full.contains('/')
          ? full.substring(0, full.indexOf('/'))
          : owner,
      private: j['private'] == true,
      htmlUrl: '${j['html_url'] ?? j['htmlUrl'] ?? ''}',
      defaultBranch: '${j['default_branch'] ?? j['defaultBranch'] ?? 'main'}',
    );
  }

  factory GithubRepo.created(Json body) {
    final nested = body['repo'];
    final repo = nested is Json
        ? nested
        : nested is Map
        ? Map<String, dynamic>.from(nested)
        : <String, dynamic>{};
    return GithubRepo.fromJson({
      ...repo,
      if (body['full_name'] != null) 'full_name': body['full_name'],
      if (body['private'] != null) 'private': body['private'],
      if (body['html_url'] != null) 'html_url': body['html_url'],
    });
  }

  final String fullName, name, owner, htmlUrl, defaultBranch;
  final bool private;

  static String _ownerOf(Json j) {
    final owner = j['owner'];
    if (owner is String) return owner;
    if (owner is Map) {
      return '${owner['login'] ?? owner['name'] ?? ''}';
    }
    return '';
  }
}

class VcsClient {
  VcsClient(this.api);
  final Api? api;
  final _queued = <(VcsProvider, String, String)>{};
  final _merged = <(VcsProvider, String, String)>{};
  final _previewRepos = <GithubRepo>[
    GithubRepo(
      fullName: 'blastoinc/bots',
      name: 'bots',
      owner: 'blastoinc',
      private: true,
    ),
    GithubRepo(
      fullName: 'blastoinc/core',
      name: 'core',
      owner: 'blastoinc',
      private: true,
    ),
    GithubRepo(
      fullName: 'blastoinc/vibe',
      name: 'vibe',
      owner: 'blastoinc',
      private: false,
    ),
  ];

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

  Future<Json> _githubReposCall({Json? data}) async {
    try {
      return await api!.call('vcs/github/repos', data: data);
    } on ApiException catch (e) {
      if (e.statusCode != 404) rethrow;
      return api!.call('github/repos', data: data);
    }
  }

  List<GithubRepo> _parseRepos(Json body) {
    final rows = body['repos'] ?? body['repositories'] ?? const [];
    if (rows is! List) return const [];
    return [
      for (final row in rows)
        if (row is Json)
          GithubRepo.fromJson(row)
        else if (row is Map)
          GithubRepo.fromJson(Map<String, dynamic>.from(row)),
    ].where((repo) => repo.fullName.isNotEmpty).toList();
  }

  Future<List<GithubRepo>> githubRepos() async {
    if (api == null) return List.of(_previewRepos);
    return _parseRepos(await _githubReposCall());
  }

  Future<GithubRepo> createGithubRepo({
    required String name,
    String? org,
    String? description,
    bool private = true,
  }) async {
    final trimmed = name.trim();
    if (trimmed.isEmpty) throw ArgumentError('Enter a repository name');
    final data = <String, dynamic>{
      'name': trimmed,
      if (org != null && org.trim().isNotEmpty) 'org': org.trim(),
      if (description != null && description.trim().isNotEmpty)
        'description': description.trim(),
      'private': private,
      'auto_init': true,
    };
    if (api == null) {
      final owner = (org ?? '').trim().isEmpty ? 'preview' : org!.trim();
      final repo = GithubRepo(
        fullName: '$owner/$trimmed',
        name: trimmed,
        owner: owner,
        private: private,
      );
      _previewRepos.removeWhere((item) => item.fullName == repo.fullName);
      _previewRepos.insert(0, repo);
      return repo;
    }
    return GithubRepo.created(await _githubReposCall(data: data));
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
