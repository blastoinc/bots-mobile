import 'dart:convert';

import 'package:bots_mobile/domain.dart';
import 'package:bots_mobile/l10n/app_localizations.dart';
import 'package:bots_mobile/repo_picker.dart';
import 'package:bots_mobile/theme.dart';
import 'package:bots_mobile/vcs.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Api mockApi(MockClientHandler handler) =>
    Api('https://worker.example', 'Bearer session', MockClient(handler));

Widget wrap(Widget child, {Locale locale = const Locale('en')}) => MaterialApp(
  locale: locale,
  localizationsDelegates: AppLocalizations.localizationsDelegates,
  supportedLocales: AppLocalizations.supportedLocales,
  theme: blastoTheme(false),
  home: Scaffold(body: child),
);

void main() {
  test('parses repository lists and created repositories', () {
    final listed = GithubRepo.fromJson({
      'full_name': 'blastoinc/mobile',
      'name': 'mobile',
      'owner': {'login': 'blastoinc'},
      'private': true,
      'html_url': 'https://github.com/blastoinc/mobile',
      'default_branch': 'main',
      'extra': true,
    });
    expect(listed.fullName, 'blastoinc/mobile');
    expect(listed.owner, 'blastoinc');
    expect(listed.private, isTrue);

    final created = GithubRepo.created({
      'repo': {
        'full_name': 'acme/new-repo',
        'name': 'new-repo',
        'owner': 'acme',
        'private': true,
        'html_url': 'https://github.com/acme/new-repo',
        'default_branch': 'main',
      },
      'full_name': 'acme/new-repo',
      'private': true,
      'html_url': 'https://github.com/acme/new-repo',
    });
    expect(created.fullName, 'acme/new-repo');
    expect(created.private, isTrue);
  });

  test('lists GitHub repositories and falls back when the primary route is missing', () async {
    final paths = <String>[];
    final client = VcsClient(
      mockApi((request) async {
        paths.add('${request.method} ${request.url.path}');
        if (request.url.path == '/api/vcs/github/repos') {
          return http.Response('missing', 404);
        }
        expect(request.url.path, '/api/github/repos');
        expect(request.headers['Authorization'], 'Bearer session');
        return http.Response(
          jsonEncode({
            'repos': [
              {
                'full_name': 'blastoinc/tools',
                'name': 'tools',
                'owner': 'blastoinc',
                'private': false,
              },
            ],
          }),
          200,
        );
      }),
    );
    final repos = await client.githubRepos();
    expect(repos.single.fullName, 'blastoinc/tools');
    expect(repos.single.private, isFalse);
    expect(paths, ['GET /api/vcs/github/repos', 'GET /api/github/repos']);
  });

  test(
    'creates a private repository and falls back to the legacy route',
    () async {
      final bodies = <Json>[];
      final client = VcsClient(
        mockApi((request) async {
          expect(request.method, 'POST');
          bodies.add(jsonDecode(request.body) as Json);
          if (request.url.path == '/api/vcs/github/repos') {
            return http.Response('missing', 404);
          }
          expect(request.url.path, '/api/github/repos');
          return http.Response(
            jsonEncode({
              'repo': {
                'full_name': 'blastoinc/fresh',
                'name': 'fresh',
                'owner': 'blastoinc',
                'private': true,
                'html_url': 'https://github.com/blastoinc/fresh',
                'default_branch': 'main',
              },
              'full_name': 'blastoinc/fresh',
              'private': true,
              'html_url': 'https://github.com/blastoinc/fresh',
            }),
            201,
          );
        }),
      );
      final repo = await client.createGithubRepo(
        name: 'fresh',
        org: 'blastoinc',
      );
      expect(repo.fullName, 'blastoinc/fresh');
      expect(bodies, [
        {
          'name': 'fresh',
          'org': 'blastoinc',
          'private': true,
          'auto_init': true,
        },
        {
          'name': 'fresh',
          'org': 'blastoinc',
          'private': true,
          'auto_init': true,
        },
      ]);
    },
  );

  testWidgets('searches live repositories and shows private badges', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    String selected = 'blastoinc/bots';
    final client = VcsClient(
      mockApi((request) async {
        expect(request.url.path, '/api/vcs/github/repos');
        return http.Response(
          jsonEncode({
            'repos': [
              {
                'full_name': 'blastoinc/bots',
                'name': 'bots',
                'owner': 'blastoinc',
                'private': true,
              },
              {
                'full_name': 'blastoinc/docs',
                'name': 'docs',
                'owner': 'blastoinc',
                'private': false,
              },
            ],
          }),
          200,
        );
      }),
    );
    await t.pumpWidget(
      wrap(
        RepoPicker(
          client: client,
          value: selected,
          onChanged: (value) => selected = value,
        ),
      ),
    );
    await t.tap(find.byKey(const Key('repo-picker')));
    await t.pumpAndSettle();
    expect(find.text('Private'), findsOneWidget);
    expect(find.text('Public'), findsOneWidget);
    await t.enterText(find.byKey(const Key('repo-search')), 'docs');
    await t.pumpAndSettle();
    expect(
      find.descendant(
        of: find.byType(ListTile),
        matching: find.text('blastoinc/bots'),
      ),
      findsNothing,
    );
    await t.tap(find.text('blastoinc/docs'));
    await t.pumpAndSettle();
    expect(selected, 'blastoinc/docs');
  });

  testWidgets('creates a repository and selects it', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    String selected = 'blastoinc/bots';
    final client = VcsClient(
      mockApi((request) async {
        if (request.method == 'GET') {
          return http.Response(jsonEncode({'repos': []}), 200);
        }
        expect(jsonDecode(request.body), {
          'name': 'fresh',
          'org': 'blastoinc',
          'private': true,
          'auto_init': true,
        });
        return http.Response(
          jsonEncode({
            'repo': {
              'full_name': 'blastoinc/fresh',
              'name': 'fresh',
              'owner': 'blastoinc',
              'private': true,
              'html_url': 'https://github.com/blastoinc/fresh',
              'default_branch': 'main',
            },
            'full_name': 'blastoinc/fresh',
            'private': true,
            'html_url': 'https://github.com/blastoinc/fresh',
          }),
          201,
        );
      }),
    );
    await t.pumpWidget(
      wrap(
        RepoPicker(
          client: client,
          value: selected,
          onChanged: (value) => selected = value,
        ),
      ),
    );
    await t.tap(find.byKey(const Key('repo-picker')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('repo-create-toggle')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('repo-create-name')), 'fresh');
    await t.enterText(find.byKey(const Key('repo-create-org')), 'blastoinc');
    expect(
      t
          .widget<SwitchListTile>(find.byKey(const Key('repo-create-private')))
          .value,
      isTrue,
    );
    await t.tap(find.byKey(const Key('repo-create-submit')));
    await t.pumpAndSettle();
    expect(selected, 'blastoinc/fresh');
  });

  testWidgets('falls back to manual entry when GitHub is not connected', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    String selected = 'blastoinc/bots';
    final client = VcsClient(
      mockApi((request) async => http.Response('no github', 403)),
    );
    await t.pumpWidget(
      wrap(
        RepoPicker(
          client: client,
          value: selected,
          onChanged: (value) => selected = value,
        ),
      ),
    );
    await t.tap(find.byKey(const Key('repo-picker')));
    await t.pumpAndSettle();
    expect(
      find.text('GitHub is not connected. Enter a repository.'),
      findsOneWidget,
    );
    await t.enterText(find.byKey(const Key('repo-manual')), 'acme/app');
    await t.tap(find.text('Use this repository'));
    await t.pumpAndSettle();
    expect(selected, 'acme/app');
  });

  testWidgets('create form stays reachable with a keyboard on a short phone', (
    t,
  ) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 667);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      wrap(
        RepoPicker(
          client: VcsClient(null),
          value: 'blastoinc/bots',
          onChanged: (_) {},
        ),
      ),
    );
    await t.tap(find.byKey(const Key('repo-picker')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('repo-create-toggle')));
    await t.pumpAndSettle();
    t.view.viewInsets = const FakeViewPadding(bottom: 280);
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('repo-create-submit')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('repo-create-private')), findsOneWidget);
    expect(find.byKey(const Key('repo-create-submit')), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  testWidgets('Spanish picker copy uses formal labels', (t) async {
    t.view.devicePixelRatio = 1;
    t.view.physicalSize = const Size(390, 844);
    addTearDown(t.view.reset);
    await t.pumpWidget(
      wrap(
        RepoPicker(
          client: VcsClient(null),
          value: 'blastoinc/bots',
          onChanged: (_) {},
        ),
        locale: const Locale('es'),
      ),
    );
    await t.tap(find.byKey(const Key('repo-picker')));
    await t.pumpAndSettle();
    expect(find.text('Buscar repositorios'), findsOneWidget);
    expect(find.text('Crear un repositorio nuevo'), findsOneWidget);
    expect(find.text('Privado'), findsWidgets);
    expect(find.text('Público'), findsOneWidget);
  });
}
