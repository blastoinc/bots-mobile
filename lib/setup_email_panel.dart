// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'localization.dart';
import 'setup_email.dart';

enum AccountPanel {
  setup,
  forgot,
  reset,
  verify,
  preferences,
  admin;

  String title(BuildContext context) => switch (this) {
    setup => context.l10n.guidedSetup,
    forgot => context.l10n.forgotPassword,
    reset => context.l10n.resetPassword,
    verify => context.l10n.verifyEmail,
    preferences => context.l10n.emailPreferences,
    admin => context.l10n.emailAdmin,
  };
  bool get refreshable => this == setup || this == preferences || this == admin;

  void open(BuildContext context, Api? api) {
    showDialog<void>(
      context: context,
      builder: (_) => SetupEmailPanel(this, api),
    );
  }
}

class SetupEmailPanel extends StatefulWidget {
  const SetupEmailPanel(this.panel, this.api, {super.key});
  final AccountPanel panel;
  final Api? api;

  @override
  State<SetupEmailPanel> createState() => _SetupEmailPanelState();
}

class _SetupEmailPanelState extends State<SetupEmailPanel> {
  final email = TextEditingController(),
      token = TextEditingController(),
      password = TextEditingController();
  late AccountPanel panel = widget.panel;
  Walkthrough guide = const Walkthrough();
  EmailStatus? status;
  EmailPreferences? preferences;
  String? message;
  bool busy = false, live = false;

  @override
  void initState() {
    super.initState();
    if (widget.api != null && panel.refreshable) {
      load();
    }
  }

  @override
  void dispose() {
    email.dispose();
    token.dispose();
    password.dispose();
    super.dispose();
  }

