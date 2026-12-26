import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'chat_status.dart';
import 'core/i18n/date_time_format.dart';
import 'core/i18n/languages.dart';
import 'core/i18n/locale_controller.dart';
import 'core_sso.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'localization.dart';
import 'setup_email.dart';
import 'setup_email_panel.dart';
import 'theme.dart';
import 'workspace.dart';

export 'theme.dart' show theme, blastoTheme, ThemeController;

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

class Bots extends StatefulWidget {
  const Bots(
    this.prefs, {
    this.initial,
    super.key,
  });
  final SharedPreferences prefs;
  final Api? initial;
  @override
  State<Bots> createState() => _BotsState();
}

class _BotsState extends State<Bots> {
  SharedPreferences get prefs => widget.prefs;
  late bool preview = prefs.getBool('preview') ?? false;
  late Api? api = widget.initial;
  late final locales = LocaleController(prefs, api);
  late final themes = ThemeController(prefs);
  final callbacks = CoreCallbacks();
  final navigator = GlobalKey<NavigatorState>();
  bool coreEnded = false;

  @override
  void initState() {
    super.initState();
    watch(api);
    themes.connect(api);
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
    themes.dispose();
    super.dispose();
  }

  void connect(Api? next, bool demo) {
    api?.onSessionEnd?.call();
    locales.connect(next);
    themes.connect(next);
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
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: themes,
    builder: (_, _) => ValueListenableBuilder<Locale?>(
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
        theme: blastoTheme(false),
        darkTheme: blastoTheme(true),
        themeMode: themes.mode,
        builder: (context, child) =>
            AnnotatedRegion(value: systemBars(context), child: child!),
        home: preview || api != null
            ? Workspace(
                prefs,
                api,
                connect,
                themes: themes,
                locales: locales,
                key: ValueKey(api),
                serverSettings: ServerSettings(
                  api,
                  locales: locales,
                ),
              )
            : Setup(
                prefs,
                connect,
                locales: locales,
                callbacks: callbacks,
                coreEnded: coreEnded,
              ),
      ),
    ),
  );
}

