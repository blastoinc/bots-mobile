import 'dart:convert';

import 'package:bots_mobile/conversations.dart';
import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/vibe_sync.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late SharedPreferences prefs;
  late Api api;
  late List<http.Request> requests;
  setUp(() async {
    SharedPreferences.setMockInitialValues({'preview': true});
    prefs = await SharedPreferences.getInstance();
    requests = [];
    api = Api(
      'https://bots.example',
      'Bearer session',
      MockClient((request) async {
        requests.add(request);
        final body = switch (request.url.path) {
          '/api/vibe/projects' => {
            'projects': [
              {'id': 'p', 'name': 'Release'},
            ],
          },
          _ => {},
        };
        return http.Response(jsonEncode(body), 200);
      }),
    );
  });

  test('linked chat and Vibe calls share the authenticated server', () async {
    final client = VibeSyncClient(api);
    final project = (await client.projects()).single;
    await Conversations(prefs, api).send(
      Chat('a', 'Atlas', 'Research'),
      'Discuss',
      null,
      null,
      null,
    );
    await client.createItem(
      projectId: project.id,
      title: 'Fix',
      description: 'Details',
      sourceThreadId: 'a',
    );
    await client.sync(project.id, 'a');
    expect(requests.map((r) => '${r.method} ${r.url.path}'), [
      'GET /api/vibe/projects',
      'POST /api/threads/a/messages',
      'POST /api/vibe/items',
      'POST /api/vibe/sync',
    ]);
    expect(
      requests.every((r) => r.headers['Authorization'] == 'Bearer session'),
      isTrue,
    );
    expect(jsonDecode(requests[1].body).containsKey('vibeProjectId'), isFalse);
    expect(jsonDecode(requests[2].body), {
      'projectId': 'p',
      'title': 'Fix',
      'description': 'Details',
      'sourceThreadId': 'a',
    });
    expect(jsonDecode(requests.last.body), {'projectId': 'p', 'threadId': 'a'});
  });
}
