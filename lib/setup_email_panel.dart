// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'setup_email.dart';

enum AccountPanel {
  setup('Guided setup'),
  forgot('Forgot password'),
  reset('Reset password'),
  verify('Verify email'),
  preferences('Email notification preferences'),
  admin('Cloudflare Email · Admin');

  const AccountPanel(this.title);
  final String title;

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
    if (widget.api == null) {
      message = 'Sign in to load live settings and send email.';
    } else if (panel.refreshable) {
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
      message = switch (e.statusCode) {
        404 || 405 || 501 => 'This feature is unavailable on this server.',
        401 ||
        403 => 'Sign in with an account that has permission for this action.',
        400 || 422 => 'Check your details or request a fresh token.',
        429 => 'Too many requests. Try again later.',
        _ => 'The server could not complete this request. Try again later.',
      };
    } on FormatException catch (_) {
      message = 'This server did not return compatible data.';
    } catch (_) {
      message = 'Unable to complete this request. Check your connection and try again.';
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
              setState(
                () => message = 'Check the required fields and try again.',
              );
              return;
            }
            run((api) async {
              final result = await request(api);
              if (!mounted) return;
              if (result['ok'] == false ||
                  result['success'] == false ||
                  result['error'] != null) {
                message = 'Request declined. Check your details and try again.';
                return;
              }
              after?.call();
              message = success;
            });
          },
    child: Text(label),
  );

  List<Widget> testEmail() => [
    field('Recipient email', email),
    action(
      'Send test email',
      (api) => api.sendTestEmail(email.text.trim()),
      'Test requested. Check the recipient inbox.',
      requiredFields: [email],
    ),
  ];

  List<Widget> content() {
    switch (panel) {
      case AccountPanel.setup:
        return [
          if (!live) const Text('Setup checklist · live progress unavailable'),
          if (guide.dismissed)
            const Text('Walkthrough dismissed.')
          else ...[
            for (final step in guide.steps)
              ListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(step.title),
                subtitle: Text('${step.status.name} · ${step.description}'),
              ),
            if (live) ...testEmail(),
          ],
          if (live)
            action(
              guide.dismissed ? 'Reopen walkthrough' : 'Dismiss walkthrough',
              (api) => api.setDismissed(!guide.dismissed),
              'Progress saved.',
              after: () => guide = Walkthrough(guide.steps, !guide.dismissed),
            ),
        ];
      case AccountPanel.forgot:
        return [
          field('Email address', email),
          action(
            'Send reset email',
            (api) => api.forgotPassword(email.text.trim()),
            'If the account exists, check your inbox for a reset token.',
            requiredFields: [email],
            after: () => panel = AccountPanel.reset,
          ),
        ];
      case AccountPanel.reset:
        return [
          field('Reset token', token, secret: true),
          field('New password', password, secret: true),
          action(
            'Reset password',
            (api) => api.resetPassword(token.text.trim(), password.text),
            'Password reset. Sign in with your new password.',
            requiredFields: [token, password],
            after: () {
              token.clear();
              password.clear();
            },
          ),
        ];
      case AccountPanel.verify:
        return [
          field('Email address', email),
          action(
            'Request verification email',
            (api) => api.requestVerification(email.text.trim()),
            'Check your inbox for a verification token.',
            requiredFields: [email],
          ),
          field('Verification token', token, secret: true),
          action(
            'Confirm email',
            (api) => api.confirmVerification(token.text.trim()),
            'Email verified.',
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
              title: Text(categoryLabel(entry.key)),
              subtitle: EmailPreferences.mandatory(entry.key)
                  ? const Text('Always enabled')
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
              'Save preferences',
              (api) => api.savePreferences(current),
              'Preferences saved.',
            ),
        ];
      case AccountPanel.admin:
        final current = status;
        return [
          if (live && current != null) ...[
            Text('Configured · ${flag(current.configured)}'),
            Text('Sending enabled · ${flag(current.enabled)}'),
            if (current.from != null) Text('From · ${current.from}'),
            ...testEmail(),
          ],
        ];
    }
  }

  String flag(bool? value) => value == null
      ? 'Unknown'
      : value
      ? 'Yes'
      : 'No';

  String categoryLabel(String key) {
    final words = key
        .replaceAllMapped(RegExp('[A-Z]'), (m) => ' ${m[0]!.toLowerCase()}')
        .replaceAll(RegExp('[_-]'), ' ')
        .trim();
    return words.isEmpty
        ? 'Notifications'
        : words[0].toUpperCase() + words.substring(1);
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    scrollable: true,
    title: Text(panel.title),
    content: SizedBox(
      width: 420,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          if (!busy || live || !panel.refreshable) ...content(),
          if (busy) const LinearProgressIndicator(),
          if (message != null) Text(message!),
        ],
      ),
    ),
    actions: [
      if (widget.api != null && panel.refreshable)
        TextButton(onPressed: busy ? null : load, child: const Text('Refresh')),
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Close'),
      ),
    ],
  );
}
