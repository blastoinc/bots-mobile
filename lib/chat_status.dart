// ignore: deprecated_member_use
import 'package:flutter/material.dart';

import 'domain.dart';
import 'l10n/app_localizations.dart';
import 'theme.dart';

/// Says only what the app knows about a reply: a long wait, a handoff to
/// another bot or files on the message.
String replyProgress(AppLocalizations l10n, Message? tail, Duration waited) {
  if (waited > const Duration(seconds: 20)) return l10n.statusStillWorking;
  if (tail?.to case final name?) return l10n.statusAskingBot(name);
  if (tail != null && tail.sender == 'You' && tail.attachments.isNotEmpty) {
    return l10n.statusReadingFiles;
  }
  return l10n.statusThinking;
}

/// The status of a chat in the menu: a blue ring that turns while a bot works,
/// yellow when it needs an answer and green when it is done.
class StatusDot extends StatelessWidget {
  const StatusDot(this.status, {super.key});
  final String? status;

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context)!;
    final (label, color) = switch (status) {
      'working' => (l10n.chatWorking, null),
      'needs_input' => (l10n.chatNeedsInput, const Color(0xFFEAB308)),
      'done' => (l10n.chatDone, const Color(0xFF22C55E)),
      _ => (null, null),
    };
    if (label == null) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(right: 8),
      child: Semantics(
        label: label,
        child: SizedBox.square(
          dimension: 9,
          child: color == null
              ? const _Ring()
              : DecoratedBox(
                  decoration: BoxDecoration(
                    color: color,
                    shape: BoxShape.circle,
                  ),
                ),
        ),
      ),
    );
  }
}

class _Ring extends StatefulWidget {
  const _Ring();

  @override
  State<_Ring> createState() => _RingState();
}

class _RingState extends State<_Ring> with SingleTickerProviderStateMixin {
  late final turn = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      turn.stop();
    } else if (!turn.isAnimating) {
      turn.repeat();
    }
  }

  @override
  void dispose() {
    turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RotationTransition(
    turns: turn,
    child: const ExcludeSemantics(
      child: CircularProgressIndicator(
        value: .75,
        strokeWidth: 2,
        strokeAlign: CircularProgressIndicator.strokeAlignInside,
        color: Color(0xFF3B82F6),
      ),
    ),
  );
}

/// One short plain-language status, such as "Thinking...".
class ChatStatus extends StatefulWidget {
  const ChatStatus(this.label, {super.key});
  final String label;

  @override
  State<ChatStatus> createState() => _ChatStatusState();
}

class _ChatStatusState extends State<ChatStatus>
    with SingleTickerProviderStateMixin {
  late final pulse = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 800),
    lowerBound: .3,
    value: 1,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      pulse
        ..stop()
        ..value = 1;
    } else if (!pulse.isAnimating) {
      pulse.repeat(reverse: true);
    }
  }

  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final palette = BlastoPalette.of(context);
    return Semantics(
      liveRegion: true,
      child: DecoratedBox(
        decoration: ShapeDecoration(
          shape: StadiumBorder(side: BorderSide(color: palette.line)),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 7, 14, 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              FadeTransition(
                opacity: pulse,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: palette.accent,
                    shape: BoxShape.circle,
                  ),
                  child: const SizedBox.square(dimension: 7),
                ),
              ),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  widget.label,
                  style: TextStyle(color: palette.muted, fontSize: 14),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
