import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'blasto_url.dart';
import 'chat_status.dart';
import 'core/i18n/date_time_format.dart';
import 'core/i18n/languages.dart';
import 'core/i18n/locale_controller.dart';
import 'core_sso.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'localization.dart';
import 'qr_login.dart';
import 'qr_scan.dart';
import 'saved_chats.dart';
import 'setup_email.dart';
import 'setup_email_panel.dart';
import 'shared_accounts.dart';
import 'theme.dart';
import 'workspace.dart';

export 'theme.dart' show theme, blastoTheme, ThemeController;

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await initializeDateFormats();
  onCoreSessionSaved = persistCoreSession;
  final prefs = await SharedPreferences.getInstance();
  final (api, account) = await openAtLaunch(prefs);
  runApp(Bots(prefs, initial: api, account: account));
}

/// What the app opens without waiting for the network. An account without
/// saved chats comes back alone, because its server has to be found first.
Future<(Api?, BlastoAccount?)> openAtLaunch(
  SharedPreferences prefs, [
  http.Client? client,
]) async {
  if (prefs.getBool('preview') == true) return (null, null);
  try {
    final shared = await SharedAccounts.instance.load();
    await SavedChats.retain(prefs, [for (final a in shared.accounts) a.id]);
    if (shared.active case final active?) {
      final api = await openSavedAccount(active, prefs, client);
      if (api != null) await remember(prefs, api, active);
      return (api, api == null ? active : null);
    }
  } on Exception {
    // The last session below does not need the shared accounts.
  }
  return (await openSavedSession(prefs, client), null);
}

/// Notifications in the background belong to the account that was open last.
/// Another Blasto app may have changed it.
Future<void> remember(
  SharedPreferences prefs,
  Api api,
  BlastoAccount account,
) async {
  for (final (key, value) in [
    ('url', api.url),
    ('blasto_url', account.blastoUrl),
  ]) {
    if (prefs.getString(key) != value) await prefs.setString(key, value);
  }
}

class Bots extends StatefulWidget {
  const Bots(this.prefs, {this.initial, this.account, this.client, super.key});
  final SharedPreferences prefs;
  final Api? initial;

  /// A signed-in account whose server still has to be found.
  final BlastoAccount? account;
  final http.Client? client;
  @override
  State<Bots> createState() => _BotsState();
}

class _BotsState extends State<Bots> {
  SharedPreferences get prefs => widget.prefs;
  late bool preview = prefs.getBool('preview') ?? false;
  late Api? api = widget.initial;
  late bool connecting = widget.account != null;
  bool addingAccount = false;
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
    if (widget.account case final account?) unawaited(find(account));
  }

  /// Finds the server of an account without saved chats.
  Future<void> find(BlastoAccount account) async {
    final next = await restoreSharedAccount(account, widget.client);
    if (next != null) await remember(prefs, next, account);
    final last = next ?? await openSavedSession(prefs, widget.client);
    if (mounted) connect(last, false);
  }

  /// Saves the tokens of a reopened session once the server accepts it.
  Future<void> confirm(Api next) async {
    try {
      await next.state();
      if (mounted && api == next && next.account != null) {
        await next.core?.save();
      }
    } catch (_) {
      // The workspace says why it could not connect.
    }
  }

  /// Returns to sign-in when the Core session ends in another Blasto app.
  void watch(Api? next) {
    next?.core?.onEnded = () {
      unawaited(SavedChats(prefs, next).clear());
      if (!mounted || api != next) return;
      navigator.currentState?.popUntil((route) => route.isFirst);
      connect(null, false);
      setState(() => coreEnded = true);
    };
    if (next != null && !next.confirmed) unawaited(confirm(next));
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
      addingAccount = connecting = false;
      coreEnded = false;
    });
  }

  Future<void> addAccount() async {
    setState(() {
      addingAccount = true;
      preview = false;
    });
  }

  Future<bool> switchAccount(String id, {bool search = false}) async {
    final store = await SharedAccounts.instance.activate(id);
    final account = store.active;
    if (account == null) return false;
    final next =
        (search
            ? null
            : await openSavedAccount(account, prefs, widget.client)) ??
        await restoreSharedAccount(account, widget.client);
    if (next == null) return false;
    await remember(prefs, next, account);
    connect(next, false);
    return true;
  }

  /// Looks for the server again when the saved address does not answer. It may
  /// have moved while the app was closed.
  Future<void> relocate() async {
    final old = api;
    final account = SharedAccounts.instance.cache.accounts
        .where((a) => a.id == old?.account)
        .firstOrNull;
    if (old == null || account == null) return;
    try {
      final stack = await resolveBlastoStack(account.blastoUrl, widget.client);
      final core = old.core?.provider.issuer;
      if (stack.botsUrl == old.url &&
          (core == null || stack.coreUrl == null || stack.coreUrl == core)) {
        return;
      }
    } on Exception {
      return;
    }
    if (mounted && api == old) await switchAccount(account.id, search: true);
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
        home: connecting && !addingAccount
            ? const _Connecting()
            : !addingAccount && (preview || api != null)
            ? Workspace(
                prefs,
                api,
                connect,
                themes: themes,
                key: ValueKey(api),
                addAccount: addAccount,
                switchAccount: switchAccount,
                relocate: relocate,
                serverSettings: ServerSettings(api, locales: locales),
              )
            : Setup(
                prefs,
                connect,
                locales: locales,
                callbacks: callbacks,
                coreEnded: coreEnded,
                onCancel: addingAccount
                    ? () => setState(() => addingAccount = false)
                    : null,
              ),
      ),
    ),
  );
}

