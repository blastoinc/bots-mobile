import 'package:flutter/widgets.dart';

import 'attachments.dart';
import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'plain_error_note.dart';

extension LocalizedContext on BuildContext {
  String messageText(Message message, bool preview) {
    // A message may carry only files.
    if (message.text.isEmpty) {
      return message.attachments.map((a) => a.name).join(', ');
    }
    if (message.sender == 'You') return message.text;
    if (preview) {
      if (message.id == 'hello') return l10n.welcome;
      final match = RegExp(
        r'^Preview · I received “(.*)”$',
        dotAll: true,
      ).firstMatch(message.text);
      if (match != null) return l10n.received(match[1]!);
    }
    return plainErrorNote(message.text, l10n);
  }

  String attachmentError(AttachmentError e) {
    final limit = '${e.limit}';
    final text = switch (e.problem) {
      AttachmentProblem.blocked => l10n.attachmentBlocked,
      AttachmentProblem.unsupported => l10n.attachmentType,
      AttachmentProblem.empty => l10n.attachmentEmpty,
      AttachmentProblem.tooLarge => l10n.attachmentTooLarge(limit),
      AttachmentProblem.tooMany => l10n.attachmentCount(limit),
      AttachmentProblem.totalTooLarge => l10n.attachmentTotal(limit),
      AttachmentProblem.unreadable => l10n.attachmentInvalid,
      AttachmentProblem.rejected => e.message ?? l10n.attachmentInvalid,
      AttachmentProblem.unavailable => l10n.attachmentUnavailable,
    };
    return e.name == null ? text : l10n.detailPair(e.name!, text);
  }

  /// A short reason a chat request failed, without status codes.
  String requestError(Object e) => switch (e) {
    AttachmentError() => attachmentError(e),
    ApiException(:final serverMessage) => serverMessage ?? l10n.requestFailed,
    _ => l10n.unreachable,
  };

  AppLocalizations get l10n => AppLocalizations.of(this)!;
}

extension LocalizedLabels on AppLocalizations {
  String label(String value) => switch (value) {
    'Auto' => auto,
    'Upload' => upload,
    'Prompt' => prompt,
    'Off' => offLabel,
    'Registered' => registered,
    'Notifications unavailable' => notificationsUnavailable,
    'Firebase unavailable' => firebaseUnavailable,
    'Permission denied' => permissionDenied,
    'Device token unavailable' => tokenUnavailable,
    'Could not update registration. Try again.' => registrationFailed,
    'queued' => queued,
    'failed' => failed,
    'running' => running,
    'draft' => draft,
    'complete' => completeStatus,
    'pending' => pendingStatus,
    'optional' => optionalStatus,
    'Mentions' => mentions,
    'Security' => security,
    'Password reset' => passwordResetCategory,
    'owner' => ownerRole,
    'viewer' => viewerRole,
    'editor' => editorRole,
    'member' => memberRole,
    'submitted' => submittedStatus,
    'applied' => appliedStatus,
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
    'Connect Blasto Bots' => connectBots,
    'Test your Blasto Bots HTTPS address.' => testBots,
    'Pair Blasto Core' => pairCore,
    'Ask an administrator to link the workspace to Blasto Core.' => askAdmin,
    'Sign in' => signIn,
    'Use your workspace username and password.' => workspaceCredentials,
    'Verify email' => verifyEmail,
    'Request a verification token and confirm your address.' => requestToken,
    'Choose notifications' => chooseNotifications,
    'Review email categories in Settings.' => reviewCategories,
    'Link Blasto Vibe' => linkBlastoVibe,
    'Select a project in a conversation.' => selectProject,
    'Which writing style should I use?' => styleQuestion,
    'Concise' => concise,
    'Detailed' => detailed,
    'Prefer concise project updates.' => conciseUpdates,
    'Release plan' => releasePlan,
    'Choose what to build and how to check the first release.' =>
      releaseSummary,
    'Release' => scopeHeading,
    'What should we build first?' => buildFirst,
    'Pilot' => pilot,
    'Full release' => fullRelease,
    'Validation' => validation,
    'Which checks should we run?' => whichChecks,
    'Automated tests' => automatedTests,
    'Peer review' => peerReview,
    'How will we measure success?' => measureSuccess,
    'Browser' => browser,
    _ => value,
  };
}
