import "package:url_launcher/url_launcher.dart";
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'domain.dart';
import 'credentials_sheet.dart';
import 'remote_control.dart';
import 'setup_email_panel.dart';
import 'workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final prefs = await SharedPreferences.getInstance();
  final url = prefs.getString('url');
  Api? api;
  if (url != null && prefs.getBool('preview') != true) {
    try {
      final session = await storage.read(key: url);
      if (session != null) api = Api(url, session);
    } on PlatformException catch (_) {}
  }
  runApp(Bots(prefs, initial: api));
}

ThemeData theme(bool dark) {
  Color c(int light, int night) => Color(0xff000000 | (dark ? night : light));
  final bg = c(0xf7f6f2, 0x1f1e1d),
      card = c(0xfffefa, 0x282725),
      ink = c(0x302d29, 0xeeeae3),
      line = c(0xdedbd4, 0x45413d);
  final colors =
      ColorScheme.fromSeed(
        seedColor: c(0xad4828, 0xf29a75),
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        surface: card,
        onSurface: ink,
        onSurfaceVariant: c(0x716e68, 0xb2aba1),
        primary: c(0xad4828, 0xf29a75),
        secondary: c(0x315d99, 0xa0cafa),
        tertiary: c(0x10734f, 0x70dbab),
        error: c(0xbc3438, 0xff9393),
        outline: line,
        outlineVariant: line,
      );
  return ThemeData(
    colorScheme: colors,
    scaffoldBackgroundColor: bg,
    dividerColor: line,
    drawerTheme: DrawerThemeData(backgroundColor: card),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: card,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: colors.primary,
        foregroundColor: dark ? bg : card,
        minimumSize: const Size(48, 48),
      ),
    ),
  );
}

class Bots extends StatefulWidget {
  const Bots(this.prefs, {this.initial, super.key});
  final SharedPreferences prefs;
  final Api? initial;
  @override
  State<Bots> createState() => _BotsState();
}

class _BotsState extends State<Bots> {
  SharedPreferences get prefs => widget.prefs;
  late bool dark = prefs.getBool('dark') ?? false,
      preview = prefs.getBool('preview') ?? false;
  late Api? api = widget.initial;
  void connect(Api? next, bool demo) {
    prefs.setBool('preview', demo);
    setState(() {
      preview = demo;
      api = next;
    });
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'Blasto Bots',
    debugShowCheckedModeBanner: false,
    theme: theme(dark),
    home: preview || api != null
        ? Workspace(
            prefs,
            api,
            connect,
            () {
              setState(() => dark = !dark);
              prefs.setBool('dark', dark);
            },
            key: ValueKey(api),
            serverSettings: ServerSettings(api),
          )
        : Setup(prefs, connect),
  );
}

