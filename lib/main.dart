import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'core/i18n/date_time_format.dart';
import 'core/i18n/languages.dart';
import 'core/i18n/locale_controller.dart';
import 'core_sso.dart';
import 'credentials_sheet.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'localization.dart';
import 'remote_control.dart';
import 'setup_email.dart';
import 'setup_email_panel.dart';
import 'workspace.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormats();
  final prefs = await SharedPreferences.getInstance();
  final url = prefs.getString('url');
  Api? api;
  if (url != null && prefs.getBool('preview') != true) {
    try {
      final session = await storage.read(key: url);
      if (session != null) api = Api.restore(url, session);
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
  late final locales = LocaleController(prefs, api);
  final callbacks = CoreCallbacks();
  final navigator = GlobalKey<NavigatorState>();
  bool coreEnded = false;

  @override
  void initState() {
    super.initState();
    watch(api);
    if (api != null) unawaited(api!.acknowledgeMobilePairing());
  }

  /// Returns to sign-in when the Core session ends in another Blasto app.
  void watch(Api? next) {
    next?.core?.onEnded = () {
      if (!mounted || api != next) return;
      navigator.currentState?.popUntil((route) => route.isFirst);
      connect(null, false);
      setState(() => coreEnded = true);
    };
  }

  @override
  void dispose() {
    callbacks.dispose();
    locales.dispose();
    super.dispose();
  }

  void connect(Api? next, bool demo) {
    api?.onSessionEnd?.call();
    locales.connect(next);
    watch(next);
    if (next != null && !demo) unawaited(next.acknowledgeMobilePairing());
    prefs.setBool('preview', demo);
    setState(() {
      preview = demo;
      api = next;
      coreEnded = false;
    });
  }

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Locale?>(
    valueListenable: locales,
    builder: (_, locale, _) => MaterialApp(
      navigatorKey: navigator,
      locale: locale,
      localeListResolutionCallback: (devices, _) =>
          Locale(deviceLanguage((devices ?? []).map((l) => l.languageCode))),
      localizationsDelegates: AppLocalizations.localizationsDelegates,
      supportedLocales: AppLocalizations.supportedLocales,
      onGenerateTitle: (context) => context.l10n.appTitle,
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
              serverSettings: ServerSettings(api, locales: locales),
            )
          : Setup(
              prefs,
              connect,
              locales: locales,
              callbacks: callbacks,
              coreEnded: coreEnded,
            ),
    ),
  );
}

enum _SetupError { tokenRequired, browserFailed }

Future<bool> openBrowser(Uri url) =>
    launchUrl(url, mode: LaunchMode.externalApplication);

class Setup extends StatefulWidget {
  const Setup(
    this.prefs,
    this.connect, {
    this.locales,
    this.callbacks,
    this.coreEnded = false,
    this.client,
    this.open = openBrowser,
    super.key,
  });
  final LocaleController? locales;
  final CoreCallbacks? callbacks;
  final bool coreEnded;
  final http.Client? client;
  final Future<bool> Function(Uri url) open;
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
  bool busy = false, bearer = false, ok = false, core = false;
  List<String> methods = [];
  @override
  void initState() {
    super.initState();
    widget.callbacks?.addListener(finishCore);
    // The link may have started the app.
    WidgetsBinding.instance.addPostFrameCallback((_) => finishCore());
  }

