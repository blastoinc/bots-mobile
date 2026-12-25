import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/features.dart';
import 'package:bots_mobile/main.dart';
import 'package:bots_mobile/vcs.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('provider labels and API serialization', () {
    expect(VcsProvider.values.map((p) => p.label), [
      'GitHub',
      'Bitbucket',
      'Origin (Cursor/Grok)',
    ]);
    expect(jsonEncode(VcsProvider.values), '["github","bitbucket","origin"]');
    for (final p in VcsProvider.values) {
      expect(VcsProvider.fromJson(p.slug), p);
    }
  });

  for (final provider in VcsProvider.values) {
    test(
      '${provider.label} uses scoped Worker requests and requires confirmation',
      () async {
        final requests = <http.Request>[];
        final client = VcsClient(
          Api(
            'https://worker.example',
            'Bearer session',
            MockClient((request) async {
              requests.add(request);
              if (request.method == 'POST') return http.Response('', 204);
              return http.Response(
                jsonEncode({
                  'pipelines': [
                    {
                      'id': 3,
                      'name': 'Build',
                      'branch': 'main',
                      'commitSha': '123abc',
                      'status': 'running',
                      'updatedAt': '2026-01-01T00:00:00Z',
                      'url': 'https://example.org',
                    },
                  ],
                  'pulls': [
                    {
                      'id': 'pr/1',
                      'number': 1,
                      'title': 'Patch',
                      'sourceBranch': 'patch',
                      'targetBranch': 'main',
                      'status': 'open',
                      'checksStatus': 'passed',
                      'mergeable': true,
                      'comments': [],
                    },
                  ],
                }),
                200,
              );
            }),
          ),
        );
        final config = VcsRepoConfig(
          provider: provider,
          repository: 'blastoinc/core',
        );
        final scope = {'provider': provider.slug, 'repo': 'blastoinc/core'};
        final run = (await client.pipelines(config)).single;
        expect(run.status, PipelineStatus.running);
        await client.rerun(config, run.id);
        final pr = (await client.pulls(config)).single;
        expect(pr.provider, provider);
        await expectLater(
          client.merge(
            config,
            pr.id,
            method: MergeMethod.merge,
            confirmed: false,
          ),
          throwsStateError,
        );
        expect(requests, hasLength(3));
        expect(requests.map((r) => '${r.method} ${r.url.path}'), [
          'GET /api/vcs/pipelines',
          'POST /api/vcs/pipelines/3/rerun',
          'GET /api/vcs/pulls',
        ]);
        for (final r in [requests.first, requests.last]) {
          expect(r.url.queryParameters, scope);
          expect(r.headers['Authorization'], 'Bearer session');
        }
        expect(jsonDecode(requests[1].body), scope);
        for (final method in MergeMethod.values) {
          await client.merge(config, pr.id, method: method, confirmed: true);
          final r = requests.last;
          expect(r.method, 'POST');
          expect(r.url.path, '/api/vcs/pulls/pr%2F1/merge');
          expect(jsonDecode(r.body), {
            ...scope,
            'confirmed': true,
            'method': method.name,
          });
        }
      },
    );
  }

  Future<void> tap(WidgetTester t, Finder finder) async {
    await t.ensureVisible(finder);
    await t.pumpAndSettle();
    await t.tap(finder);
    await t.pumpAndSettle();
  }

  Future<void> open(WidgetTester t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    SharedPreferences.setMockInitialValues({'preview': true});
    await t.pumpWidget(
      Bots(
        await SharedPreferences.getInstance(),
        features: const Features(vcsPanel: true),
      ),
    );
    await t.pumpAndSettle();
    await tap(t, find.byTooltip('Source Control (VCS)'));
  }

  testWidgets('switch providers and repositories and re-run CI in preview', (
    t,
  ) async {
    await open(t);
    expect(find.text('Actions / Pipelines'), findsOneWidget);
    for (final label in ['Bitbucket', 'Origin (Cursor/Grok)', 'GitHub']) {
      await tap(t, find.text(label));
      expect(find.text('$label · Tests'), findsOneWidget);
      expect(find.text('queued'), findsNothing);
      await tap(t, find.text('Re-run').first);
      expect(find.text('queued'), findsOneWidget);
      // ensureVisible on Re-run can evict the selectors from the lazy list.
      await t.scrollUntilVisible(
        find.text('GitHub'),
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await t.pumpAndSettle();
    }
    await tap(t, find.byKey(const Key('repo-picker')));
    await tap(t, find.text('blastoinc/vibe').last);
    expect(find.text('blastoinc/vibe'), findsWidgets);
    expect(find.text('queued'), findsNothing);
  });

  testWidgets('review, cancel, then explicitly confirm a merge', (t) async {
    await open(t);
    expect(find.textContaining('Checks: passed'), findsWidgets);
    expect(find.text('1 resolved · 1 unresolved'), findsOneWidget);
    await tap(t, find.text('Review comments'));
    expect(find.text('Can we cover timeouts?'), findsOneWidget);
    await tap(t, find.text('Merge...'));
    expect(find.text('Limit retry attempts'), findsOneWidget);
    expect(find.text('fix/retries → main'), findsOneWidget);
    expect(find.text('Warning: 1 unresolved review comment'), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Checks: passed'),
      ),
      findsOneWidget,
    );
    await tap(t, find.text('Cancel'));
    expect(find.text('open'), findsOneWidget);
    await tap(t, find.text('Merge...'));
    await tap(t, find.text('Squash').first);
    await tap(t, find.text('Rebase').last);
    await tap(t, find.text('Confirm Merge'));
    expect(find.text('open'), findsNothing);
    expect(find.text('Merge...'), findsNothing);
    expect(find.text('merged'), findsWidgets);
  });
}