class Setup extends StatefulWidget {
  const Setup(this.prefs, this.connect, {super.key});
  final SharedPreferences prefs;
  final Connect connect;
  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> {
  late final url = TextEditingController(text: widget.prefs.getString('url'));
  final user = TextEditingController(),
      password = TextEditingController(),
      token = TextEditingController(),
      code = TextEditingController();
  late final servers = widget.prefs.getStringList('servers') ?? [];
  Api? api;
  String? status, challenge;
  bool busy = false, bearer = false, ok = false;
  List<String> methods = [];
  @override
  void dispose() {
    for (final c in [url, user, password, token, code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> run(Future<void> Function() action) async {
    setState(() {
      busy = true;
      status = null;
      ok = false;
    });
    try {
      await action();
    } catch (e) {
      status = e is FormatException
          ? e.message
          : 'Unable to connect. Check the server and try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> check() async {
    final server = normalize(url.text);
    final client = Api(server);
    try {
      await client.call('state');
      status = 'Server connected';
    } on FormatException catch (e) {
      if (![
        'Server returned HTTP 401',
        'Server returned HTTP 403',
        'Server returned HTTP 302',
      ].contains(e.message)) {
        rethrow;
      }
      status = 'Server reachable · Sign in required';
    }
    if (!servers.contains(server)) servers.add(server);
    await widget.prefs.setStringList('servers', servers);
    if (!mounted) return;
    url.text = server;
    api = client;
    ok = true;
  }

  Future<void> login() async {
    final a = api!;
    if (bearer) {
      a.session = 'Bearer ${token.text.trim()}';
    } else {
      final body = await a.call(
        'login',
        data: challenge == null
            ? {'username': user.text.trim(), 'password': password.text}
            : {'challenge': challenge, 'method': 'totp', 'code': code.text},
      );
      if (body['challenge'] != null) {
        challenge = body['challenge'];
        methods = List<String>.from(body['methods'] ?? ['totp', 'passkey']);
        return;
      }
    }
    if (a.session.isEmpty || a.session == 'Bearer ') {
      throw const FormatException('A session token is required.');
    }
    await a.call('state');
    await storage.write(key: a.url, value: a.session);
    await widget.prefs.setString('url', a.url);
    if (mounted) widget.connect(a, false);
  }

  Widget field(String label, TextEditingController c, {bool secret = false}) =>
      TextField(
        controller: c,
        obscureText: secret,
        autocorrect: false,
        decoration: InputDecoration(labelText: label),
      );
  Widget hook(String label, String path) => OutlinedButton(
    onPressed: () => run(() async {
      if (!await launchUrl(
        Uri.parse('${api!.url}$path'),
        mode: LaunchMode.externalApplication,
      )) {
        throw const FormatException('Could not open browser');
      }
      bearer = true;
      challenge = null;
      status = 'Paste the token from your provider to continue.';
      ok = true;
    }),
    child: Text(label),
  );
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 430),
              child: AbsorbPointer(
                absorbing: busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    Row(
                      children: [
                        Icon(
                          Icons.bolt_rounded,
                          color: colors.primary,
                          size: 36,
                        ),
                        const Text(
                          'Blasto Bots',
                          style: TextStyle(
                            fontSize: 23,
                            fontWeight: FontWeight.w800,
                            letterSpacing: -.9,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Text(
                      api == null ? 'Connect your workspace' : 'Sign in',
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        letterSpacing: -1,
                      ),
                    ),
                    if (api == null) ...[
                      const Text(
                        'Enter the Cloudflare URL where you host Blasto Bots.',
                      ),
                      TextField(
                        controller: url,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: const InputDecoration(
                          labelText: 'Server URL',
                          hintText: 'https://bots.blasto.dev',
                        ),
                      ),
                      FilledButton(
                        onPressed: () => run(check),
                        child: const Text('Test connection'),
                      ),
                      for (final s in servers)
                        ListTile(
                          title: Text(s),
                          leading: const Icon(Icons.dns_outlined),
                          onTap: () {
                            url.text = s;
                            run(check);
                          },
                        ),
                      const Divider(),
                      OutlinedButton.icon(
                        onPressed: () => widget.connect(null, true),
                        icon: const Icon(Icons.explore_outlined),
                        label: const Text('Try preview'),
                      ),
                    ] else ...[
                      TextButton(
                        onPressed: () => setState(() {
                          api = null;
                          challenge = null;
                          status = null;
                          password.clear();
                          token.clear();
                          code.clear();
                        }),
                        child: Text('Change server · ${api!.url}'),
                      ),
                      if (challenge != null) ...[
                        if (methods.contains('totp'))
                          TextField(
                            controller: code,
                            keyboardType: TextInputType.number,
                            inputFormatters: [
                              FilteringTextInputFormatter.digitsOnly,
                              LengthLimitingTextInputFormatter(6),
                            ],
                            onChanged: (_) => setState(() {}),
                            decoration: const InputDecoration(
                              labelText: '6-digit authenticator code',
                            ),
                          ),
                        for (final m in methods.where((m) => m != 'totp'))
                          hook(
                            'Security key / Passkey ($m)',
                            '/auth/${Uri.encodeComponent(m)}?challenge=${Uri.encodeComponent(challenge!)}',
                          ),
                      ] else ...[
                        if (bearer)
                          field('API token', token, secret: true)
                        else ...[
                          field('Username', user),
                          field('Password', password, secret: true),
                        ],
                        TextButton(
                          onPressed: () => setState(() => bearer = !bearer),
                          child: Text(
                            bearer ? 'Use password' : 'Use API token',
                          ),
                        ),
                      ],
                      FilledButton(
                        onPressed: challenge != null && code.text.length != 6
                            ? null
                            : () => run(login),
                        child: Text(challenge == null ? 'Sign in' : 'Verify'),
                      ),
                      if (challenge == null) ...[
                        for (final panel in [
                          AccountPanel.forgot,
                          AccountPanel.reset,
                          AccountPanel.verify,
                        ])
                          TextButton(
                            onPressed: () => panel.open(context, api),
                            child: Text(panel.title),
                          ),
                        hook('GitHub', '/auth/github/login'),
                        hook('Cloudflare Access', '/cdn-cgi/access/login'),
                      ],
                    ],
                    TextButton(
                      onPressed: () => AccountPanel.setup.open(context, api),
                      child: Text(AccountPanel.setup.title),
                    ),
                    if (busy) const LinearProgressIndicator(),
                    if (status != null)
                      Text(
                        status!,
                        style: TextStyle(
                          color: ok ? colors.tertiary : colors.error,
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

const storageFields = {
  'mode': 'Mode',
  'backend': 'Backend',
  'isolation': 'Isolation',
  'retentionLabel': 'Retention label',
};

class ServerOps {
  ServerOps(this.api);
  final Api? api;
  Map<String, String> _previewStorage = {
    'mode': 'managed',
    'backend': 'SQLite',
    'isolation': 'workspace',
    'retentionLabel': '30 days',
  };

  Future<Json> fleet() async {
    final response =
        await api?.call('health/fleet') ??
        {
          'status': 'Healthy',
          'healthyNodes': 3,
          'totalNodes': 3,
          'autoRecovery': true,
          'lastHeartbeat': DateTime.now().toIso8601String(),
        };
    return response['fleet'] ?? response;
  }

  Future<void> recover() async {
    await api?.call('health/fleet/recover', data: {});
  }

  Future<Map<String, String>> storageConfig() async {
    if (api == null) return Map.of(_previewStorage);
    final response = await api!.call('storage/config');
    final Json config = response['config'] ?? response;
    return {
      for (final key in storageFields.keys) key: config[key] as String? ?? '',
    };
  }

  Future<void> saveStorage(Map<String, String> values) async {
    final data = {
      for (final key in storageFields.keys) key: values[key]!.trim(),
    };
    if (api == null) {
      _previewStorage = data;
    } else {
      await api!.call('storage/config', data: data, update: true);
    }
  }
}

enum _Section {
  fleet('Fleet Health & Recovery'),
  storage('Remote Server Storage Config');

  const _Section(this.title);
  final String title;
}

class ServerSettings extends StatefulWidget {
  const ServerSettings(this.api, {super.key});
  final Api? api;
  @override
  State<ServerSettings> createState() => _ServerSettingsState();
}

class _ServerSettingsState extends State<ServerSettings> {
  late final ops = ServerOps(widget.api);
  @override
  Widget build(BuildContext context) => Column(
    children: [
      for (final section in _Section.values)
        ListTile(
          title: Text(section.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _ServerDialog(ops, section),
          ),
        ),
      ListTile(
        title: const Text("1Password & Core Secrets"),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute<void>(
            builder: (_) => SecretsSettings(RemoteControlClient(widget.api)),
          ),
        ),
      ),
      for (final panel in [
        AccountPanel.setup,
        AccountPanel.verify,
        AccountPanel.preferences,
        AccountPanel.admin,
      ])
        ListTile(
          title: Text(panel.title),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => panel.open(context, widget.api),
        ),
    ],
  );
}

class _ServerDialog extends StatefulWidget {
  const _ServerDialog(this.ops, this.section);
  final ServerOps ops;
  final _Section section;
  @override
  State<_ServerDialog> createState() => _ServerDialogState();
}

class _ServerDialogState extends State<_ServerDialog> {
  bool get fleet => widget.section == _Section.fleet;
  final form = GlobalKey<FormState>();
  Json? health;
  Map<String, String>? config;
  bool busy = false;
  String? status;
  @override
  void initState() {
    super.initState();
    request();
  }

  Future<void> request({bool submit = false}) async {
    if (submit && !fleet && !form.currentState!.validate()) return;
    setState(() {
      busy = true;
      status = null;
    });
    try {
      if (fleet) {
        if (submit) await widget.ops.recover();
        health = await widget.ops.fleet();
        if (submit) status = 'Recovery check requested';
      } else if (submit) {
        await widget.ops.saveStorage(config!);
        status = 'Storage configuration saved';
      } else {
        config = await widget.ops.storageConfig();
      }
    } catch (_) {
      status = 'Server request failed. Try again.';
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final h = health;
    final loaded = h != null || config != null;
    return AlertDialog(
      scrollable: true,
      title: Text(widget.section.title),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.ops.api?.url ?? 'Local preview · No server changes'),
          if (h != null) ...[
            Text('Status · ${h['status'] ?? 'Unknown'}'),
            Text(
              'Healthy nodes · ${h['healthyNodes'] ?? h['healthy'] ?? '?'}/${h['totalNodes'] ?? h['total'] ?? '?'}',
            ),
            Text(
              "Auto-recovery · ${switch (h['autoRecovery'] ?? h['autoRecoveryEnabled']) {
                true => 'On',
                false => 'Off',
                _ => 'Unknown',
              }}",
            ),
            Text(
              'Last heartbeat · ${h['lastHeartbeat'] ?? h['lastHeartbeatAt'] ?? 'Unknown'}',
            ),
          ],
          if (config != null) ...[
            const Text(
              'These settings affect the server. Enter labels only. Keep credentials on the server.',
            ),
            Form(
              key: form,
              child: Column(
                children: [
                  for (final field in storageFields.entries)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TextFormField(
                        enabled: !busy,
                        initialValue: config![field.key],
                        decoration: InputDecoration(labelText: field.value),
                        validator: (value) =>
                            value!.trim().isEmpty ? 'Required' : null,
                        onChanged: (value) => config![field.key] = value,
                      ),
                    ),
                ],
              ),
            ),
          ],
          if (busy) const LinearProgressIndicator(),
          if (status != null) Text(status!),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
        FilledButton(
          onPressed: busy ? null : () => request(submit: loaded),
          child: Text(
            !loaded
                ? 'Retry'
                : fleet
                ? 'Run recovery check'
                : 'Save configuration',
          ),
        ),
      ],
    );
  }
}