  Future<void> run(Future<void> Function(Api) action) async {
    final api = widget.api;
    if (busy || api == null) return;
    setState(() {
      busy = true;
      message = null;
    });
    try {
      await action(api);
    } on ApiException catch (e) {
      if (!mounted) return;
      message = switch (e.statusCode) {
        404 || 405 || 501 => context.l10n.featureUnavailable,
        401 || 403 => context.l10n.permissionRequired,
        400 || 422 => context.l10n.checkToken,
        429 => context.l10n.rateLimited,
        _ => context.l10n.serverFailure,
      };
    } on FormatException catch (_) {
      if (!mounted) return;
      message = context.l10n.incompatibleData;
    } catch (_) {
      if (!mounted) return;
      message = context.l10n.connectionError;
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  void load() => run((api) async {
    live = false;
    switch (panel) {
      case AccountPanel.setup:
        guide = const Walkthrough();
        guide = await api.walkthrough();
      case AccountPanel.preferences:
        preferences = null;
        preferences = await api.emailPreferences();
      case AccountPanel.admin:
        status = await api.emailStatus();
      default:
        return;
    }
    live = true;
  });

  Widget field(
    String label,
    TextEditingController controller, {
    bool secret = false,
  }) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: TextField(
      controller: controller,
      obscureText: secret,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: controller == email
          ? TextInputType.emailAddress
          : TextInputType.text,
      decoration: InputDecoration(labelText: label),
    ),
  );

  Widget action(
    String label,
    Future<Json> Function(Api) request,
    String success, {
    List<TextEditingController> requiredFields = const [],
    VoidCallback? after,
  }) => FilledButton(
    onPressed: busy || widget.api == null
        ? null
        : () {
            if (requiredFields.any((c) => c.text.trim().isEmpty) ||
                requiredFields.contains(email) &&
                    !RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$')
                        .hasMatch(email.text.trim())) {
              setState(() => message = context.l10n.checkFields);
              return;
            }
            run((api) async {
              final result = await request(api);
              if (!mounted) return;
              if (result['ok'] == false ||
                  result['success'] == false ||
                  result['error'] != null) {
                message = context.l10n.requestDeclined;
                return;
              }
              after?.call();
              message = success;
            });
          },
    child: Text(label),
  );

  List<Widget> testEmail() => [
    field(context.l10n.recipientEmail, email),
    action(
      context.l10n.sendTestEmail,
      (api) => api.sendTestEmail(email.text.trim()),
      context.l10n.testRequested,
      requiredFields: [email],
    ),
  ];

  List<Widget> content() {
    switch (panel) {
      case AccountPanel.setup:
        return [
          if (!live) Text(context.l10n.setupChecklist),
          if (guide.dismissed)
            Text(context.l10n.dismissed)
          else ...[
            for (final step in guide.steps)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(context.l10n.sample(step.title)),
                subtitle: Text(
                  context.l10n.detailPair(
                    context.l10n.label(step.status.name),
                    context.l10n.sample(step.description),
                  ),
                ),
              ),
            if (live) ...testEmail(),
          ],
          if (live)
            action(
              guide.dismissed
                  ? context.l10n.reopenGuide
                  : context.l10n.dismissGuide,
              (api) => api.setDismissed(!guide.dismissed),
              context.l10n.progressSaved,
              after: () => guide = Walkthrough(guide.steps, !guide.dismissed),
            ),
        ];
      case AccountPanel.forgot:
        return [
          field(context.l10n.emailAddress, email),
          action(
            context.l10n.sendResetEmail,
            (api) => api.forgotPassword(email.text.trim()),
            context.l10n.resetSent,
            requiredFields: [email],
            after: () => panel = AccountPanel.reset,
          ),
        ];
      case AccountPanel.reset:
        return [
          field(context.l10n.resetToken, token, secret: true),
          field(context.l10n.newPassword, password, secret: true),
          action(
            context.l10n.resetPassword,
            (api) => api.resetPassword(token.text.trim(), password.text),
            context.l10n.passwordReset,
            requiredFields: [token, password],
            after: () {
              token.clear();
              password.clear();
            },
          ),
        ];
      case AccountPanel.verify:
        return [
          field(context.l10n.emailAddress, email),
          action(
            context.l10n.requestVerification,
            (api) => api.requestVerification(email.text.trim()),
            context.l10n.verificationSent,
            requiredFields: [email],
          ),
          field(context.l10n.verificationToken, token, secret: true),
          action(
            context.l10n.confirmEmail,
            (api) => api.confirmVerification(token.text.trim()),
            context.l10n.emailVerified,
            requiredFields: [token],
            after: token.clear,
          ),
        ];
      case AccountPanel.preferences:
        final current = preferences ?? EmailPreferences({});
        return [
          for (final entry in current.categories.entries)
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: Text(context.l10n.label(categoryLabel(entry.key))),
              subtitle: EmailPreferences.mandatory(entry.key)
                  ? Text(context.l10n.alwaysEnabled)
                  : null,
              value: entry.value,
              onChanged: !live || busy || EmailPreferences.mandatory(entry.key)
                  ? null
                  : (value) => setState(() {
                      message = null;
                      preferences = EmailPreferences({
                        ...current.categories,
                        entry.key: value,
                      });
                    }),
            ),
          if (live)
            action(
              context.l10n.savePreferences,
              (api) => api.savePreferences(current),
              context.l10n.preferencesSaved,
            ),
        ];
      case AccountPanel.admin:
        final current = status;
        return [
          if (live && current != null) ...[
            Text(context.l10n.configured(flag(current.configured))),
            Text(context.l10n.sendingEnabled(flag(current.enabled))),
            if (current.from != null)
              Text(context.l10n.emailFrom(current.from!)),
            ...testEmail(),
          ],
        ];
    }
  }

  String flag(bool? value) => value == null
      ? context.l10n.unknown
      : value
      ? context.l10n.yes
      : context.l10n.no;

  String categoryLabel(String key) {
    final words = key
        .replaceAllMapped(RegExp('[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}')
        .replaceAll(RegExp('[_-]'), ' ')
        .trim();
    return words.isEmpty
        ? context.l10n.notifications
        : words[0].toUpperCase() + words.substring(1);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(panel.title(context)),
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!busy || live || !panel.refreshable) ...content(),
          if (busy) const LinearProgressIndicator(),
          if (widget.api == null) Text(context.l10n.signInEmail),
          if (message != null) Text(message!),
        ],
      ),
    ),
    actions: [
      if (widget.api != null && panel.refreshable)
        TextButton(
          onPressed: busy ? null : load,
          child: Text(context.l10n.refresh),
        ),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.l10n.close),
      ),
    ],
  );
}