class _Connecting extends StatelessWidget {
  const _Connecting();

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(child: ChatStatus(context.l10n.statusConnecting)),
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
    this.scanQr,
    this.onCancel,
    super.key,
  });
  final LocaleController? locales;
  final CoreCallbacks? callbacks;
  final bool coreEnded;
  final http.Client? client;
  final Future<bool> Function(Uri url) open;
  final Future<String?> Function(BuildContext context)? scanQr;
  final VoidCallback? onCancel;
  final SharedPreferences prefs;
  final Connect connect;
  @override
  State<Setup> createState() => _SetupState();
}

class _SetupState extends State<Setup> {
  late final url = TextEditingController(
    text: widget.prefs.getString('blasto_url') ?? widget.prefs.getString('url'),
  );
  final user = TextEditingController(),
      password = TextEditingController(),
      code = TextEditingController(),
      token = TextEditingController();
  Api? api;
  String? status, challenge;
  bool busy = false,
      ok = false,
      core = false,
      finishKey = false,
      passwordForm = false;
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
      if (e is CoreSsoException) passwordForm = true;
      status = switch (e) {
        ApiException() => context.requestError(e),
        InvalidServerUrl() => context.l10n.invalidUrl,
        _SetupError.signInIncomplete => context.l10n.signInIncomplete,
        _SetupError.browserFailed => context.l10n.browserFailed,
        CoreSsoException(reason: CoreFailure.denied) =>
          context.l10n.coreSignInDenied,
        CoreSsoException() => context.l10n.coreSignInFailed,
        QrLoginException(invalid: true) => context.l10n.invalidQr,
        QrLoginException() => context.l10n.qrSignInFailed,
        FormatException() => context.l10n.connectionFailed,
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

  Future<BlastoStack> resolve() async {
    final stack = await resolveBlastoStack(url.text, widget.client);
    await widget.prefs.setString('blasto_url', stack.blastoUrl);
    if (!mounted) return stack;
    url.text = stack.blastoUrl;
    api = connection(stack.botsUrl);
    core =
        stack.coreUrl != null &&
        await coreEnabled(stack.botsUrl, widget.client);
    return stack;
  }

  Future<void> signInWithCore() async {
    await resolve();
    if (!core) {
      passwordForm = true;
      if (!mounted) return;
      status = context.l10n.coreUnavailable;
      ok = false;
      return;
    }
    await startCore();
  }

  Future<void> openPassword() async {
    await resolve();
    passwordForm = true;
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
      var blastoUrl = a.url;
      try {
        blastoUrl = normalize(url.text);
        await widget.prefs.setString('blasto_url', blastoUrl);
      } on FormatException {
        await widget.prefs.setString('blasto_url', a.url);
      }
      final account = accountFromCore(blastoUrl: blastoUrl, session: session);
      await SharedAccounts.instance.remember(account);
      a.account = account.owner;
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
    final blastoUrl = normalize(url.text);
    await widget.prefs.setString('blasto_url', blastoUrl);
    final account = accountFromPassword(
      blastoUrl: blastoUrl,
      username: user.text.trim(),
      session: a.session,
    );
    await SharedAccounts.instance.remember(account);
    a.account = account.owner;
    if (!finishKey) TextInput.finishAutofillContext(shouldSave: true);
    if (mounted) widget.connect(a, false);
  }

  Future<void> signInWithQr() async {
    final raw = await (widget.scanQr ?? scanQrCode)(context);
    if (raw == null || !mounted) return;
    await run(() async {
      final link = QrLoginLink.parse(raw);
      if (link == null || !link.isLink) {
        throw const QrLoginException(invalid: true);
      }
      try {
        final next = await redeemQrLogin(link, client: widget.client);
        await widget.prefs.setString('url', next.url);
        await widget.prefs.setString('blasto_url', normalize(link.core));
        if (mounted) widget.connect(next, false);
      } on QrLoginException {
        rethrow;
      } on Exception {
        throw const QrLoginException();
      }
    });
  }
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
  void resetForm() => setState(() {
    api = null;
    challenge = null;
    finishKey = false;
    passwordForm = false;
    status = null;
    password.clear();
    code.clear();
    token.clear();
  });

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final palette = BlastoPalette.of(context);
    final l10n = context.l10n;
    final signingIn = passwordForm || challenge != null || finishKey;
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: AbsorbPointer(
                absorbing: busy,
                child: Card(
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        height: 4,
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              palette.accent,
                              palette.accentSoft,
                              palette.accent,
                            ],
                          ),
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: 14,
                          children: [
                            Center(
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Image.asset(
                                  'assets/repo-icons/bots-512.png',
                                  width: 56,
                                  height: 56,
                                  excludeFromSemantics: true,
                                ),
                              ),
                            ),
                            Text(
                              l10n.appTitle,
                              textAlign: TextAlign.center,
                              style: headingStyle(context, 30),
                            ),
                            if (widget.coreEnded && status == null)
                              Text(
                                l10n.coreEnded,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: colors.error),
                              ),
                            if (!signingIn) ...[
                              TextField(
                                controller: url,
                                keyboardType: TextInputType.url,
                                autocorrect: false,
                                decoration: InputDecoration(
                                  labelText: l10n.blastoUrl,
                                  hintText: l10n.blastoUrlHint,
                                ),
                              ),
                              FilledButton(
                                onPressed: () => run(signInWithCore),
                                child: Text(l10n.coreSignIn),
                              ),
                              OutlinedButton(
                                onPressed: signInWithQr,
                                child: Text(l10n.scanQrCode),
                              ),
                              Text(
                                l10n.oneSignIn,
                                textAlign: TextAlign.center,
                                style: TextStyle(color: palette.muted),
                              ),
                              ExpansionTile(
                                title: Text(l10n.moreOptions),
                                maintainState: true,
                                childrenPadding: const EdgeInsets.only(top: 8),
                                expandedCrossAxisAlignment:
                                    CrossAxisAlignment.stretch,
                                children: [
                                  TextButton(
                                    onPressed: () => run(openPassword),
                                    child: Text(l10n.signInWithPassword),
                                  ),
                                  TextButton(
                                    onPressed: () => widget.connect(null, true),
                                    child: Text(l10n.tryPreview),
                                  ),
                                  panelButton(AccountPanel.setup),
                                ],
                              ),
                              if (widget.onCancel != null)
                                TextButton(
                                  onPressed: widget.onCancel,
                                  child: Text(l10n.back),
                                ),
                            ] else ...[
                              if (core && challenge == null && !finishKey)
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
                                for (final m in methods.where(
                                  (m) => m != 'totp',
                                ))
                                  hook(
                                    l10n.securityKey(m),
                                    '/auth/${Uri.encodeComponent(m)}?challenge=${Uri.encodeComponent(challenge!)}',
                                  ),
                              ] else
                                AutofillGroup(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    spacing: 14,
                                    children: [
                                      TextField(
                                        controller: user,
                                        keyboardType:
                                            TextInputType.emailAddress,
                                        textInputAction: TextInputAction.next,
                                        autofillHints: const [
                                          AutofillHints.username,
                                          AutofillHints.email,
                                        ],
                                        autocorrect: false,
                                        decoration: InputDecoration(
                                          labelText: l10n.username,
                                        ),
                                      ),
                                      TextField(
                                        controller: password,
                                        obscureText: true,
                                        keyboardType:
                                            TextInputType.visiblePassword,
                                        textInputAction: TextInputAction.done,
                                        autofillHints: const [
                                          AutofillHints.password,
                                        ],
                                        autocorrect: false,
                                        onSubmitted: (_) => run(login),
                                        decoration: InputDecoration(
                                          labelText: l10n.password,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              FilledButton(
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
                                  childrenPadding: const EdgeInsets.only(
                                    top: 8,
                                  ),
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
                                onPressed: resetForm,
                                child: Text(
                                  l10n.switchServer,
                                  style: TextStyle(color: palette.muted),
                                ),
                              ),
                            ],
                            if (busy)
                              Center(child: ChatStatus(l10n.statusConnecting)),
                            if (status != null)
                              Text(
                                status!,
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                  color: ok
                                      ? palette.successText
                                      : palette.dangerText,
                                ),
                              ),
                          ],
                        ),
                      ),
                    ],
                  ),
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
      ListTile(
        title: Text(AccountPanel.setup.title(context)),
        trailing: const Icon(Icons.chevron_right),
        onTap: () => AccountPanel.setup.open(context, api),
      ),
      ExpansionTile(
        title: Text(context.l10n.email),
        children: [
          for (final panel in [AccountPanel.verify, AccountPanel.preferences])
            ListTile(
              title: Text(panel.title(context)),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => panel.open(context, api),
            ),
        ],
      ),
    ],
  );
}
