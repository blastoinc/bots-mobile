import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/shared_spaces.dart';
import 'package:bots_mobile/vibe_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  const bot = {'id': 'a', 'name': 'Atlas'};
  const author = {
    'id': 'participant',
    'kind': 'bot',
    'display_name': 'Atlas',
    'bot_id': 'a',
    'visibility_scope': 'system_wide',
  };
  const time = '2026-01-02T03:04:05Z';

  test('legacy bot defaults and scope round trip', () {
    final legacy = Chat.read(bot);
    expect(legacy.workspaceId, 'default');
    expect(legacy.visibilityScope, 'workspace');
    final updated = Chat.read({
      ...bot,
      'visibility_scope': 'system_wide',
      'workspace_id': 'team',
    });
    final restored = Chat.read(updated.json);
    expect(restored.workspaceId, 'team');
    expect(restored.editData.containsKey('visibility_scope'), isFalse);
    expect(restored.visibilityScope, 'system_wide');
  });

  test('space defaults and human and bot participants', () {
    final legacy = SharedSpace.fromJson({'id': 's'});
    expect(legacy.workspaceId, 'default');
    expect(legacy.kind, 'shared_space');
    expect(legacy.scope, 'workspace');
    expect(legacy.participants, isEmpty);
    final space = SharedSpace.fromJson({
      'id': 's',
      'name': 'Team',
      'scope': 'shared',
      'owner_user_id': 'u',
      'project_id': 'p',
      'created_at': time,
      'participants': [
        {
          'id': 'u',
          'kind': 'human',
          'email': 'user@blasto.dev',
          'role': 'owner',
        },
        {...author, 'joined_at': time},
      ],
    });
    expect(space.projectId, 'p');
    expect(space.createdAt, DateTime.parse(time));
    final human = space.participants.first;
    expect(human.isBot, isFalse);
    expect(human.displayName, 'user@blasto.dev');
    expect(human.visibilityScope, 'workspace');
    final participant = space.participants.last;
    expect(participant.isBot, isTrue);
    expect(participant.visibilityScope, 'system_wide');
    expect(participant.joinedAt, space.createdAt);
  });

  test('messages keep attribution and tolerate missing mentions', () {
    final message = SpaceMessage.fromJson({
      'id': 'm',
      'space_id': 's',
      'author': author,
      'content': 'Hello',
      'created_at': time,
      'mentions': ['u'],
    });
    expect(message.author.botId, 'a');
    expect(message.author.displayName, 'Atlas');
    expect(message.mentions, ['u']);
    expect(SpaceMessage.fromJson({}).mentions, isEmpty);
  });

  test('project share and shared project defaults', () {
    final share = ProjectShare.fromJson({'project_id': 'p', 'user_id': 'u'});
    expect(share.userId, 'u');
    expect(share.role, 'viewer');
    expect(share.createdAt, isNull);
    final project = SharedProject.fromJson({'id': 'p', 'name': 'Release'});
    expect(project.id, share.projectId);
    expect(project.workspaceId, 'default');
  });

  test('activity handles optional attribution and marking', () {
    final legacy = VibeActivity.fromJson({'message': 'Note'});
    expect(legacy.botId, isNull);
    expect(legacy.marked, isFalse);
    expect(legacy.tags, isEmpty);
    final entry = VibeActivity.fromJson({
      'project_id': 'p',
      'bot_id': 'a',
      'message': 'Done',
      'tags': ['release'],
      'marked': true,
      'mark_label': 'Ready',
      'target_ref': 'item/1',
      'created_at': time,
    });
    expect(entry.marked, isTrue);
    expect(entry.markLabel, 'Ready');
    expect(entry.targetRef, 'item/1');
    expect(entry.botId, 'a');
    expect(entry.tags, ['release']);
    expect(entry.createdAt, DateTime.parse(time));
  });

  test(
    'ownership comes from current server state, not cached permissions',
    () async {
      SharedPreferences.setMockInitialValues({
        'data:https://blasto.dev': jsonEncode({
          'chats': [
            {...bot, 'is_owner': true},
          ],
        }),
      });
      final api = Api(
        'https://blasto.dev',
        '',
        MockClient(
          (_) async => http.Response(
            jsonEncode({
              'user_id': 'u',
              'rooms': [],
              'bots': [
                {...bot, 'owner_user_id': 'other'},
                {'id': 'b', 'name': 'Nova', 'owner_user_id': 'u'},
              ],
            }),
            200,
          ),
        ),
      );
      final store = Conversations(await SharedPreferences.getInstance(), api);
      await store.load();
      expect(store.owns(store.bots.first), isFalse);
      expect(store.owns(store.bots.last), isTrue);
    },
  );

  test(
    'collaboration calls preserve authentication, paths and payloads',
    () async {
      final requests = <http.Request>[];
      final api = Api(
        'https://blasto.dev',
        'Bearer token',
        MockClient((request) async {
          requests.add(request);
          if (request.method == 'GET') {
            return http.Response('[{"id":"one"}]', 200);
          }
          return http.Response('', 204);
        }),
      );
      final spaces = SpacesClient(api);
      final vibe = VibeSyncClient(api);
      await api.setBotScope('a/b', 'system_wide');
      expect((await spaces.spaces()).single.id, 'one');
      await spaces.createSpace('Team');
      await spaces.addParticipant('s', email: 'user@blasto.dev');
      await spaces.addParticipant('s', botId: 'a');
      await spaces.removeParticipant('s', 'participant');
      expect((await spaces.messages('s')).single.id, 'one');
      await spaces.sendMessage('s', 'Hi');
      await spaces.shares('p');
      await spaces.shareProject('p', 'u');
      await spaces.revokeShare('p', 'u');
      expect((await spaces.sharedProjects()).single.id, 'one');
      await vibe.postActivity(
        'p',
        message: 'Done',
        botId: 'a',
        marked: true,
        markLabel: 'Ready',
        targetRef: '1',
      );
      expect((await vibe.activity(projectId: 'p')).single.id, 'one');
      expect((await vibe.activity()).single.id, 'one');
      expect(
        requests.every((r) => r.headers['Authorization'] == 'Bearer token'),
        isTrue,
      );
      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'PATCH /api/bots/a%2Fb/scope',
        'GET /api/spaces',
        'POST /api/spaces',
        'POST /api/spaces/s/participants',
        'POST /api/spaces/s/participants',
        'DELETE /api/spaces/s/participants/participant',
        'GET /api/spaces/s/messages',
        'POST /api/spaces/s/messages',
        'GET /api/projects/p/shares',
        'POST /api/projects/p/shares',
        'DELETE /api/projects/p/shares/u',
        'GET /api/projects/shared',
        'POST /api/vibe/projects/p/activity',
        'GET /api/vibe/projects/p/activity',
        'GET /api/vibe/activity',
      ]);
      expect(jsonDecode(requests.first.body), {
        'visibility_scope': 'system_wide',
      });
      expect(jsonDecode(requests[3].body), {
        'kind': 'human',
        'email': 'user@blasto.dev',
      });
      expect(jsonDecode(requests[4].body), {'kind': 'bot', 'bot_id': 'a'});
      expect(jsonDecode(requests[9].body), {'user_id': 'u', 'role': 'viewer'});
      expect(jsonDecode(requests[12].body), {
        'message': 'Done',
        'bot_id': 'a',
        'marked': true,
        'mark_label': 'Ready',
        'target_ref': '1',
      });
    },
  );
}
