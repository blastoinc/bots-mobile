import 'attachments.dart';
import 'domain.dart';

DateTime? _date(dynamic value) => DateTime.tryParse(value?.toString() ?? '');

class SpaceParticipant {
  SpaceParticipant.fromJson(Json j)
    : id = j['id'] ?? '',
      kind = j['kind'] ?? 'human',
      role = j['role'] ?? 'member',
      email = j['email'],
      botId = j['bot_id'],
      displayName =
          j['display_name'] ?? j['email'] ?? j['bot_id'] ?? j['id'] ?? '',
      visibilityScope = j['visibility_scope'] ?? 'workspace',
      joinedAt = _date(j['joined_at']);

  final String id, kind, role, displayName, visibilityScope;
  final String? email, botId;
  final DateTime? joinedAt;
  bool get isBot => kind == 'bot';
}

class SharedSpace {
  SharedSpace.fromJson(Json j)
    : id = j['id'] ?? '',
      kind = j['kind'] ?? 'shared_space',
      name = j['name'] ?? '',
      description = j['description'],
      scope = j['scope'] ?? 'workspace',
      workspaceId = j['workspace_id'] ?? 'default',
      ownerUserId = j['owner_user_id'] ?? '',
      projectId = j['project_id'],
      canPost = j['can_post'] != false,
      participants = [
        for (final p in j['participants'] ?? []) SpaceParticipant.fromJson(p),
      ],
      createdAt = _date(j['created_at']),
      updatedAt = _date(j['updated_at']);

  final String id, kind, name, scope, workspaceId, ownerUserId;
  final String? description, projectId;

  /// Older servers leave this out and check each message themselves.
  final bool canPost;
  final List<SpaceParticipant> participants;
  final DateTime? createdAt, updatedAt;
}

class SpaceMessage {
  SpaceMessage.fromJson(Json j)
    : id = j['id'] ?? '',
      spaceId = j['space_id'] ?? '',
      author = SpaceParticipant.fromJson(j['author'] ?? <String, dynamic>{}),
      content = j['content'] ?? '',
      mentions = List<Object?>.from(j['mentions'] ?? []),
      attachments = AttachmentRef.list(j['attachments']),
      createdAt = _date(j['created_at']);

  final String id, spaceId, content;
  final SpaceParticipant author;
  final List<Object?> mentions;
  final List<AttachmentRef> attachments;
  final DateTime? createdAt;
}

class ProjectShare {
  ProjectShare.fromJson(Json j)
    : projectId = j['project_id'] ?? '',
      userId = j['user_id'] ?? j['shared_with_user_id'] ?? '',
      email = j['email'],
      role = j['role'] ?? 'viewer',
      createdAt = _date(j['created_at']);

  final String projectId, userId, role;
  final String? email;
  final DateTime? createdAt;
}

class SharedProject {
  SharedProject.fromJson(Json j)
    : id = j['project_id'] ?? j['id'] ?? '',
      name = j['name'] ?? j['project_name'] ?? j['project_id'] ?? j['id'] ?? '',
      workspaceId = j['workspace_id'] ?? 'default',
      role = j['role'] ?? 'viewer';

  final String id, name, workspaceId, role;
}

class SpacesClient {
  SpacesClient(this.api);
  final Api api;

  String _space(String id) => 'spaces/${Uri.encodeComponent(id)}';
  String _shares(String id) => 'projects/${Uri.encodeComponent(id)}/shares';

  Future<List<SharedSpace>> spaces() async {
    final data = await api.call('spaces');
    return [for (final s in data['spaces'] ?? []) SharedSpace.fromJson(s)];
  }

  /// Creates a shared chat. Older servers may not return it.
  Future<SharedSpace?> createSpace(
    String name, {
    String scope = 'shared',
    String? description,
    String? projectId,
  }) async {
    final data = await api.call(
      'spaces',
      data: {
        'name': name,
        'scope': scope,
        'description': ?description,
        'project_id': ?projectId,
      },
    );
    final space = data['space'];
    return space is Json ? SharedSpace.fromJson(space) : null;
  }

  /// Adds a bot, or a person by the ID or email they sign in with.
  Future<void> addParticipant(
    String id, {
    String? person,
    String? botId,
    String? role,
  }) async {
    await api.call(
      '${_space(id)}/participants',
      data: {
        'kind': botId == null ? 'human' : 'bot',
        'user_id': ?person,
        if (person != null && person.contains('@')) 'email': person,
        'bot_id': ?botId,
        'role': ?role,
      },
    );
  }

  /// Puts [bots] and one [person] together in a new shared chat.
  Future<SharedSpace> shareChat(
    String name,
    List<String> bots,
    String person,
  ) async {
    final space = await createSpace(name, scope: 'workspace');
    if (space == null) throw const FormatException();
    for (final bot in bots) {
      await addParticipant(space.id, botId: bot, role: 'collaborator');
    }
    await addParticipant(space.id, person: person, role: 'collaborator');
    return space;
  }

  Future<void> removeParticipant(String id, String participantId) async {
    await api.call(
      '${_space(id)}/participants/${Uri.encodeComponent(participantId)}',
      method: 'DELETE',
    );
  }

  Future<List<SpaceMessage>> messages(String id) async {
    final data = await api.call('${_space(id)}/messages');
    return [for (final m in data['messages'] ?? []) SpaceMessage.fromJson(m)];
  }

  Future<void> sendMessage(
    String id,
    String content, {
    List<String>? mentions,
    List<String> attachmentIds = const [],
  }) async {
    await api.call(
      '${_space(id)}/messages',
      data: {
        'content': content,
        'mentions': ?mentions,
        if (attachmentIds.isNotEmpty) 'attachment_ids': attachmentIds,
      },
    );
  }

  Future<List<ProjectShare>> shares(String projectId) async {
    final data = await api.call(_shares(projectId));
    return [for (final s in data['shares'] ?? []) ProjectShare.fromJson(s)];
  }

  Future<void> shareProject(
    String projectId,
    String userId, {
    String role = 'viewer',
  }) async {
    await api.call(_shares(projectId), data: {'user_id': userId, 'role': role});
  }

  Future<void> revokeShare(String projectId, String userId) async {
    await api.call(
      '${_shares(projectId)}/${Uri.encodeComponent(userId)}',
      method: 'DELETE',
    );
  }

  Future<List<SharedProject>> sharedProjects() async {
    final data = await api.call('projects/shared');
    return [
      for (final p in data['projects'] ?? data['shared'] ?? [])
        SharedProject.fromJson(p),
    ];
  }
}