  @override
  void dispose() {
    widget.callbacks?.removeListener(finishCore);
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
      if (!mounted) return;
      status = switch (e) {
        ApiException(:final statusCode) => context.l10n.httpError(statusCode),
        InvalidServerUrl() => context.l10n.invalidUrl,
        _SetupError.tokenRequired => context.l10n.tokenRequired,
        _SetupError.browserFailed => context.l10n.browserFailed,
        CoreSsoException(reason: CoreFailure.denied) =>
          context.l10n.coreSignInDenied,
        CoreSsoException() => context.l10n.coreSignInFailed,
        _ => context.l10n.connectionFailed,
      };
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Api connection(String server) {
    final client = Api(server, '', widget.client);
    final controller = widget.locales;
    if (controller != null) client.language = () => controller.language;
    return client;
  }

  Future<void> check() async {
    final server = normalize(url.text);
    final client = connection(server);
    try {
      await client.call('state');
      if (!mounted) return;
      status = context.l10n.connected;
    } on ApiException catch (e) {
      if (![401, 403, 302].contains(e.statusCode)) {
        rethrow;
      }
      if (!mounted) return;
      status = context.l10n.reachable;
    }
    if (!servers.contains(server)) servers.add(server);
    await widget.prefs.setStringList('servers', servers);
    core = await coreEnabled(server, widget.client);
    if (!mounted) return;
    url.text = server;
    api = client;
    ok = true;
  }

  Future<void> startCore() async {
    final attempt = await CoreSignIn.start(api!.url, widget.client);
    if (!await widget.open(attempt.authorizationUrl)) {
      throw _SetupError.browserFailed;
    }
    if (!mounted) return;
    status = context.l10n.coreContinue;
    ok = true;
  }

  Future<void> finishCore() async {
    final callback = widget.callbacks?.take();
    if (callback == null || !mounted) return;
    await run(() async {
      final attempt = await CoreSignIn.pending();
      if (attempt == null) return;
      final session = await attempt.finish(callback, widget.client);
      final a = connection(attempt.server)..core = session;
      await a.call('state');
      await session.save();
      await widget.prefs.setString('url', a.url);
      if (mounted) widget.connect(a, false);
    });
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
      throw _SetupError.tokenRequired;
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
      if (!await widget.open(Uri.parse('${api!.url}$path'))) {
        throw _SetupError.browserFailed;
      }
      bearer = true;
      challenge = null;
      if (!mounted) return;
      status = context.l10n.pasteToken;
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
                        Text(
                          context.l10n.appTitle,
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
                      api == null
                          ? context.l10n.connectWorkspace
                          : context.l10n.signIn,
                      style: const TextStyle(
                        fontSize: 30,
                        fontWeight: FontWeight.bold,
                        letterSpacing: -1,
                      ),
                    ),
                    if (widget.coreEnded && status == null)
                      Text(
                        context.l10n.coreEnded,
                        style: TextStyle(color: colors.error),
                      ),
                    if (api == null) ...[
                      Text(context.l10n.enterUrl),
                      TextField(
                        controller: url,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: context.l10n.serverUrl,
                          hintText: 'https://bots.blasto.dev',
                        ),
                      ),
                      FilledButton(
                        onPressed: () => run(check),
                        child: Text(context.l10n.testConnection),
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
                        label: Text(context.l10n.tryPreview),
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
                        child: Text(context.l10n.changeServer(api!.url)),
                      ),
                      if (core && challenge == null) ...[
                        FilledButton.icon(
                          onPressed: () => run(startCore),
                          icon: const Icon(Icons.login),
                          label: Text(context.l10n.coreSignIn),
                        ),
                        Text(context.l10n.coreSignInHint),
                        const Divider(),
                      ],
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
                            decoration: InputDecoration(
                              labelText: context.l10n.authCode,
                            ),
                          ),
                        for (final m in methods.where((m) => m != 'totp'))
                          hook(
                            context.l10n.securityKey(m),
                            '/auth/${Uri.encodeComponent(m)}?challenge=${Uri.encodeComponent(challenge!)}',
                          ),
                      ] else ...[
                        if (bearer)
                          field(context.l10n.apiToken, token, secret: true)
                        else ...[
                          field(context.l10n.username, user),
                          field(context.l10n.password, password, secret: true),
                        ],
                        TextButton(
                          onPressed: () => setState(() => bearer = !bearer),
                          child: Text(
                            bearer
                                ? context.l10n.usePassword
                                : context.l10n.useToken,
                          ),
                        ),
                      ],
                      FilledButton(
                        onPressed: challenge != null && code.text.length != 6
                            ? null
                            : () => run(login),
                        child: Text(
                          challenge == null
                              ? context.l10n.signIn
                              : context.l10n.verify,
                        ),
                      ),
                      if (challenge == null) ...[
                        for (final panel in [
                          AccountPanel.forgot,
                          AccountPanel.reset,
                          AccountPanel.verify,
                        ])
                          TextButton(
                            onPressed: () => panel.open(context, api),
                            child: Text(panel.title(context)),
                          ),
                        hook('GitHub', '/auth/github/login'),
                        hook('Cloudflare Access', '/cdn-cgi/access/login'),
                      ],
                    ],
                    TextButton(
                      onPressed: () => AccountPanel.setup.open(context, api),
                      child: Text(AccountPanel.setup.title(context)),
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

const storageFields = ['mode', 'backend', 'isolation', 'retentionLabel'];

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
    return {for (final key in storageFields) key: config[key] as String? ?? ''};
  }

  Future<void> saveStorage(Map<String, String> values) async {
    final data = {for (final key in storageFields) key: values[key]!.trim()};
    if (api == null) {
      _previewStorage = data;
    } else {
      await api!.call('storage/config', data: data, update: true);
    }
  }
}

