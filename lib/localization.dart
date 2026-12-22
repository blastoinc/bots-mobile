import 'package:flutter/widgets.dart';

import 'domain.dart';
import 'l10n/app_localizations.dart';

extension LocalizedContext on BuildContext {
  String messageText(Message message, bool preview) {
    if (!preview || message.sender == 'You') return message.text;
    if (message.id == 'hello') return l10n.welcome;
    final match = RegExp(
      r'^Preview · I received “(.*)”$',
      dotAll: true,
    ).firstMatch(message.text);
    return match == null ? message.text : l10n.received(match[1]!);
  }

  AppLocalizations get l10n => AppLocalizations.of(this)!;
}

extension LocalizedLabels on AppLocalizations {
  String label(String value) => switch (value) {
    'Auto' => auto,
    'Upload' => upload,
    'Prompt' => prompt,
    'Balanced' => balanced,
    'Deep' => deep,
    'Fast' => fast,
    'Realtime' => realtime,
    'Healthy' => healthy,
    'Off' => offLabel,
    'Registered' => registered,
    'Notifications unavailable' => notificationsUnavailable,
    'Firebase unavailable' => firebaseUnavailable,
    'Permission denied' => permissionDenied,
    'Device token unavailable' => tokenUnavailable,
    'Could not update registration. Try again.' => registrationFailed,
    'online' => online,
    'busy' => busy,
    'offline' => offline,
    'unknown' => unknownStatus,
    'active' => active,
    'queued' => queued,
    'passed' => passed,
    'failed' => failed,
    'running' => running,
    'open' => open,
    'draft' => draft,
    'merged' => merged,
    'closed' => closed,
    'Squash' => squash,
    'Merge commit' => mergeCommit,
    'Rebase' => rebase,
    _ => value,
  };
  String sample(String value) => switch (value) {
    'managed' => managed,
    'workspace' => workspaceLabel,
    '30 days' => retentionExample,
    'Worker' => worker,
    'Preview worker' => previewWorker,
    'Example page' => example,
    'Preview' => preview,
    'Tests' => tests,
    'Build' => buildRun,
    'Limit retry attempts' => limitRetries,
    'Add offline cache' => offlineCache,
    'Update setup guide' => setupGuide,
    'Can we cover timeouts?' => timeouts,
    'Thanks for adding backoff.' => backoff,
    'Research and planning' => research,
    'Writing and ideas' => writing,
    'Creative team' => creative,
    _ => value,
  };
}
