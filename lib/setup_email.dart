import 'domain.dart';

enum StepStatus { complete, pending, optional }

class SetupStep {
  const SetupStep(
    this.id,
    this.title,
    this.description, [
    this.status = StepStatus.pending,
  ]);
  final String id, title, description;
  final StepStatus status;

  static const defaults = [
    SetupStep(
      'server',
      'Connect Blasto Bots',
      'Test your Blasto Bots HTTPS address.',
    ),
    SetupStep(
      'core',
      'Pair Blasto Core',
      'Ask an administrator to link the workspace to Blasto Core.',
    ),
    SetupStep(
      'account',
      'Sign in',
      'Use your workspace credentials or API token.',
    ),
    SetupStep(
      'email',
      'Verify email',
      'Request a verification token and confirm your address.',
    ),
    SetupStep(
      'notifications',
      'Choose notifications',
      'Review email categories in Settings.',
    ),
    SetupStep(
      'vibe',
      'Link Blasto Vibe',
      'Select a project in a conversation.',
      StepStatus.optional,
    ),
  ];

  factory SetupStep.fromJson(Json json, SetupStep fallback) => SetupStep(
    json['id'] as String? ?? fallback.id,
    json['title'] as String? ?? fallback.title,
    json['description'] as String? ?? fallback.description,
    StepStatus.values.where((s) => s.name == json['status']).firstOrNull ??
        fallback.status,
  );

  Json toJson() => {
    'id': id,
    'title': title,
    'description': description,
    'status': status.name,
  };
}

class Walkthrough {
  const Walkthrough([this.steps = SetupStep.defaults, this.dismissed = false]);
  final List<SetupStep> steps;
  final bool dismissed;

  factory Walkthrough.fromJson(Json json) {
    final rows = (json['steps'] as List?)?.whereType<Json>().toList() ?? [];
    if (rows.isEmpty) throw const FormatException();
    final remaining = SetupStep.defaults.toList();
    final steps = <SetupStep>[];
    for (final (index, row) in rows.take(SetupStep.defaults.length).indexed) {
      final fallback =
          SetupStep.defaults.where((s) => s.id == row['id']).firstOrNull ??
          SetupStep.defaults[index];
      steps.add(SetupStep.fromJson(row, fallback));
      if (!remaining.remove(fallback)) remaining.removeAt(0);
    }
    return Walkthrough([...steps, ...remaining], json['dismissed'] == true);
  }
}

class EmailPreferences {
  EmailPreferences(Map<String, bool> values)
    : categories = Map.unmodifiable({
        for (final entry in values.entries)
          entry.key: mandatory(entry.key) || entry.value,
        'security': true,
        'passwordReset': true,
      });
  final Map<String, bool> categories;

  static bool mandatory(String key) =>
      RegExp('security|reset', caseSensitive: false).hasMatch(key);

  factory EmailPreferences.fromJson(Json json) {
    final values = json['preferences'] as Json? ?? json;
    final categories = {
      for (final entry in values.entries)
        if (entry.value is bool && !const {'ok', 'success'}.contains(entry.key))
          entry.key: entry.value as bool,
    };
    if (categories.isEmpty) throw const FormatException();
    return EmailPreferences(categories);
  }

  Json toJson() => {...categories};
}

class EmailStatus {
  const EmailStatus(this.configured, this.enabled, this.from);
  final bool? configured, enabled;
  final String? from;

  factory EmailStatus.fromJson(Json json) {
    final data = json['status'] is Json ? json['status'] as Json : json;
    if (data['configured'] is! bool && data['enabled'] is! bool) {
      throw const FormatException();
    }
    return EmailStatus(
      data['configured'] as bool?,
      data['enabled'] as bool?,
      data['from'] as String?,
    );
  }
}

extension SetupEmailApi on Api {
  Future<Walkthrough> walkthrough() async =>
      Walkthrough.fromJson(await call('setup/walkthrough'));

  Future<Json> setDismissed(bool dismissed) =>
      call('setup/walkthrough/progress', data: {'dismissed': dismissed});

  Future<Json> forgotPassword(String email) =>
      call('auth/forgot-password', data: {'email': email});

  Future<Json> resetPassword(String token, String password) => call(
    'auth/reset-password',
    data: {'token': token, 'newPassword': password},
  );

  Future<Json> requestVerification(String email) =>
      call('auth/verify-email/request', data: {'email': email});

  Future<Json> confirmVerification(String token) =>
      call('auth/verify-email/confirm', data: {'token': token});

  Future<EmailPreferences> emailPreferences() async =>
      EmailPreferences.fromJson(await call('notifications/email/preferences'));

  Future<Json> savePreferences(EmailPreferences preferences) => call(
    'notifications/email/preferences',
    data: preferences.toJson(),
    update: true,
  );

  Future<EmailStatus> emailStatus() async =>
      EmailStatus.fromJson(await call('email/status'));

  Future<Json> sendTestEmail(String to) => call('email/test', data: {'to': to});
}