enum _Section {
  fleet,
  storage;

  String title(BuildContext context) =>
      this == fleet ? context.l10n.fleet : context.l10n.storageConfig;
}

class ServerSettings extends StatefulWidget {
  const ServerSettings(this.api, {this.locales, super.key});
  final LocaleController? locales;
  final Api? api;
  @override
  State<ServerSettings> createState() => _ServerSettingsState();
}

class _ServerSettingsState extends State<ServerSettings> {
  late final ops = ServerOps(widget.api);
  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (widget.locales case final controller?)
        ListTile(
          title: Text(context.l10n.language),
          subtitle: DropdownButton<String>(
            isExpanded: true,
            value: controller.value?.languageCode ?? '',
            items: [
              DropdownMenuItem(
                value: '',
                child: Text(context.l10n.systemDefault),
              ),
              DropdownMenuItem(value: 'en', child: Text(context.l10n.english)),
              DropdownMenuItem(value: 'es', child: Text(context.l10n.spanish)),
            ],
            onChanged: (code) {
              if (code != null) controller.select(code);
            },
          ),
        ),
      for (final section in _Section.values)
        ListTile(
          title: Text(section.title(context)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => showDialog<void>(
            context: context,
            builder: (_) => _ServerDialog(ops, section),
          ),
        ),
      ListTile(
        title: Text(context.l10n.secretsSettings),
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
          title: Text(panel.title(context)),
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
        if (submit && mounted) status = context.l10n.recoveryRequested;
      } else if (submit) {
        await widget.ops.saveStorage(config!);
        if (!mounted) return;
        status = context.l10n.storageSaved;
      } else {
        config = await widget.ops.storageConfig();
      }
    } catch (_) {
      if (!mounted) return;
      status = context.l10n.requestFailed;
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
      title: Text(widget.section.title(context)),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(widget.ops.api?.url ?? context.l10n.previewServer),
          if (h != null) ...[
            Text(
              context.l10n.statusLabel(
                context.l10n.label(h['status'] ?? context.l10n.unknown),
              ),
            ),
            Text(
              context.l10n.healthyNodes(
                h['healthyNodes'] ?? h['healthy'] ?? '?',
                h['totalNodes'] ?? h['total'] ?? '?',
              ),
            ),
            Text(
              context.l10n.autoRecovery(switch (h['autoRecovery'] ??
                  h['autoRecoveryEnabled']) {
                true => context.l10n.onLabel,
                false => context.l10n.offLabel,
                _ => context.l10n.unknown,
              }),
            ),
            Text(
              context.l10n.heartbeat(
                formatTimestamp(
                      h['lastHeartbeat'] ?? h['lastHeartbeatAt'],
                      context.l10n.localeName,
                    ) ??
                    context.l10n.unknown,
              ),
            ),
          ],
          if (config != null) ...[
            Text(context.l10n.storageNotice),
            Form(
              key: form,
              child: Column(
                children: [
                  for (final field in storageFields)
                    Padding(
                      padding: const EdgeInsets.only(top: 12),
                      child: TextFormField(
                        enabled: !busy,
                        initialValue: widget.ops.api == null
                            ? context.l10n.sample(config![field]!)
                            : config![field],
                        decoration: InputDecoration(
                          labelText: switch (field) {
                            'mode' => context.l10n.mode,
                            'backend' => context.l10n.backend,
                            'isolation' => context.l10n.isolation,
                            _ => context.l10n.retentionLabel,
                          },
                        ),
                        validator: (value) => value!.trim().isEmpty
                            ? context.l10n.requiredField
                            : null,
                        onChanged: (value) => config![field] = value,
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
          child: Text(context.l10n.close),
        ),
        FilledButton(
          onPressed: busy ? null : () => request(submit: loaded),
          child: Text(
            !loaded
                ? context.l10n.retry
                : fleet
                ? context.l10n.recover
                : context.l10n.saveConfig,
          ),
        ),
      ],
    );
  }
}