enum _SetupError { signInIncomplete, browserFailed }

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
      code = TextEditingController(),
      token = TextEditingController();
  late final servers = widget.prefs.getStringList('servers') ?? [];
  Api? api;
  String? status, challenge;
  bool busy = false, ok = false, core = false, finishKey = false;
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
    for (final c in [url, user, password, code, token]) {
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
        ApiException() => context.requestError(e),
        InvalidServerUrl() => context.l10n.invalidUrl,
        _SetupError.signInIncomplete => context.l10n.signInIncomplete,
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
    if (finishKey) {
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
      throw _SetupError.signInIncomplete;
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
      finishKey = true;
      challenge = null;
      if (!mounted) return;
      status = context.l10n.pasteSecurityCode;
      ok = true;
    }),
    child: Text(label),
  );
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = BlastoPalette.of(context);
    final l10n = context.l10n;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: AbsorbPointer(
                absorbing: busy,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: 14,
                  children: [
                    Center(
                      child: Image.asset(
                        'assets/repo-icons/bots-512.png',
                        width: 48,
                        height: 48,
                        excludeFromSemantics: true,
                      ),
                    ),
                    Text(
                      api == null ? l10n.connectWorkspace : l10n.signIn,
                      textAlign: TextAlign.center,
                      style: replyStyle(context)
                          .copyWith(fontSize: 28, height: 1.25),
                    ),
                    const SizedBox(height: 4),
                    if (widget.coreEnded && status == null)
                      Text(
                        l10n.coreEnded,
                        textAlign: TextAlign.center,
                        style: TextStyle(color: colors.error),
                      ),
                    if (api == null) ...[
                      TextField(
                        controller: url,
                        keyboardType: TextInputType.url,
                        autocorrect: false,
                        decoration: InputDecoration(
                          labelText: l10n.serverUrl,
                          hintText: 'https://bots.blasto.dev',
                        ),
                      ),
                      FilledButton(
                        onPressed: () => run(check),
                        child: Text(l10n.testConnection),
                      ),
                      for (final s in servers)
                        ListTile(
                          title: Text(s),
                          trailing: const Icon(Icons.chevron_right),
                          onTap: () {
                            url.text = s;
                            run(check);
                          },
                        ),
                      TextButton(
                        onPressed: () => widget.connect(null, true),
                        child: Text(l10n.tryPreview),
                      ),
                      panelButton(AccountPanel.setup),
                    ] else ...[
                      if (core && challenge == null)
                        FilledButton(
                          onPressed: () => run(startCore),
                          child: Text(l10n.coreSignIn),
                        ),
                      if (finishKey)
                        TextField(
                          controller: token,
                          obscureText: true,
                          autocorrect: false,
                          onChanged: (_) => setState(() {}),
                          decoration: InputDecoration(
                            labelText: l10n.securityCode,
                          ),
                        )
                      else if (challenge != null) ...[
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
                              labelText: l10n.authCode,
                            ),
                          ),
                        for (final m in methods.where((m) => m != 'totp'))
                          hook(
                            l10n.securityKey(m),
                            '/auth/${Uri.encodeComponent(m)}?challenge=${Uri.encodeComponent(challenge!)}',
                          ),
                      ] else ...[
                        field(l10n.username, user),
                        field(l10n.password, password, secret: true),
                      ],
                      FilledButton(
                        // Blasto Core is the main way in when it is offered.
                        style: core && challenge == null && !finishKey
                            ? FilledButton.styleFrom(
                                backgroundColor: palette.alt,
                                foregroundColor: palette.ink,
                              )
                            : null,
                        onPressed: finishKey
                            ? (token.text.trim().isEmpty
                                  ? null
                                  : () => run(login))
                            : challenge != null &&
                                  (!methods.contains('totp') ||
                                      code.text.length != 6)
                            ? null
                            : () => run(login),
                        child: Text(
                          challenge == null ? l10n.signIn : l10n.verify,
                        ),
                      ),
                      if (challenge == null) ...[
                        panelButton(AccountPanel.forgot),
                        ExpansionTile(
                          title: Text(l10n.moreOptions),
                          maintainState: true,
                          childrenPadding: const EdgeInsets.only(top: 8),
                          expandedCrossAxisAlignment:
                              CrossAxisAlignment.stretch,
                          children: [
                            panelButton(AccountPanel.reset),
                            panelButton(AccountPanel.verify),
                            panelButton(AccountPanel.setup),
                          ],
                        ),
                      ],
                      TextButton(
                        onPressed: () => setState(() {
                          api = null;
                          challenge = null;
                          finishKey = false;
                          status = null;
                          password.clear();
                          code.clear();
                          token.clear();
                        }),
                        child: Text(
                          l10n.switchServer,
                          style: TextStyle(color: palette.muted),
                        ),
                      ),
                    ],
                    if (busy) Center(child: ChatStatus(l10n.statusConnecting)),
                    if (status != null)
                      Text(
                        status!,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: ok ? palette.successText : palette.dangerText,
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

  Widget panelButton(AccountPanel panel) => TextButton(
    onPressed: () => panel.open(context, api),
    child: Text(panel.title(context), textAlign: TextAlign.center),
  );
}


class ServerSettings extends StatelessWidget {
  const ServerSettings(this.api, {this.locales, super.key});
  final LocaleController? locales;
  final Api? api;
  @override
  Widget build(BuildContext context) => Column(
    children: [
      if (locales case final controller?)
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
      for (final panel in [
        AccountPanel.setup,
        AccountPanel.verify,
        AccountPanel.preferences,
      ])
        ListTile(
          title: Text(panel.title(context)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => panel.open(context, api),
        ),
    ],
  );
}
